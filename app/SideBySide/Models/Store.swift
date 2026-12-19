import Foundation
import Combine

/// Local-first store. Every change writes to disk immediately — there is no save button,
/// and nothing is held in a field waiting to be lost. Sync to GitHub is best-effort on top.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var workouts: [Workout] = []
    @Published private(set) var activities: [Activity] = []
    @Published private(set) var body: [BodyMeasurement] = []
    @Published var current: Workout?
    /// The program in force. Starts from the copy built into the app, is replaced by
    /// the cached repo version at init, and by the live repo version on launch.
    @Published private(set) var days: [ProgramDay] = Program.defaultDays
    @Published private(set) var syncState: SyncState = .idle

    enum SyncState: Equatable {
        case idle, syncing, ok(Date), failed(String)
    }

    private let fm = FileManager.default
    private var saveTask: Task<Void, Never>?
    private var programPush: Task<Void, Never>?
    let sync = GitHubSync()
    let playbook = Playbook()
    let health = HealthReader()

    /// A workout left untouched this long is probably over.
    static let idleCutoff: TimeInterval = 20 * 60

    private var dir: URL { folder("workouts") }
    private var activityDir: URL { folder("activities") }
    private var bodyDir: URL { folder("body") }

    private func folder(_ name: String) -> URL {
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Every session left open, newest first. Plural on purpose: showing only the
    /// first meant clearing a backlog one at a time, ten taps for ten strays.
    var unfinishedWorkouts: [Workout] { workouts.filter { !$0.finished } }

    /// Throw away sessions that were opened and never written in. These used to
    /// accumulate because tapping a day on the home screen started and saved a workout
    /// on the spot; it now takes a deliberate Start, and this clears the ones already
    /// stranded. Only ever removes workouts with no reps, no ticks and no notes.
    func discardEmptyUnfinished() {
        let strays = workouts.filter { !$0.finished && $0.isUntouched && $0.id != current?.id }
        guard !strays.isEmpty else { return }
        for w in strays {
            workouts.removeAll { $0.id == w.id }
            try? fm.removeItem(at: dir.appendingPathComponent("\(w.id).json"))
            // Nothing was ever recorded in these, so they're removed outright rather
            // than binned, and taken out of the repo so they can't come back.
            tombstone(w.id)
            Task { await sync.remove(path: "workouts/\(w.id).json",
                                     message: "Discarded empty session \(w.id)") }
        }
    }

    init() {
        load(); loadActivities(); loadBody()
        discardEmptyUnfinished()
        applyCachedProgram()   // so the right program is on screen before any network
    }

    // MARK: - Program and config, from the repo

    private func applyCachedProgram() {
        if let d = ProgramCache.loadProgram(),
           let f = try? JSONDecoder().decode(ProgramFile.self, from: d), !f.days.isEmpty {
            days = f.programDays
        }
        if let d = ProgramCache.loadConfig(),
           let c = try? JSONDecoder().decode(ConfigFile.self, from: d) {
            playbook.apply(c)
        }
    }

    /// Fetch program.json and config.json from the repo. Reading a public repo needs no
    /// token, so this runs even before sync is set up. A failure is silent and leaves
    /// the cached version in place — never fall back to the built-in copy once we've
    /// seen a real one.
    func refreshProgram() async {
        guard sync.canRead else { return }

        if let data = try? await sync.get(path: "program.json"),
           let f = try? JSONDecoder().decode(ProgramFile.self, from: data), !f.days.isEmpty {
            days = f.programDays
            ProgramCache.saveProgram(data)
        }

        if let data = try? await sync.get(path: "config.json"),
           let c = try? JSONDecoder().decode(ConfigFile.self, from: data) {
            playbook.apply(c)
            ProgramCache.saveConfig(data)
        }
    }

    /// Push the program back up after she edits it in the app, so the coach reads what
    /// she's actually doing rather than what was last written from the other side.
    @discardableResult
    func pushProgram() async -> Bool {
        guard sync.isConfigured else { return false }
        let file = ProgramFile(days: days)
        guard let data = try? encoder.encode(file) else { return false }
        ProgramCache.saveProgram(data)
        do {
            try await sync.put(path: "program.json", contents: data,
                               message: "Program updated from the app")
            return true
        } catch {
            return false
        }
    }

    /// Notes and rest times used to live in the Playbook — on this phone only, applied
    /// to a workout at the moment it started. So the template, the preview and the repo
    /// never saw them, and the morning review couldn't read a note she'd written.
    /// They belong in `program.json` with everything else. This moves the ones already
    /// written, once, and only clears the local copy after the push succeeds — losing
    /// them to a failed upload would be worse than migrating twice.
    func migratePlaybookIntoProgram() async {
        let local = playbook.allEntries
        guard !local.isEmpty else { return }

        var changed = false
        for di in days.indices {
            for ei in days[di].exercises.indices {
                let name = days[di].exercises[ei].name
                guard let entry = local[name] else { continue }
                if let c = entry.cue, !c.isEmpty, days[di].exercises[ei].cue != c {
                    days[di].exercises[ei].cue = c
                    changed = true
                }
                if let r = entry.restSeconds, days[di].exercises[ei].restSeconds != r {
                    days[di].exercises[ei].restSeconds = r
                    changed = true
                }
            }
        }

        guard changed else { playbook.clearExerciseEntries(); return }
        if await pushProgram() { playbook.clearExerciseEntries() }
    }

    func pushConfig() async {
        guard sync.isConfigured else { return }
        let file = ConfigFile(from: playbook)
        guard let data = try? encoder.encode(file) else { return }
        ProgramCache.saveConfig(data)
        try? await sync.put(path: "config.json", contents: data, message: "Targets updated from the app")
    }

    /// Remove an exercise from a day, for good — not just from today's session.
    func removeExercise(named name: String, fromDay dayId: String) {
        guard let i = days.firstIndex(where: { $0.id == dayId }) else { return }
        var d = days[i]
        d.exercises.removeAll { $0.name == name }
        days[i] = d
        Task { await pushProgram() }
    }

    /// Add a lift to the day's template, so it's there next time without retyping.
    /// Called whenever she adds one mid-workout — adding it only to today's session
    /// means doing the same work again next week.
    func addExerciseToTemplate(_ e: Exercise, dayId: String) {
        guard let i = days.firstIndex(where: { $0.id == dayId }) else { return }
        guard !days[i].exercises.contains(where: { $0.name == e.name }) else { return }
        days[i].exercises.append(e)
        Task { await pushProgram() }
    }

    /// Change how many sets a lift has, in today's session and in the template.
    func setSetCount(_ n: Int, forExercise name: String, inDay dayId: String) {
        let n = max(1, min(12, n))

        if var w = current {
            for i in w.exercises.indices where w.exercises[i].name == name {
                while w.exercises[i].sets.count < n { w.exercises[i].addSet() }
                if w.exercises[i].sets.count > n {
                    w.exercises[i].sets.removeLast(w.exercises[i].sets.count - n)
                }
            }
            current = w
            persist()
        }

        guard let di = days.firstIndex(where: { $0.id == dayId }),
              let ei = days[di].exercises.firstIndex(where: { $0.name == name }) else { return }
        var e = days[di].exercises[ei]
        while e.sets.count < n { e.sets.append(WorkSet(sides: [.both])) }
        if e.sets.count > n { e.sets.removeLast(e.sets.count - n) }
        days[di].exercises[ei] = e
        Task { await pushProgram() }
    }

    // MARK: - Editing the program itself

    func moveExercises(inDay dayId: String, from: IndexSet, to: Int) {
        guard let i = days.firstIndex(where: { $0.id == dayId }) else { return }
        days[i].exercises.move(fromOffsets: from, toOffset: to)
        Task { await pushProgram() }
    }

    func deleteExercises(inDay dayId: String, at offsets: IndexSet) {
        guard let i = days.firstIndex(where: { $0.id == dayId }) else { return }
        days[i].exercises.remove(atOffsets: offsets)
        Task { await pushProgram() }
    }

    func moveDays(from: IndexSet, to: Int) {
        days.move(fromOffsets: from, toOffset: to)
        Task { await pushProgram() }
    }

    func deleteDays(at offsets: IndexSet) {
        days.remove(atOffsets: offsets)
        Task { await pushProgram() }
    }

    /// A new training day. The id is derived from the name and kept unique, because
    /// it's also the filename every session of this day will be saved under.
    @discardableResult
    func addDay(name: String, badge: String, weekday: Int) -> String {
        var base = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
        if base.isEmpty { base = "day" }
        var id = base, n = 2
        while days.contains(where: { $0.id == id }) { id = "\(base)\(n)"; n += 1 }

        days.append(ProgramDay(id: id, badge: badge, name: name, sub: "", weekday: weekday,
                               exercises: []))
        Task { await pushProgram() }
        return id
    }

    func renameDay(_ dayId: String, name: String, badge: String, sub: String, weekday: Int) {
        guard let i = days.firstIndex(where: { $0.id == dayId }) else { return }
        days[i].name = name
        days[i].badge = badge
        days[i].sub = sub
        days[i].weekday = weekday
        Task { await pushProgram() }
    }

    /// Change a lift's rep range in the template.
    func setReps(low: Int, high: Int, forExercise name: String, inDay dayId: String) {
        guard let di = days.firstIndex(where: { $0.id == dayId }),
              let ei = days[di].exercises.firstIndex(where: { $0.name == name }) else { return }
        days[di].exercises[ei].repLow = max(1, min(low, high))
        days[di].exercises[ei].repHigh = max(low, high)
        if var w = current {
            for i in w.exercises.indices where w.exercises[i].name == name {
                w.exercises[i].repLow = max(1, min(low, high))
                w.exercises[i].repHigh = max(low, high)
            }
            current = w
            persist()
        }
        Task { await pushProgram() }
    }

    // MARK: - Disk

    func load() {
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var loaded: [Workout] = []
        for f in files where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f),
               let w = try? decoder.decode(Workout.self, from: data) {
                loaded.append(w)
            }
        }
        workouts = loaded.sorted { $0.startedAt > $1.startedAt }
    }

    private func write(_ w: Workout) {
        guard let data = try? encoder.encode(w) else { return }
        try? data.write(to: dir.appendingPathComponent("\(w.id).json"), options: .atomic)
    }

    /// Call after every edit. Writes to disk right away, debounces the network push.
    func persist() {
        guard var w = current else { return }

        // Never let an in-progress session write over a finished one. With unique ids
        // this shouldn't be reachable, but the failure mode is silent data loss, so
        // the cheap guard stays.
        if !w.finished,
           let existing = workouts.first(where: { $0.id == w.id }),
           existing.finished, existing.startedAt != w.startedAt {
            w.id = "\(w.id)-\(Int(w.startedAt.timeIntervalSince1970) % 10000)"
            current = w
        }

        w.lastEditedAt = Date()
        current = w
        if let i = workouts.firstIndex(where: { $0.id == w.id }) {
            workouts[i] = w
        } else {
            workouts.insert(w, at: 0)
        }
        write(w)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.push(w)
        }
    }

    private var trashDir: URL { folder("deleted") }

    // MARK: - Deletions
    //
    // Deleting used to remove the file from the phone only. The next launch pulled it
    // straight back from the repo, because the sync fetches anything the device is
    // missing and had no idea it had been deleted on purpose — so the same strays
    // reappeared every single time. Deletion now removes it from GitHub too, and the
    // id is remembered so a delete made offline still sticks and is retried later.

    private static let tombstoneKey = "sidebyside.deletedIDs"

    private var deletedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.tombstoneKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.tombstoneKey) }
    }

    private func tombstone(_ id: String) {
        var s = deletedIDs; s.insert(id); deletedIDs = s
    }

    /// Re-attempt any deletion that didn't reach GitHub — offline at the time, or the
    /// app was closed before it finished.
    func flushPendingDeletions() async {
        guard sync.isConfigured else { return }
        for id in deletedIDs {
            await sync.remove(path: "workouts/\(id).json", message: "Deleted \(id)")
        }
    }

    /// Delete never destroys anything. The file moves to a `deleted/` folder on the
    /// phone and can be brought back from Settings. Logged training is hard-won and
    /// a mis-tap should never be the end of it.
    func delete(_ w: Workout) {
        workouts.removeAll { $0.id == w.id }
        if current?.id == w.id { current = nil }
        let from = dir.appendingPathComponent("\(w.id).json")
        let to = trashDir.appendingPathComponent("\(w.id).json")
        try? fm.removeItem(at: to)          // replace any older copy under the same name
        if (try? fm.moveItem(at: from, to: to)) == nil {
            // Move failed (sandbox hiccup) — copy rather than lose it.
            try? fm.copyItem(at: from, to: to)
            try? fm.removeItem(at: from)
        }
        // Gone from GitHub as well, so it can't be pulled back. The local copy in the
        // bin is the only safety net, and Restore re-pushes it.
        tombstone(w.id)
        Task { await sync.remove(path: "workouts/\(w.id).json",
                                 message: "Deleted \(w.dayName) — \(w.date)") }
    }

    /// Workouts sitting in the bin, newest first.
    func deletedWorkouts() -> [Workout] {
        guard let files = try? fm.contentsOfDirectory(at: trashDir,
                                                      includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? decoder.decode(Workout.self, from: $0) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func restore(_ w: Workout) {
        var s = deletedIDs; s.remove(w.id); deletedIDs = s   // let it sync again
        workouts.removeAll { $0.id == w.id }
        workouts.append(w)
        workouts.sort { $0.startedAt > $1.startedAt }
        write(w)
        try? fm.removeItem(at: trashDir.appendingPathComponent("\(w.id).json"))
        Task { await push(w, immediate: true) }
    }

    // MARK: - Activity (walks, yoga, anything that isn't a gym session)

    func loadActivities() {
        guard let files = try? fm.contentsOfDirectory(at: activityDir,
                                                      includingPropertiesForKeys: nil) else { return }
        var loaded: [Activity] = []
        for f in files where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f),
               let a = try? decoder.decode(Activity.self, from: data) { loaded.append(a) }
        }
        activities = loaded.sorted { $0.at > $1.at }
    }

    func addActivity(_ a: Activity) {
        activities.removeAll { $0.id == a.id }
        activities.insert(a, at: 0)
        activities.sort { $0.at > $1.at }
        writeActivity(a)
        Task { await pushActivity(a) }
    }

    func deleteActivity(_ a: Activity) {
        activities.removeAll { $0.id == a.id }
        try? fm.removeItem(at: activityDir.appendingPathComponent("\(a.id).json"))
    }

    private func writeActivity(_ a: Activity) {
        guard let data = try? encoder.encode(a) else { return }
        try? data.write(to: activityDir.appendingPathComponent("\(a.id).json"), options: .atomic)
    }

    private func pushActivity(_ a: Activity) async {
        guard sync.isConfigured else { return }
        syncState = .syncing
        do {
            let data = try encoder.encode(a)
            try await sync.put(path: "activities/\(a.id).json", contents: data,
                               message: "\(a.kind) \(a.minutes)min — \(a.date)")
            syncState = .ok(Date())
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    // MARK: - Body composition (Apple Health → repo)

    func loadBody() {
        guard let files = try? fm.contentsOfDirectory(at: bodyDir,
                                                      includingPropertiesForKeys: nil) else { return }
        body = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap { try? decoder.decode(BodyMeasurement.self, from: $0) }
            .sorted { $0.at > $1.at }
    }

    var latestBody: BodyMeasurement? { body.first }

    /// Pull every weigh-in Health has that we haven't recorded, write it, push it.
    /// Called on launch and after each finished workout, so a weigh-in on a rest day
    /// still arrives — just at the next session rather than immediately.
    func importBody() async {
        guard HealthReader.isAvailable else { return }
        let since = body.first?.at
        let found = await health.measurements(since: since)
        guard !found.isEmpty else { return }

        for m in found where !body.contains(where: { $0.id == m.id }) {
            body.append(m)
            if let data = try? encoder.encode(m) {
                try? data.write(to: bodyDir.appendingPathComponent("\(m.id).json"), options: .atomic)
            }
            await pushBody(m)
        }
        body.sort { $0.at > $1.at }
    }

    private func pushBody(_ m: BodyMeasurement) async {
        guard sync.isConfigured else { return }
        do {
            let data = try encoder.encode(m)
            let w = m.weightKg.map { String(format: "%.1f kg", $0) } ?? "weigh-in"
            try await sync.put(path: "body/\(m.id).json", contents: data,
                               message: "\(w) — \(m.date)")
            syncState = .ok(Date())
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    /// Start of the current week, always a Monday regardless of locale — the weekly
    /// activity target resets then, so a quiet weekend doesn't follow her into Monday.
    static var weekStart: Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = cal.component(.weekday, from: today)   // 1 = Sunday … 2 = Monday
        let sinceMonday = (weekday + 5) % 7                  // Mon → 0, Sun → 6
        return cal.date(byAdding: .day, value: -sinceMonday, to: today) ?? today
    }

    /// Minutes of non-gym activity since Monday. Gym sessions are a separate log and
    /// deliberately don't count here — this is the walking/yoga/climbing target.
    func activityMinutesThisWeek() -> Int {
        let start = Store.weekStart
        return activities.filter { $0.at >= start }.reduce(0) { $0 + $1.minutes }
    }

    /// Days in a given month that have a gym session / an activity logged.
    func marks(for month: Date) -> (gym: Set<Int>, activity: Set<Int>) {
        let cal = Calendar.current
        var gym: Set<Int> = [], act: Set<Int> = []
        for w in workouts where cal.isDate(w.startedAt, equalTo: month, toGranularity: .month) {
            gym.insert(cal.component(.day, from: w.startedAt))
        }
        for a in activities where cal.isDate(a.at, equalTo: month, toGranularity: .month) {
            act.insert(cal.component(.day, from: a.at))
        }
        return (gym, act)
    }

    // MARK: - Session lifecycle

    func start(_ day: ProgramDay) {
        var w = Program.newWorkout(from: day)

        // A workout's id was just "<date>-<day>", so starting Legs B twice on one
        // day produced the SAME id twice. The second session then aliased the first:
        // persist() overwrote it, and deleting either deleted the single shared file.
        // That cost a logged session. Make the id unique before anything touches disk.
        if workouts.contains(where: { $0.id == w.id }) {
            var n = 2
            while workouts.contains(where: { $0.id == "\(w.id)-\(n)" }) { n += 1 }
            w.id = "\(w.id)-\(n)"
        }

        playbook.apply(to: &w)   // your rest times and technique notes, carried forward
        prefillLoads(&w)         // last session's weights, already in the box
        current = w
        persist()
    }

    /// Put the load you used last time into each Kg field, the way Hevy does.
    /// Reps stay empty — the weight is a starting point to confirm or change, and a set
    /// only counts once reps are entered, so nothing here can fake a logged set.
    private func prefillLoads(_ w: inout Workout) {
        for ei in w.exercises.indices {
            let name = w.exercises[ei].name
            for si in w.exercises[ei].sets.indices {
                guard let last = lastLoad(exercise: name, setIndex: si) else { continue }
                var e = w.exercises[ei].sets[si].entry(.both)
                guard e.kg.isEmpty else { continue }
                e.kg = last
                w.exercises[ei].sets[si].set(.both, e)
            }
        }
    }

    // MARK: - Notes from last time
    //
    // The exercise note isn't here — it lives in the Playbook as the lift's one note,
    // so editing it mid-workout updates the template and it's simply there next time.
    // Set notes are per-session by nature, so the last one written is shown back,
    // read-only and dated. Never copied into the new session: a note re-saved as if
    // written today would corrupt the record the review depends on.

    struct PastNote: Hashable {
        let date: String
        let text: String
    }

    /// Her note on this particular set, the last time she wrote one.
    /// Walks back through every session, not just the most recent — a week where she
    /// skipped the day, or wrote nothing, shouldn't erase the last thing she observed.
    func lastSetNote(_ name: String, setIndex: Int) -> PastNote? {
        for w in workouts where w.id != current?.id {
            guard let e = w.exercises.first(where: { $0.name == name }),
                  setIndex < e.sets.count else { continue }
            let t = e.sets[setIndex].note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return PastNote(date: w.date, text: t) }
        }
        return nil
    }

    /// The kg used for this exercise and set index in the most recent session that has it.
    /// Falls back to the last set of that exercise, so an added set still gets a number.
    private func lastLoad(exercise name: String, setIndex: Int) -> String? {
        for w in workouts {
            guard let e = w.exercises.first(where: { $0.name == name }) else { continue }
            let candidates = setIndex < e.sets.count
                ? [e.sets[setIndex]] + e.sets.reversed()
                : Array(e.sets.reversed())
            for s in candidates {
                let entry = s.values[Side.both.rawValue] ?? s.values[Side.left.rawValue]
                if let entry, !entry.reps.isEmpty, !entry.kg.isEmpty, entry.kg != "0" {
                    return entry.kg
                }
            }
        }
        return nil
    }

    func open(_ w: Workout) { current = w }

    /// How long the open workout has sat untouched, if it has.
    var idleSeconds: TimeInterval? {
        guard let w = current, !w.finished, let last = w.lastEditedAt else { return nil }
        return Date().timeIntervalSince(last)
    }

    var looksAbandoned: Bool { (idleSeconds ?? 0) >= Store.idleCutoff }

    /// "I'm still here" — resets the idle clock without changing any logged data.
    func touch() {
        guard var w = current else { return }
        w.lastEditedAt = Date()
        current = w
        if let i = workouts.firstIndex(where: { $0.id == w.id }) { workouts[i] = w }
    }

    /// Set the rest length for a lift, for this session and every future one.
    /// Writes to the template in the repo, not to a local side-store, so the preview,
    /// the program editor and the morning review all see the same value.
    func setRest(_ seconds: Int, forExercise name: String) {
        applyToTemplate(name) { $0.restSeconds = seconds }
        guard var w = current else { return }
        for i in w.exercises.indices where w.exercises[i].name == name {
            w.exercises[i].restSeconds = seconds
        }
        current = w
        persist()
    }

    /// Edit the technique note on a lift. Same path as rest: it is the template.
    func setCue(_ text: String, forExercise name: String) {
        applyToTemplate(name) { $0.cue = text }
        guard var w = current else { return }
        for i in w.exercises.indices where w.exercises[i].name == name {
            w.exercises[i].cue = text
        }
        current = w
        persist()
    }

    /// Change a lift wherever it appears in the program, then push. Debounced, because
    /// a note is edited a character at a time and each keystroke lands here.
    private func applyToTemplate(_ name: String, _ change: (inout Exercise) -> Void) {
        var touched = false
        for di in days.indices {
            for ei in days[di].exercises.indices where days[di].exercises[ei].name == name {
                change(&days[di].exercises[ei])
                touched = true
            }
        }
        guard touched else { return }
        programPush?.cancel()
        programPush = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.pushProgram()
        }
    }

    func finish() {
        guard var w = current else { return }
        w.finished = true
        w.endedAt = Date()
        current = w
        persist()
        Task {
            await push(w, immediate: true)
            // Collect any weigh-ins since the last session while we're already online.
            await importBody()
        }
        current = nil
    }

    func addNote(_ text: String) {
        guard var w = current else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        w.notes.append(SessionNote(text: t))
        current = w
        persist()
    }

    func deleteNote(_ id: UUID) {
        guard var w = current else { return }
        w.notes.removeAll { $0.id == id }
        current = w
        persist()
    }

    /// Most recent logged value for this exercise / set index / side, for the Previous column.
    func previous(exercise name: String, setIndex: Int, side: Side) -> String? {
        for w in workouts where w.id != current?.id {
            guard let e = w.exercises.first(where: { $0.name == name }),
                  setIndex < e.sets.count else { continue }
            let s = e.sets[setIndex]
            let entry = s.values[side.rawValue] ?? s.values[Side.both.rawValue] ?? s.values[Side.left.rawValue]
            // Reps are what make a set real. A kg carried forward by the pre-fill below
            // with no reps against it was never performed, and must not read as history.
            guard let entry, !entry.reps.isEmpty else { continue }
            if entry.kg.isEmpty { return "\(entry.reps) reps" }
            return "\(entry.kg)kg × \(entry.reps)"
        }
        return nil
    }

    // MARK: - Sync

    func push(_ w: Workout, immediate: Bool = false) async {
        guard sync.isConfigured else { return }
        syncState = .syncing
        do {
            let data = try encoder.encode(w)
            try await sync.put(path: "workouts/\(w.id).json", contents: data,
                               message: "\(w.dayName) — \(w.date)")
            syncState = .ok(Date())
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    /// Push everything that isn't up there yet. Safe to run repeatedly.
    func pushAll() async {
        guard sync.isConfigured else { return }
        syncState = .syncing
        for w in workouts {
            do {
                let data = try encoder.encode(w)
                try await sync.put(path: "workouts/\(w.id).json", contents: data,
                                   message: "\(w.dayName) — \(w.date)")
            } catch {
                syncState = .failed(error.localizedDescription)
                return
            }
        }
        syncState = .ok(Date())
    }

    /// Runs once per launch: pull anything new from the repo, then push anything this
    /// phone has that the repo doesn't. Both directions, no button.
    func syncOnLaunch() async {
        await refreshProgram()   // before anything else — it decides what's on screen
        await migratePlaybookIntoProgram()   // after the fetch, so it edits the real template
        await flushPendingDeletions()   // before the pull, or it fetches them straight back
        await importBody()
        guard sync.canRead else { return }
        await pullAll()
        discardEmptyUnfinished()        // again: the pull may have brought strays down
        guard sync.isConfigured else { return }
        // Only push what's actually missing up there, so this stays cheap.
        if let remote = try? await sync.list(path: "workouts") {
            let have = Set(remote.map { String($0.dropLast(5)) })
            for w in workouts where w.finished && !have.contains(w.id) {
                await push(w)
            }
        }
    }

    /// Bring down anything in the repo this device doesn't have.
    func pullAll() async {
        // A public repo reads without a token — don't make the history wait on one.
        guard sync.canRead else {
            syncState = .failed("Add your repo in Settings first (owner/name).")
            return
        }
        syncState = .syncing
        do {
            let names = try await sync.list(path: "workouts")
            let gone = deletedIDs
            for name in names where name.hasSuffix(".json") {
                let id = String(name.dropLast(5))
                if workouts.contains(where: { $0.id == id }) { continue }
                // Deleted on purpose — never pull it back.
                if gone.contains(id) { continue }
                if let data = try? await sync.get(path: "workouts/\(name)"),
                   let w = try? decoder.decode(Workout.self, from: data) {
                    workouts.append(w)
                    write(w)
                }
            }
            workouts.sort { $0.startedAt > $1.startedAt }

            // Activities too, if the repo has any yet.
            if let names = try? await sync.list(path: "activities") {
                for name in names where name.hasSuffix(".json") {
                    let id = String(name.dropLast(5))
                    if activities.contains(where: { $0.id == id }) { continue }
                    if let data = try? await sync.get(path: "activities/\(name)"),
                       let a = try? decoder.decode(Activity.self, from: data) {
                        activities.append(a)
                        writeActivity(a)
                    }
                }
                activities.sort { $0.at > $1.at }
            }

            syncState = .ok(Date())
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    // MARK: - Export

    func exportJSON() -> Data {
        (try? encoder.encode(workouts)) ?? Data()
    }

    func exportCSV() -> Data {
        var rows: [[String]] = [["date", "workout", "exercise", "set", "side",
                                 "kg", "reps", "done", "set_note", "exercise_note", "session_notes"]]
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        for w in workouts.sorted(by: { $0.startedAt < $1.startedAt }) {
            let notes = w.notes.map { "\(tf.string(from: $0.at)) \($0.text)" }.joined(separator: " | ")
            for e in w.exercises {
                for (i, s) in e.sets.enumerated() {
                    for side in Side.allCases {
                        guard let v = s.values[side.rawValue] else { continue }
                        rows.append([w.date, w.dayName, e.name, "\(i + 1)", side.longLabel,
                                     v.kg, v.reps, v.done ? "yes" : "no", s.note, e.note, notes])
                    }
                }
            }
        }
        let csv = rows.map { r in
            r.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: ",")
        }.joined(separator: "\n")
        return Data(csv.utf8)
    }
}
