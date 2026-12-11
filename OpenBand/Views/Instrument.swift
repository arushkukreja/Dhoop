import Charts
import SwiftUI

// The "instrument" look: one number leads each screen, everything else is quiet rows on black.
// White and grey carry the text; teal marks only today, live data and the current selection.

extension Theme {
    static let text2 = Color(white: 0.56)          // secondary text
    static let text3 = Color(white: 0.36)          // tertiary text, axis labels
    static let hairline = Color.white.opacity(0.09)
    static let surface = Color(white: 0.067)       // chart panels and grouped lists
    static let fill2 = Color(white: 0.11)          // chips, quiet buttons
    static let line = Color(white: 0.82)           // chart lines
    static let mute = Color(white: 0.23)           // inactive bars
}

// MARK: - Chart interaction

extension Theme {
    /// Chart marks while nobody is touching the chart, and while a different part is being touched.
    static let chartIdle = Color(white: 0.55)
    static let chartDull = Color.white.opacity(0.2)
}

extension View {
    /// Press and drag across a chart to read it. `update` gets the time under the finger; `end` runs on release.
    /// A short hold is needed first, so an ordinary swipe still scrolls the page.
    func chartScrub(_ update: @escaping (Date) -> Void, end: @escaping () -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(
                        LongPressGesture(minimumDuration: 0.12)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                guard case .second(true, let drag?) = value, let frame = proxy.plotFrame,
                                      let date: Date = proxy.value(atX: drag.location.x - geo[frame].origin.x) else { return }
                                update(date)
                            }
                            .onEnded { _ in end() }
                    )
            }
        }
    }
}

// MARK: - Page

/// A tab's root page: small context line, title, optional status on the right, then sections.
struct Page<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        // The title stays put in a glass panel; content scrolls underneath it.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    if let subtitle {
                        Text(subtitle).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
                    }
                    Text(title)
                        .font(.system(size: 34, weight: .semibold))
                        .tracking(-0.9)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 8)
                trailing.padding(.bottom, 7)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassPanel(cornerRadius: 28)
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension View {
    /// Liquid Glass on iOS 26 and later; a thin blur material before that.
    @ViewBuilder
    func glassPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}

extension Page where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

/// Every tab sits in its own stack so rows can open a detail page.
struct TabRoot<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            content
                .navigationDestination(for: Metric.self) { MetricDetail(metric: $0) }
        }
    }
}

// MARK: - Hero

/// The one big number at the top of a screen, its label, and a plain sentence that explains it.
struct Hero<Side: View>: View {
    let label: String
    let value: String
    var unit: String? = nil
    var sentence: Text? = nil
    @ViewBuilder var side: Side

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 104, weight: .light))
                        .tracking(-5)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if let unit {
                        Text(unit).font(.system(size: 30)).foregroundStyle(Theme.text2)
                    }
                }
                Spacer(minLength: 8)
                side.padding(.bottom, 12)
            }
            .padding(.top, -6)
            .padding(.bottom, -10)
            if let sentence {
                sentence
                    .font(.system(size: 19))
                    .foregroundStyle(Theme.text2)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
        .padding(.top, 26)
        .accessibilityElement(children: .combine)
    }
}

extension Hero where Side == EmptyView {
    init(label: String, value: String, unit: String? = nil, sentence: Text? = nil) {
        self.init(label: label, value: value, unit: unit, sentence: sentence, side: { EmptyView() })
    }
}

/// Builds the hero sentences: grey prose with the figures in white.
struct Prose {
    private(set) var text = Text("")
    mutating func add(_ s: String) { text = text + Text(s) }
    mutating func figure(_ s: String) { text = text + Text(s).foregroundStyle(Color.primary) }
}

// MARK: - Sections and rows

struct SectionBlock<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.text2).monospacedDigit() }
            }
            content
        }
        .padding(.top, 34)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}

/// Name and context on the left, a 7-day line, the value on the right.
struct MetricRow: View {
    let name: String
    let value: String
    var unit: String? = nil
    var sub: String? = nil
    var spark: [Double] = []
    var first = false
    var tappable = true

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.primary)
                    if let sub {
                        Text(sub).font(.footnote).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if spark.count > 1 { Sparkline(values: spark).frame(width: 60, height: 22) }
                ValueText(value: value, unit: unit)
                    .frame(minWidth: 70, alignment: .trailing)
                if tappable {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                }
            }
            .frame(minHeight: 62)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ValueText: View {
    let value: String
    var unit: String? = nil
    var size: CGFloat = 22
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: size, weight: .medium)).tracking(-0.4).monospacedDigit()
                .foregroundStyle(Color.primary)
                .contentTransition(.numericText())
            if let unit, !unit.isEmpty {
                Text(unit).font(.subheadline).foregroundStyle(Theme.text2)
            }
        }
        .lineLimit(1)
    }
}

