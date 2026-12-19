import Foundation

// MARK: - Core data model
// One row per side. `B` = both/bilateral, `L` / `R` when a lift is split.

enum Side: String, Codable, CaseIterable, Identifiable {
    case both = "B", left = "L", right = "R"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .both: return ""
        case .left: return "L"
        case .right: return "R"
        }
    }
    var longLabel: String {
        switch self {
        case .both: return "both"
        case .left: return "left"
        case .right: return "right"
        }
    }
}

struct SideEntry: Codable, Hashable {
    var kg: String = ""
    var reps: String = ""
    var done: Bool = false

    var kgValue: Double { Double(kg.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    var repsValue: Int { Int(reps) ?? 0 }
    var isEmpty: Bool { kg.isEmpty && reps.isEmpty }
}

struct WorkSet: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var note: String = ""
    var values: [String: SideEntry] = [:]

    init(sides: [Side]) {
        for s in sides { values[s.rawValue] = SideEntry() }
    }

    func entry(_ side: Side) -> SideEntry { values[side.rawValue] ?? SideEntry() }
    mutating func set(_ side: Side, _ e: SideEntry) { values[side.rawValue] = e }
}

struct Exercise: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// Can this lift be split into left and right?
    var unilateral: Bool = false
    /// Is it currently split? Off by default — most days both sides match.
    var split: Bool = false
    var restSeconds: Int = 120
    var repLow: Int = 8
    var repHigh: Int = 12
    var cue: String = ""
    var note: String = ""
    var sets: [WorkSet] = []

    /// One row per set. The per-side split was removed after testing — the sides
    /// matched every time, so it only ever duplicated numbers. `Side` stays in the
    /// data format so existing files keep parsing.
    var sides: [Side] { [.both] }

    mutating func addSet() {
        var s = WorkSet(sides: sides)
        // carry the previous set's load forward, as Hevy does
        if let last = sets.last {
            for side in sides {
                var e = last.entry(side)
                e.done = false
                e.reps = ""
                s.set(side, e)
            }
        }
        sets.append(s)
    }
}

struct SessionNote: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var at: Date = Date()
    var text: String
}

struct Workout: Codable, Identifiable, Hashable {
    var id: String                 // yyyy-MM-dd-dayId
    var dayId: String
    var dayName: String
    var daySub: String
    var startedAt: Date
    var endedAt: Date?
    /// Last time anything in this workout changed. Optional so files written before
    /// this field existed still decode. Used to offer to close an abandoned session.
    var lastEditedAt: Date?
    var finished: Bool = false
    var notes: [SessionNote] = []
    var exercises: [Exercise] = []

    var date: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: startedAt)
    }

    var completedSets: Int {
        exercises.reduce(0) { acc, e in
            acc + e.sets.reduce(0) { a, s in a + s.values.values.filter { $0.done }.count }
        }
    }

    var volume: Int {
        var v = 0.0
        for e in exercises {
            for s in e.sets {
                for entry in s.values.values where entry.done {
                    v += entry.kgValue * Double(entry.repsValue)
                }
            }
        }
        return Int(v.rounded())
    }

    var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }

    /// Nothing was actually recorded here. Loads carried over by the pre-fill don't
    /// count — only reps a person typed, a tick, or a note they wrote. Used to throw
    /// away sessions opened by accident instead of leaving them to pile up as "Resume".
    var isUntouched: Bool {
        guard notes.isEmpty else { return false }
        for e in exercises {
            if !e.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
            for s in e.sets {
                if !s.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
                for v in s.values.values where !v.reps.isEmpty || v.done { return false }
            }
        }
        return true
    }
}

// MARK: - Program

struct ProgramDay: Identifiable {
    var id: String
    var badge: String
    var name: String
    var sub: String
    /// 2 = Monday … 7 = Saturday, 1 = Sunday, matching Calendar's `weekday`.
    var weekday: Int
    /// Mutable: the program is edited in the app and in the repo, not recompiled.
    var exercises: [Exercise]
}

enum Program {
    static func ex(_ name: String, uni: Bool = false, rest: Int, lo: Int, hi: Int,
                   sets: Int, cue: String = "") -> Exercise {
        var e = Exercise(name: name, unilateral: uni, split: false,
                         restSeconds: rest, repLow: lo, repHigh: hi, cue: cue)
        e.sets = (0..<sets).map { _ in WorkSet(sides: [.both]) }
        return e
    }

