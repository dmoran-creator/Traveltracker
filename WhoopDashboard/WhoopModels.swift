import Foundation

// Raw WHOOP v2 API records. Decoded with .convertFromSnakeCase.

/// WHOOP ids are integers for cycles and UUID strings for sleeps and workouts.
struct FlexID: Decodable, Hashable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int64.self) {
            value = String(i)
        } else {
            value = try c.decode(String.self)
        }
    }
}

struct WhoopPage<T: Decodable>: Decodable {
    let records: [T]
    let nextToken: String?
}

struct WhoopProfile: Decodable {
    let firstName: String?
    let lastName: String?
}

struct WhoopRecovery: Decodable {
    let cycleId: FlexID?
    let sleepId: FlexID?
    let createdAt: String?
    let scoreState: String?
    let score: Score?

    struct Score: Decodable {
        let recoveryScore: Double?
        let restingHeartRate: Double?
        let hrvRmssdMilli: Double?
        let spo2Percentage: Double?
        let skinTempCelsius: Double?
    }
}

struct WhoopSleep: Decodable {
    let id: FlexID
    let start: String?
    let end: String?
    let timezoneOffset: String?
    let nap: Bool?
    let scoreState: String?
    let score: Score?

    struct Score: Decodable {
        let stageSummary: Stages?
        let respiratoryRate: Double?
        let sleepPerformancePercentage: Double?
        let sleepConsistencyPercentage: Double?
        let sleepEfficiencyPercentage: Double?
    }

    struct Stages: Decodable {
        let totalInBedTimeMilli: Double?
        let totalAwakeTimeMilli: Double?
        let totalLightSleepTimeMilli: Double?
        let totalSlowWaveSleepTimeMilli: Double?
        let totalRemSleepTimeMilli: Double?
        let disturbanceCount: Int?
    }
}

struct WhoopCycle: Decodable {
    let id: FlexID
    let start: String?
    let end: String?
    let timezoneOffset: String?
    let scoreState: String?
    let score: Score?

    struct Score: Decodable {
        let strain: Double?
        let kilojoule: Double?
        let averageHeartRate: Double?
        let maxHeartRate: Double?
    }
}

struct WhoopWorkout: Decodable {
    let id: FlexID
    let start: String?
    let end: String?
    let timezoneOffset: String?
    let sportName: String?
    let scoreState: String?
    let score: Score?

    struct Score: Decodable {
        let strain: Double?
        let averageHeartRate: Double?
        let maxHeartRate: Double?
        let kilojoule: Double?
        let distanceMeter: Double?
    }
}

struct WhoopRaw {
    var profile: WhoopProfile?
    var recovery: [WhoopRecovery] = []
    var sleep: [WhoopSleep] = []
    var cycles: [WhoopCycle] = []
    var workouts: [WhoopWorkout] = []
}
