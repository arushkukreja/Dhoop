import Foundation
import SwiftData

/// Pure functions that turn stored minutes into the numbers on each screen.
///
/// The metric set follows what WHOOP reports in its public API (recovery %, resting HR,
/// overnight HRV, respiratory rate, sleep need / performance / efficiency / consistency,
/// disturbances, strain 0–21, heart-rate zones 0–5). The formulas are OpenBand's own.
enum Analysis {
    static let summaryVersion = 5

    // MARK: Motion state

    enum MinuteState { case still, restless, awake }

    static func state(of m: MinuteSample, quietHR: Double) -> MinuteState {
        if let still = m.stillSeconds, let activity = m.activity {
            if activity > 80 || m.avgHR > quietHR + 20 { return .awake }
            return still >= 50 ? .still : .restless
        }
        // No motion sensor: fall back to how much the strap rotated.
        let turn = m.orientationChange ?? 0
        if turn > 45 || m.avgHR > quietHR + 20 { return .awake }
        return turn < 6 ? .still : .restless
    }

    // MARK: Sleep

    struct Sleep {
        let start: Date
        let end: Date
        let asleepMinutes: Int
        let inBedMinutes: Int
        let awakeMinutes: Int
        let noDataMinutes: Int
        let stillPercent: Double
        let disturbances: Int
        let restingHR: Double?
        let hrv: Double?
        let respiratoryRate: Double?
        /// One entry per minute from start to end; nil where nothing was recorded.
        let timeline: [(date: Date, state: MinuteState?)]
        let heart: [(date: Date, bpm: Double)]
        var efficiency: Int { inBedMinutes > 0 ? Int((Double(asleepMinutes) / Double(inBedMinutes) * 100).rounded()) : 0 }
    }

