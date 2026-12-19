import Foundation
import SwiftUI

enum RecoveryZone: String {
    case green, yellow, red

    init(score: Double) {
        if score >= 67 { self = .green } else if score >= 34 { self = .yellow } else { self = .red }
    }

    var label: String {
        switch self {
        case .green: "Green"
        case .yellow: "Yellow"
        case .red: "Red"
        }
    }

    var range: String {
        switch self {
        case .green: "67–100%"
        case .yellow: "34–66%"
        case .red: "0–33%"
        }
    }

    /// Shape + label always accompany the colour, so the zone never relies on colour alone.
    var symbol: String {
        switch self {
        case .green: "arrowtriangle.up.fill"
        case .yellow: "square.fill"
        case .red: "arrowtriangle.down.fill"
        }
    }

    var color: Color {
        switch self {
        case .green: Palette.good
        case .yellow: Palette.warning
        case .red: Palette.critical
        }
    }
}

/// One calendar day: the local date you woke up on.
struct DayMetrics: Identifiable, Hashable {
    let key: String          // yyyy-MM-dd
    let date: Date           // noon local time on that day, for charts
    var id: String { key }

    var recovery: Double?
    var hrv: Double?
    var restingHR: Double?
    var spo2: Double?
    var skinTemp: Double?

    var sleepHours: Double?
    var inBedHours: Double?
    var lightHours: Double?
    var deepHours: Double?
    var remHours: Double?
    var awakeHours: Double?
    var sleepPerformance: Double?
    var sleepEfficiency: Double?
    var respiratoryRate: Double?
    var disturbances: Int?
    var napHours: Double?

    var strain: Double?
    var calories: Double?
    var avgHR: Double?
    var maxHR: Double?
    var workouts = 0

    var zone: RecoveryZone? { recovery.map(RecoveryZone.init(score:)) }

    init(key: String) {
        self.key = key
        self.date = DayKey.date(for: key)
    }
}

struct WorkoutRow: Identifiable, Hashable {
    let id: String
    let dayKey: String
    let start: Date
    let sport: String
    let durationMinutes: Int?
    let strain: Double?
    let avgHR: Double?
    let maxHR: Double?
    let calories: Double?
    let distanceKm: Double?
}

struct DashboardData {
    var profileName: String?
    var days: [DayMetrics]
    var workouts: [WorkoutRow]
}

enum DayKey {
    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let local: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseISO(_ s: String?) -> Date? {
        guard let s else { return nil }
        return isoFractional.date(from: s) ?? isoPlain.date(from: s)
    }

    static func iso(_ date: Date) -> String { isoFractional.string(from: date) }

    /// "-05:00" -> -18000 seconds
    static func offsetSeconds(_ offset: String?) -> Int {
        guard let offset, offset.count >= 5, let sign = offset.first, sign == "+" || sign == "-" else { return 0 }
        let digits = offset.dropFirst().replacingOccurrences(of: ":", with: "")
        guard digits.count == 4, let hh = Int(digits.prefix(2)), let mm = Int(digits.suffix(2)) else { return 0 }
        let secs = hh * 3600 + mm * 60
        return sign == "-" ? -secs : secs
    }

    /// Local calendar date of a WHOOP timestamp, using the offset WHOOP recorded with it.
    static func key(iso: String?, offset: String?) -> String? {
        guard let d = parseISO(iso) else { return nil }
        return utc.string(from: d.addingTimeInterval(TimeInterval(offsetSeconds(offset))))
    }

    static func localKey(_ date: Date) -> String { local.string(from: date) }

    static func date(for key: String) -> Date {
        (local.date(from: key) ?? Date()).addingTimeInterval(12 * 3600)
    }

    /// The last `days` local dates, oldest first.
    static func window(days: Int, endingAt end: Date = Date()) -> [String] {
        let cal = Calendar.current
        return (0..<days).reversed().compactMap { back in
            cal.date(byAdding: .day, value: -back, to: end).map(localKey)
        }
    }
}

enum Normalizer {
    private static let hour = 3_600_000.0

    private static func hours(_ ms: Double?) -> Double? { ms.map { $0 / hour } }

