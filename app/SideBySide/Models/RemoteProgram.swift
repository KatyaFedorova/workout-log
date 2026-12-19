import Foundation

/// The program and the targets, as they live in the GitHub repo.
///
/// Why this exists: the program used to be hardcoded in Swift, so "drop an exercise"
/// meant an Xcode build, an archive and a TestFlight upload. Now `program.json` and
/// `config.json` in the repo are the source of truth, the app reads them on launch,
/// and a routine change is a file edit on either side.
///
/// Reading a public repo needs no token, so this works before sync is configured.

// MARK: - Wire format

struct ProgramFile: Codable {
    var version: Int?
    var updated: String?
    var note: String?
    var days: [DayDTO]

    struct DayDTO: Codable {
        var id: String
        var badge: String
        var name: String
        var sub: String
        var weekday: Int
        var exercises: [ExerciseDTO]
    }

    struct ExerciseDTO: Codable {
        var name: String
        var sets: Int
        var repLow: Int
        var repHigh: Int
        var restSeconds: Int
        var cue: String?
    }

    /// Turn the wire format into the app's own types.
    var programDays: [ProgramDay] {
        days.map { d in
            ProgramDay(id: d.id, badge: d.badge, name: d.name, sub: d.sub,
                       weekday: d.weekday,
                       exercises: d.exercises.map { e in
                           Program.ex(e.name, rest: e.restSeconds, lo: e.repLow,
                                      hi: e.repHigh, sets: max(1, e.sets), cue: e.cue ?? "")
                       })
        }
    }

    /// The reverse, for pushing her in-app edits back up.
    init(days: [ProgramDay], updated: Date = Date()) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        self.version = 3
        self.updated = f.string(from: updated)
        self.note = "Source of truth for the program. The app reads this on launch."
        self.days = days.map { d in
            DayDTO(id: d.id, badge: d.badge, name: d.name, sub: d.sub, weekday: d.weekday,
                   exercises: d.exercises.map { e in
                       ExerciseDTO(name: e.name, sets: e.sets.count, repLow: e.repLow,
                                   repHigh: e.repHigh, restSeconds: e.restSeconds, cue: e.cue)
                   })
        }
    }
}

struct ConfigFile: Codable {
    var version: Int?
    var updated: String?
    var focus: String?
    var dailyCalories: Int?
    var dailyProtein: Int?
    var weeklyActivityHours: Double?
    var bodyweightKg: Double?
    var goalWeightKg: Double?
    var maintenanceCalories: Int?
    var guardrail: String?

    init(from playbook: Playbook, updated: Date = Date()) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        version = 3
        self.updated = f.string(from: updated)
        focus = playbook.focus
        dailyCalories = playbook.dailyCalories
        dailyProtein = playbook.dailyProtein
        weeklyActivityHours = playbook.weeklyActivityHours
    }
}

// MARK: - Local cache

/// Keeps the last-known program on disk so the app works on a plane, and so a failed
/// fetch never falls back to a program from months ago that's baked into the binary.
enum ProgramCache {
    private static func url(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name)
    }

    static func saveProgram(_ data: Data) { try? data.write(to: url("program.json"), options: .atomic) }
    static func loadProgram() -> Data? { try? Data(contentsOf: url("program.json")) }

    static func saveConfig(_ data: Data) { try? data.write(to: url("config.json"), options: .atomic) }
    static func loadConfig() -> Data? { try? Data(contentsOf: url("config.json")) }
}