    /// Finds the main sleep in the night ending on `day` (6 PM the evening before to 2 PM).
    static func sleep(endingOn day: Date, minutes all: [MinuteSample]) -> Sleep? {
        let dayStart = Calendar.current.startOfDay(for: day)
        let from = dayStart.addingTimeInterval(-6 * 3600)
        let to = dayStart.addingTimeInterval(14 * 3600)
        let manual = Settings.sleepOverride(for: day)
        let minutes = all.filter { $0.start >= from && $0.start < to }
        // Times entered by hand still count when the strap recorded nothing for them.
        func timeOnly() -> Sleep? {
            guard let m = manual else { return nil }
            let total = max(1, Int(m.end.timeIntervalSince(m.start) / 60))
            return Sleep(start: m.start, end: m.end, asleepMinutes: total, inBedMinutes: total,
                         awakeMinutes: 0, noDataMinutes: total, stillPercent: 0, disturbances: 0,
                         restingHR: nil, hrv: nil, respiratoryRate: nil, timeline: [], heart: [])
        }
        guard minutes.count >= (manual == nil ? 60 : 6) else { return timeOnly() }
        let quiet = percentile(minutes.map(\.avgHR), 0.25)
        let states = minutes.map { state(of: $0, quietHR: quiet) }
        // Sleep needs both little movement and a heart rate near the night's low.
        let candidate = zip(minutes, states).map { m, s in s != .awake && m.avgHR <= quiet + 10 }

        // A window the user set by hand replaces detection.
        var manualRange: (Int, Int)?
        if let manual {
            guard let ia = minutes.firstIndex(where: { $0.start >= manual.start }),
                  let ib = minutes.lastIndex(where: { $0.start < manual.end }), ib - ia >= 5 else { return timeOnly() }
            manualRange = (ia, ib)
        }

        // Longest run of candidate minutes, bridging awake stretches or gaps of up to 15 minutes.
        var best: (Int, Int)?
        var runStart: Int?
        var lastGood: Int?
        for (i, ok) in candidate.enumerated() where ok {
            if let lg = lastGood, minutes[i].start.timeIntervalSince(minutes[lg].start) > 16 * 60 { runStart = nil }
            if runStart == nil { runStart = i }
            lastGood = i
            let length = minutes[i].start.timeIntervalSince(minutes[runStart!].start)
            if length > (best.map { minutes[$0.1].start.timeIntervalSince(minutes[$0.0].start) } ?? -1) {
                best = (runStart!, i)
            }
        }
        guard var (a, b) = manualRange ?? best else { return nil }
        // Sleep starts with, and ends after, a sustained still stretch (8 of 10 minutes).
        func stillCount(_ r: ClosedRange<Int>) -> Int { r.clamped(to: 0...(states.count - 1)).filter { states[$0] == .still }.count }
        if manualRange == nil {
            while a < b - 10, stillCount(a...(a + 9)) < 8 { a += 1 }
            while b > a + 10, stillCount((b - 9)...b) < 8 { b -= 1 }
            guard minutes[b].start.timeIntervalSince(minutes[a].start) >= 60 * 60 else { return nil }
        }

        let window = Array(minutes[a...b])
        let windowStates = Array(states[a...b])
        let start = window.first!.start
        let end = window.last!.start.addingTimeInterval(60)
        let inBed = Int(end.timeIntervalSince(start) / 60)
        let awake = windowStates.filter { $0 == .awake }.count
        let asleep = windowStates.count - awake
        let still = windowStates.filter { $0 == .still }.count

        var byMinute: [Date: MinuteState] = [:]
        for (m, s) in zip(window, windowStates) { byMinute[m.start] = s }
        var timeline: [(Date, MinuteState?)] = []
        var t = start
        while t < end { timeline.append((t, byMinute[t])); t.addTimeInterval(60) }

        // Disturbances: awake stretches of 2+ minutes.
        var disturbances = 0
        var awakeRun = 0
        for s in windowStates + [.still] {
            if s == .awake { awakeRun += 1 } else { if awakeRun >= 2 { disturbances += 1 }; awakeRun = 0 }
        }

        // Resting HR: average heart rate over the minutes spent asleep.
        let asleepHR = zip(window, windowStates).compactMap { $1 == .awake ? nil : $0.avgHR }
        let restingHR = asleepHR.isEmpty ? nil : asleepHR.reduce(0, +) / Double(asleepHR.count)

        // HRV: the calmest still minutes in the second half of the night, log-averaged.
        let stillMinutes = zip(window, windowStates).compactMap { $1 == .still ? $0 : nil }
        let late = stillMinutes.filter { $0.start >= start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
        let pool = (late.count >= 5 ? late : stillMinutes).filter { ($0.rmssd ?? 0) > 0 }
        let calm = pool.sorted { $0.avgHR < $1.avgHR }.prefix(10)
        let hrv = calm.count >= 3 ? exp(calm.map { log($0.rmssd!) }.reduce(0, +) / Double(calm.count)) : nil

        let rates = stillMinutes.compactMap { breathingRate($0.intervals) }
        let resp = rates.count >= 5 ? percentile(rates, 0.5) : nil

        return Sleep(
            start: start, end: end,
            asleepMinutes: asleep, inBedMinutes: inBed,
            awakeMinutes: awake, noDataMinutes: max(0, inBed - window.count),
            stillPercent: asleep > 0 ? Double(still) / Double(asleep) : 0,
            disturbances: disturbances,
            restingHR: restingHR,
            hrv: hrv,
            respiratoryRate: resp,
            timeline: timeline,
            heart: window.map { ($0.start, $0.avgHR) }
        )
    }

    /// Breaths per minute from one minute of R-R intervals: heart rate speeds up on each
    /// in-breath (respiratory sinus arrhythmia), so peaks in the detrended series count breaths.
    static func breathingRate(_ rr: [Double]) -> Double? {
        let clean = HRVMath.clean(rr)
        guard clean.count >= 20 else { return nil }
        let detrended = clean.indices.map { i -> Double in
            let lo = max(0, i - 3), hi = min(clean.count - 1, i + 3)
            let local = clean[lo...hi].reduce(0, +) / Double(hi - lo + 1)
            return clean[i] - local
        }
        let sd = (detrended.map { $0 * $0 }.reduce(0, +) / Double(detrended.count)).squareRoot()
        guard sd > 1 else { return nil }
        var peaks = 0
        var lastPeak = -2
        for i in 1..<(detrended.count - 1)
        where detrended[i] > detrended[i - 1] && detrended[i] >= detrended[i + 1] && detrended[i] > 0.3 * sd && i - lastPeak >= 2 {
            peaks += 1
            lastPeak = i
        }
        let minutes = clean.reduce(0, +) / 60_000
        let rate = Double(peaks) / minutes
        return (8...30).contains(rate) ? rate : nil
    }

    // MARK: Sleep need, consistency, readiness

    struct SleepNeed {
        let baseline: Int
        let debt: Int
        let effort: Int
        var total: Int { baseline + debt + effort }
    }

    /// Baseline + a share of last night's shortfall + extra after a hard day.
    static func sleepNeed(baseline: Int, previous: DaySummary?) -> SleepNeed {
        var debt = 0
        if let prev = previous, let slept = prev.sleepMinutes, let need = prev.sleepNeedMinutes {
            debt = min(60, max(0, Int(Double(need - slept) * 0.3)))
        }
        var effort = 0
        if let e = previous?.effortScore, e > 10 { effort = min(45, Int((e - 10) * 4)) }
        return SleepNeed(baseline: baseline, debt: debt, effort: effort)
    }

    /// How alike bed and wake times are across this night and up to three before it, 0–100.
    static func consistency(start: Date, end: Date, previous: [DaySummary]) -> Int? {
        let nights = previous.compactMap { d in d.sleepStart.flatMap { s in d.sleepEnd.map { (s, $0) } } }.suffix(3)
        guard nights.count >= 2 else { return nil }
        func clock(_ d: Date) -> Double {
            // Minutes from noon, so times either side of midnight stay close.
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            return Double(((c.hour! + 12) % 24) * 60 + c.minute!)
        }
        func mad(_ xs: [Double]) -> Double {
            let mean = xs.reduce(0, +) / Double(xs.count)
            return xs.map { abs($0 - mean) }.reduce(0, +) / Double(xs.count)
        }
        let starts = nights.map { clock($0.0) } + [clock(start)]
        let ends = nights.map { clock($0.1) } + [clock(end)]
        return max(0, min(100, Int((100 - (mad(starts) + mad(ends)) / 2 * 0.8).rounded())))
    }

    /// Readiness 0–100 from overnight HRV, resting HR, respiratory rate and sleep performance,
    /// each compared with the previous 30 nights. Needs 4 earlier nights with HRV.
    static func readiness(hrv: Double?, restingHR: Double?, respiratoryRate: Double?, performance: Int?, previous: [DaySummary]) -> Int? {
        let base = Array(previous.suffix(30))
        let history = base.dropLast()
        // Prefer days recorded by the strap itself (same measurement); until there are 4, use imported days too.
        let own = history.filter { $0.source == nil }.compactMap(\.nightRMSSD).filter { $0 > 0 }
        let hrvs = (own.count >= 4 ? own : history.compactMap(\.nightRMSSD).filter { $0 > 0 }).map { log($0) }
        guard let hrv, hrv > 0, hrvs.count >= 4 else { return nil }
        func z(_ x: Double, _ xs: [Double], floor: Double) -> Double {
            let m = xs.reduce(0, +) / Double(xs.count)
            let sd = xs.count > 1 ? (xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(xs.count - 1)).squareRoot() : floor
            return max(-3, min(3, (x - m) / max(sd, floor)))
        }
        var score = 0.55 * z(log(hrv), hrvs, floor: 0.08)
        let rhrs = base.compactMap(\.restingHR)
        if let restingHR, rhrs.count >= 4 { score -= 0.25 * z(restingHR, rhrs, floor: 1.5) }
        let resps = base.compactMap(\.respiratoryRate)
        if let respiratoryRate, resps.count >= 4 { score -= 0.05 * z(respiratoryRate, resps, floor: 0.4) }
        if let performance { score += 0.15 * max(-2, min(1, (Double(performance) - 85) / 15)) }
        return Int(max(1, min(99, 55 + 25 * score)).rounded())
    }

    // MARK: Effort

    struct Zones {
        /// Minutes in zones 0–5 (zone 0 = below 50% of max HR).
        var minutes: [Int] = Array(repeating: 0, count: 6)
        var load: Double = 0
        /// 0–21, logarithmic: each extra point takes more work than the last.
        var effort: Double { 21 * (1 - exp(-load / 300)) }
    }

    /// Zone index 0–5 for a heart rate; boundaries at 50, 60, 70, 80, 90 % of max.
    static func zone(for bpm: Double, maxHR: Int) -> Int {
        let pct = bpm / Double(maxHR)
        return max(0, min(5, Int(((pct - 0.4) * 10).rounded(.down))))
    }

    static func zoneRanges(maxHR: Int) -> [ClosedRange<Int>] {
        let m = Double(maxHR)
        return (0...5).map { i in
            let lo = i == 0 ? 0 : Int((m * (0.4 + 0.1 * Double(i))).rounded())
            let hi = i == 5 ? maxHR : Int((m * (0.5 + 0.1 * Double(i))).rounded()) - 1
            return lo...max(lo, hi)
        }
    }

    static func zones(_ minutes: [MinuteSample], maxHR: Int) -> Zones {
        var z = Zones()
        for m in minutes {
            let i = zone(for: m.avgHR, maxHR: maxHR)
            z.minutes[i] += 1
            z.load += Double(i)
        }
        return z
    }

    struct Workout: Identifiable {
        var id: Date { start }
        let start: Date
        let end: Date
        let avgHR: Double
        let peakHR: Int
        let effort: Double
        let zones: [Int]
        let recordedPercent: Int
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
    }

    /// Stretches of 10+ minutes at zone 2 or above, merging dips of up to 3 minutes.
    static func workouts(_ minutes: [MinuteSample], maxHR: Int) -> [Workout] {
        let threshold = Double(maxHR) * 0.6
        var result: [Workout] = []
        var run: [MinuteSample] = []
        func close() {
            if let lastActive = run.lastIndex(where: { $0.avgHR >= threshold }) { run = Array(run[...lastActive]) }
            let active = run.filter { $0.avgHR >= threshold }
            if let first = run.first, let last = run.last, last.start.timeIntervalSince(first.start) >= 9 * 60, active.count >= 8 {
                let z = zones(run, maxHR: maxHR)
                let span = Int(last.start.timeIntervalSince(first.start) / 60) + 1
                result.append(Workout(
                    start: first.start, end: last.start.addingTimeInterval(60),
                    avgHR: run.map(\.avgHR).reduce(0, +) / Double(run.count),
                    peakHR: run.map(\.maxHR).max() ?? 0,
                    effort: z.effort,
                    zones: z.minutes,
                    recordedPercent: min(100, run.count * 100 / max(span, 1))
                ))
            }
            run = []
        }
        for m in minutes {
            if m.avgHR >= threshold {
                if let last = run.last(where: { $0.avgHR >= threshold }), m.start.timeIntervalSince(last.start) > 4 * 60 { close() }
                run.append(m)
            } else if !run.isEmpty {
                if let last = run.last(where: { $0.avgHR >= threshold }), m.start.timeIntervalSince(last.start) <= 3 * 60 {
                    run.append(m)
                } else {
                    close()
                }
            }
        }
        close()
        return result
    }

    // MARK: Day summary

    /// Everything for one day: the night that ended on it plus the day's effort.
    /// `previous` holds earlier summaries, oldest first, used for baselines.
    static func summary(for day: Date, minutes all: [MinuteSample], previous: [DaySummary], maxHR: Int, baselineNeed: Int) -> DaySummary {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.addingTimeInterval(86_400)
        let dayMinutes = all.filter { $0.start >= start && $0.start < end }
        let sleep = sleep(endingOn: day, minutes: all)
        let zones = zones(dayMinutes, maxHR: maxHR)
        let s = DaySummary(
            day: start,
            recordedMinutes: dayMinutes.count,
            restingHR: sleep?.restingHR,
            sleepMinutes: sleep?.asleepMinutes,
            stillPercent: sleep?.stillPercent,
            nightRMSSD: end <= .now && dayMinutes.count >= 480 ? averageHRV(dayMinutes)?.value : nil, // a full, well-recorded day
            effort: Int((zones.effort / 21 * 100).rounded())
        )
        s.version = summaryVersion
        s.effortScore = dayMinutes.isEmpty ? nil : zones.effort
        s.avgHR = dayMinutes.isEmpty ? nil : dayMinutes.map(\.avgHR).reduce(0, +) / Double(dayMinutes.count)
        s.maxHR = dayMinutes.map(\.maxHR).max()
        if let sleep {
            s.inBedMinutes = sleep.inBedMinutes
            s.awakeMinutes = sleep.awakeMinutes
            s.noDataMinutes = sleep.noDataMinutes
            s.disturbances = sleep.disturbances
            s.respiratoryRate = sleep.respiratoryRate
            s.sleepStart = sleep.start
            s.sleepEnd = sleep.end
        }
        s.sleepNeedMinutes = sleepNeed(baseline: baselineNeed, previous: previous.last).total
        // HRV from the most recent full day within the last 3 days.
        let hrvDay = previous.last { $0.nightRMSSD != nil && start.timeIntervalSince($0.day) <= 3 * 86_400 }
        s.readiness = readiness(hrv: hrvDay?.nightRMSSD, restingHR: sleep?.restingHR, respiratoryRate: sleep?.respiratoryRate,
                                performance: s.sleepPerformance, previous: previous)
        return s
    }

    /// Fills in (or rebuilds outdated) summaries for each finished day in the last 90, oldest first.
    @MainActor
    static func refreshSummaries(_ context: ModelContext, maxHR: Int, baselineNeed: Int) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let all = (try? context.fetch(FetchDescriptor<DaySummary>(sortBy: [SortDescriptor(\.day)]))) ?? []
        // Imported days have no minutes to rebuild from, so they are never thrown away.
        for stale in all where stale.version != summaryVersion && stale.source == nil { context.delete(stale) }
        var byDay = Dictionary(all.filter { $0.version == summaryVersion || $0.source != nil }.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        for offset in (1...90).reversed() {
            let day = cal.date(byAdding: .day, value: -offset, to: today)!
            guard byDay[day] == nil else { continue }
            let from = day.addingTimeInterval(-6 * 3600)
            let to = day.addingTimeInterval(86_400)
            let mins = (try? context.fetch(FetchDescriptor<MinuteSample>(
                predicate: #Predicate { $0.start >= from && $0.start < to },
                sortBy: [SortDescriptor(\.start)]
            ))) ?? []
            guard !mins.isEmpty else { continue }
            let previous = byDay.values.filter { $0.day < day }.sorted { $0.day < $1.day }
            let s = summary(for: day, minutes: mins, previous: previous, maxHR: maxHR, baselineNeed: baselineNeed)
            context.insert(s)
            byDay[day] = s
        }
        try? context.save()
    }

    // MARK: Helpers

    static func percentile(_ xs: [Double], _ p: Double) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[min(s.count - 1, max(0, Int(Double(s.count - 1) * p)))]
    }

