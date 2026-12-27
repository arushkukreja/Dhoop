import Charts
import SwiftData
import SwiftUI

/// Baselines from earlier days, used for "vs avg" captions.
struct Baseline {
    let hrv: Double?
    let restingHR: Double?
    let respiratoryRate: Double?
    let sleep: Double?
    let effort: Double?

    init(_ days: [DaySummary]) {
        let recent = Array(days.suffix(30))
        func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }
        let hrvs = recent.compactMap(\.nightRMSSD).filter { $0 > 0 }
        hrv = hrvs.isEmpty ? nil : exp(hrvs.map { log($0) }.reduce(0, +) / Double(hrvs.count))
        restingHR = mean(recent.compactMap(\.restingHR))
        respiratoryRate = mean(recent.compactMap(\.respiratoryRate))
        sleep = mean(recent.compactMap(\.sleepMinutes).map(Double.init))
        effort = mean(recent.compactMap(\.effortScore))
    }
}

enum Info {
    static let readiness = "How ready your body is today, 1–99. Built from last night's HRV, resting heart rate, breathing rate and sleep, each compared with your own last 30 nights. Needs 4 nights to start."
    static let hrv = "Heart-rate variability (RMSSD) averaged over the last full day: each calm minute is measured from your beat-to-beat intervals, then averaged. Higher than your own average usually means better recovered."
    static let restingHR = "Your average heart rate across the time you were asleep."
    static let respiratory = "Breaths per minute while asleep, counted from the rise and fall of your heart rate with each breath. Stable for most people; a jump can mean illness or stress."
    static let sleepPerformance = "Hours slept as a share of the hours your body needed last night."
    static let effort = "Cardiovascular load on a 0–21 scale from time in each heart-rate zone. It gets harder to raise the higher it goes."
    static let effortTarget = "A suggested effort range for today, higher when readiness is high."
    static let stress = "0–3 from your last 15 still minutes: heart rate above resting and HRV below last night's both raise it. Movement is ignored."
}