    static func normalize(_ raw: WhoopRaw, days: Int) -> DashboardData {
        var byKey: [String: DayMetrics] = [:]
        func update(_ key: String, _ change: (inout DayMetrics) -> Void) {
            var row = byKey[key] ?? DayMetrics(key: key)
            change(&row)
            byKey[key] = row
        }

        // Main (non-nap) sleep by wake date; keep the longest if there are several.
        var sleepKey: [String: String] = [:]
        var longest: [String: Double] = [:]
        for s in raw.sleep {
            guard let key = DayKey.key(iso: s.end, offset: s.timezoneOffset) else { continue }
            sleepKey[s.id.value] = key
            guard s.scoreState == "SCORED", let score = s.score else { continue }
            let st = score.stageSummary
            let light = st?.totalLightSleepTimeMilli ?? 0
            let deep = st?.totalSlowWaveSleepTimeMilli ?? 0
            let rem = st?.totalRemSleepTimeMilli ?? 0
            let asleep = light + deep + rem
            if s.nap == true {
                update(key) { $0.napHours = ($0.napHours ?? 0) + asleep / hour }
                continue
            }
            if (longest[key] ?? 0) >= asleep { continue }
            longest[key] = asleep
            update(key) { d in
                d.sleepHours = asleep / hour
                d.inBedHours = hours(st?.totalInBedTimeMilli)
                d.lightHours = light / hour
                d.deepHours = deep / hour
                d.remHours = rem / hour
                d.awakeHours = hours(st?.totalAwakeTimeMilli)
                d.disturbances = st?.disturbanceCount
                d.sleepPerformance = score.sleepPerformancePercentage
                d.sleepEfficiency = score.sleepEfficiencyPercentage
                d.respiratoryRate = score.respiratoryRate
            }
        }

        // Cycles: strain lands on the day the cycle starts.
        var cycleKey: [String: String] = [:]
        for c in raw.cycles {
            guard let key = DayKey.key(iso: c.start, offset: c.timezoneOffset) else { continue }
            cycleKey[c.id.value] = key
            guard c.scoreState == "SCORED", let score = c.score else { continue }
            update(key) { d in
                d.strain = score.strain
                d.calories = score.kilojoule.map { $0 / 4.184 }
                d.avgHR = score.averageHeartRate
                d.maxHR = score.maxHeartRate
            }
        }

        // Recovery: join through its sleep, else its cycle.
        for r in raw.recovery {
            guard r.scoreState == "SCORED", let score = r.score else { continue }
            let key = r.sleepId.flatMap { sleepKey[$0.value] }
                ?? r.cycleId.flatMap { cycleKey[$0.value] }
                ?? DayKey.key(iso: r.createdAt, offset: nil)
            guard let key else { continue }
            update(key) { d in
                d.recovery = score.recoveryScore
                d.hrv = score.hrvRmssdMilli
                d.restingHR = score.restingHeartRate
                d.spo2 = score.spo2Percentage
                d.skinTemp = score.skinTempCelsius
            }
        }

        var workouts: [WorkoutRow] = []
        for w in raw.workouts {
            guard let key = DayKey.key(iso: w.start, offset: w.timezoneOffset),
                  let start = DayKey.parseISO(w.start) else { continue }
            let end = DayKey.parseISO(w.end)
            let sc = w.scoreState == "SCORED" ? w.score : nil
            workouts.append(WorkoutRow(
                id: w.id.value,
                dayKey: key,
                start: start,
                sport: prettySport(w.sportName),
                durationMinutes: end.map { Int(($0.timeIntervalSince(start) / 60).rounded()) },
                strain: sc?.strain,
                avgHR: sc?.averageHeartRate,
                maxHR: sc?.maxHeartRate,
                calories: sc?.kilojoule.map { $0 / 4.184 },
                distanceKm: sc?.distanceMeter.map { $0 / 1000 }
            ))
            update(key) { $0.workouts += 1 }
        }

        let window = DayKey.window(days: days)
        let first = window.first ?? ""
        let name = [raw.profile?.firstName, raw.profile?.lastName].compactMap { $0 }.joined(separator: " ")
        return DashboardData(
            profileName: name.isEmpty ? nil : name,
            days: window.map { byKey[$0] ?? DayMetrics(key: $0) },
            workouts: workouts.filter { $0.dayKey >= first }.sorted { $0.start > $1.start }
        )
    }

    static func prettySport(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "Activity" }
        return name.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

extension Array where Element == DayMetrics {
    func average(_ key: KeyPath<DayMetrics, Double?>) -> Double? {
        let v = compactMap { $0[keyPath: key] }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    func latest(_ key: KeyPath<DayMetrics, Double?>) -> DayMetrics? {
        last { $0[keyPath: key] != nil }
    }

    func nearest(to date: Date?) -> DayMetrics? {
        guard let date else { return nil }
        return self.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    func csv() -> String {
        func n(_ v: Double?, _ digits: Int = 1) -> String {
            guard let v else { return "" }
            return String(format: "%.\(digits)f", v)
        }
        var lines = ["date,recovery,recovery_zone,hrv_ms,resting_hr,spo2_pct,skin_temp_c,sleep_hours,in_bed_hours,light_hours,deep_hours,rem_hours,awake_hours,sleep_performance_pct,sleep_efficiency_pct,respiratory_rate,disturbances,nap_hours,strain,calories_kcal,avg_hr,max_hr,workouts"]
        for d in self {
            let cols: [String] = [
                d.key, n(d.recovery, 0), d.zone?.rawValue ?? "", n(d.hrv), n(d.restingHR, 0), n(d.spo2), n(d.skinTemp),
                n(d.sleepHours, 2), n(d.inBedHours, 2), n(d.lightHours, 2), n(d.deepHours, 2), n(d.remHours, 2), n(d.awakeHours, 2),
                n(d.sleepPerformance, 0), n(d.sleepEfficiency, 0), n(d.respiratoryRate), d.disturbances.map(String.init) ?? "", n(d.napHours, 2),
                n(d.strain), n(d.calories, 0), n(d.avgHR, 0), n(d.maxHR, 0), String(d.workouts),
            ]
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
