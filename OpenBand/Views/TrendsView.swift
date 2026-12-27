import Charts
import SwiftData
import SwiftUI

/// One chart with a metric menu, the chosen metric's average up top, and the other metrics below.
struct TrendsView: View {
    @Query(sort: \DaySummary.day) private var days: [DaySummary]
    @Query private var workouts: [ImportedWorkout]
    @State private var range: TrendRange = .month
    @State private var metric: Metric = .readiness

    private func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }

    /// The same metric over the `range` days before the current window, for the comparison sentence.
    private func previousWindow(_ m: Metric) -> [Double] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let end = cal.date(byAdding: .day, value: -range.rawValue, to: today)!
        let start = cal.date(byAdding: .day, value: -2 * range.rawValue, to: today)!
        return days.filter { $0.day >= start && $0.day < end }.compactMap(m.value)
    }

    var body: some View {
        let points = trendPoints(metric, days: days, range: range)
        let avg = mean(points.map(\.1))

        TabRoot {
            Page(title: "Trends", subtitle: range == .year ? "Last year" : "Last \(range.rawValue) days") {
                Menu {
                    Picker("Metric", selection: $metric.animation(Theme.spring)) {
                        ForEach(Metric.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(metric.short)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Theme.fill2, in: Capsule())
                }
                .sensoryFeedback(.selection, trigger: metric)
            } content: {
                RangePicker(range: $range).padding(.top, 22)

                Hero(label: "\(metric.title) · \(range == .year ? "1-year" : "\(range.rawValue)-day") average",
                     value: avg.map { metric.format($0) } ?? "—",
                     unit: avg == nil ? nil : (metric.unit.isEmpty ? nil : metric.unit),
                     sentence: sentence(avg: avg, count: points.count))
                    .padding(.top, -4)

                TrendChart(metric: metric, points: points, range: range)
                    .padding(.top, 8)

                SectionBlock(title: "Other metrics") {
                    let others = Metric.allCases.filter { $0 != metric }
                    ForEach(Array(others.enumerated()), id: \.element) { i, m in
                        let pts = trendPoints(m, days: days, range: range)
                        let a = mean(pts.map(\.1))
                        Button { withAnimation(Theme.spring) { metric = m } } label: {
                            MetricRow(name: m.title, value: a.map { m.format($0) } ?? "—",
                                      unit: m.unit.isEmpty || a == nil ? nil : m.unit,
                                      sub: change(m, a),
                                      spark: weekly(pts.map(\.1)), first: i == 0)
                        }
                        .buttonStyle(.plain)
                    }
                    NavigationLink { WorkoutsPage() } label: {
                        let since = Calendar.current.date(byAdding: .day, value: -range.rawValue, to: .now)!
                        MetricRow(name: "Workouts", value: "\(workouts.filter { $0.start >= since }.count)",
                                  sub: workouts.isEmpty ? "import from WHOOP in Band" : "\(workouts.count) in total")
                    }
                    .buttonStyle(.plain)
                }

            }
        }
    }

    /// "4 ms higher than the 30 days before."
    private func sentence(avg: Double?, count: Int) -> Text? {
        var p = Prose()
        guard let avg else {
            p.add("No \(metric.title.lowercased()) recorded in the last \(range.rawValue) days yet.")
            return p.text
        }
        let prev = previousWindow(metric)
        if let before = mean(prev), prev.count >= 3 {
            let d = avg - before
            if abs(d) < metric.noise {
                p.add("About the same as the \(range.rawValue) days before.")
            } else {
                let word = metric == .sleep ? (d > 0 ? "more" : "less") : (d > 0 ? "higher" : "lower")
                p.figure("\(metric.amount(d)) \(word)"); p.add(" than the \(range.rawValue) days before.")
            }
        } else {
            p.add("From "); p.figure("\(count) days"); p.add(" with data.")
        }
        return p.text
    }

    /// "+3 vs previous 30 days"
    private func change(_ m: Metric, _ a: Double?) -> String? {
        let prev = previousWindow(m)
        guard let a, prev.count >= 3, let before = mean(prev) else { return nil }
        if abs(a - before) < m.noise { return "steady" }
        return "\(a > before ? "+" : "−")\(m.amount(a - before)) vs before"
    }

    /// Up to 7 points so long ranges still read as a small line.
    private func weekly(_ xs: [Double]) -> [Double] {
        guard xs.count > 7 else { return xs }
        let size = Int((Double(xs.count) / 7).rounded(.up))
        return stride(from: 0, to: xs.count, by: size).map { i in
            let chunk = xs[i..<min(i + size, xs.count)]
            return chunk.reduce(0, +) / Double(chunk.count)
        }
    }
}
