import Charts
import SwiftData
import SwiftUI

/// Last night in full: time asleep against need, stages, timing, overnight vitals and the week.
/// Opened from the sleep card on Today.
struct SleepPage: View {
    @Query private var minutes: [MinuteSample]
    @Query(sort: \DaySummary.day) private var days: [DaySummary]
    @AppStorage(Settings.sleepNeedKey) private var baselineNeed = 8 * 60
    @AppStorage(Settings.sleepOverrideRevisionKey) private var overrideRevision = 0
    @State private var sleepEntry: SleepEntry?

    init() {
        let from = Calendar.current.startOfDay(for: .now).addingTimeInterval(-6 * 3600)
        _minutes = Query(filter: #Predicate<MinuteSample> { $0.start >= from }, sort: \MinuteSample.start)
    }

    var body: some View {
        let _ = overrideRevision // redraw when sleep or nap times change
        let todayStart = Calendar.current.startOfDay(for: .now)
        let previous = days.filter { $0.day < todayStart }
        let sleep = Analysis.sleep(endingOn: .now, minutes: minutes, usualHR: Analysis.usualSleepHR(previous))
        let need = Analysis.sleepNeed(baseline: baselineNeed, previous: previous.last)
        let base = Baseline(previous)
        let recent = Array(previous.suffix(6))

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(sleep.map { $0.start.formatted(.dateTime.weekday(.wide)) + " night" } ?? "Last night")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
                Text("Sleep").font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                    .accessibilityAddTraits(.isHeader)

                if let sleep {
                    let performance = min(100, Int((Double(sleep.asleepMinutes) / Double(max(need.total, 1)) * 100).rounded()))
                    let consistency = Analysis.consistency(start: sleep.start, end: sleep.end, previous: previous)

                    AsleepHero(minutes: sleep.asleepMinutes, sentence: sentence(performance: performance, need: need.total))
                    NeedBar(slept: sleep.asleepMinutes, need: need).padding(.top, 20)

                    SectionBlock(title: "Stages") { StagesBlock(sleep: sleep) }

                    StatGrid(items: [
                        ("Bedtime", Format.time(sleep.start)),
                        ("Woke", Format.time(sleep.end)),
                        ("In bed", Format.hours(sleep.inBedMinutes)),
                        ("Efficiency", "\(sleep.efficiency)%"),
                        ("Consistency", consistency.map { "\($0)%" } ?? "—"),
                        ("Wake-ups", "\(sleep.disturbances)"),
                    ])
                    .padding(.top, 30)

                    SectionBlock(title: "Overnight") {
                        NavigationLink(value: Metric.hrv) {
                            MetricRow(name: "HRV", value: Format.int(sleep.hrv), unit: "ms",
                                      sub: Format.signed(sleep.hrv, base.hrv).map { "\($0) vs avg" },
                                      spark: spark(recent.map(\.nightRMSSD), sleep.hrv), first: true)
                        }
                        NavigationLink(value: Metric.restingHR) {
                            MetricRow(name: "Resting heart rate", value: Format.int(sleep.restingHR), unit: "bpm",
                                      sub: "average while asleep",
                                      spark: spark(recent.map(\.restingHR), sleep.restingHR))
                        }
                        NavigationLink(value: Metric.respiratory) {
                            MetricRow(name: "Respiratory rate", value: Format.one(sleep.respiratoryRate), unit: "rpm",
                                      sub: Format.signed(sleep.respiratoryRate, base.respiratoryRate, digits: 1).map { "\($0) vs avg" },
                                      spark: spark(recent.map(\.respiratoryRate), sleep.respiratoryRate))
                        }
                    }
                    .buttonStyle(.plain)

                    SectionBlock(title: "Heart rate") { OvernightHeartPanel(sleep: sleep) }

                    SectionBlock(title: "Last 7 nights") {
                        NavigationLink(value: Metric.sleep) {
                            NightsChart(nights: recent.map { ($0.day, $0.sleepMinutes) } + [(todayStart, sleep.asleepMinutes)],
                                        need: need.total)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Hero(label: "Time asleep", value: "—", sentence: Text("No sleep recorded last night."))
                }

                NapsSection(naps: Settings.naps(lastDays: 14), possible: []) { sleepEntry = $0 }

                AlarmSection()

                HelpLink(title: "About sleep", focus: Metric.sleep.rawValue).padding(.top, 26)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .sheet(item: $sleepEntry) { entry in
            SleepTimesSheet(entry: entry)
                .presentationDetents([.height(500), .large])
                .presentationBackground(Theme.card)
        }
    }

    private func spark(_ values: [Double?], _ now: Double?) -> [Double] { (values + [now]).compactMap { $0 } }

    private func sentence(performance: Int, need: Int) -> Text {
        var p = Prose()
        p.figure("\(performance)%"); p.add(" of the "); p.figure(Format.hours(need)); p.add(" you needed.")
        return p.text
    }
}

/// The sleep entry on Today: time asleep, share of need, times and a strip of the night.
struct SleepCard: View {
    let sleep: Analysis.Sleep?
    let need: Int
    let week: [(Date, Int?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sleep").font(.body)
                    if let sleep {
                        Text("\(min(100, Int((Double(sleep.asleepMinutes) / Double(max(need, 1)) * 100).rounded())))% of need · \(Format.time(sleep.start))–\(Format.time(sleep.end))")
                            .font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                    } else {
                        Text("not recorded").font(.footnote).foregroundStyle(Theme.text2)
                    }
                }
                Spacer(minLength: 8)
                if let sleep {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(sleep.asleepMinutes / 60)").font(.system(size: 28, weight: .light))
                        Text("h").font(.subheadline).foregroundStyle(Theme.text2).padding(.trailing, 4)
                        Text(String(format: "%02d", sleep.asleepMinutes % 60)).font(.system(size: 28, weight: .light))
                    }
                    .monospacedDigit()
                } else {
                    Text("—").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.text2)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                    .padding(.leading, 6)
            }
            if let sleep { StageStrip(runs: Stage.runs(sleep)).frame(height: 8) }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Slept against need, with what the need is made of.
private struct NeedBar: View {
    let slept: Int
    let need: Analysis.SleepNeed

    var body: some View {
        let top = Double(max(slept, need.total)) * 1.04
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(Theme.accent).frame(width: g.size.width * Double(slept) / top)
                    Capsule().fill(Color.white).frame(width: 3, height: 16)
                        .offset(x: g.size.width * Double(need.total) / top - 1.5)
                }
                .frame(height: 8)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 16)
            HStack {
                Text("Need \(Format.hours(need.total))").foregroundStyle(Color.primary)
                Spacer()
                Text(parts).foregroundStyle(Theme.text2)
            }
            .font(.footnote).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var parts: String {
        var out = ["\(Format.hours(need.baseline)) base"]
        if need.debt > 0 { out.append("+\(need.debt) m debt") }
        if need.effort > 0 { out.append("+\(need.effort) m hard day") }
        return out.joined(separator: " · ")
    }
}

/// Six small figures in a 3 × 2 grid.
private struct StatGrid: View {
    let items: [(String, String)]

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                if i > 0 { Hairline() }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(row, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.1).font(.system(size: 22, weight: .regular)).tracking(-0.3).monospacedDigit()
                            Text(item.0).font(.footnote).foregroundStyle(Theme.text2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 14)
            }
        }
    }
}