    /// "7:24" style hours and minutes.
    static func clock(_ minutes: Int) -> String {
        "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
    }

    static func duration(_ minutes: Int) -> String {
        "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }
}

extension Analysis {
    /// Suggested effort range for the day, scaled to readiness.
    static func effortTarget(readiness: Int?) -> ClosedRange<Double>? {
        guard let r = readiness else { return nil }
        switch r {
        case 67...: return 14...18
        case 34..<67: return 10...14
        default: return 4...10
        }
    }

    /// Stress 0–3 from recent still minutes: heart rate above resting and HRV below the
    /// overnight level both push it up. Minutes with movement are skipped (exercise isn't stress).
    /// A minute calm enough to judge heart rate and HRV by: little movement and little turning.
    static func isCalm(_ m: MinuteSample) -> Bool { (m.activity ?? 0) < 120 && (m.orientationChange ?? 0) < 90 }

    /// One HRV number for a stretch of time: the average of each calm minute's RMSSD, recomputed from
    /// the stored beat intervals with the current artefact filter. Needs at least 10 usable minutes.
    static func averageHRV(_ minutes: [MinuteSample], minimum: Int = 10) -> (value: Double, minutes: Int)? {
        let r = minutes.filter(isCalm).compactMap { HRVMath.minuteRMSSD($0.intervals) }
        guard r.count >= minimum else { return nil }
        return (r.reduce(0, +) / Double(r.count), r.count)
    }

