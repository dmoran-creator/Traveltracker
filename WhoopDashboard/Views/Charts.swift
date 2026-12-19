import SwiftUI
import Charts

// Every chart: thin marks, a dashed average line labelled with its value,
// and press-and-drag to read any day's values.

struct ChartCard<Content: View, Legend: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var legend: Legend
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            legend.font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            content.frame(height: 200).padding(.top, 8)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
    }
}

extension ChartCard where Legend == EmptyView {
    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.legend = EmptyView()
        self.content = content()
    }
}

struct ChartTooltip<Content: View>: View {
    let date: Date
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Fmt.weekday(date)).font(.caption.weight(.semibold))
            content.font(.caption)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.systemBackground)).shadow(color: .black.opacity(0.15), radius: 6, y: 2))
    }
}

private let averageStyle = StrokeStyle(lineWidth: 1.5, dash: [6, 4])

private func dayAxis(_ count: Int) -> some AxisContent {
    AxisMarks(values: .stride(by: .day, count: max(1, count / 5))) { _ in
        AxisGridLine().foregroundStyle(.clear)
        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
    }
}

// MARK: Recovery

struct RecoveryChart: View {
    let days: [DayMetrics]
    @State private var selected: Date?

    var body: some View {
        let avg = days.average(\.recovery)
        let pick = days.nearest(to: selected)
        ChartCard(title: "Recovery", subtitle: "Daily recovery score, %") {
            HStack(spacing: 14) {
                ForEach([RecoveryZone.green, .yellow, .red], id: \.self) { z in
                    Label {
                        Text("\(z.label) \(z.range)")
                    } icon: {
                        Image(systemName: z.symbol).foregroundStyle(z.color)
                    }
                }
            }
        } content: {
            Chart {
                ForEach(days) { d in
                    if let v = d.recovery, let z = d.zone {
                        BarMark(x: .value("Day", d.date, unit: .day), y: .value("Recovery", v))
                            .foregroundStyle(z.color)
                            .cornerRadius(3)
                            .opacity(pick == nil || pick?.id == d.id ? 1 : 0.35)
                            .accessibilityLabel(Fmt.weekday(d.date))
                            .accessibilityValue("\(Fmt.num(v))%, \(z.label) zone")
                    }
                }
                if let avg {
                    RuleMark(y: .value("Average", avg))
                        .lineStyle(averageStyle)
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("avg \(Fmt.num(avg))").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                if let pick {
                    RuleMark(x: .value("Day", pick.date, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            ChartTooltip(date: pick.date) {
                                if let v = pick.recovery, let z = pick.zone {
                                    Label("\(Fmt.num(v))% · \(z.label) zone", systemImage: z.symbol)
                                } else {
                                    Text("No recovery").foregroundStyle(.secondary)
                                }
                            }
                        }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0.0, 25, 50, 75, 100]) }
            .chartXAxis { dayAxis(days.count) }
            .chartXSelection(value: $selected)
        }
    }
}

// MARK: HRV / resting HR

struct MetricPoint: Identifiable {
    let id: String
    let date: Date
    let value: Double
}

struct MetricLineChart: View {
    let days: [DayMetrics]
    let value: KeyPath<DayMetrics, Double?>
    let title: String
    let subtitle: String
    let unit: String
    let digits: Int
    let minPad: Double
    @State private var selected: Date?

    var body: some View {
        let points = days.compactMap { d in d[keyPath: value].map { MetricPoint(id: d.id, date: d.date, value: $0) } }
        let avg = days.average(value)
        let lo = points.map(\.value).min() ?? 0
        let hi = points.map(\.value).max() ?? 1
        let pad = max(minPad, (hi - lo) * 0.15)
        let pick = days.nearest(to: selected)

        ChartCard(title: title, subtitle: subtitle) {
            if points.isEmpty {
                Text("No data in this range.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(points) { p in
                        LineMark(x: .value("Day", p.date, unit: .day), y: .value(title, p.value))
                            .foregroundStyle(Palette.series1)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    if let last = points.last {
                        PointMark(x: .value("Day", last.date, unit: .day), y: .value(title, last.value))
                            .foregroundStyle(Palette.series1)
                            .symbolSize(60)
                            .annotation(position: .top, alignment: .trailing) {
                                Text("\(Fmt.num(last.value, digits)) \(unit)").font(.caption.weight(.semibold))
                            }
                    }
                    if let avg {
                        RuleMark(y: .value("Average", avg))
                            .lineStyle(averageStyle)
                            .foregroundStyle(Color.secondary)
                            .annotation(position: .bottom, alignment: .leading) {
                                Text("avg \(Fmt.num(avg, digits))").font(.caption2).foregroundStyle(.secondary)
                            }
                    }
                    if let pick {
                        RuleMark(x: .value("Day", pick.date, unit: .day))
                            .foregroundStyle(Color.secondary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                ChartTooltip(date: pick.date) {
                                    if let v = pick[keyPath: value] {
                                        Text("\(Fmt.num(v, digits == 0 ? 1 : digits)) \(unit)")
                                    } else {
                                        Text("No data").foregroundStyle(.secondary)
                                    }
                                }
                            }
                    }
                }
                .chartYScale(domain: max(0, lo - pad)...(hi + pad))
                .chartXAxis { dayAxis(days.count) }
                .chartXSelection(value: $selected)
            }
        }
    }
}

// MARK: Sleep

struct StagePoint: Identifiable {
    let id: String
    let date: Date
    let stage: String
    let hours: Double
}

struct SleepChart: View {
    let days: [DayMetrics]
    @State private var selected: Date?
    private let stages = ["Deep", "REM", "Light"]

