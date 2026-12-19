import SwiftUI
import Charts

struct LiveHeartRateView: View {
    @Environment(HeartRateMonitor.self) private var monitor

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    readout
                    if !monitor.samples.isEmpty { chart }
                    if !monitor.isConnected { deviceList }
                    howTo
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Live heart rate")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if monitor.isConnected {
                        Button("Disconnect") { monitor.disconnect() }
                    } else if monitor.status == .scanning {
                        Button("Stop") { monitor.stopScanning() }
                    } else {
                        Button("Scan") { monitor.start() }
                    }
                }
            }
            .onAppear { monitor.start() }
        }
    }

    private var readout: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.largeTitle)
                    .foregroundStyle(monitor.bpm == nil ? Color.secondary : Palette.critical)
                    .symbolEffect(.pulse, isActive: monitor.bpm != nil)
                Text(monitor.bpm.map(String.init) ?? "–")
                    .font(.system(size: 72, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.default, value: monitor.bpm)
                Text("bpm").font(.title3).foregroundStyle(.secondary)
            }
            Text(statusText).font(.subheadline).foregroundStyle(.secondary)
            if monitor.isConnected {
                HStack(spacing: 18) {
                    stat("Min", monitor.sessionMin.map(String.init) ?? "–")
                    stat("Max", monitor.sessionMax.map(String.init) ?? "–")
                    stat("Beat interval", monitor.lastRR.map { "\(Int($0.rounded())) ms" } ?? "–")
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        ChartCard(title: "Last 10 minutes", subtitle: "Heart rate, bpm") {
            Chart(monitor.samples) { s in
                LineMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                    .foregroundStyle(Palette.critical)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
        }
    }

    @ViewBuilder
    private var deviceList: some View {
        if !monitor.devices.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Nearby heart rate sensors").font(.headline).padding([.horizontal, .top])
                ForEach(monitor.devices) { d in
                    Button {
                        monitor.connect(d)
                    } label: {
                        HStack {
                            Image(systemName: "dot.radiowaves.left.and.right")
                            Text(d.name).foregroundStyle(.primary)
                            Spacer()
                            Text("Connect").foregroundStyle(Palette.series1)
                        }
                        .padding()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if d.id != monitor.devices.last?.id { Divider().padding(.leading) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    private var howTo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connecting your WHOOP").font(.headline)
            Text("1. In the WHOOP app, turn on **Heart Rate Broadcast** for your band.")
            Text("2. Keep the band near this device. It shows up above as WHOOP; tap Connect. Next time it reconnects by itself.")
            Text("Live heart rate comes straight from the band over Bluetooth. Recovery, sleep and strain come from your WHOOP account on the Dashboard tab after the band syncs with the WHOOP app.")
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var statusText: String {
        switch monitor.status {
        case .idle: "Not connected"
        case .bluetoothOff: "Bluetooth is off. Turn it on to see live heart rate."
        case .unauthorized: "Bluetooth access is off for this app. Allow it in Settings."
        case .unsupported: "This device doesn't support Bluetooth LE."
        case .scanning: "Looking for your WHOOP band…"
        case let .connecting(name): "Connecting to \(name)…"
        case let .connected(name): "Live from \(name)"
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}