    /// HRV so far today, shown next to the last full day's value.
    static func dayHRV(_ minutes: [MinuteSample]) -> (value: Double, minutes: Int)? {
        averageHRV(minutes, minimum: 3)
    }

    /// Resting heart rate from today's calm minutes, for when no night has been recorded yet:
    /// the 10th percentile of their averages.
    static func restingFromDay(_ minutes: [MinuteSample]) -> Double? {
        let calm = minutes.filter(isCalm).map(\.avgHR).sorted()
        guard calm.count >= 10 else { return nil }
        return calm[calm.count / 10]
    }

    static func stress(recent: [MinuteSample], restingHR: Double?, nightHRV: Double?) -> Double? {
        guard let restingHR = restingHR ?? restingFromDay(recent) else { return nil }
        let calm = recent.suffix(15).filter(isCalm)
        guard calm.count >= 3 else { return nil }
        let hr = calm.map(\.avgHR).reduce(0, +) / Double(calm.count)
        var z = (hr - restingHR - 8) / 12
        let rmssds = calm.compactMap(\.rmssd).filter { $0 > 0 }
        if let nightHRV = nightHRV ?? dayHRV(recent)?.value, !rmssds.isEmpty {
            let r = exp(rmssds.map { log($0) }.reduce(0, +) / Double(rmssds.count))
            z += -log(r / nightHRV) / 0.5
        }
        return max(0, min(3, 1 + z * 0.8))
    }
}
