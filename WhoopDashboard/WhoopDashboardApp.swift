import SwiftUI

@main
struct WhoopDashboardApp: App {
    @State private var store = DashboardStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}

struct RootView: View {
    @Environment(DashboardStore.self) private var store

    var body: some View {
        if store.canShowDashboard {
            DashboardView()
        } else {
            NavigationStack {
                SettingsView(isOnboarding: true)
            }
        }
    }
}