/// Shown when the strap isn't streaming and nothing has been recorded for a while, so a silent
/// gap (app killed, strap out of range) is visible the same day instead of days later.
private struct RecordingGapBanner: View {
    @Environment(BandManager.self) private var band
    let lastMinute: Date?
    // Read here, not in TodayView: it changes with every heartbeat and would redraw the whole screen.
    private var lastData: Date? { [band.lastSampleAt, lastMinute].compactMap { $0 }.max() }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if band.status != .streaming, !band.isDemo,
               lastData.map({ context.date.timeIntervalSince($0) > 10 * 60 }) ?? true {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not recording").font(.subheadline.weight(.semibold))
                        Text((lastData.map { "Last data \($0.formatted(.relative(presentation: .named)))" } ?? "No data yet")
                             + " · \(band.status.label)")
                            .font(.footnote).foregroundStyle(Theme.text2)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

/// Don't read live values from BandManager here: they change every second, and this screen's numbers
/// take real work. Small views that need them (status, banner, heart-rate panel) read them themselves.
struct TodayView: View {
    @Query private var minutes: [MinuteSample]
    @Query(sort: \DaySummary.day) private var days: [DaySummary]
    @AppStorage(Settings.ageKey) private var age = 0
    @AppStorage(Settings.maxHRSeenKey) private var maxSeen = 0
    @AppStorage(Settings.maxHROverrideKey) private var maxOverride = 0
    @AppStorage(Settings.sleepNeedKey) private var baselineNeed = 8 * 60
    @AppStorage(Settings.sleepOverrideRevisionKey) private var overrideRevision = 0
    @State private var sleepEntry: SleepEntry?

    init() {
        // Last night's sleep starts the evening before.
        let from = Calendar.current.startOfDay(for: .now).addingTimeInterval(-6 * 3600)
        _minutes = Query(filter: #Predicate<MinuteSample> { $0.start >= from }, sort: \MinuteSample.start)
    }

    var body: some View {
        let todayStart = Calendar.current.startOfDay(for: .now)
        let previous = days.filter { $0.day < todayStart }
        let maxHR = Settings.maxHR(age: age, seen: maxSeen, override: maxOverride)
        let usualHR = Analysis.usualSleepHR(previous)
        let lastNight = Analysis.sleep(endingOn: .now, minutes: minutes, usualHR: usualHR)
        let today = Analysis.summary(for: .now, minutes: minutes, previous: previous, maxHR: maxHR, baselineNeed: baselineNeed, night: .some(lastNight))
        let base = Baseline(previous)
        let todayMinutes = minutes.filter { $0.start >= todayStart }
        let stress = Analysis.stress(recent: todayMinutes, restingHR: today.restingHR ?? base.restingHR, nightHRV: today.nightRMSSD ?? base.hrv)
        let dayHRV = Analysis.dayHRV(todayMinutes)
        let lastHRVDay = previous.last { $0.nightRMSSD != nil }
        // No sleep recorded for last night: show the most recent recorded day's value, labelled with its day.
        let rhrDay = today.restingHR == nil ? previous.last { $0.restingHR != nil } : nil
        let respDay = today.respiratoryRate == nil ? previous.last { $0.respiratoryRate != nil } : nil
        let _ = overrideRevision // redraw when sleep or nap times change
        let manualSleep = Settings.sleepOverride(for: .now) != nil
        let week = Array(previous.suffix(6)) + [today]
        let target = Analysis.effortTarget(readiness: today.readiness)
        let naps = Settings.naps(lastDays: 1) // yesterday too, for one that ran past midnight
        let ruledOut = Settings.naps + Settings.dismissedNaps
        let possibleNaps = Analysis.possibleNaps(on: .now, minutes: todayMinutes, usualHR: usualHR, night: lastNight)
            .filter { p in !ruledOut.contains { $0.overlaps(p.start, p.end) } }
        let need = Analysis.sleepNeed(baseline: baselineNeed, previous: previous.last).total

        TabRoot {
            Page(title: "Today", subtitle: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                StatusCluster()
            } content: {
                RecordingGapBanner(lastMinute: minutes.last?.start)

                Hero(label: "Readiness", value: today.readiness.map(String.init) ?? "—",
                     unit: today.readiness == nil ? nil : "%",
                     sentence: sentence(today: today, base: base, nights: previous.compactMap(\.nightRMSSD).count, target: target)) {
                    WeekBars(days: week.map { ($0.day, $0.readiness) })
                }

                SectionBlock(title: "Last night") {
                    NavigationLink { SleepPage() } label: {
                        SleepCard(sleep: lastNight, need: need, week: week.map { ($0.day, $0.sleepMinutes) })
                    }
                    Button { sleepEntry = .night(lastNight) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "moon.zzz")
                            Text(manualSleep ? "Sleep times set by you · edit" : "Edit sleep and wake times")
                            Spacer()
                        }
                        .font(.subheadline).foregroundStyle(Theme.accent)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    NavigationLink(value: Metric.hrv) {
                        MetricRow(name: "HRV", value: Format.int(lastHRVDay?.nightRMSSD), unit: "ms",
                                  sub: hrvCaption(day: lastHRVDay, base: base),
                                  spark: week.compactMap(Metric.hrv.value))
                    }
                    NavigationLink(value: Metric.restingHR) {
                        MetricRow(name: "Resting heart rate", value: Format.int(today.restingHR ?? rhrDay?.restingHR), unit: "bpm",
                                  sub: caption(day: rhrDay, value: today.restingHR ?? rhrDay?.restingHR, base: base.restingHR, digits: 0, steady: "same as avg"),
                                  spark: week.compactMap(Metric.restingHR.value))
                    }
                    NavigationLink(value: Metric.respiratory) {
                        MetricRow(name: "Respiratory rate", value: Format.one(today.respiratoryRate ?? respDay?.respiratoryRate), unit: "rpm",
                                  sub: caption(day: respDay, value: today.respiratoryRate ?? respDay?.respiratoryRate, base: base.respiratoryRate, digits: 1, steady: "steady"),
                                  spark: week.compactMap(Metric.respiratory.value))
                    }
                }
                .buttonStyle(.plain)

                NapsSection(naps: naps, possible: possibleNaps) { sleepEntry = $0 }

                SectionBlock(title: "So far today") {
                    NavigationLink(value: Metric.effort) {
                        GaugeRow(name: "Effort", value: Format.one(today.effortScore ?? 0), unit: "of 21",
                                 sub: target.map { "target \(Int($0.lowerBound))–\(Int($0.upperBound))" },
                                 fill: (today.effortScore ?? 0) / 21,
                                 band: target.map { ($0.lowerBound / 21)...($0.upperBound / 21) }, first: true)
                    }
                    GaugeRow(name: "Stress", value: Format.one(stress), unit: "of 3",
                             sub: stress.map { stressWord($0) } ?? "needs still minutes",
                             fill: (stress ?? 0) / 3, ticks: [1.0 / 3, 2.0 / 3])
                    MetricRow(name: "HRV so far today", value: Format.int(dayHRV?.value), unit: "ms",
                              sub: dayHRV == nil ? "needs a few calm minutes" : "average of today's calm minutes",
                              tappable: false)
                }
                .buttonStyle(.plain)

                SectionBlock(title: "Heart rate") {
                    HeartTodayPanel(minutes: todayMinutes)
                }

                EffortSections(minutes: todayMinutes, maxHR: maxHR)
            }
            .sheet(item: $sleepEntry) { entry in
                SleepTimesSheet(entry: entry)
                    .presentationDetents([.height(500), .large])
                    .presentationBackground(Theme.card)
            }
        }
    }

    /// "Wednesday · +3 vs avg" for a value taken from an earlier day, or just "+3 vs avg" for today's own.
    private func caption(day: DaySummary?, value: Double?, base: Double?, digits: Int, steady: String) -> String? {
        var parts: [String] = []
        if let day {
            parts.append(Calendar.current.isDateInYesterday(day.day) ? "Yesterday" : day.day.formatted(.dateTime.weekday(.wide)))
        }
        if base != nil, value != nil {
            parts.append(Format.signed(value, base, digits: digits).map { "\($0) vs avg" } ?? steady)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Yesterday · +3 vs avg": which full day the HRV is from, and how it compares with the baseline.
    private func hrvCaption(day: DaySummary?, base: Baseline) -> String? {
        guard let day else { return nil }
        let cal = Calendar.current
        let name = cal.isDateInYesterday(day.day) ? "Yesterday" : day.day.formatted(.dateTime.weekday(.wide))
        guard base.hrv != nil else { return name }
        let delta = Format.signed(day.nightRMSSD, base.hrv).map { "\($0) vs avg" } ?? "same as avg"
        return "\(name) · \(delta)"
    }

    private func sentence(today: DaySummary, base: Baseline, nights: Int, target: ClosedRange<Double>?) -> Text {
        var p = Prose()
        guard let readiness = today.readiness else {
            if nights >= 4 {
                p.add("Needs a full recorded day of HRV to work out today.")
            } else {
                p.add("Starts after 4 nights · ")
                p.figure("\(nights) of 4")
                p.add(" so far.")
            }
            return p.text
        }
        if let h = today.nightRMSSD, let b = base.hrv {
            let d = h - b
            p.add("Your HRV is ")
            if abs(d) < 2 { p.figure("right at") } else { p.figure("\(Int(abs(d).rounded())) ms \(d > 0 ? "above" : "below")") }
            p.add(" your average")
            if let s = today.sleepMinutes { p.add(" and you slept "); p.figure(Format.hours(s)) }
            p.add(". ")
        } else if let s = today.sleepMinutes {
            p.add("You slept "); p.figure(Format.hours(s)); p.add(". ")
        }
        switch readiness {
        case 67...: p.add("You're well recovered; a hard day is fine.")
        case 34..<67: p.add("A normal training day is fine.")
        default: p.add("Your body is still recovering, so take it easy.")
        }
        if let target {
            p.add(" Aim for effort "); p.figure("\(Int(target.lowerBound))–\(Int(target.upperBound))"); p.add(".")
        }
        return p.text
    }

    private func stressWord(_ s: Double) -> String {
        switch s {
        case ..<1: "low"
        case ..<2: "medium"
        default: "high"
        }
    }
}

/// Live heart rate and strap battery, quietly beside the title. Tapping opens Band.
private struct StatusCluster: View {
    @Environment(BandManager.self) private var band
    @AppStorage(RootTab.key) private var tab = RootTab.today.rawValue

    var body: some View {
        let live = band.status == .streaming
        Button { tab = RootTab.band.rawValue } label: {
            HStack(spacing: 14) {
                if live {
                    HStack(spacing: 6) {
                        LiveDot()
                        Text(band.heartRate.map(String.init) ?? "—").foregroundStyle(Color.primary)
                            .contentTransition(.numericText())
                        Text("bpm").foregroundStyle(Theme.text2).fontWeight(.regular)
                    }
                    if let pct = band.batteryPercent {
                        HStack(spacing: 5) {
                            Image(systemName: band.isCharging ? "battery.100percent.bolt" : "battery.50percent")
                                .foregroundStyle(pct < 20 ? Theme.warning : Theme.text2)
                            Text("\(Int(pct.rounded()))%").foregroundStyle(Color.primary)
                        }
                    }
                } else {
                    Text("Not connected").foregroundStyle(Theme.text2)
                }
            }
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(live ? "Live heart rate \(band.heartRate ?? 0), battery \(Int((band.batteryPercent ?? 0).rounded())) percent. Opens Band." : "Strap not connected. Opens Band.")
    }
}

private struct LiveDot: View {
    @State private var on = false
    var body: some View {
        Circle().fill(Theme.accent).frame(width: 7, height: 7)
            .opacity(on ? 1 : 0.35)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
            .accessibilityHidden(true)
    }
}

/// Today's heart rate. Gaps are times the strap wasn't connected.
private struct HeartTodayPanel: View {
    @Environment(BandManager.self) private var band
    let minutes: [MinuteSample]
    /// The minute under the finger while scrubbing; nil (no dot) otherwise.
    @State private var selected: MinuteSample?

    /// Splits the day into connected runs so gaps show as gaps, not straight lines.
    private var segments: [(id: Int, m: MinuteSample)] {
        var id = 0
        var last: Date?
        return minutes.map { m in
            if let last, m.start.timeIntervalSince(last) > 180 { id += 1 }
            last = m.start
            return (id, m)
        }
    }

    var body: some View {
        let low = minutes.map(\.minHR).filter { $0 > 0 }.min()
        let high = minutes.map(\.maxHR).max()
        let start = Calendar.current.startOfDay(for: .now)
        let end = start.addingTimeInterval(24 * 3600)

        ChartPanel(caption: band.status == .streaming ? "Live" : "Today",
                   detail: selected.map { "\(Int($0.avgHR.rounded())) bpm · \(Format.time($0.start))" }
                       ?? low.flatMap { l in high.map { "\(l) – \($0) bpm" } }) {
            if minutes.count < 2 {
                Text("Nothing recorded yet today.")
                    .font(.subheadline).foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart {
                    ForEach(segments, id: \.m.start) { item in
                        AreaMark(x: .value("Time", item.m.start), yStart: .value("Base", Double((low ?? 40) - 5)),
                                 yEnd: .value("BPM", item.m.avgHR), series: .value("Run", item.id))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color.white.opacity(0.04))
                        LineMark(x: .value("Time", item.m.start), y: .value("BPM", item.m.avgHR), series: .value("Run", item.id))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(selected == nil ? Theme.line : Theme.chartDull)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    if let s = selected {
                        // The stretch around the finger stays bright.
                        ForEach(segments.filter { abs($0.m.start.timeIntervalSince(s.start)) <= 45 * 60 }, id: \.m.start) { item in
                            LineMark(x: .value("Time", item.m.start), y: .value("BPM", item.m.avgHR), series: .value("Run", item.id + 1000))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(Color.white)
                                .lineStyle(StrokeStyle(lineWidth: 2.4))
                        }
                    }
                    if let s = selected {
                        RuleMark(x: .value("Time", s.start))
                            .foregroundStyle(Theme.accent.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(x: .value("Time", s.start), y: .value("BPM", s.avgHR))
                            .foregroundStyle(Theme.accent)
                            .symbolSize(90)
                    }
                }
                .chartScrub({ date in
                    guard let hit = minutes.min(by: { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }),
                          abs(hit.start.timeIntervalSince(date)) < 5 * 60 else { return }
                    if selected?.start != hit.start { selected = hit }
                }, end: { selected = nil })
                .sensoryFeedback(.selection, trigger: selected?.start)
                .chartXScale(domain: start...end)
                .chartYScale(domain: Double((low ?? 40) - 5)...Double((high ?? 180) + 5))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Theme.text3)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel().foregroundStyle(Theme.text3)
                    }
                }
                .frame(height: 130)
            }
        }
    }
}
