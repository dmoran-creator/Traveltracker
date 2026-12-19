import SwiftUI

struct DashboardView: View {
    @Environment(DashboardStore.self) private var store
    @State private var showSettings = false

    private var range: Binding<Int> {
        Binding(
            get: { store.rangeDays },
            set: { newValue in
                store.rangeDays = newValue
                Task { await store.load() }
            }
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if store.demoMode {
                        Label {
                            Text("Demo mode: everything here is **simulated data**, not from a WHOOP account.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
                        }
                        .font(.footnote)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemGroupedBackground)))
                    }

                    Picker("Range", selection: range) {
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                        Text("90 days").tag(90)
                    }
                    .pickerStyle(.segmented)

                    if let error = store.error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Palette.badText)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemGroupedBackground)))
                    }

                    if store.days.isEmpty {
                        ProgressView("Loading your WHOOP data…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        TilesView(days: store.days, rangeDays: store.rangeDays)
                        RecoveryChart(days: store.days)
                        MetricLineChart(days: store.days, value: \.hrv, title: "Heart rate variability",
                                        subtitle: "HRV (rMSSD) during sleep, ms", unit: "ms", digits: 0, minPad: 5)
                        MetricLineChart(days: store.days, value: \.restingHR, title: "Resting heart rate",
                                        subtitle: "Beats per minute, during sleep", unit: "bpm", digits: 0, minPad: 3)
                        SleepChart(days: store.days)
                        StrainChart(days: store.days)

                        VStack(spacing: 0) {
                            NavigationLink {
                                WorkoutsView(workouts: store.workouts)
                            } label: {
                                ListLinkRow(title: "Workouts", detail: "\(store.workouts.count)")
                            }
                            Divider().padding(.leading)
                            NavigationLink {
                                DayTableView(days: store.days)
                            } label: {
                                ListLinkRow(title: "Every day in this range", detail: "\(store.days.count) days")
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))

                        Text("\(store.demoMode ? "Simulated demo data. " : "")Days are the local date you woke up.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(store.profileName.map { "WHOOP · \($0)" } ?? "WHOOP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let url = store.csvURL {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Export CSV")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .refreshable { await store.load(force: true) }
            .task { await store.load() }
            .sheet(isPresented: $showSettings) {
                NavigationStack { SettingsView() }
            }
        }
    }
}

private struct ListLinkRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding()
        .contentShape(Rectangle())
    }
}

// MARK: Tiles

struct TilesView: View {
    let days: [DayMetrics]
    let rangeDays: Int

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            if let d = days.latest(\.recovery), let zone = d.zone {
                Tile(label: "Recovery", value: Fmt.num(d.recovery), unit: "%") {
                    Label {
                        Text("\(zone.label) · \(Fmt.day(d.date))")
                    } icon: {
                        Image(systemName: zone.symbol).foregroundStyle(zone.color)
                    }
                }
            } else {
                Tile(label: "Recovery", value: "–", unit: "%") { Text("No score yet") }
            }
            metricTile("HRV", \.hrv, unit: "ms", upIsGood: true)
            metricTile("Resting HR", \.restingHR, unit: "bpm", upIsGood: false)
            if let d = days.latest(\.sleepHours) {
                Tile(label: "Sleep", value: Fmt.hm(d.sleepHours), unit: "h") {
                    Text("\(Fmt.num(d.sleepPerformance))% performance")
                }
            }
            if let d = days.latest(\.strain) {
                Tile(label: "Day strain", value: Fmt.num(d.strain, 1), unit: "") {
                    Text("\(Fmt.num(d.calories)) kcal · \(Fmt.day(d.date))")
                }
            }
        }
    }

    @ViewBuilder
    private func metricTile(_ label: String, _ key: KeyPath<DayMetrics, Double?>, unit: String, upIsGood: Bool) -> some View {
        let latest = days.latest(key)
        let value = latest?[keyPath: key]
        let avg = days.average(key)
        Tile(label: label, value: Fmt.num(value), unit: unit) {
            if let value, let avg {
                let delta = (value - avg).rounded()
                if delta == 0 {
                    Text("level with \(rangeDays)-day avg")
                } else {
                    let good = (delta > 0) == upIsGood
                    Text("\(delta > 0 ? "+" : "−")\(Fmt.num(abs(delta))) \(unit)")
                        .foregroundStyle(good ? Palette.goodText : Palette.badText)
                    + Text(" vs \(rangeDays)-day avg")
                }
            }
        }
    }
}

struct Tile<Meta: View>: View {
    let label: String
    let value: String
    let unit: String
    @ViewBuilder var meta: Meta

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title.weight(.semibold))
                if !unit.isEmpty { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
            }
            meta.font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
        .accessibilityElement(children: .combine)
    }
}
