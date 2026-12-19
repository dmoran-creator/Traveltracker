import Foundation
import Observation

@MainActor
@Observable
final class DashboardStore {
    let service = WhoopService()

    var days: [DayMetrics] = []
    var workouts: [WorkoutRow] = []
    var profileName: String?
    var isLoading = false
    var error: String?
    var csvURL: URL?
    var isConnected = false
    var isConfigured = false

    var rangeDays = 30

    var demoMode: Bool = UserDefaults.standard.bool(forKey: "demoMode") {
        didSet {
            UserDefaults.standard.set(demoMode, forKey: "demoMode")
            loadedAt = nil
            days = []
            workouts = []
        }
    }

    private var loadedAt: Date?
    private var loadedRange = 0

    init() {
        refreshFlags()
    }

    func refreshFlags() {
        isConnected = service.isConnected
        isConfigured = service.isConfigured
    }

    var canShowDashboard: Bool { demoMode || isConnected }

    func connect() async {
        error = nil
        do {
            try await service.signIn()
            refreshFlags()
            loadedAt = nil
            await load()
        } catch WhoopError.cancelled {
            // User closed the sheet; nothing to report.
        } catch {
            self.error = error.localizedDescription
        }
    }

    func disconnect() async {
        await service.signOut()
        refreshFlags()
        days = []
        workouts = []
        loadedAt = nil
    }

    func load(force: Bool = false) async {
        guard canShowDashboard, !isLoading else { return }
        if !force, let loadedAt, loadedRange == rangeDays, Date().timeIntervalSince(loadedAt) < 300 { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let data = demoMode ? DemoData.make(days: rangeDays) : try await service.fetch(days: rangeDays)
            days = data.days
            workouts = data.workouts
            profileName = data.profileName
            loadedAt = Date()
            loadedRange = rangeDays
            writeCSV()
        } catch WhoopError.notConnected {
            refreshFlags()
            error = WhoopError.notConnected.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func writeCSV() {
        guard let first = days.first?.key, let last = days.last?.key else { csvURL = nil; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("whoop_\(first)_to_\(last).csv")
        do {
            try days.csv().write(to: url, atomically: true, encoding: .utf8)
            csvURL = url
        } catch {
            csvURL = nil
        }
    }
}
