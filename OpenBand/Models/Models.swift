import Foundation
import SwiftData

/// One minute of live strap data, aggregated on the phone.
@Model
final class MinuteSample {
    @Attribute(.unique) var start: Date
    var avgHR: Double
    var minHR: Int
    var maxHR: Int
    var beatCount: Int
    /// RMSSD over the minute's clean R-R intervals, in ms. Nil when too few clean beats.
    var rmssd: Double?

    // Added with the motion / raw-beat update. Optional so older rows migrate.

    /// Beats that survived the artefact filter.
    var cleanBeatCount: Int?
    /// Every R-R interval of the minute, in arrival order, as little-endian UInt16 milliseconds.
    var rrData: Data?
    /// Mean per-second acceleration range in milli-g (motion sensor). Nil when the IMU was off.
    var activity: Double?
    /// Seconds of this minute with no measurable movement (motion sensor).
    var stillSeconds: Int?
    /// Summed rotation of the strap over the minute, in degrees (orientation from the realtime stream).
    var orientationChange: Double?

    init(start: Date, avgHR: Double, minHR: Int, maxHR: Int, beatCount: Int, rmssd: Double?) {
        self.start = start
        self.avgHR = avgHR
        self.minHR = minHR
        self.maxHR = maxHR
        self.beatCount = beatCount
        self.rmssd = rmssd
    }

    /// The minute's R-R intervals in milliseconds.
    var intervals: [Double] {
        guard let rrData else { return [] }
        return stride(from: 0, to: rrData.count - 1, by: 2).map { i in
            Double(UInt16(rrData[rrData.startIndex + i]) | UInt16(rrData[rrData.startIndex + i + 1]) << 8)
        }
    }

    static func encode(_ intervals: [Double]) -> Data {
        var data = Data(capacity: intervals.count * 2)
        for ms in intervals {
            let v = UInt16(clamping: Int(ms.rounded()))
            data.append(UInt8(v & 0xFF))
            data.append(UInt8(v >> 8))
        }
        return data
    }
}

/// A deliberate, still HRV measurement (best taken lying down right after waking).
@Model
final class HRVReading {
    var date: Date
    var durationSeconds: Int
    var restingHR: Double
    var rmssd: Double
    var sdnn: Double
    var beatCount: Int

    init(date: Date, durationSeconds: Int, restingHR: Double, rmssd: Double, sdnn: Double, beatCount: Int) {
        self.date = date
        self.durationSeconds = durationSeconds
        self.restingHR = restingHR
        self.rmssd = rmssd
        self.sdnn = sdnn
        self.beatCount = beatCount
    }
}

/// A moment the user marked by double-tapping the strap (or labelled later).
@Model
final class Marker {
    var date: Date
    var label: String?

    init(date: Date, label: String? = nil) {
        self.date = date
        self.label = label
    }
}

/// Cached per-day numbers so Trends doesn't re-scan every minute. Today is never cached.
/// Sleep fields describe the night that ended on `day`; effort fields describe the day itself.
@Model
final class DaySummary {
    @Attribute(.unique) var day: Date
    var recordedMinutes: Int
    var restingHR: Double?
    var sleepMinutes: Int?
    var stillPercent: Double?
    /// Overnight HRV (RMSSD, ms) from the calmest still minutes late in the night.
    var nightRMSSD: Double?
    /// Legacy 0–100 effort; superseded by `effortScore`.
    var effort: Int

    // Added in summary version 2. Optional so older rows migrate.
    var version: Int?
    var effortScore: Double?
    var readiness: Int?
    var respiratoryRate: Double?
    var inBedMinutes: Int?
    var awakeMinutes: Int?
    var noDataMinutes: Int?
    var disturbances: Int?
    var sleepNeedMinutes: Int?
    var sleepStart: Date?
    var sleepEnd: Date?
    var avgHR: Double?
    var maxHR: Int?
    /// Where an imported day came from ("whoop", "health"); nil for days OpenBand recorded itself.
    var source: String?

    init(day: Date, recordedMinutes: Int, restingHR: Double?, sleepMinutes: Int?, stillPercent: Double?, nightRMSSD: Double?, effort: Int) {
        self.day = day
        self.recordedMinutes = recordedMinutes
        self.restingHR = restingHR
        self.sleepMinutes = sleepMinutes
        self.stillPercent = stillPercent
        self.nightRMSSD = nightRMSSD
        self.effort = effort
    }

    /// Sleep performance: hours slept as a share of hours needed, 0–100.
    var sleepPerformance: Int? {
        guard let slept = sleepMinutes, let need = sleepNeedMinutes, need > 0 else { return nil }
        return min(100, Int((Double(slept) / Double(need) * 100).rounded()))
    }

    /// Sleep efficiency: time asleep as a share of time in bed, 0–100.
    var sleepEfficiency: Int? {
        guard let slept = sleepMinutes, let bed = inBedMinutes, bed > 0 else { return nil }
        return Int((Double(slept) / Double(bed) * 100).rounded())
    }
}

/// A workout brought in from another app (WHOOP's workouts.csv). Times are local.
@Model
final class ImportedWorkout {
    @Attribute(.unique) var start: Date
    var end: Date
    var activity: String
    /// WHOOP Activity Strain, same 0–21 scale as Effort.
    var strain: Double?
    var calories: Double?
    var maxHR: Int?
    var avgHR: Int?
    /// Percent of the workout in zones 1–5.
    var zones: [Double]
    var source: String

    init(start: Date, end: Date, activity: String, strain: Double?, calories: Double?, maxHR: Int?, avgHR: Int?, zones: [Double], source: String) {
        self.start = start
        self.end = end
        self.activity = activity
        self.strain = strain
        self.calories = calories
        self.maxHR = maxHR
        self.avgHR = avgHR
        self.zones = zones
        self.source = source
    }

    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

/// A yes/no question asked in the journal. `order` sets its place; inactive questions aren't asked.
@Model
final class JournalQuestion {
    @Attribute(.unique) var text: String
    var order: Int
    var active: Bool

    init(text: String, order: Int, active: Bool = true) {
        self.text = text
        self.order = order
        self.active = active
    }
}

/// One answer for one day. No row means the question wasn't answered that day.
/// `day` is the day being described; its effect shows in the next morning's readiness.
@Model
final class JournalAnswer {
    @Attribute(.unique) var key: String
    var day: Date
    var question: String
    var yes: Bool
    var note: String?
    /// "whoop" for imported answers; nil for answers entered in Dhoop.
    var source: String?

    init(day: Date, question: String, yes: Bool, note: String? = nil, source: String? = nil) {
        let d = Calendar.current.startOfDay(for: day)
        self.key = JournalAnswer.key(d, question)
        self.day = d
        self.question = question
        self.yes = yes
        self.note = note
        self.source = source
    }

    static func key(_ day: Date, _ question: String) -> String {
        "\(Int(Calendar.current.startOfDay(for: day).timeIntervalSince1970))|\(question)"
    }
}
