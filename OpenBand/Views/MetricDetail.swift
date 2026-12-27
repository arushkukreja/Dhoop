import Charts
import SwiftData
import SwiftUI

/// A daily number that can be charted over time and opened from a row.
enum Metric: String, CaseIterable, Identifiable, Hashable {
    case readiness, hrv, restingHR, sleep, effort, respiratory
    var id: String { rawValue }

    var title: String {
        switch self {
        case .readiness: "Readiness"
        case .hrv: "HRV"
        case .restingHR: "Resting heart rate"
        case .sleep: "Sleep"
        case .effort: "Effort"
        case .respiratory: "Respiratory rate"
        }
    }

    /// Short name for the picker chips.
    var short: String {
        switch self {
        case .restingHR: "Resting HR"
        case .respiratory: "Breathing"
        default: title
        }
    }

    var unit: String {
        switch self {
        case .readiness: "%"
        case .hrv: "ms"
        case .restingHR: "bpm"
        case .respiratory: "rpm"
        case .sleep, .effort: ""
        }
    }

    var bars: Bool { self == .readiness || self == .sleep || self == .effort }

    /// Sleep is charted in hours.
    func value(_ d: DaySummary) -> Double? {
        switch self {
        case .readiness: d.readiness.map(Double.init)
        case .hrv: d.nightRMSSD
        case .restingHR: d.restingHR
        case .sleep: d.sleepMinutes.map { Double($0) / 60 }
        case .effort: d.effortScore
        case .respiratory: d.respiratoryRate
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .sleep: Analysis.clock(Int((v * 60).rounded()))
        case .effort, .respiratory: String(format: "%.1f", v)
        default: "\(Int(v.rounded()))"
        }
    }

    /// A difference in words-ready form: "8 ms", "12 min", "1.2".
    func amount(_ d: Double) -> String {
        switch self {
        case .sleep: "\(Int((abs(d) * 60).rounded())) min"
        case .effort: String(format: "%.1f", abs(d))
        case .respiratory: String(format: "%.1f rpm", abs(d))
        case .readiness: "\(Int(abs(d).rounded())) points"
        default: "\(Int(abs(d).rounded())) \(unit)"
        }
    }

    /// Below this a change reads as "about the same".
    var noise: Double {
        switch self {
        case .readiness: 2
        case .hrv: 2
        case .restingHR: 1
        case .sleep: 0.15
        case .effort: 0.5
        case .respiratory: 0.2
        }
    }
}

enum TrendRange: Int, CaseIterable, Identifiable {
    case week = 7, month = 30, quarter = 90, year = 365
    var id: Int { rawValue }
    var label: String { self == .year ? "1 year" : "\(rawValue) days" }
}

/// Points for a metric over the last `range` days, oldest first.
func trendPoints(_ metric: Metric, days: [DaySummary], range: TrendRange, extra: DaySummary? = nil) -> [(Date, Double)] {
    let since = Calendar.current.date(byAdding: .day, value: -range.rawValue, to: Calendar.current.startOfDay(for: .now))!
    var all = days.filter { $0.day >= since }
    if let extra, !all.contains(where: { Calendar.current.isDate($0.day, inSameDayAs: extra.day) }) { all.append(extra) }
    let daily = all.sorted { $0.day < $1.day }.compactMap { d in metric.value(d).map { (d.day, $0) } }
    guard range == .year else { return daily }
    // A year of daily bars is unreadable on a phone; show weekly averages instead.
    let cal = Calendar.current
    var weeks: [Date: [Double]] = [:]
    for (day, v) in daily {
        let start = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? day
        weeks[start, default: []].append(v)
    }
    return weeks.keys.sorted().map { k in (k, weeks[k]!.reduce(0, +) / Double(weeks[k]!.count)) }
}

// MARK: - Chart

/// One metric over time. Drag or tap to read any day; the chosen day shows above the chart.
/// Lines get a shaded normal range (average ± one standard deviation) and a dashed average.
struct TrendChart: View {
    let metric: Metric
    let points: [(Date, Double)]
    let range: TrendRange
    var height: CGFloat = 150
    @State private var rawSelection: Date?