    /// The copy built into the app. Only ever used on a first launch before the repo
    /// has been read — after that `program.json` wins. Keep it roughly current anyway,
    /// so a fresh install isn't nonsense offline.
    static let defaultDays: [ProgramDay] = [
        ProgramDay(id: "legsA", badge: "MON", name: "Legs A",
                   sub: "Unilateral hip extension · glutes", weekday: 2, exercises: [
            ex("B-Stance Hip Thrust", uni: true, rest: 150, lo: 8, hi: 12, sets: 4,
               cue: "Shin vertical at the top, pelvis tucked, ribs down. Left leg first. Mark your foot position."),
            ex("Bulgarian Split Squat", uni: true, rest: 150, lo: 8, hi: 10, sets: 4,
               cue: "Torso leaned 30–45° forward. Left first."),
            ex("Romanian Deadlift", rest: 120, lo: 8, hi: 10, sets: 3,
               cue: "Hamstring-dominant by design — don't chase glute feel here."),
            ex("Seated Hip Abduction", rest: 90, lo: 12, hi: 15, sets: 3,
               cue: "Torso leaned forward. Stop at 15, then add load."),
            ex("Standing Cable Kickback", uni: true, rest: 90, lo: 12, hi: 15, sets: 2,
               cue: "Torso near parallel to the floor.")
        ]),
        ProgramDay(id: "upperA", badge: "TUE", name: "Upper A",
                   sub: "Shoulders · arms", weekday: 3, exercises: [
            ex("Seated DB Shoulder Press", rest: 120, lo: 8, hi: 12, sets: 3,
               cue: "The loading lift. Smallest increment once you hit 12 on all sets."),
            ex("Incline DB Front Raise", rest: 90, lo: 12, hi: 15, sets: 3,
               cue: "Full stretch at the bottom — that's the point of the incline."),
            ex("Cable Lateral Raise", rest: 90, lo: 12, hi: 15, sets: 3,
               cue: "3–4 kg. No swing. Reps collapsing to 6 means the load is wrong."),
            ex("Махи гантелями в наклоне / Rear Delt Fly", rest: 90, lo: 12, hi: 15, sets: 3),
            ex("Overhead Triceps Extension", rest: 90, lo: 10, hi: 15, sets: 3),
            ex("Preacher Curl", rest: 90, lo: 10, hi: 15, sets: 3),
            ex("Crunch", rest: 60, lo: 15, hi: 20, sets: 3)
        ]),
        ProgramDay(id: "legsB", badge: "WED", name: "Legs B",
                   sub: "Quads · calves · left glute", weekday: 4, exercises: [
            ex("Leg Press", rest: 150, lo: 8, hi: 10, sets: 4,
               cue: "Feet mid-platform, controlled, no lumbar rounding at the bottom."),
            ex("Leg Extension", rest: 90, lo: 12, hi: 15, sets: 3),
            ex("Single-Leg Hip Thrust", rest: 90, lo: 5, hi: 8, sets: 3,
               cue: "Left side only. Bodyweight, stop 1–2 reps short of failure."),
            ex("Leg Press Calf Press", rest: 90, lo: 10, hi: 12, sets: 3,
               cue: "Forefoot on the plate edge, knees soft, full heel sink, 2s pause."),
            ex("Seated Calf Raise", rest: 60, lo: 12, hi: 15, sets: 2,
               cue: "Optional — soleus only.")
        ]),
        ProgramDay(id: "legsC", badge: "FRI", name: "Legs C",
                   sub: "Long-length glutes", weekday: 6, exercises: [
            ex("Deficit Reverse Lunge", uni: true, rest: 150, lo: 8, hi: 10, sets: 4,
               cue: "5–10 cm platform. Left first."),
            ex("Single-Leg Hip Thrust", uni: true, rest: 120, lo: 6, hi: 12, sets: 3,
               cue: "Bodyweight. Add reps 6 → 8 → 10 → 12, then load. Shin vertical, pelvis tucked."),
            ex("Kickstand RDL", uni: true, rest: 120, lo: 10, hi: 12, sets: 3,
               cue: "Back toe down for balance only, ~90% of the load through the front leg."),
            ex("Standing Cable Kickback", uni: true, rest: 90, lo: 12, hi: 15, sets: 3),
            ex("Seated Hip Abduction", rest: 90, lo: 15, hi: 20, sets: 3,
               cue: "Same machine as Monday — higher reps here.")
        ]),
        ProgramDay(id: "upperB", badge: "SAT", name: "Upper B",
                   sub: "Shoulders, light", weekday: 7, exercises: [
            ex("Cable Lateral Raise", rest: 90, lo: 15, hi: 20, sets: 3),
            ex("Махи гантелями в наклоне / Rear Delt Fly", rest: 90, lo: 15, hi: 20, sets: 3),
            ex("Face Pull", rest: 90, lo: 15, hi: 20, sets: 3),
            ex("Overhead Triceps Extension", rest: 90, lo: 12, hi: 15, sets: 2,
               cue: "Optional.")
        ])
    ]

    static func day(_ id: String) -> ProgramDay? { defaultDays.first { $0.id == id } }

    static func newWorkout(from d: ProgramDay) -> Workout {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return Workout(id: "\(f.string(from: Date()))-\(d.id)",
                       dayId: d.id, dayName: d.name, daySub: d.sub,
                       startedAt: Date(), endedAt: nil, lastEditedAt: Date(),
                       finished: false, notes: [], exercises: d.exercises)
    }
}
