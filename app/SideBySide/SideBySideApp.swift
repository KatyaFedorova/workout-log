import SwiftUI
import UserNotifications

@main
struct SideBySideApp: App {
    @StateObject private var store = Store()
    @StateObject private var timer = RestTimer()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(timer)
                .tint(Theme.accent)
                .task {
                    RestTimer.requestPermission()
                    // Health asks once; after that the scale data flows in by itself.
                    _ = await store.health.requestAccess()
                    // Keep the screen awake during a session so the set grid stays put.
                    UIApplication.shared.isIdleTimerDisabled = true
                    // Catch up on anything the repo has that this phone doesn't.
                    // There is no reason to make her press a button for this.
                    await store.syncOnLaunch()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            // The app was suspended; the countdown on screen is stale.
            if phase == .active { timer.refresh() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if store.current != nil {
            WorkoutView()
        } else {
            HomeView()
        }
    }
}