    private var picked: (Date, Double)? {
        guard let raw = rawSelection else { return nil }
        return points.min { abs($0.0.timeIntervalSince(raw)) < abs($1.0.timeIntervalSince(raw)) }
    }

    /// The 1-year range shows weekly averages; every other range shows single days.
    private var weekly: Bool { range == .year }

    /// The whole range, so days without data keep their place.
    private var xDomain: ClosedRange<Date> {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let start = cal.date(byAdding: .day, value: -range.rawValue, to: today)!
        let end = cal.date(byAdding: .day, value: 1, to: today)!
        return min(start, points.first?.0 ?? start)...end
    }

    /// Points numbered by unbroken stretch: a line isn't drawn across more than two missing days (or weeks).
    private var runs: [(run: Int, date: Date, value: Double, alone: Bool)] {
        let limit = Double(weekly ? 21 : 3) * 86_400 + 7200 // two hours spare for clock changes
        var ids: [Int] = []
        for i in points.indices {
            ids.append(i == 0 ? 0 : ids[i - 1] + (points[i].0.timeIntervalSince(points[i - 1].0) > limit ? 1 : 0))
        }
        let sizes = Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +)
        return points.indices.map { (ids[$0], points[$0].0, points[$0].1, sizes[ids[$0]] == 1) }
    }

    var body: some View {
        let runs = runs
        let values = points.map(\.1)
        let avg = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        let sd = values.count > 2 ? (values.map { ($0 - avg!) * ($0 - avg!) }.reduce(0, +) / Double(values.count - 1)).squareRoot() : 0
        let lo = min(values.min() ?? 0, (avg ?? 0) - sd)
        let hi = max(values.max() ?? 1, (avg ?? 0) + sd)
        let pad = max((hi - lo) * 0.15, metric.noise)
        let picked = picked
        let shown = picked ?? points.last

        ChartPanel(caption: shown.map { (picked == nil ? "Latest · " : "") + $0.0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? "No data yet",
                   detail: nil) {
            if let shown {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ValueText(value: metric.format(shown.1), unit: metric.unit, size: 20)
                    if let s = Format.signed(shown.1, avg, digits: metric == .effort || metric == .respiratory ? 1 : 0), metric != .sleep {
                        Text("\(s) vs avg").font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                    }
                    Spacer()
                }
                .padding(.top, -6)
            }
            if points.count < 2 {
                Text("Needs a few days of data.")
                    .font(.subheadline).foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                Chart {
                    if !metric.bars, sd > 0, let avg, let first = points.first?.0, let last = points.last?.0 {
                        RectangleMark(xStart: .value("From", first), xEnd: .value("To", last),
                                      yStart: .value("Low", avg - sd), yEnd: .value("High", avg + sd))
                            .foregroundStyle(Color.white.opacity(0.05))
                    }
                    if let avg {
                        RuleMark(y: .value("Average", avg))
                            .foregroundStyle(Theme.text2)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    ForEach(runs, id: \.date) { p in
                        let isPicked = picked?.0 == p.date
                        let isLast = p.date == points.last?.0
                        if metric.bars {
                            BarMark(x: .value("Day", p.date, unit: weekly ? .weekOfYear : .day), y: .value(metric.title, p.value))
                                .foregroundStyle(picked == nil ? (isLast ? Theme.accent : Theme.chartIdle) : (isPicked ? Theme.accent : Theme.mute))
                                .cornerRadius(2)
                        } else {
                            LineMark(x: .value("Day", p.date), y: .value(metric.title, p.value), series: .value("S", "run\(p.run)"))
                                .interpolationMethod(.linear)
                                .foregroundStyle(picked == nil ? Theme.line : Theme.chartDull)
                                .lineStyle(StrokeStyle(lineWidth: 1.6))
                            if isPicked || (picked == nil && isLast) {
                                PointMark(x: .value("Day", p.date), y: .value(metric.title, p.value))
                                    .foregroundStyle(Theme.accent)
                                    .symbolSize(60)
                            } else if p.alone {
                                // A single day with nothing either side has no line to show it.
                                PointMark(x: .value("Day", p.date), y: .value(metric.title, p.value))
                                    .foregroundStyle(picked == nil ? Theme.line : Theme.chartDull)
                                    .symbolSize(14)
                            }
                        }
                    }
                    if let picked, !metric.bars, let pi = runs.firstIndex(where: { $0.date == picked.0 }) {
                        ForEach(runs[max(0, pi - 3)...min(runs.count - 1, pi + 3)].filter { $0.run == runs[pi].run }, id: \.date) { p in
                            LineMark(x: .value("Day", p.date), y: .value(metric.title, p.value), series: .value("S", "hi"))
                                .interpolationMethod(.linear)
                                .foregroundStyle(Color.white)
                                .lineStyle(StrokeStyle(lineWidth: 2.4))
                        }
                    }
                    if let picked, !metric.bars {
                        RuleMark(x: .value("Day", picked.0))
                            .foregroundStyle(Theme.accent.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXSelection(value: $rawSelection)
                .chartXScale(domain: xDomain)
                .chartYScale(domain: metric.bars ? 0...(hi + pad) : (lo - pad)...(hi + pad))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel().foregroundStyle(Theme.text3)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day(), collisionResolution: .greedy).foregroundStyle(Theme.text3)
                    }
                }
                .frame(height: height)
            }
        }
        .sensoryFeedback(.selection, trigger: picked?.0)
    }
}

