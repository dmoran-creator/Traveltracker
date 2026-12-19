import Foundation
import CoreBluetooth
import Observation

/// Live heart rate straight from the WHOOP band over Bluetooth.
///
/// The band can broadcast the standard Bluetooth Heart Rate service (0x180D) once
/// Heart Rate Broadcast is turned on in the WHOOP app. That gives live BPM and
/// beat-to-beat (RR) intervals; recovery, sleep and strain still come from the WHOOP API.
@MainActor
@Observable
final class HeartRateMonitor: NSObject {
    enum Status: Equatable {
        case idle
        case bluetoothOff
        case unauthorized
        case unsupported
        case scanning
        case connecting(String)
        case connected(String)
    }

    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        var rssi: Int
    }

    struct Sample: Identifiable {
        let id = UUID()
        let date: Date
        let bpm: Int
    }

    private(set) var status: Status = .idle
    private(set) var bpm: Int?
    private(set) var lastRR: Double?          // ms
    private(set) var devices: [Device] = []
    private(set) var samples: [Sample] = []   // last 10 minutes
    private(set) var sessionMax: Int?
    private(set) var sessionMin: Int?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var connected: CBPeripheral?
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var userDisconnected = false

    private static let heartRateService = CBUUID(string: "180D")
    private static let measurement = CBUUID(string: "2A37")
    private static let lastDeviceKey = "lastHeartRateDevice"

    var isConnected: Bool { if case .connected = status { true } else { false } }

    /// Starts Bluetooth (asks for permission the first time) and reconnects to the last band, or scans.
    func start() {
        wantsScan = true
        userDisconnected = false
        if let central {
            beginScanIfReady(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func stopScanning() {
        wantsScan = false
        central?.stopScan()
        if status == .scanning { status = .idle }
    }

    func connect(_ device: Device) {
        guard let central, let p = peripherals[device.id] else { return }
        central.stopScan()
        status = .connecting(device.name)
        central.connect(p)
    }

    func disconnect() {
        userDisconnected = true
        wantsScan = false
        if let connected { central?.cancelPeripheralConnection(connected) }
        connected = nil
        bpm = nil
        status = .idle
    }

    private func beginScanIfReady(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: break
        case .poweredOff: status = .bluetoothOff; return
        case .unauthorized: status = .unauthorized; return
        case .unsupported: status = .unsupported; return
        default: return
        }
        guard wantsScan, connected == nil else { return }

        // Reconnect to the band used last time, if iOS still knows it.
        if let raw = UserDefaults.standard.string(forKey: Self.lastDeviceKey), let id = UUID(uuidString: raw),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            peripherals[id] = known
            status = .connecting(known.name ?? "WHOOP")
            central.connect(known)
            return
        }
        // A band already connected to this device (e.g. by another app) won't advertise.
        for p in central.retrieveConnectedPeripherals(withServices: [Self.heartRateService]) {
            remember(p, rssi: 0)
        }
        status = .scanning
        central.scanForPeripherals(withServices: [Self.heartRateService], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func remember(_ p: CBPeripheral, rssi: Int) {
        peripherals[p.identifier] = p
        let name = p.name ?? "Heart rate sensor"
        if let i = devices.firstIndex(where: { $0.id == p.identifier }) {
            devices[i].rssi = rssi
        } else {
            devices.append(Device(id: p.identifier, name: name, rssi: rssi))
        }
        // WHOOP bands first, then strongest signal.
        devices.sort { a, b in
            let aw = a.name.localizedCaseInsensitiveContains("whoop")
            let bw = b.name.localizedCaseInsensitiveContains("whoop")
            return aw != bw ? aw : a.rssi > b.rssi
        }
    }

    private func handle(_ data: Data) {
        let bytes = [UInt8](data)
        guard let flags = bytes.first else { return }
        var i = 1
        let value: Int
        if flags & 0x01 != 0 {
            guard bytes.count >= 3 else { return }
            value = Int(bytes[1]) | Int(bytes[2]) << 8
            i = 3
        } else {
            guard bytes.count >= 2 else { return }
            value = Int(bytes[1])
            i = 2
        }
        if flags & 0x08 != 0 { i += 2 }                  // energy expended, not used
        if flags & 0x10 != 0, bytes.count >= i + 2 {      // RR intervals, 1/1024 s
            let rr = Int(bytes[bytes.count - 2]) | Int(bytes[bytes.count - 1]) << 8
            lastRR = Double(rr) * 1000 / 1024
        }
        guard value > 0 else { return }
        bpm = value
        sessionMax = max(sessionMax ?? value, value)
        sessionMin = min(sessionMin ?? value, value)
        let now = Date()
        samples.append(Sample(date: now, bpm: value))
        samples.removeAll { now.timeIntervalSince($0.date) > 600 }
    }
}

extension HeartRateMonitor: CBCentralManagerDelegate, CBPeripheralDelegate {
    // The central manager runs on the main queue, so these callbacks are on the main actor.

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { beginScanIfReady(central) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let rssi = RSSI.intValue
        MainActor.assumeIsolated { remember(peripheral, rssi: rssi) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            connected = peripheral
            peripheral.delegate = self
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.lastDeviceKey)
            status = .connected(peripheral.name ?? "WHOOP")
            samples = []
            sessionMax = nil
            sessionMin = nil
            peripheral.discoverServices([Self.heartRateService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            UserDefaults.standard.removeObject(forKey: Self.lastDeviceKey)
            connected = nil
            status = .idle
            beginScanIfReady(central)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            connected = nil
            bpm = nil
            if userDisconnected {
                status = .idle
            } else {
                // Dropped (out of range, broadcast turned off): keep trying in the background.
                status = .connecting(peripheral.name ?? "WHOOP")
                central.connect(peripheral)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] where s.uuid == Self.heartRateService {
                peripheral.discoverCharacteristics([Self.measurement], for: s)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] where c.uuid == Self.measurement {
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated { handle(data) }
    }
}
