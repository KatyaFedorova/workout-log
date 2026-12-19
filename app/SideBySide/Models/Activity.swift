import Foundation

/// Anything that isn't a gym session: walks, yoga, climbing, a surf.
/// Kept separate from `Workout` because there are no sets or loads here —
/// what matters is that it happened and for how long.
struct Activity: Codable, Identifiable, Hashable {
    var id: String                  // yyyy-MM-dd-<kind>-<short uuid>
    var kind: String                // "Walk", "Yoga", …
    var at: Date
    var minutes: Int
    var note: String = ""

    var date: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: at)
    }

    /// The kinds offered in the picker. "Other" lets her type anything.
    static let kinds = ["Walk", "Yoga", "Climbing", "Swim", "Surf", "Cycle", "Other"]

    static func new(kind: String, minutes: Int, at: Date = Date(), note: String = "") -> Activity {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let slug = kind.lowercased().replacingOccurrences(of: " ", with: "-")
        let short = UUID().uuidString.prefix(8).lowercased()
        return Activity(id: "\(f.string(from: at))-\(slug)-\(short)",
                        kind: kind, at: at, minutes: minutes, note: note)
    }
}