/// A row whose context is a thin scale: effort with its target band, stress with its three thirds.
struct GaugeRow: View {
    let name: String
    let value: String
    var unit: String? = nil
    var sub: String? = nil
    let fill: Double
    var band: ClosedRange<Double>? = nil
    var ticks: [Double] = []
    var first = false

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.system(size: 17, weight: .medium))
                        if let sub { Text(sub).font(.footnote).foregroundStyle(Theme.text2).lineLimit(1) }
                    }
                    Spacer()
                    ValueText(value: value, unit: unit)
                }
                GeometryReader { geo in
                    let w = geo.size.width
                    let f = min(max(fill, 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track).frame(height: 4)
                        if let band {
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(Theme.accent, lineWidth: 1.5)
                                .frame(width: max(8, (band.upperBound - band.lowerBound) * w), height: 10)
                                .offset(x: band.lowerBound * w)
                        }
                        ForEach(ticks, id: \.self) { t in
                            Rectangle().fill(Theme.background).frame(width: 2, height: 8).offset(x: t * w - 1)
                        }
                        Capsule().fill(Color.primary).frame(width: max(4, f * w), height: 4)
                        Circle().fill(Color.primary).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Theme.background, lineWidth: 3))
                            .offset(x: f * w - 5)
                    }
                    .frame(height: 12)
                }
                .frame(height: 12)
            }
            .padding(.vertical, 14)
        }
        .themedAnimation(fill)
        .accessibilityElement(children: .combine)
    }
}

/// Seven days in one quiet line; the latest point is a dot.
struct Sparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geo in
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let span = max(hi - lo, 0.0001)
            let pts = values.enumerated().map { i, v in
                CGPoint(x: 2 + Double(i) * (geo.size.width - 4) / Double(max(values.count - 1, 1)),
                        y: geo.size.height - 3 - (v - lo) / span * (geo.size.height - 6))
            }
            ZStack {
                Path { p in p.addLines(pts) }
                    .stroke(Theme.text3, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    Circle().fill(Color.primary).frame(width: 5, height: 5).position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The only card style left: a quiet panel around a real chart.
struct ChartPanel<Content: View>: View {
    let caption: String
    var detail: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(caption).font(.subheadline).foregroundStyle(Theme.text2)
                Spacer()
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.text2).monospacedDigit() }
            }
            content
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 10)
    }
}

/// Readiness for each of the last 7 days as thin bars; today in teal.
/// Press and drag across them to read a day: that bar lights up and the rest dim. Let go and it returns.
struct WeekBars: View {
    let days: [(Date, Int?)]
    @State private var picked: Int?
    private let colWidth: CGFloat = 17

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let last = i == days.count - 1
                let on = picked == i
                VStack(spacing: 5) {
                    Text(on ? (d.1.map(String.init) ?? "–") : " ")
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .fixedSize()
                    Capsule()
                        .fill(picked == nil ? (last ? Theme.accent : Theme.chartIdle) : (on ? Theme.accent : Theme.mute))
                        .frame(width: 6, height: 8 + 40 * Double(d.1 ?? 0) / 100)
                    Text(d.0.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 10, weight: (last || on) ? .semibold : .regular))
                        .foregroundStyle(picked == nil ? (last ? Color.primary : Theme.text3) : (on ? Color.primary : Theme.text3))
                }
                .frame(width: colWidth)
            }
        }
        .animation(.easeOut(duration: 0.12), value: picked)
        .contentShape(Rectangle())
        .gesture(
            LongPressGesture(minimumDuration: 0.12)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard case .second(true, let drag?) = value else { return }
                    picked = min(max(Int(drag.location.x / colWidth), 0), max(days.count - 1, 0))
                }
                .onEnded { _ in picked = nil }
        )
        .sensoryFeedback(.selection, trigger: picked)
        .accessibilityLabel("Readiness for the last 7 days")
    }
}

// MARK: - Grouped lists (Band)

struct GroupList<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(Theme.text2).padding(.leading, 4)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 16)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let footer {
                Text(footer).font(.footnote).foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.top, 30)
    }
}

struct GroupRow<Trailing: View>: View {
    let title: String
    var sub: String? = nil
    var first = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body)
                    if let sub { Text(sub).font(.footnote).foregroundStyle(Theme.text2) }
                }
                Spacer(minLength: 8)
                trailing.foregroundStyle(Theme.text2).monospacedDigit()
            }
            .padding(.vertical, 8)
            .frame(minHeight: 52)
        }
    }
}

/// A battery level as a short bar plus the number.
struct LevelBar: View {
    let percent: Int
    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.mute)
                Capsule().fill(percent < 20 ? Theme.warning : Color.primary)
                    .frame(width: max(3, 44 * Double(percent) / 100))
            }
            .frame(width: 44, height: 6)
            Text("\(percent)%").foregroundStyle(Color.primary).monospacedDigit()
        }
        .accessibilityLabel("\(percent) percent")
    }
}

// MARK: - Formatting

extension Format {
    /// "7 h 12", or "45 min" under an hour.
    static func hours(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// "+8" / "−2"; nil when there is nothing to compare or no difference.
    static func signed(_ value: Double?, _ base: Double?, digits: Int = 0) -> String? {
        guard let value, let base else { return nil }
        let d = value - base
        let text = digits == 0 ? "\(Int(abs(d).rounded()))" : String(format: "%.\(digits)f", abs(d))
        if Double(text) == 0 { return nil }
        return (d > 0 ? "+" : "−") + text
    }
}
