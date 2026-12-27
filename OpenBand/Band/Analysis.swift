import Foundation
import SwiftData

/// Pure functions that turn stored minutes into the numbers on each screen.
///
/// The metric set follows what WHOOP reports in its public API (recovery %, resting HR,
/// overnight HRV, respiratory rate, sleep need / performance / efficiency / consistency,
/// disturbances, strain 0–21, heart-rate zones 0–5). The formulas are OpenBand's own.
enum Analysis {
    static let summaryVersion = 7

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

    /// Your typical heart rate while asleep, from recent nights. Separates sleeping from sitting still.
    static func usualSleepHR(_ previous: [DaySummary]) -> Double? {
        let recent = previous.suffix(30).compactMap(\.restingHR).suffix(14)
        return recent.count >= 3 ? percentile(Array(recent), 0.5) : nil
    }

    /// Heart rate with short spikes removed: the median of the minutes within 7 either side.
    private static func smoothedHR(_ minutes: [MinuteSample]) -> [Double] {
        // Read each stored value once: SwiftData properties are slow to read thousands of times.
        let times = minutes.map(\.start.timeIntervalSinceReferenceDate)
        let rates = minutes.map(\.avgHR)
        return rates.indices.map { i in
            var near: [Double] = []
            for j in max(0, i - 7)...min(rates.count - 1, i + 7) where abs(times[j] - times[i]) <= 7 * 60 { near.append(rates[j]) }
            return percentile(near, 0.5)
        }
    }

    /// Finds the main sleep in the night ending on `day` (6 PM the evening before to 2 PM).
    /// `usualHR` is the typical sleeping heart rate: without it a quiet evening looks like sleep,
    /// because it is only compared with itself.
    static func sleep(endingOn day: Date, minutes all: [MinuteSample], usualHR: Double? = nil, now: Date = .now) -> Sleep? {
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
        let low = percentile(minutes.map(\.avgHR), 0.25)
        let quiet = manual == nil ? min(low, usualHR.map { $0 + 5 } ?? low) : low
        let states = minutes.map { state(of: $0, quietHR: quiet) }
        // Sleep needs both little movement and a heart rate near the night's low. Minutes without
        // motion data only have heart rate to go on, so they get a tighter limit on a smoothed rate.
        let smooth = smoothedHR(minutes)
        let candidate = minutes.indices.map { i in
            guard states[i] != .awake else { return false }
            return minutes[i].stillSeconds != nil ? minutes[i].avgHR <= quiet + 10 : smooth[i] <= quiet + 8
        }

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
            guard isNight(minutes[a...b], dayStart: dayStart, usualHR: usualHR, now: now) else { return nil }
        }

        let window = Array(minutes[a...b])
        let windowStates = Array(states[a...b])
        // Times entered by hand are kept exactly, even if the strap only recorded part of them.
        let start = manual?.start ?? window.first!.start
        let end = manual?.end ?? window.last!.start.addingTimeInterval(60)
        let inBed = Int(end.timeIntervalSince(start) / 60)
        let awake = windowStates.filter { $0 == .awake }.count
        let asleep = (manual == nil ? windowStates.count : inBed) - awake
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

    /// A quiet stretch only counts as the night's sleep if it is long, overnight and near the usual sleeping rate.
    private static func isNight(_ m: ArraySlice<MinuteSample>, dayStart: Date, usualHR: Double?, now: Date) -> Bool {
        guard let start = m.first?.start, let end = m.last?.start, end.timeIntervalSince(start) >= 2 * 3600 else { return false }
        // At least 90 minutes between midnight and 10 AM: an evening on the sofa has none.
        let overnight = min(end, dayStart.addingTimeInterval(10 * 3600)).timeIntervalSince(max(start, dayStart))
        guard overnight >= 90 * 60 else { return false }
        if let usualHR, m.map(\.avgHR).reduce(0, +) / Double(m.count) > usualHR + 9 { return false }
        // Still going in the small hours: too early to call it a night.
        if now < dayStart.addingTimeInterval(4 * 3600), now.timeIntervalSince(end) < 20 * 60 { return false }
        return true
    }

    // MARK: Naps

