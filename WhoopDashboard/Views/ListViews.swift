import SwiftUI

struct WorkoutsView: View {
    let workouts: [WorkoutRow]

    var body: some View {
        List {
            if workouts.isEmpty {
                Text("No workouts in this range.").foregroundStyle(.secondary)
            }
            ForEach(workouts) { w in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(w.sport).font(.headline)
                        Spacer()
                        Text(Fmt.weekday(w.start)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 14) {
                        stat("Duration", w.durationMinutes.map { "\($0) min" } ?? "–")
                        stat("Strain", Fmt.num(w.strain, 1))
                        stat("Avg HR", Fmt.num(w.avgHR))
                        stat("kcal", Fmt.num(w.calories))
                        if let km = w.distanceKm { stat("Distance", "\(Fmt.num(km, 1)) km") }
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("Workouts")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.monospacedDigit())
        }
    }
}

/// The table view: every value the charts show, day by day.
struct DayTableView: View {
    let days: [DayMetrics]

    var body: some View {
        List(days.reversed()) { d in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(Fmt.weekday(d.date)).font(.headline)
                    Spacer()
                    if let z = d.zone {
                        Label("\(Fmt.num(d.recovery))% \(z.label)", systemImage: z.symbol)
                            .font(.subheadline)
                            .labelStyle(ZoneLabelStyle(color: z.color))
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow {
                        cell("HRV", "\(Fmt.num(d.hrv, 1)) ms")
                        cell("Resting HR", "\(Fmt.num(d.restingHR)) bpm")
                        cell("SpO₂", "\(Fmt.num(d.spo2, 1))%")
                    }
                    GridRow {
                        cell("Asleep", Fmt.hm(d.sleepHours))
                        cell("Deep / REM", "\(Fmt.hm(d.deepHours)) / \(Fmt.hm(d.remHours))")
                        cell("Sleep perf.", "\(Fmt.num(d.sleepPerformance))%")
                    }
                    GridRow {
                        cell("Strain", Fmt.num(d.strain, 1))
                        cell("Calories", "\(Fmt.num(d.calories)) kcal")
                        cell("Workouts", "\(d.workouts)")
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Daily values")
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.footnote.monospacedDigit())
        }
    }
}

private struct ZoneLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}
