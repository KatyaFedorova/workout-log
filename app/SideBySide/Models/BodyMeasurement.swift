import Foundation

/// One weigh-in, as the smart scale recorded it and Apple Health stored it.
/// Weight alone can't tell you whether a cut is working; weight plus lean mass can.
struct BodyMeasurement: Codable, Identifiable, Hashable {
    var id: String                 // yyyy-MM-dd-HHmm, so one weigh-in is one file
    var at: Date
    var weightKg: Double?
    var bodyFatPercent: Double?
    var leanMassKg: Double?
    var bmi: Double?
    /// Where it came from, for when a future reader wonders.
    var source: String = "Apple Health"

    var date: String { String(id.prefix(10)) }

    /// Fat mass in kg, when both numbers are present.
    var fatMassKg: Double? {
        guard let w = weightKg, let f = bodyFatPercent else { return nil }
        return w * f / 100
    }

    static func id(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return f.string(from: date)
    }
}