struct RangePicker: View {
    @Binding var range: TrendRange
    var body: some View {
        Picker("Range", selection: $range.animation(Theme.spring)) {
            ForEach(TrendRange.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - Detail page

/// What a row opens: the latest value and its history. Explanations live in the FAQ.
struct MetricDetail: View {
    let metric: Metric
    @Query(sort: \DaySummary.day) private var days: [DaySummary]
    @State private var range: TrendRange = .month

    var body: some View {
        let points = trendPoints(metric, days: days, range: range)
        let baseline = trendPoints(metric, days: days, range: .month).map(\.1)
        let avg = baseline.isEmpty ? nil : baseline.reduce(0, +) / Double(baseline.count)
        let latest = points.last

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(metric.title)
                    .font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(latest.map { metric.format($0.1) } ?? "—")
                        .font(.system(size: 76, weight: .light)).tracking(-3).monospacedDigit()
                    Text(metric.unit).font(.title2).foregroundStyle(Theme.text2)
                }
                .padding(.top, 10)
                if let latest {
                    line(latest, avg).font(.subheadline).foregroundStyle(Theme.text2).padding(.top, 4)
                }
                // The newest recorded day may have no reading for this metric; say so instead of silently showing an old one.
                if let newest = days.last?.day, latest == nil || newest > latest!.0 {
                    Text("No reading for \(newest.formatted(.dateTime.month(.abbreviated).day()))" + (latest.map { " · showing \($0.0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""))
                        .font(.footnote).foregroundStyle(Theme.text3).padding(.top, 2)
                }

                RangePicker(range: $range).padding(.top, 22)
                TrendChart(metric: metric, points: points, range: range, height: 160)

                HelpLink(title: "About \(metric == .hrv ? "HRV" : metric.title.lowercased())", focus: metric.rawValue)
                    .padding(.top, 22)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
    }

    private func line(_ latest: (Date, Double), _ avg: Double?) -> Text {
        var p = Prose()
        p.add(latest.0.formatted(.dateTime.weekday(.wide)))
        if let avg, metric != .sleep, let s = Format.signed(latest.1, avg, digits: metric == .effort || metric == .respiratory ? 1 : 0) {
            p.add(" · "); p.figure(s); p.add(" vs your 30-day average of \(metric.format(avg))")
        } else if let avg {
            p.add(" · 30-day average "); p.figure(metric.format(avg))
        }
        return p.text
    }
}
