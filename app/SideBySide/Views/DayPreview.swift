import SwiftUI

/// The day as it will look, before anything is created.
///
/// Deliberately the same layout as the live workout — same exercise blocks, same
/// Set / Previous / Kg / Reps grid — but read-only, and filled with what was done last
/// time rather than empty fields. Tapping a day used to create and save a session on
/// the spot, which is where the stray "Resume" entries came from; nothing is written
/// here until Start is pressed.
struct DayPreview: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let day: ProgramDay
    let onStart: () -> Void

    /// The most recent completed session of this day, whose numbers fill the grid.
    private var last: Workout? {
        store.workouts.first { $0.dayId == day.id && $0.finished }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    ForEach(day.exercises) { e in
                        PreviewExerciseBlock(exercise: e, lastSession: last)
                        Divider()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .background(Theme.bg)
            .navigationTitle(day.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { startBar }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(day.sub).font(.system(size: 13)).foregroundStyle(.secondary)

            if !store.playbook.focus.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "target")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent).padding(.top, 1.5)
                    Text(store.playbook.focus)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Say whose numbers these are, so a greyed row is never mistaken for today's.
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                Text(last.map { "Showing \($0.date) — \($0.completedSets) sets" }
                     ?? "No previous session for this day")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.tertiary)
            .padding(.top, 2)
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private var startBar: some View {
        Button {
            store.start(day)
            dismiss()
            onStart()
        } label: {
            Text("Start workout")
                .font(.system(size: 16, weight: .bold))
                .frame(maxWidth: .infinity).padding(15)
                .background(Theme.accent,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

/// One exercise, laid out like the live version but inert.
private struct PreviewExerciseBlock: View {
    @EnvironmentObject var store: Store
    let exercise: Exercise
    let lastSession: Workout?

    /// The same exercise in the last session, if it was in the program then.
    private var lastExercise: Exercise? {
        lastSession?.exercises.first { $0.name == exercise.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise.name).font(Theme.display(17))
                Spacer(minLength: 8)
                Text("\(exercise.repLow)–\(exercise.repHigh)")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.bottom, 9)

            HStack(spacing: 7) {
                Label(mmss(exercise.restSeconds) + " rest", systemImage: "timer")
                    .font(.system(size: 13.5, weight: .medium))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.sunk,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .foregroundStyle(Color.secondary)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 11)

            if !exercise.cue.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "list.clipboard")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.top, 2)
                    Text(exercise.cue).font(.system(size: 13.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 12)
            }

            // Same columns as the live grid, so the two screens read identically.
            HStack(spacing: 6) {
                Eyebrow(text: "Set").frame(width: 38)
                Eyebrow(text: "Previous").frame(maxWidth: .infinity, alignment: .leading)
                Eyebrow(text: "Kg").frame(width: 58)
                Eyebrow(text: "Reps").frame(width: 54)
                Spacer().frame(width: 38)
            }
            .padding(.bottom, 4)

            ForEach(Array(exercise.sets.indices), id: \.self) { i in
                row(i)
                if let n = setNote(i) {
                    Text(n).font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 44).padding(.bottom, 4)
                }
            }
        }
        .padding(.vertical, 20)
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let e = lastEntry(i)
        HStack(spacing: 6) {
            Text("\(i + 1)")
                .font(Theme.display(14)).foregroundStyle(.tertiary)
                .frame(width: 38)

            Text(store.previous(exercise: exercise.name, setIndex: i, side: .both) ?? "—")
                .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)

            cell(e?.kg).frame(width: 58)
            cell(e?.reps).frame(width: 54)

            Image(systemName: (e?.done ?? false) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle((e?.done ?? false) ? Theme.done.opacity(0.5) : Color(.quaternaryLabel))
                .frame(width: 38)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background((e?.done ?? false) ? Theme.done.opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.vertical, 1)
    }

    /// An inert stand-in for the text fields: same footprint, obviously not editable.
    private func cell(_ text: String?) -> some View {
        Text(text?.isEmpty == false ? text! : "–")
            .font(.system(size: 16, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(text?.isEmpty == false ? Color.secondary : Color(.quaternaryLabel))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Theme.sunk.opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func lastEntry(_ i: Int) -> SideEntry? {
        guard let e = lastExercise, i < e.sets.count else { return nil }
        return e.sets[i].values[Side.both.rawValue]
    }

    private func setNote(_ i: Int) -> String? {
        guard let e = lastExercise, i < e.sets.count else { return nil }
        let t = e.sets[i].note.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func mmss(_ s: Int) -> String {
        String(format: "%d:%02d", s / 60, s % 60)
    }
}