    var body: some View {
        let points = days.flatMap { d -> [StagePoint] in
            [("Deep", d.deepHours), ("REM", d.remHours), ("Light", d.lightHours)].compactMap { name, h in
                h.map { StagePoint(id: "\(d.id)-\(name)", date: d.date, stage: name, hours: $0) }
            }
        }
        let avg = days.average(\.sleepHours)
        let pick = days.nearest(to: selected)

        ChartCard(title: "Sleep", subtitle: "Hours asleep per night, by stage") {
            Chart {
                ForEach(points) { p in
                    BarMark(x: .value("Day", p.date, unit: .day), y: .value("Hours", p.hours))
                        .foregroundStyle(by: .value("Stage", p.stage))
                        .opacity(pick == nil || Calendar.current.isDate(p.date, inSameDayAs: pick!.date) ? 1 : 0.35)
                }
                if let avg {
                    RuleMark(y: .value("Average", avg))
                        .lineStyle(averageStyle)
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("avg \(Fmt.hm(avg))").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                if let pick {
                    RuleMark(x: .value("Day", pick.date, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            ChartTooltip(date: pick.date) {
                                if pick.sleepHours != nil {
                                    Text("Asleep \(Fmt.hm(pick.sleepHours)) (\(Fmt.num(pick.sleepPerformance))% perf.)")
                                    Text("Deep \(Fmt.hm(pick.deepHours)) · REM \(Fmt.hm(pick.remHours)) · Light \(Fmt.hm(pick.lightHours))")
                                } else {
                                    Text("No sleep recorded").foregroundStyle(.secondary)
                                }
                            }
                        }
                }
            }
            .chartForegroundStyleScale(domain: stages, range: [Palette.series1, Palette.series2, Palette.series3])
            .chartLegend(position: .top, alignment: .leading)
            .chartXAxis { dayAxis(days.count) }
            .chartXSelection(value: $selected)
        }
    }
}

// MARK: Strain

struct StrainChart: View {
    let days: [DayMetrics]
    @State private var selected: Date?

    var body: some View {
        let avg = days.average(\.strain)
        let pick = days.nearest(to: selected)
        ChartCard(title: "Day strain", subtitle: "WHOOP strain, 0–21") {
            Chart {
                ForEach(days) { d in
                    if let v = d.strain {
                        BarMark(x: .value("Day", d.date, unit: .day), y: .value("Strain", v))
                            .foregroundStyle(Palette.series1)
                            .cornerRadius(3)
                            .opacity(pick == nil || pick?.id == d.id ? 1 : 0.35)
                    }
                }
                if let avg {
                    RuleMark(y: .value("Average", avg))
                        .lineStyle(averageStyle)
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("avg \(Fmt.num(avg, 1))").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                if let pick {
                    RuleMark(x: .value("Day", pick.date, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            ChartTooltip(date: pick.date) {
                                if let v = pick.strain {
                                    Text("Strain \(Fmt.num(v, 1)) · \(Fmt.num(pick.calories)) kcal")
                                    Text("\(pick.workouts) workout\(pick.workouts == 1 ? "" : "s")").foregroundStyle(.secondary)
                                } else {
                                    Text("No data").foregroundStyle(.secondary)
                                }
                            }
                        }
                }
            }
            .chartYScale(domain: 0...21)
            .chartYAxis { AxisMarks(values: [0.0, 7, 14, 21]) }
            .chartXAxis { dayAxis(days.count) }
            .chartXSelection(value: $selected)
        }
    }
}
