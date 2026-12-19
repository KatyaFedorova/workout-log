import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var repo = ""
    @State private var token = ""
    @State private var status = ""
    @State private var checking = false

    @State private var focus = ""
    @State private var kcal = 1600
    @State private var protein = 125

    @State private var exporting: ExportDoc?
    @State private var deleted: [Workout] = []
    @State private var configPush: Task<Void, Never>?

    /// Debounced — a stepper held down shouldn't be one commit per tap.
    private func scheduleConfigPush() {
        configPush?.cancel()
        configPush = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await store.pushConfig()
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What this block is for…", text: $focus, axis: .vertical)
                        .lineLimit(2...6)
                        .onChange(of: focus) { _, v in store.playbook.focus = v; scheduleConfigPush() }
                } header: {
                    Text("Focus")
                } footer: {
                    Text("Shown at the top of every workout. Change it whenever the goal changes.")
                }

                Section {
                    Stepper("Calories: \(kcal) kcal", value: $kcal, in: 1200...3000, step: 50)
                        .onChange(of: kcal) { _, v in store.playbook.dailyCalories = v; scheduleConfigPush() }
                    Stepper("Protein: \(protein) g", value: $protein, in: 60...220, step: 5)
                        .onChange(of: protein) { _, v in store.playbook.dailyProtein = v; scheduleConfigPush() }
                } header: {
                    Text("Daily targets")
                } footer: {
                    Text("Shown on the home screen. These are targets to keep in view — the app doesn't track what you eat.")
                }

                Section {
                    TextField("owner/repo", text: $repo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("GitHub token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Sync")
                } footer: {
                    Text("Workouts save to this phone first, then push to a GitHub repo you own. The token lives in the iOS Keychain, never in the app's files. A fine-grained token with Contents: Read and write on that one repo is enough. Reading a public repo needs no token — the repo name alone will pull your history down.")
                }

                Section {
                    Button {
                        store.sync.repo = repo.trimmingCharacters(in: .whitespaces)
                        store.sync.token = token.trimmingCharacters(in: .whitespaces)
                        Task {
                            checking = true
                            do { status = "Connected to " + (try await store.sync.verify()) }
                            catch { status = error.localizedDescription }
                            checking = false
                        }
                    } label: {
                        HStack {
                            Text("Save and test connection")
                            if checking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(repo.isEmpty || checking)

                    if !status.isEmpty {
                        Text(status).font(.footnote)
                            .foregroundStyle(status.hasPrefix("Connected") ? .green : .orange)
                    }
                }

                Section {
                    Button("Push everything to GitHub") { Task { await store.pushAll() } }
                        .disabled(!store.sync.isConfigured)
                    Button("Pull anything missing") { Task { await store.pullAll() } }
                        .disabled(!store.sync.canRead)
                } header: {
                    Text("Manual sync")
                } footer: {
                    Text("Each finished workout pushes automatically. These are for a first download, or after reinstalling the app.")
                }

                if !deleted.isEmpty {
                    Section {
                        ForEach(deleted) { w in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.dayName).font(.system(size: 14.5, weight: .semibold))
                                    Text("\(w.date) · \(w.completedSets) sets")
                                        .font(.system(size: 12)).foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button("Restore") {
                                    store.restore(w)
                                    deleted = store.deletedWorkouts()
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        Text("Recently deleted")
                    } footer: {
                        Text("Deleting a workout moves it here rather than destroying it. Nothing is removed from GitHub.")
                    }
                }

                Section {
                    LabeledContent("Workouts on this phone", value: "\(store.workouts.count)")
                    LabeledContent("Activities logged", value: "\(store.activities.count)")
                    Button("Export JSON") {
                        exporting = ExportDoc(data: store.exportJSON(), name: "workouts.json")
                    }
                    Button("Export CSV") {
                        exporting = ExportDoc(data: store.exportCSV(), name: "workouts.csv")
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Plain JSON and CSV — readable by any tool, no lock-in.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                repo = store.sync.repo
                token = store.sync.token
                focus = store.playbook.focus
                kcal = store.playbook.dailyCalories
                protein = store.playbook.dailyProtein
                deleted = store.deletedWorkouts()
            }
            .fileExporter(isPresented: Binding(get: { exporting != nil },
                                               set: { if !$0 { exporting = nil } }),
                          document: exporting,
                          contentType: .plainText,
                          defaultFilename: exporting?.name ?? "export") { _ in exporting = nil }
        }
    }
}

struct ExportDoc: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var data: Data
    var name: String
    init(data: Data, name: String) { self.data = data; self.name = name }
    init(configuration: ReadConfiguration) throws { data = Data(); name = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
