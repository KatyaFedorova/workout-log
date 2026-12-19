import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var showSettings = false
    @State private var editingProgram = false
    @State private var editingActivity: ActivityEdit?
    @State private var pendingDelete: Workout?

    private var todayWeekday: Int { Calendar.current.component(.weekday, from: Date()) }
    @State private var previewDay: ProgramDay?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {

                    targets.padding(.top, 4).padding(.bottom, 10)
                    bodyStrip.padding(.bottom, 18)

                    // All of them, not just the first — clearing a backlog shouldn't
                    // mean closing them one at a time.
                    ForEach(store.unfinishedWorkouts) { open in
                        HStack(spacing: 8) {
                            Button { store.open(open) } label: {
                                DayRow(badge: nil, systemBadge: "arrow.clockwise",
                                       title: "Resume \(open.dayName)",
                                       sub: "\(open.completedSets) sets so far · \(open.date)",
                                       highlighted: true)
                            }
                            .buttonStyle(.plain)

                            Button { pendingDelete = open } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 44, height: 44)
                                    .background(Theme.sunk,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 10)
                    }

                    VStack(spacing: 9) {
                        ForEach(store.days) { d in
                            // Opens a preview. Nothing is created until Start is pressed.
                            Button { previewDay = d } label: {
                                DayRow(badge: d.badge, systemBadge: nil,
                                       title: d.name, sub: d.sub,
                                       highlighted: d.weekday == todayWeekday)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button { editingActivity = .new } label: {
                        Label("Log a walk or other activity", systemImage: "figure.walk")
                            .font(.system(size: 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(Theme.activity,
                                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)

                    MonthCalendar().padding(.top, 26)

                    recent

                    SyncBadge().padding(.top, 22)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Theme.bg)
            .navigationTitle("Benny Workout Monster")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Benny Workout Monster")
                        .font(Theme.display(17))
                        .foregroundStyle(Theme.hero)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editingProgram = true } label: { Image(systemName: "slider.horizontal.3") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $editingProgram) { ProgramEditor() }
            .sheet(item: $previewDay) { d in
                DayPreview(day: d) { }
            }
            .sheet(item: $editingActivity) { ActivitySheet(editing: $0.activity) }
            .confirmationDialog("Delete this workout?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let w = pendingDelete { store.delete(w) }
                    pendingDelete = nil
                }
                Button("Keep", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete.map {
                    "\($0.dayName), \($0.completedSets) sets logged. This removes it from the phone."
                } ?? "")
            }
        }
    }

    // MARK: - Daily targets

    private var targets: some View {
        HStack(spacing: 10) {
            targetChip("Calories", "\(store.playbook.dailyCalories)", "kcal/day")
            targetChip("Protein", "\(store.playbook.dailyProtein)", "g/day")
            targetChip("Activity", hoursMinutes(store.activityMinutesThisWeek()), "since Monday")
        }
    }

    /// Weight and lean mass from the scale. Lean mass is the one that matters during a
    /// cut — weight falling while lean mass holds is the whole goal.
    @ViewBuilder private var bodyStrip: some View {
        if store.latestBody == nil {
            // Never render nothing: an empty strip is indistinguishable from a broken
            // one, and that ambiguity wasted real time.
            HStack(spacing: 8) {
                Image(systemName: HealthReader.isAvailable ? "scalemass" : "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Text(HealthReader.isAvailable
                     ? "No weigh-ins yet. Check FitDays is sharing to Apple Health, then weigh in."
                     : "Apple Health isn't available on this device.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11).padding(.horizontal, 12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if let m = store.latestBody {
            HStack(spacing: 10) {
                if let w = m.weightKg {
                    targetChip("Weight", String(format: "%.1f", w), "kg · " + m.date)
                }
                if let l = m.leanMassKg {
                    targetChip("Lean mass", String(format: "%.1f", l), leanTrend ?? "kg")
                }
                if let f = m.bodyFatPercent {
                    targetChip("Body fat", String(format: "%.1f", f), "%")
                }
            }
        }
    }

    /// Change in lean mass against the oldest reading in the last 30 days.
    private var leanTrend: String? {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let window = store.body.filter { $0.at >= cutoff }.compactMap { m -> (Date, Double)? in
            m.leanMassKg.map { (m.at, $0) }
        }
        guard let newest = window.first, let oldest = window.last, window.count > 1 else { return nil }
        let delta = newest.1 - oldest.1
        guard abs(delta) >= 0.05 else { return "kg · steady" }
        return String(format: "kg · %+.1f/30d", delta)
    }

    /// "0m", "45m", "2h 30m" — round hours hide a 50-minute walk, which is the
    /// difference between hitting the weekly target and missing it.
    private func hoursMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    private func targetChip(_ label: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Eyebrow(text: label)
            Text(value).font(Theme.display(21)).monospacedDigit()
            Text(sub).font(.system(size: 10.5)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 11).padding(.horizontal, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Recent

    @ViewBuilder private var recent: some View {
        // One timeline, newest first. Two separate loops listed every workout
        // before any walk, so a walk logged today landed below last month's legs.
        let items = (store.workouts.filter(\.finished).map(RecentItem.workout)
                     + store.activities.map(RecentItem.activity))
            .sorted { $0.at > $1.at }
            .prefix(10)
        if !items.isEmpty {
            Eyebrow(text: "Recent").padding(.top, 26).padding(.bottom, 6)
            VStack(spacing: 0) {
                ForEach(Array(items)) { item in
                    switch item {
                    case .workout(let w): workoutRow(w)
                    case .activity(let a): activityRow(a)
                    }
                    Divider()
                }
            }
        }
    }

    private func workoutRow(_ w: Workout) -> some View {
        Button { store.open(w) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(w.dayName).font(.system(size: 14.5, weight: .semibold))
                Spacer(minLength: 8)
                Text("\(w.date) · \(w.completedSets) sets")
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary).monospacedDigit()
            }
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
        .contextMenu {
            // Goes through the same confirmation as the pending one —
            // a long-press shouldn't be able to drop a logged session.
            Button("Delete", role: .destructive) { pendingDelete = w }
        }
    }

    private func activityRow(_ a: Activity) -> some View {
        Button { editingActivity = .existing(a) } label: {
            HStack(alignment: .firstTextBaseline) {
                Label(a.kind, systemImage: "figure.walk")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.activity)
                Spacer(minLength: 8)
                Text("\(a.date) · \(a.minutes) min")
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary).monospacedDigit()
            }
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Delete", role: .destructive) { store.deleteActivity(a) }
        }
    }
}

/// A row in Recent — either kind, so both can share one date-sorted list.
private enum RecentItem: Identifiable {
    case workout(Workout)
    case activity(Activity)

    var id: String {
        switch self {
        case .workout(let w): return "w-" + w.id
        case .activity(let a): return "a-" + a.id
        }
    }

    var at: Date {
        switch self {
        case .workout(let w): return w.startedAt
        case .activity(let a): return a.at
        }
    }
}

// MARK: - Month calendar

struct MonthCalendar: View {
    @EnvironmentObject var store: Store
    @State private var month = Date()

    private let cal = Calendar.current

    var body: some View {
        let marks = store.marks(for: month)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(text: monthLabel)
                Spacer()
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(cal.isDate(month, equalTo: Date(), toGranularity: .month))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7),
                      spacing: 5) {
                ForEach(weekdaySymbols, id: \.self) { s in
                    Text(s).font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                ForEach(0..<leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 30) }
                ForEach(1...daysInMonth, id: \.self) { day in
                    let gym = marks.gym.contains(day)
                    let act = marks.activity.contains(day)
                    VStack(spacing: 3) {
                        Text("\(day)")
                            .font(.system(size: 12, weight: gym || act ? .bold : .regular))
                            .foregroundStyle(gym ? Color.white : (act ? Theme.activity : .primary))
                        // Both can be true on one day — lifted AND walked. Show both.
                        HStack(spacing: 2.5) {
                            if gym {
                                Circle().fill(gym && act ? Color.white : Theme.accent)
                                    .frame(width: 4, height: 4)
                            }
                            if act {
                                Circle().fill(Theme.activity).frame(width: 4, height: 4)
                            }
                        }
                        .frame(height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(dayFill(gym: gym, act: act),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(act && !gym ? Theme.activity.opacity(0.55)
                                : (isToday(day) ? Theme.accent : .clear),
                                lineWidth: isToday(day) ? 1.6 : 1.2))
                }
            }

            HStack(spacing: 12) {
                legend(Theme.accent, "gym")
                legend(Theme.done, "walk / other")
            }
            .padding(.top, 2)
        }
    }

    /// Gym days are filled solid; a walk-only day is tinted, so the two read apart
    /// at a glance and a day with both still shows as a gym day with a second dot.
    private func dayFill(gym: Bool, act: Bool) -> Color {
        if gym { return Theme.accent }
        if act { return Theme.activity.opacity(0.16) }
        return Theme.sunk.opacity(0.45)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(t).font(.system(size: 10.5)).foregroundStyle(.tertiary)
        }
    }

    private var monthLabel: String {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        return f.string(from: month)
    }

    private var weekdaySymbols: [String] {
        let s = cal.shortWeekdaySymbols.map { String($0.prefix(1)) }
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    private var daysInMonth: Int {
        cal.range(of: .day, in: .month, for: month)?.count ?? 30
    }

    private var leadingBlanks: Int {
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: month))
        else { return 0 }
        let weekday = cal.component(.weekday, from: first)
        return (weekday - cal.firstWeekday + 7) % 7
    }

    private func isToday(_ day: Int) -> Bool {
        guard cal.isDate(month, equalTo: Date(), toGranularity: .month) else { return false }
        return day == cal.component(.day, from: Date())
    }

    private func shift(_ n: Int) {
        if let d = cal.date(byAdding: .month, value: n, to: month) { month = d }
    }
}

