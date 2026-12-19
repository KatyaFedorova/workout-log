import Foundation
import HealthKit

/// Reads body-composition samples out of Apple Health.
///
/// FitDays (or any smart-scale app) writes weight, body fat, lean mass and BMI into
/// Health. Health is on-device only — there is no server to call — so this is the
/// single place those numbers can be collected from, and it has to run on the phone.
@MainActor
final class HealthReader {
    private let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let quantityIDs: [HKQuantityTypeIdentifier] = [
        .bodyMass, .bodyFatPercentage, .leanBodyMass, .bodyMassIndex
    ]

    private var readTypes: Set<HKObjectType> {
        Set(Self.quantityIDs.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
    }

    /// Asks once. Apple deliberately never tells an app whether READ access was granted —
    /// a refusal is indistinguishable from "no data". So don't branch on this beyond
    /// knowing the prompt completed; judge by whether samples come back.
    func requestAccess() async -> Bool {
        guard Self.isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            return true
        } catch {
            return false
        }
    }

    /// Every weigh-in strictly after `since` (or the last 180 days on a first run),
    /// with the four metrics grouped back together into one measurement each.
    func measurements(since: Date?) async -> [BodyMeasurement] {
        guard Self.isAvailable else { return [] }
        let start = since ?? Calendar.current.date(byAdding: .day, value: -180, to: Date())

        // The scale writes its four metrics as four separate samples at the same instant.
        // Collect them all, then bucket by minute to reassemble one weigh-in.
        var buckets: [String: BodyMeasurement] = [:]

        for id in Self.quantityIDs {
            guard let type = HKQuantityType.quantityType(forIdentifier: id) else { continue }
            let samples = await query(type: type, start: start)
            for s in samples {
                let key = BodyMeasurement.id(for: s.startDate)
                var m = buckets[key] ?? BodyMeasurement(id: key, at: s.startDate)
                switch id {
                case .bodyMass:
                    m.weightKg = s.quantity.doubleValue(for: .gramUnit(with: .kilo))
                case .bodyFatPercentage:
                    m.bodyFatPercent = s.quantity.doubleValue(for: .percent()) * 100
                case .leanBodyMass:
                    m.leanMassKg = s.quantity.doubleValue(for: .gramUnit(with: .kilo))
                case .bodyMassIndex:
                    m.bmi = s.quantity.doubleValue(for: .count())
                default:
                    break
                }
                buckets[key] = m
            }
        }

        // A bucket with no weight is noise — drop it.
        return buckets.values
            .filter { $0.weightKg != nil }
            .sorted { $0.at < $1.at }
    }

    private func query(type: HKQuantityType, start: Date?) async -> [HKQuantitySample] {
        await withCheckedContinuation { cont in
            let predicate = start.map {
                HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate)
            }
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let q = HKSampleQuery(sampleType: type, predicate: predicate,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, _ in
                cont.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(q)
        }
    }
}
