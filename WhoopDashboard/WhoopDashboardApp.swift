import SwiftUI

@main
struct WhoopDashboardApp: App {
    @State private var store = DashboardStore()
    @State private var monitor = HeartRateMonitor()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(monitor)
        }
    }
}

struct RootView: View {
    @Environment(DashboardStore.self) private var store

    var body: some View {
        TabView {
            Group {
                if store.canShowDashboard {
                    DashboardView()
                } else {
                    NavigationStack { SettingsView(isOnboarding: true) }
                }
            }
            .tabItem { Label("Dashboard", systemImage: "chart.bar.xaxis") }

            LiveHeartRateView()
                .tabItem { Label("Live", systemImage: "heart.fill") }
        }
    }
}