/// Hours asleep per night with the need as a dashed line; tonight in teal.
private struct NightsChart: View {
    let nights: [(Date, Int?)]
    let need: Int
    @State private var selection: Date?

    private var picked: (Date, Int)? {
        guard let selection else { return nil }
        return nights.compactMap { n in n.1.map { (n.0, $0) } }
            .min { abs($0.0.timeIntervalSince(selection)) < abs($1.0.timeIntervalSince(selection)) }
    }

    var body: some View {
        let values = nights.compactMap(\.1)
        let avg = values.isEmpty ? nil : values.reduce(0, +) / values.count
        let picked = picked
        ChartPanel(caption: "Hours asleep",
                   detail: picked.map { "\($0.0.formatted(.dateTime.weekday(.abbreviated).day())) · \(Format.hours($0.1))" }
                       ?? avg.map { "avg \(Format.hours($0))" }) {
            Chart {
                ForEach(Array(nights.enumerated()), id: \.offset) { i, n in
                    if let m = n.1 {
                        BarMark(x: .value("Night", n.0, unit: .day), y: .value("Hours", Double(m) / 60), width: .ratio(0.45))
                            .foregroundStyle(picked == nil
                                ? (i == nights.count - 1 ? Theme.accent : Theme.chartIdle)
                                : (Calendar.current.isDate(n.0, inSameDayAs: picked!.0) ? Theme.accent : Theme.mute))
                            .clipShape(Capsule())
                    }
                }
                RuleMark(y: .value("Need", Double(need) / 60))
                    .foregroundStyle(Theme.text3)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .chartXSelection(value: $selection)
            .sensoryFeedback(.selection, trigger: picked?.0)
            .chartYScale(domain: 0...max(Double(need) / 60 + 1, Double(values.max() ?? 0) / 60 + 0.5))
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow)).foregroundStyle(Theme.text3)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel().foregroundStyle(Theme.text3)
                }
            }
            .frame(height: 110)
        }
    }
}

