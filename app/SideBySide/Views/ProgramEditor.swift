import SwiftUI

/// Editing the program itself: order, sets, rep ranges, and which days exist.
///
/// Every change here rewrites `program.json` in the repo, so the coach reads the
/// program she's actually doing rather than one written weeks ago from the other side.

struct ProgramEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var addingDay = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.days) { day in
                        NavigationLink {
                            DayEditor(dayId: day.id)
                        } label: {
                            HStack(spacing: 12) {
                                Text(day.badge)
                                    .font(Theme.display(11))
                                    .frame(width: 38, height: 30)
                                    .background(Theme.sunk,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day.name).font(.system(size: 15, weight: .semibold))
                                    Text("\(day.exercises.count) exercises")
                                        .font(.system(size: 12)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .onMove { store.moveDays(from: $0, to: $1) }
                    .onDelete { store.deleteDays(at: $0) }

                    Button {
                        addingDay = true
                    } label: {
                        Label("New training day", systemImage: "plus")
                    }
                } header: {
                    Text("Days")
                } footer: {
                    Text("Drag to reorder, swipe to delete. Changes save to your repo straight away. Deleting a day doesn't touch sessions you've already logged.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Program")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $addingDay) { NewDaySheet() }
        }
    }
}

// MARK: - One day

struct DayEditor: View {
    @EnvironmentObject var store: Store
    let dayId: String
    @State private var addingExercise = false

    private var day: ProgramDay? { store.days.first { $0.id == dayId } }

    var body: some View {
        List {
            if let day {
                Section {
                    ForEach(day.exercises) { e in
                        NavigationLink {
                            ExerciseEditor(dayId: dayId, exerciseName: e.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).font(.system(size: 15, weight: .medium))
                                Text("\(e.sets.count) × \(e.repLow)–\(e.repHigh) · \(e.restSeconds / 60)m\(e.restSeconds % 60 == 0 ? "" : String(format: "%02d", e.restSeconds % 60)) rest")
                                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .onMove { store.moveExercises(inDay: dayId, from: $0, to: $1) }
                    .onDelete { store.deleteExercises(inDay: dayId, at: $0) }

                    Button { addingExercise = true } label: {
                        Label("Add exercise", systemImage: "plus")
                    }
                } header: {
                    Text("Exercises — drag to reorder")
                } footer: {
                    Text("Order is the order you'll do them in. Put the lifts you struggle to feel first, while you're fresh.")
                }

                Section("Day") {
                    NavigationLink("Rename and schedule") { DayDetailsEditor(dayId: dayId) }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(day?.name ?? "Day")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addingExercise) { NewExerciseSheet(dayId: dayId) }
    }
}

// MARK: - One exercise

struct ExerciseEditor: View {
    @EnvironmentObject var store: Store
    let dayId: String
    let exerciseName: String

    @State private var sets = 3
    @State private var low = 8
    @State private var high = 12
    @State private var rest = 120
    @State private var cue = ""
    @State private var loaded = false

    private var exercise: Exercise? {
        store.days.first { $0.id == dayId }?.exercises.first { $0.name == exerciseName }
    }

    var body: some View {
        Form {
            Section("Sets") {
                Stepper("\(sets) sets", value: $sets, in: 1...12)
                    .onChange(of: sets) { _, v in
                        store.setSetCount(v, forExercise: exerciseName, inDay: dayId)
                    }
            }
            Section {
                Stepper("Low: \(low) reps", value: $low, in: 1...50)
                    .onChange(of: low) { _, v in
                        if v > high { high = v }
                        store.setReps(low: v, high: high, forExercise: exerciseName, inDay: dayId)
                    }
                Stepper("High: \(high) reps", value: $high, in: 1...50)
                    .onChange(of: high) { _, v in
                        if v < low { low = v }
                        store.setReps(low: low, high: v, forExercise: exerciseName, inDay: dayId)
                    }
            } header: {
                Text("Rep range")
            } footer: {
                Text("You add weight only when you hit the top number on every set.")
            }
            Section("Rest") {
                Picker("Between sets", selection: $rest) {
                    ForEach(Playbook.restOptions, id: \.self) { s in
                        Text(s < 60 ? "\(s)s" : "\(s / 60)m\(s % 60 == 0 ? "" : " \(s % 60)s")").tag(s)
                    }
                }
                .onChange(of: rest) { _, v in store.setRest(v, forExercise: exerciseName) }
            }
            Section {
                TextField("Setup, seat height, what to fix next time…",
                          text: $cue, axis: .vertical)
                    .lineLimit(2...8)
                    .onChange(of: cue) { _, v in store.setCue(v, forExercise: exerciseName) }
            } header: {
                Text("Note")
            } footer: {
                Text("The same note you see and edit during a workout. Saved to the program, so it's in your repo and the morning review reads it.")
            }
        }
        .navigationTitle(exerciseName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded, let e = exercise else { return }
            loaded = true
            sets = e.sets.count; low = e.repLow; high = e.repHigh
            rest = e.restSeconds; cue = e.cue
        }
    }
}

// MARK: - Day details

struct DayDetailsEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let dayId: String

    @State private var name = ""
    @State private var badge = ""
    @State private var sub = ""
    @State private var weekday = 2
    @State private var loaded = false

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Badge (MON, A, …)", text: $badge)
            TextField("Subtitle", text: $sub)
            Picker("Usual day", selection: $weekday) {
                ForEach(Weekday.all, id: \.number) { Text($0.name).tag($0.number) }
            }
        }
        .navigationTitle("Day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    store.renameDay(dayId, name: name, badge: badge.uppercased(),
                                    sub: sub, weekday: weekday)
                    dismiss()
                }
            }
        }
        .onAppear {
            guard !loaded, let d = store.days.first(where: { $0.id == dayId }) else { return }
            loaded = true
            name = d.name; badge = d.badge; sub = d.sub; weekday = d.weekday
        }
    }
}