    /// Daytime stretches that look like a nap. Heart rate alone can't be sure, so these are only ever
    /// suggested; a nap counts once the user confirms it. Needs the usual sleeping rate to compare with.
    static func possibleNaps(on day: Date, minutes all: [MinuteSample], usualHR: Double?, night: Sleep?, now: Date = .now) -> [Settings.Nap] {
        guard let usualHR else { return [] }
        let dayStart = Calendar.current.startOfDay(for: day)
        let minutes = all.filter { $0.start >= dayStart && $0.start < dayStart.addingTimeInterval(86_400) }
        let smooth = smoothedHR(minutes)
        var runs: [(Int, Int)] = []
        for i in minutes.indices where smooth[i] <= usualHR + 2 && state(of: minutes[i], quietHR: usualHR) != .awake {
            if let last = runs.last, minutes[i].start.timeIntervalSince(minutes[last.1].start) <= 5 * 60 { runs[runs.count - 1].1 = i }
            else { runs.append((i, i)) }
        }
        return runs.compactMap { a, b in
            let start = minutes[a].start, end = minutes[b].start.addingTimeInterval(60)
            let length = end.timeIntervalSince(start)
            guard length >= 25 * 60, length <= 4 * 3600,
                  start >= dayStart.addingTimeInterval(9 * 3600), start < dayStart.addingTimeInterval(21 * 3600),
                  now.timeIntervalSince(end) >= 15 * 60 else { return nil }
            // Lying in after waking isn't a nap.
            if let night, start < night.end.addingTimeInterval(3600), end > night.start { return nil }
            // Falling asleep drops the heart rate; sitting quietly all afternoon doesn't.
            let before = minutes.filter { $0.start >= start.addingTimeInterval(-75 * 60) && $0.start < start.addingTimeInterval(-10 * 60) }.map(\.avgHR)
            let during = minutes[a...b].map(\.avgHR)
            guard before.count >= 20, percentile(before, 0.5) - percentile(during, 0.5) >= 8 else { return nil }
            return Settings.Nap(start: start, end: end)
        }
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
    /// Pass `night` when that day's sleep has already been worked out, so it isn't done twice.
    static func summary(for day: Date, minutes all: [MinuteSample], previous: [DaySummary], maxHR: Int, baselineNeed: Int, night: Sleep?? = nil) -> DaySummary {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.addingTimeInterval(86_400)
        let dayMinutes = all.filter { $0.start >= start && $0.start < end }
        let sleep = night ?? sleep(endingOn: day, minutes: all, usualHR: usualSleepHR(previous))
        let zones = zones(dayMinutes, maxHR: maxHR)
        let s = DaySummary(
            day: start,
            recordedMinutes: dayMinutes.count,
            restingHR: sleep?.restingHR,
            sleepMinutes: sleep?.asleepMinutes,
            stillPercent: sleep?.stillPercent,
            nightRMSSD: end <= .now && dayMinutes.count >= 480 ? averageHRV(dayMinutes, minimum: 60)?.value : nil, // a full, well-recorded day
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
        // A finished day with no night recorded has nothing of its own to score.
        guard sleep != nil || end > .now else { return s }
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
            guard !mins.isEmpty || Settings.sleepOverride(for: day) != nil else { continue }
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

    /// RMSSD of a minute whose beats came through nearly complete, else nil. Movement makes the strap
    /// miss or misplace beats, which reads as a very high HRV (about 100 ms by day against 35 asleep),
    /// so at least 80% of the expected beats must arrive and 95% of those must pass the artefact filter.
    static func reliableRMSSD(_ m: MinuteSample) -> Double? {
        guard isCalm(m) else { return nil }
        let raw = m.intervals
        guard raw.count >= 20, Double(raw.count) >= 0.8 * m.avgHR else { return nil }
        let clean = HRVMath.clean(raw)
        guard clean.count >= 20, Double(clean.count) >= 0.95 * Double(raw.count),
              let r = HRVMath.rmssd(clean), r < 250 else { return nil }
        return r
    }

    /// One HRV number for a stretch of time: the average RMSSD of its calm, cleanly recorded minutes,
    /// worked out from the stored beat intervals. Needs at least 10 usable minutes.
    static func averageHRV(_ minutes: [MinuteSample], minimum: Int = 10) -> (value: Double, minutes: Int)? {
        let r = minutes.compactMap(reliableRMSSD)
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
        let rmssds = calm.compactMap(reliableRMSSD).filter { $0 > 0 }
        if let nightHRV = nightHRV ?? dayHRV(recent)?.value, !rmssds.isEmpty {
            let r = exp(rmssds.map { log($0) }.reduce(0, +) / Double(rmssds.count))
            z += -log(r / nightHRV) / 0.5
        }
        return max(0, min(3, 1 + z * 0.8))
    }
}