/// "7 h 36 m" with the units set small beside large light numbers.
private struct AsleepHero: View {
    let minutes: Int
    let sentence: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Time asleep").font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                big("\(minutes / 60)"); small("h").padding(.leading, 6).padding(.trailing, 10)
                big("\(minutes % 60)"); small("m").padding(.leading, 6)
            }
            .padding(.top, -6)
            .padding(.bottom, -10)
            sentence
                .font(.system(size: 19)).foregroundStyle(Theme.text2).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        .padding(.top, 22)
        .accessibilityElement(children: .combine)
    }

    private func big(_ s: String) -> some View {
        Text(s).font(.system(size: 104, weight: .light)).tracking(-5).monospacedDigit()
    }
    private func small(_ s: String) -> some View {
        Text(s).font(.system(size: 28)).foregroundStyle(Theme.text2)
    }
}

/// Sleep stages, the one place that uses its own colours so the bands are easy to tell apart.
enum Stage: String, CaseIterable, Identifiable {
    case awake = "Awake", restless = "Restless", still = "Still", noData = "No data"
    var id: String { rawValue }

    var color: Color {
        switch self {
        case .still: Theme.accent                                   // teal
        case .restless: Color(red: 0.55, green: 0.61, blue: 1.0)    // periwinkle
        case .awake: Color(red: 0.96, green: 0.65, blue: 0.14)      // amber
        case .noData: Color(white: 0.32)
        }
    }

    typealias Run = (start: Date, end: Date, stage: Stage)

    /// Runs of the same stage, so charts draw a few dozen bars instead of one per minute.
    static func runs(_ sleep: Analysis.Sleep) -> [Run] {
        var out: [Run] = []
        for item in sleep.timeline {
            let st = Stage(item.state)
            if let last = out.last, last.stage == st, last.end == item.date {
                out[out.count - 1].end = item.date.addingTimeInterval(60)
            } else {
                out.append((item.date, item.date.addingTimeInterval(60), st))
            }
        }
        return out
    }

    init(_ s: Analysis.MinuteState?) {
        switch s {
        case .still: self = .still
        case .restless: self = .restless
        case .awake: self = .awake
        case nil: self = .noData
        }
    }
}