// MARK: - New day / new exercise

struct NewDaySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var badge = ""
    @State private var weekday = 2

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Upper, Posture)", text: $name)
                TextField("Badge (MON, A, …)", text: $badge)
                Picker("Usual day", selection: $weekday) {
                    ForEach(Weekday.all, id: \.number) { Text($0.name).tag($0.number) }
                }
            }
            .navigationTitle("New day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        let b = badge.trimmingCharacters(in: .whitespaces).uppercased()
                        store.addDay(name: n,
                                     badge: b.isEmpty ? Weekday.badge(weekday) : b,
                                     weekday: weekday)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

struct NewExerciseSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let dayId: String

    @State private var name = ""
    @State private var sets = 3
    @State private var low = 8
    @State private var high = 12
    @State private var rest = 120

    var body: some View {
        NavigationStack {
            Form {
                TextField("Exercise name", text: $name)
                Stepper("\(sets) sets", value: $sets, in: 1...12)
                Stepper("Low: \(low) reps", value: $low, in: 1...50)
                Stepper("High: \(high) reps", value: $high, in: 1...50)
                Picker("Rest", selection: $rest) {
                    ForEach(Playbook.restOptions, id: \.self) { s in
                        Text(s < 60 ? "\(s)s" : "\(s / 60)m\(s % 60 == 0 ? "" : " \(s % 60)s")").tag(s)
                    }
                }
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty else { return }
                        let e = Program.ex(n, rest: rest, lo: min(low, high), hi: max(low, high),
                                           sets: sets)
                        store.addExerciseToTemplate(e, dayId: dayId)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

enum Weekday {
    static let all: [(number: Int, name: String)] = [
        (2, "Monday"), (3, "Tuesday"), (4, "Wednesday"), (5, "Thursday"),
        (6, "Friday"), (7, "Saturday"), (1, "Sunday")
    ]
    static func badge(_ n: Int) -> String {
        String((all.first { $0.number == n }?.name ?? "DAY").prefix(3)).uppercased()
    }
}