// MARK: - Logging an activity

/// Identifies which activity the sheet is editing — a brand new one, or one from
/// the log. `Identifiable` so `.sheet(item:)` can drive it.
enum ActivityEdit: Identifiable {
    case new
    case existing(Activity)

    var id: String {
        switch self {
        case .new: return "new"
        case .existing(let a): return a.id
        }
    }
    var activity: Activity? {
        switch self {
        case .new: return nil
        case .existing(let a): return a
        }
    }
}

struct ActivitySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    /// nil = logging something new; non-nil = correcting an entry already saved.
    let editing: Activity?

    @State private var kind = "Walk"
    @State private var customKind = ""
    @State private var minutes = 60
    @State private var when = Date()
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Activity", selection: $kind) {
                        ForEach(Activity.kinds, id: \.self) { Text($0).tag($0) }
                    }
                    if kind == "Other" {
                        TextField("What was it?", text: $customKind)
                    }
                    DatePicker("When", selection: $when)
                    Stepper("\(minutes) minutes", value: $minutes, in: 5...300, step: 5)
                }
                Section {
                    TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(1...4)
                }
                Section {
                    Text("Walking target is 5 hours a week. You're at \(store.activityMinutesThisWeek()) minutes since Monday.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if let existing = editing {
                    Section {
                        Button("Delete this entry", role: .destructive) {
                            store.deleteActivity(existing)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(editing == nil ? "Log activity" : "Edit activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded, let a = editing else { loaded = true; return }
        loaded = true
        // A kind she typed herself won't be in the preset list — put it back in the
        // "Other" field rather than silently resetting it to Walk.
        if Activity.kinds.contains(a.kind) {
            kind = a.kind
        } else {
            kind = "Other"; customKind = a.kind
        }
        minutes = a.minutes
        when = a.at
        note = a.note
    }

    private func save() {
        let name = kind == "Other"
            ? (customKind.trimmingCharacters(in: .whitespaces).isEmpty
               ? "Other" : customKind.trimmingCharacters(in: .whitespaces))
            : kind

        if var a = editing {
            // Keep the id so this replaces the entry instead of adding a second one.
            a.kind = name; a.minutes = minutes; a.at = when; a.note = note
            store.addActivity(a)
        } else {
            store.addActivity(.new(kind: name, minutes: minutes, at: when, note: note))
        }
    }
}

// MARK: -

struct DayRow: View {
    let badge: String?
    let systemBadge: String?
    let title: String
    let sub: String
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(highlighted ? Theme.accent : Theme.sunk)
                    .frame(width: 44, height: 44)
                if let badge {
                    Text(badge)
                        .font(Theme.display(12))
                        .foregroundStyle(highlighted ? .white : Color.secondary)
                } else if let systemBadge {
                    Image(systemName: systemBadge)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(highlighted ? .white : Color.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.display(16)).foregroundStyle(.primary)
                Text(sub).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(highlighted ? Theme.accent : Color.clear, lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SyncBadge: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Group {
            switch store.syncState {
            case .idle:
                Text(store.sync.isConfigured
                     ? "Synced to \(store.sync.repo)"
                     : "Saved on this phone. Add your GitHub token in Settings to sync.")
            case .syncing: Text("Syncing…")
            case .ok(let d): Text("Synced to \(store.sync.repo) at \(d.formatted(date: .omitted, time: .shortened))")
            case .failed(let m): Text("Sync failed — \(m)").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 12)).foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
    }
}