/// The night as one thin bar of stage colours.
struct StageStrip: View {
    let runs: [Stage.Run]
    var body: some View {
        GeometryReader { g in
            let total = runs.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
            HStack(spacing: 0) {
                ForEach(Array(runs.enumerated()), id: \.offset) { _, r in
                    Rectangle().fill(r.stage.color)
                        .frame(width: total > 0 ? g.size.width * r.end.timeIntervalSince(r.start) / total : 0)
                }
            }
        }
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// Stages as lanes (awake on top, still at the bottom) with totals under. Tap a stage to pick it out.
private struct StagesBlock: View {
    let sleep: Analysis.Sleep
    @State private var selected: Stage?

    private let lanes: [Stage] = [.awake, .restless, .still]

    var body: some View {
        let runs = Stage.runs(sleep)
        let shown: [Stage] = [.still, .restless, .awake] + (runs.contains { $0.stage == .noData } ? [.noData] : [])

        VStack(alignment: .leading, spacing: 18) {
            Chart(runs.filter { $0.stage != .noData }, id: \.start) { r in
                RectangleMark(xStart: .value("Start", r.start), xEnd: .value("End", r.end),
                              y: .value("Stage", r.stage.rawValue), height: .ratio(0.62))
                    .foregroundStyle(selected == nil || selected == r.stage ? r.stage.color : Theme.mute.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            .chartYScale(domain: lanes.map(\.rawValue))
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel().foregroundStyle(Theme.text3)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Theme.text3)
                }
            }
            .chartScrub({ date in
                // Touching a stretch lights up every stretch of that stage; the rest dim.
                if let hit = runs.first(where: { $0.start <= date && date < $0.end }), hit.stage != .noData, selected != hit.stage {
                    selected = hit.stage
                }
            }, end: { selected = nil })
            .frame(height: 120)

            HStack(alignment: .top, spacing: 0) {
                ForEach(shown) { legend($0, runs).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .padding(.top, 12)
        .themedAnimation(selected)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sleep stages: \(Int((sleep.stillPercent * 100).rounded())) percent still, \(sleep.disturbances) disturbances")
    }

    private func legend(_ st: Stage, _ runs: [Stage.Run]) -> some View {
        let stretches = runs.filter { $0.stage == st }
        let mins = stretches.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
        let share = sleep.inBedMinutes > 0 ? Int((Double(mins) / Double(sleep.inBedMinutes) * 100).rounded()) : 0
        let isOn = selected == st
        return Button {
            selected = isOn ? nil : st
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(st.color).frame(width: 8, height: 8)
                    Text(st.rawValue).font(.footnote).foregroundStyle(Theme.text2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(Analysis.clock(mins)).font(.system(size: 20, weight: .medium)).tracking(-0.3).monospacedDigit()
                    Text("\(share)%").font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                }
            }
            .opacity(selected == nil || isOn ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(st.rawValue), \(Analysis.clock(mins)), \(share) percent")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct OvernightHeartPanel: View {
    let sleep: Analysis.Sleep
    @State private var selected: (date: Date, bpm: Double)?

    var body: some View {
        ChartPanel(caption: "Asleep",
                   detail: selected.map { "\(Int($0.bpm.rounded())) bpm · \(Format.time($0.date))" }
                       ?? sleep.restingHR.map { "avg \(Int($0.rounded())) bpm" }) {
            Chart {
                ForEach(sleep.heart, id: \.date) { p in
                    LineMark(x: .value("Time", p.date), y: .value("BPM", p.bpm))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(selected == nil ? Theme.line : Theme.chartDull)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let s = selected {
                    ForEach(sleep.heart.filter { abs($0.date.timeIntervalSince(s.date)) <= 30 * 60 }, id: \.date) { p in
                        LineMark(x: .value("Time", p.date), y: .value("BPM", p.bpm), series: .value("S", "hi"))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color.white)
                            .lineStyle(StrokeStyle(lineWidth: 2.4))
                    }
                    RuleMark(x: .value("Time", s.date))
                        .foregroundStyle(Theme.accent.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", s.date), y: .value("BPM", s.bpm))
                        .foregroundStyle(Theme.accent).symbolSize(90)
                }
                if let avg = sleep.restingHR {
                    RuleMark(y: .value("Average", avg))
                        .foregroundStyle(Theme.accent.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartYScale(domain: (sleep.heart.map(\.bpm).min() ?? 40) - 3...(sleep.heart.map(\.bpm).max() ?? 80) + 3)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Theme.text3)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel().foregroundStyle(Theme.text3)
                }
            }
            .chartScrub({ date in
                guard let hit = sleep.heart.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else { return }
                if selected?.date != hit.date { selected = hit }
            }, end: { selected = nil })
            .sensoryFeedback(.selection, trigger: selected?.date)
            .frame(height: 100)
        }
    }
}

/// The strap's own vibration alarm: it fires even if the phone is asleep or out of range.
private struct AlarmSection: View {
    @Environment(BandManager.self) private var band
    @AppStorage(Settings.alarmOnKey) private var alarmOn = false
    @AppStorage(Settings.alarmMinutesKey) private var alarmMinutes = 7 * 60

    private var time: Binding<Date> {
        Binding {
            Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(alarmMinutes * 60))
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            alarmMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
            if alarmOn { Task { await band.setAlarm(minutes: alarmMinutes) } }
        }
    }

    var body: some View {
        SectionBlock(title: "Wake alarm") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if alarmOn {
                        DatePicker("Wake at", selection: time, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    } else {
                        Text("Off").font(.system(size: 17, weight: .medium))
                    }
                    Text(status).font(.footnote).foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Wake alarm", isOn: Binding(get: { alarmOn }, set: { on in
                    Task { on ? await band.setAlarm(minutes: alarmMinutes) : await band.clearAlarm() }
                    alarmOn = on
                }))
                .labelsHidden()
                .tint(Theme.accent)
            }
            .frame(minHeight: 62)
            if let error = band.alarmError {
                Text(error).font(.footnote).foregroundStyle(Theme.warning)
            }
            if band.alarmFiredAt != nil {
                PrimaryButton(title: "Stop vibration") { Task { await band.stopVibration() } }
                    .padding(.top, 8)
            }
        }
        .themedAnimation(alarmOn)
    }

    private var status: String {
        if let date = band.alarmDate { return "Set for \(Format.time(date))" }
        if alarmOn { return band.status == .streaming ? "Setting…" : "Sets when the strap connects" }
        return "Vibrates the strap"
    }
}
