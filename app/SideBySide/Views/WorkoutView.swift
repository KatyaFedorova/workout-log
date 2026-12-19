import SwiftUI
import UserNotifications

struct WorkoutView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var timer: RestTimer
    @Environment(\.scenePhase) private var scenePhase
    @State private var newNote = ""
    @State private var newExercise = ""
    @State private var askToFinish = false
    @FocusState private var noteFocused: Bool

    private var workout: Binding<Workout> {
        Binding(get: { store.current ?? Program.newWorkout(from: store.days[0]) },
                set: { store.current = $0 })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(workout.exercises) { $ex in
                        ExerciseBlock(exercise: $ex, timer: timer)
                        Divider()
                    }

                    addExercise
                    notesSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, timer.running ? 100 : 40)
            }
            .background(Theme.bg)

            if timer.running { RestBar(timer: timer) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        // A session left alone for 20 minutes is usually finished, not paused.
        // Ask on the way back in rather than letting it sit pending for days.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, store.looksAbandoned { askToFinish = true }
        }
        .onAppear { if store.looksAbandoned { askToFinish = true } }
        .confirmationDialog("Finish this workout?",
                            isPresented: $askToFinish, titleVisibility: .visible) {
            Button("Finish and save") { store.finish() }
            Button("Keep going", role: .cancel) { store.touch() }
        } message: {
            Text(idleMessage)
        }
    }

    private var idleMessage: String {
        let mins = Int((store.idleSeconds ?? 0) / 60)
        return "Nothing logged for \(mins) minutes. Save it as done, or carry on?"
    }

    // MARK: header

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { store.current = nil } label: {
                    Image(systemName: "chevron.left").iconChip()
                }
                Text(workout.wrappedValue.dayName)
                    .font(Theme.display(17)).lineLimit(1)
                Spacer(minLength: 4)
                Button { timer.start(120) } label: {
                    Image(systemName: "timer").iconChip()
                }
                if !workout.wrappedValue.finished {
                    Button { store.finish() } label: {
                        Text("Finish")
                            .font(.system(size: 14.5, weight: .semibold))
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background(Theme.accent, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            // What this block is for. Editable in Settings.
            if !store.playbook.focus.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "target")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 1.5)
                    Text(store.playbook.focus)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }

            Divider()

            HStack {
                stat("Duration", durationText(workout.wrappedValue.duration))
                stat("Volume", "\(workout.wrappedValue.volume) kg")
                stat("Sets", "\(workout.wrappedValue.completedSets)")
            }
            .padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 12)
        }
        .background(.bar)
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Eyebrow(text: k)
            Text(v).font(Theme.display(20)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Session notes").padding(.top, 22).padding(.bottom, 8)

            HStack(alignment: .bottom, spacing: 7) {
                TextField("Add a note…", text: $newNote, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(11)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .focused($noteFocused)
                Button {
                    store.addNote(newNote); newNote = ""; noteFocused = false
                } label: {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
                .disabled(newNote.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            // newest first
            ForEach(workout.wrappedValue.notes.sorted { $0.at > $1.at }) { n in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(n.at.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 10.5)).foregroundStyle(.tertiary).monospacedDigit()
                        Text(n.text).font(.system(size: 14))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button { store.deleteNote(n.id) } label: {
                        Image(systemName: "trash").font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(11)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 7)
            }
        }
        .padding(.bottom, 20)
    }

    private var addExercise: some View {
        HStack(spacing: 7) {
            TextField("Add an exercise…", text: $newExercise)
                .padding(11)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button("Add") {
                let n = newExercise.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                var e = Exercise(name: n, unilateral: true, restSeconds: 120, repLow: 8, repHigh: 12)
                e.sets = (0..<3).map { _ in WorkSet(sides: [.both]) }
                store.current?.exercises.append(e)
                store.persist()
                // Keep it: an exercise added once should be in the template next time,
                // not retyped every session.
                if let dayId = store.current?.dayId {
                    store.addExerciseToTemplate(e, dayId: dayId)
                }
                newExercise = ""
            }
            .font(.system(size: 14.5, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(.top, 16)
    }
}

// MARK: - One exercise

struct ExerciseBlock: View {
    @Binding var exercise: Exercise
    @ObservedObject var timer: RestTimer
    @EnvironmentObject var store: Store
    @State private var editingCue = false
    @State private var confirmDrop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(exercise.name).font(Theme.display(18))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 9)

            HStack(spacing: 7) {
                // Tap to start the rest timer; the menu changes the length, and the
                // new length sticks for this lift in every future session.
                Menu {
                    Button("Start rest now") { timer.start(exercise.restSeconds) }
                    Picker("Rest", selection: Binding(
                        get: { exercise.restSeconds },
                        set: { store.setRest($0, forExercise: exercise.name) })) {
                        ForEach(Playbook.restOptions, id: \.self) { s in
                            Text(mmss(s)).tag(s)
                        }
                    }
                } label: {
                    Label(mmss(exercise.restSeconds) + " rest", systemImage: "timer")
                        .font(.system(size: 13.5, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.sunk,
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                chip("pencil", editingCue ? "Done" : "Note", on: editingCue) {
                    editingCue.toggle()
                }
                chip("trash", "", on: false) { confirmDrop = true }
            }
            .padding(.bottom, 11)

            // One note per lift, not one per session. Editing it here rewrites the
            // template, so it's on screen every future time you do this exercise —
            // there's no second, per-session note to get out of sync with it.
            if editingCue {
                TextField("Setup, seat height, what to fix next time…",
                          text: Binding(get: { exercise.cue },
                                        set: { store.setCue($0, forExercise: exercise.name) }),
                          axis: .vertical)
                    .font(.system(size: 13.5))
                    .lineLimit(2...8)
                    .padding(10)
                    .background(Theme.accent.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.bottom, 12)
            } else if !exercise.cue.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "list.clipboard")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.top, 2)
                    Text(exercise.cue).font(.system(size: 13.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 12)
                .onTapGesture { editingCue = true }
            }

            HStack(spacing: 6) {
                Eyebrow(text: "Set").frame(width: 38)
                Eyebrow(text: "Previous").frame(maxWidth: .infinity, alignment: .leading)
                Eyebrow(text: "Kg").frame(width: 58)
                Eyebrow(text: "Reps").frame(width: 54)
                Spacer().frame(width: 38)
            }
            .padding(.bottom, 4)

            ForEach($exercise.sets) { $set in
                let idx = exercise.sets.firstIndex(where: { $0.id == set.id }) ?? 0
                ForEach(exercise.sides) { side in
                    SetRow(exercise: exercise, set: $set, index: idx, side: side, timer: timer)
                }
                if let past = store.lastSetNote(exercise.name, setIndex: idx) {
                    Text("\(past.date): \(past.text)")
                        .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 44).padding(.bottom, 2)
                }
                TextField("set note…", text: $set.note)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color(.separator)).frame(height: 0.5)
                    }
                    .padding(.bottom, 5)
                    .onChange(of: set.note) { _, _ in store.persist() }
            }

            // Changing the set count here changes the template too — a fourth set you
            // add today is a fourth set next week, without editing anything else.
            HStack(spacing: 7) {
                if exercise.sets.count > 1 {
                    Button {
                        guard let dayId = store.current?.dayId else { return }
                        store.setSetCount(exercise.sets.count - 1,
                                          forExercise: exercise.name, inDay: dayId)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 46).padding(11)
                            .background(Theme.sunk,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    guard let dayId = store.current?.dayId else {
                        exercise.addSet(); store.persist(); return
                    }
                    store.setSetCount(exercise.sets.count + 1,
                                      forExercise: exercise.name, inDay: dayId)
                } label: {
                    Label("Add set", systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(11)
                        .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 11)
        }
        .padding(.vertical, 20)
        // Dropping a lift changes the program in the repo, not just today's session —
        // otherwise it's back next week and nothing was actually decided.
        .confirmationDialog("Remove \(exercise.name)?",
                            isPresented: $confirmDrop, titleVisibility: .visible) {
            Button("Remove from this day", role: .destructive) {
                guard let dayId = store.current?.dayId else { return }
                store.current?.exercises.removeAll { $0.id == exercise.id }
                store.persist()
                store.removeExercise(named: exercise.name, fromDay: dayId)
            }
            Button("Just skip it today", role: .cancel) { }
        } message: {
            Text("Removes it from the program for good, here and in your repo. Past sessions keep it.")
        }
    }

    private func chip(_ icon: String, _ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .font(.system(size: 13.5, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? Theme.accent.opacity(0.14) : Theme.sunk,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .foregroundStyle(on ? Theme.accent : Color.secondary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - One row (one side of one set)

struct SetRow: View {
    let exercise: Exercise
    @Binding var set: WorkSet
    let index: Int
    let side: Side
    @ObservedObject var timer: RestTimer
    @EnvironmentObject var store: Store

    private var entry: Binding<SideEntry> {
        Binding(get: { set.entry(side) }, set: { set.set(side, $0) })
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if side == .both {
                    Text("\(index + 1)")
                        .foregroundStyle(.secondary)
                        .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(side == .left ? "\(index + 1) L" : "R")
                        .foregroundStyle(side == .left ? Theme.leftTint : Theme.rightTint)
                        .background(
                            (side == .left ? Theme.leftTint : Theme.rightTint).opacity(0.13),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .font(.system(size: 13, weight: .bold))
            .frame(width: 38, height: 38)

            Text(store.previous(exercise: exercise.name, setIndex: index, side: side) ?? "—")
                .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                .monospacedDigit().lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            TextField("–", text: entry.kg)
                .keyboardType(.decimalPad)
                .numberCell(width: 58)
                .onChange(of: entry.wrappedValue.kg) { _, _ in store.persist() }

            TextField("\(exercise.repLow)–\(exercise.repHigh)", text: entry.reps)
                .keyboardType(.numberPad)
                .numberCell(width: 54)
                .onChange(of: entry.wrappedValue.reps) { _, _ in store.persist() }

            Button {
                entry.wrappedValue.done.toggle()
                if entry.wrappedValue.done {
                    timer.start(exercise.restSeconds)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                store.persist()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 38, height: 38)
                    .background(entry.wrappedValue.done ? Theme.done : Theme.sunk,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .foregroundStyle(entry.wrappedValue.done ? .white : Color.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(entry.wrappedValue.done ? Theme.done.opacity(0.16) : .clear,
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: entry.wrappedValue.done)
        .padding(.vertical, 1)
    }
}

extension View {
    func numberCell(width: CGFloat) -> some View {
        self.multilineTextAlignment(.center)
            .font(.system(size: 15, weight: .medium))
            .monospacedDigit()
            .frame(width: width, height: 38)
            .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    func iconChip() -> some View {
        self.font(.system(size: 16, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(Theme.sunk, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(.secondary)
    }
}

// MARK: - Rest timer
//
// iOS suspends an app a few seconds after it leaves the screen, so a ticking
// counter is not a clock. The end time is what's real: the countdown is derived
// from it on every tick and recomputed when the app comes back, and a local
// notification is scheduled so the alert fires with the screen off or the app closed.

@MainActor
final class RestTimer: ObservableObject {
    @Published private(set) var remaining = 0
    @Published private(set) var total = 0
    @Published private(set) var running = false

    private var endDate: Date?
    private var task: Task<Void, Never>?
    private let notificationID = "rest-timer"

    static func requestPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func start(_ seconds: Int) {
        total = seconds
        endDate = Date().addingTimeInterval(TimeInterval(seconds))
        running = true
        schedule(seconds)
        tick()
        runLoop()
    }

    func add(_ s: Int) {
        guard let e = endDate else { return }
        endDate = e.addingTimeInterval(TimeInterval(s))
        let left = Int(endDate!.timeIntervalSinceNow.rounded(.up))
        total = max(total, left)
        schedule(left)
        tick()
    }

    func skip() {
        task?.cancel()
        endDate = nil
        running = false
        remaining = 0
        cancelNotification()
    }

    /// Called when the app returns to the foreground — the counter may be stale.
    func refresh() {
        guard running else { return }
        tick()
        if running { runLoop() }
    }

    private func runLoop() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.running else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard let e = endDate else { running = false; remaining = 0; return }
        let left = Int(e.timeIntervalSinceNow.rounded(.up))
        if left <= 0 {
            remaining = 0
            running = false
            endDate = nil
            task?.cancel()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            remaining = left
        }
    }

    private func schedule(_ seconds: Int) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [notificationID])
        guard seconds > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest is over"
        content.body = "Next set."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        c.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger))
    }

    private func cancelNotification() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [notificationID])
    }
}

struct RestBar: View {
    @ObservedObject var timer: RestTimer
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(mmss(timer.remaining))
                    .font(Theme.display(25)).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("+30s") { timer.add(30) }.restButton()
                Button("Skip") { timer.skip() }.restButton()
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 12)

            GeometryReader { geo in
                Rectangle().fill(.white.opacity(0.6))
                    .frame(width: geo.size.width * (timer.total > 0
                                                    ? CGFloat(timer.remaining) / CGFloat(timer.total) : 0))
            }
            .frame(height: 3)
        }
        .background(Theme.accent)
        .foregroundStyle(.white)
    }
}

extension View {
    func restButton() -> some View {
        self.font(.system(size: 13.5, weight: .semibold))
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .foregroundStyle(.white)
    }
}
