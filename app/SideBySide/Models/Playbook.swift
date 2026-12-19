import Foundation

/// Things you set once and keep: how long you rest on a lift, and the technique
/// note for it. Keyed by exercise name and stored outside any single workout, so a
/// change made mid-session is already there the next time that exercise comes up.
///
/// Deliberately separate from `Workout`: a workout file is a record of what happened
/// on a day and shouldn't be rewritten when you change your mind about a cue.
final class Playbook {
    struct Entry: Codable, Hashable {
        var restSeconds: Int?
        var cue: String?
    }

    private var entries: [String: Entry] = [:]
    private let key = "sidebyside.playbook"

    init() {
        guard let d = UserDefaults.standard.data(forKey: key),
              let e = try? JSONDecoder().decode([String: Entry].self, from: d) else { return }
        entries = e
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }

    /// Everything still held locally. Used once, to move these into `program.json`,
    /// which is the real template — see `Store.migratePlaybookIntoProgram`.
    var allEntries: [String: Entry] { entries }

    /// Called only after those values are safely in the repo.
    func clearExerciseEntries() {
        entries = [:]
        save()
    }

    func rest(for name: String) -> Int? { entries[name]?.restSeconds }
    func cue(for name: String) -> String? { entries[name]?.cue }

    func setRest(_ seconds: Int, for name: String) {
        entries[name, default: Entry()].restSeconds = seconds
        save()
    }

    func setCue(_ text: String, for name: String) {
        entries[name, default: Entry()].cue = text
        save()
    }

    /// Overlay saved settings onto a freshly started workout.
    func apply(to workout: inout Workout) {
        for i in workout.exercises.indices {
            let n = workout.exercises[i].name
            if let r = rest(for: n) { workout.exercises[i].restSeconds = r }
            if let c = cue(for: n) { workout.exercises[i].cue = c }
        }
    }

    /// Rest lengths offered in the picker.
    static let restOptions = [45, 60, 75, 90, 120, 150, 180, 210, 240, 300]

    // MARK: - Focus
    //
    // One line at the top of every workout saying what this block is actually for.
    // Editable in Settings so it can change without shipping a new build.

    private static let focusKey = "sidebyside.focus"
    static let defaultFocus =
        "64.5 → 58 kg without losing the muscle you've built. Hold your loads — holding is the win in a deficit. Left glute: feel it working before you load it, until both sides look and feel the same."

    var focus: String {
        get { UserDefaults.standard.string(forKey: Self.focusKey) ?? Self.defaultFocus }
        set { UserDefaults.standard.set(newValue, forKey: Self.focusKey) }
    }

    // MARK: - Daily targets
    //
    // Shown on the home screen and at the top of a workout. Numbers, not a food log —
    // this app doesn't track what you eat, it just keeps the target in front of you.

    private static let kcalKey = "sidebyside.kcal"
    private static let proteinKey = "sidebyside.protein"

    var dailyCalories: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: Self.kcalKey)
            return v > 0 ? v : 1600
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.kcalKey) }
    }

    var dailyProtein: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: Self.proteinKey)
            return v > 0 ? v : 125
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.proteinKey) }
    }

    private static let activityKey = "sidebyside.activityHours"

    var weeklyActivityHours: Double {
        get {
            let v = UserDefaults.standard.double(forKey: Self.activityKey)
            return v > 0 ? v : 5
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.activityKey) }
    }

    /// Apply what the repo says. The repo is the source of truth for these — it's the
    /// one place both she and the coach can change them.
    func apply(_ c: ConfigFile) {
        if let f = c.focus, !f.isEmpty { focus = f }
        if let k = c.dailyCalories, k > 0 { dailyCalories = k }
        if let p = c.dailyProtein, p > 0 { dailyProtein = p }
        if let h = c.weeklyActivityHours, h > 0 { weeklyActivityHours = h }
    }
}
