import Foundation

/// Simulated data for demo mode. The app labels it as simulated wherever it is shown.
enum DemoData {
    private struct SeededRandom {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    static func make(days: Int) -> DashboardData {
        var rng = SeededRandom(state: 20261219)
        let sports = ["Running", "Cycling", "Functional Fitness", "Walking", "Weightlifting", "Hiking"]
        var rows: [DayMetrics] = []
        var workouts: [WorkoutRow] = []
        for key in DayKey.window(days: days) {
            var d = DayMetrics(key: key)
            let asleep = 5.8 + rng.next() * 2.6
            d.deepHours = asleep * (0.17 + rng.next() * 0.08)
            d.remHours = asleep * (0.2 + rng.next() * 0.08)
            d.lightHours = asleep - (d.deepHours ?? 0) - (d.remHours ?? 0)
            d.sleepHours = asleep
            d.awakeHours = 0.3 + rng.next() * 0.6
            d.inBedHours = asleep + (d.awakeHours ?? 0)
            d.sleepPerformance = min(100, (asleep / 7.8 * 100).rounded())
            d.sleepEfficiency = (asleep / (d.inBedHours ?? asleep) * 100).rounded()
            d.respiratoryRate = 14.5 + rng.next() * 1.5
            let hrv = 48 + (asleep - 7) * 6 + (rng.next() - 0.5) * 18
            d.hrv = hrv
            d.restingHR = (56 - (asleep - 7) * 1.5 + (rng.next() - 0.5) * 5).rounded()
            d.recovery = max(5, min(99, (20 + hrv * 0.9 + ((d.sleepPerformance ?? 80) - 80) * 0.6 + (rng.next() - 0.5) * 20).rounded()))
            d.spo2 = 95 + rng.next() * 3
            let trained = rng.next() < 0.6
            let strain = min(21, 6 + rng.next() * 6 + (trained ? 3 + rng.next() * 5 : 0))
            d.strain = strain
            d.calories = (8000 + strain * 450) / 4.184
            if trained {
                d.workouts = 1
                let minutes = 30 + Int(rng.next() * 60)
                let sport = sports[Int(rng.next() * Double(sports.count)) % sports.count]
                workouts.append(WorkoutRow(
                    id: "demo-\(key)", dayKey: key, start: d.date, sport: sport, durationMinutes: minutes,
                    strain: 6 + rng.next() * 9, avgHR: 120 + (rng.next() * 30).rounded(), maxHR: 160 + (rng.next() * 25).rounded(),
                    calories: Double(minutes) * 11, distanceKm: ["Running": 10.0, "Cycling": 26, "Walking": 5.5, "Hiking": 4.5][sport].map { $0 * Double(minutes) / 60 }
                ))
            }
            rows.append(d)
        }
        return DashboardData(profileName: "Demo Athlete", days: rows, workouts: workouts.sorted { $0.start > $1.start })
    }
}
