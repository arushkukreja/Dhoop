import SwiftUI

/// Graphite + Teal: greys plus one accent. Orange is reserved for warnings.
enum Theme {
    static let accent = Color(red: 0x3D / 255, green: 0xD6 / 255, blue: 0xC4 / 255)
    static let onAccent = Color(red: 0.02, green: 0.13, blue: 0.12)
    static let background = Color.black
    static let card = Color(white: 0.11)
    static let inset = Color(white: 0.07)
    static let track = Color(white: 0.15)
    static let muted = Color(white: 0.42)
    static let warning = Color.orange

    /// Critically damped default spring (no overshoot).
    static let spring = Animation.spring(response: 0.4, dampingFraction: 1)
}

extension View {
    /// Applies the spring unless Reduce Motion is on, in which case changes cross-fade quickly.
    func themedAnimation<V: Equatable>(_ value: V) -> some View {
        modifier(ThemedAnimation(value: value))
    }
}

private struct ThemedAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeInOut(duration: 0.15) : Theme.spring, value: value)
    }
}

// MARK: - Screen scaffold

/// A tab's page: large title at the very top with optional items on the right, then content.
/// Replaces the navigation bar so there is no empty band above the title.
struct Screen<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let subtitle {
                            // Sentence case at headline size reads as a date, not a tag, and still sits
                            // clearly below the large title.
                            Text(subtitle)
                                .font(.headline)
                                .foregroundStyle(Theme.accent)
                        }
                        Text(title)
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 8)
                    trailing
                }
                .padding(.top, 4)
                content
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
    }
}

extension Screen where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Info

/// ⓘ that shows a short explanation in a popover.
struct InfoButton: View {
    let title: String
    let text: String
    @State private var shown = false

    var body: some View {
        Button {
            shown = true
        } label: {
            Image(systemName: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(title)")
        .popover(isPresented: $shown) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(width: 290, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Cards and tiles

struct Card<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Small title row inside a card: headline and optional ⓘ on the left, quiet detail on the right.
struct CardHeader: View {
    let title: String
    var detail: String? = nil
    var info: String? = nil
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            Text(title).font(.headline)
            if let info { InfoButton(title: title, text: info) }
            Spacer(minLength: 8)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .frame(minHeight: 28)
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.top, 6)
    }
}

/// Big number + unit, used in tiles and cards.
struct BigNumber: View {
    let value: String
    var unit: String? = nil
    var size: Font = .system(.title, design: .rounded, weight: .semibold)
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(size).monospacedDigit().contentTransition(.numericText())
            if let unit {
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One metric tile.
///
/// Hierarchy comes from weight and size together: a small tinted glyph and label on top, the number
/// large, rounded and tightly tracked, the unit set smaller beside it, and the change vs. average
/// last with a direction arrow. The whole tile is the tap target for its explanation, so there is
/// no separate ⓘ button competing with the number.
struct StatTile: View {
    let title: String
    let value: String
    var unit: String? = nil
    var caption: String? = nil
    var captionIsAccent = false
    var info: String? = nil
    var symbol: String? = nil
    @State private var showInfo = false

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: symbol ?? StatTile.symbol(for: title))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 14)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .tracking(0.1)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if info != nil {
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .tracking(-0.6)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 6)

            if let caption { CaptionLine(text: caption, accent: captionIsAccent) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            // A hairline catches the light on the top edge so tiles don't melt into the black background.
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.09), .white.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }

        if let info {
            Button { showInfo = true } label: { content.contentShape(Rectangle()) }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows what \(title) means")
                .popover(isPresented: $showInfo) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(.headline)
                        Text(info).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding()
                    .frame(idealWidth: 300)
                    .presentationCompactAdaptation(.popover)
                }
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    /// A small glyph per metric, so tiles can be told apart at a glance.
    static func symbol(for title: String) -> String {
        switch title {
        case "HRV": "waveform.path.ecg"
        case "Resting HR": "heart"
        case "Respiratory": "lungs"
        case "Sleep", "Asleep": "bed.double"
        case "Needed": "moon.zzz"
        case "Efficiency": "gauge.with.dots.needle.67percent"
        case "Consistency": "calendar"
        case "Disturbances": "waveform"
        case "Readiness": "bolt.heart"
        case "Coverage": "dot.radiowaves.left.and.right"
        case "Nights": "moon.stars"
        case "Battery": "battery.75percent"
        case "Firmware": "cpu"
        default: "circle.fill"
        }
    }
}

/// "+16 vs avg" becomes an arrow and "16 vs avg", so the direction reads before the number.
private struct CaptionLine: View {
    let text: String
    let accent: Bool

    var body: some View {
        let sign = text.first
        let up = sign == "+", down = sign == "−" || sign == "-"
        HStack(spacing: 3) {
            if up || down {
                Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption2.weight(.bold))
            }
            Text(up || down ? String(text.dropFirst()) : text)
                .font(.caption)
                .monospacedDigit()
        }
        .foregroundStyle(accent ? Theme.accent : Color.secondary)
        .lineLimit(1)
        .padding(.top, 2)
    }
}

/// Shrinks slightly on touch-down, so a tappable tile responds instantly.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 1), value: configuration.isPressed)
    }
}

/// Two tiles side by side at equal height. Never more than two metrics per row.
struct TileRow<A: View, B: View>: View {
    @ViewBuilder var a: A
    @ViewBuilder var b: B
    var body: some View {
        HStack(spacing: 10) { a; b }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Progress ring with a centred value.
struct Ring<Center: View>: View {
    let progress: Double
    var lineWidth: CGFloat = 12
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(progress, 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .opacity(progress > 0 ? 1 : 0)
                .rotationEffect(.degrees(-90))
                .themedAnimation(progress)
            center
        }
    }
}

/// The big ring at the top of Today, Sleep and Effort: value in the middle, label underneath.
struct HeroRing: View {
    let progress: Double
    let value: String
    let label: String
    var info: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Ring(progress: progress, lineWidth: 14) {
                VStack(spacing: 0) {
                    Text(value)
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(label.uppercased())
                        .font(.caption.weight(.semibold)).tracking(0.8)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .frame(width: 180, height: 180)
            .accessibilityElement(children: .combine)
            if let info { InfoButton(title: label.capitalized, text: info) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

// MARK: - Buttons

/// Full-width filled button with a centred label.
struct PrimaryButton: View {
    let title: String
    var busy = false
    /// Compact: a smaller pill sized to its label, centred in its row.
    var compact = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if busy { ProgressView().tint(Theme.onAccent) } else { Text(title).font(compact ? .subheadline.weight(.semibold) : .headline) }
            }
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 34 : 48)
            .frame(minWidth: compact ? 140 : nil)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .foregroundStyle(Theme.onAccent)
    }
}

/// Tinted pill button with a centred label.
struct SecondaryButton: View {
    let title: String
    var role: ButtonRole? = nil
    var compact = false
    let action: () -> Void
    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 30 : 40)
                .frame(minWidth: compact ? 140 : nil)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(role == .destructive ? .red : Theme.accent)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Header pills

/// Strap battery level; tapping it opens the Band tab. Shows "Offline" when not connected.
struct BatteryPill: View {
    @Environment(BandManager.self) private var band
    @AppStorage(RootTab.key) private var tab = RootTab.today.rawValue

    var body: some View {
        let live = band.status == .streaming
        Button {
            tab = RootTab.band.rawValue
        } label: {
            HStack(spacing: 6) {
                if live, let pct = band.batteryPercent {
                    Image(systemName: band.isCharging ? "battery.100percent.bolt" : symbol(pct))
                        .foregroundStyle(pct < 20 ? Theme.warning : Theme.accent)
                    Text("\(Int(pct.rounded()))%")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Image(systemName: "applewatch.slash").foregroundStyle(.secondary)
                    Text("Offline").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.card, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(live ? "Strap battery \(Int((band.batteryPercent ?? 0).rounded())) percent" : "Strap offline. Opens Band.")
    }

    private func symbol(_ pct: Double) -> String {
        switch pct {
        case 88...: "battery.100percent"
        case 63...: "battery.75percent"
        case 38...: "battery.50percent"
        case 13...: "battery.25percent"
        default: "battery.0percent"
        }
    }
}

/// Tabs, stored so any view can switch tab.
enum RootTab: Int {
    case today, sleep, trends, band, journal
    static let key = "selectedTab"
}

// MARK: - Notes

struct WarningNote: View {
    let title: String
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.warning)
            Spacer(minLength: 0)
            InfoButton(title: title, text: text)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Shown on data screens when nothing has been recorded yet.
struct EmptyCard: View {
    let symbol: String
    let title: String
    var info: String? = nil
    var body: some View {
        Card {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.largeTitle).foregroundStyle(Theme.accent)
                HStack(spacing: 2) {
                    Text(title).font(.headline)
                    if let info { InfoButton(title: title, text: info) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - Formatting

enum Format {
    static func int(_ x: Double?) -> String { x.map { "\(Int($0.rounded()))" } ?? "—" }
    static func one(_ x: Double?) -> String { x.map { String(format: "%.1f", $0) } ?? "—" }
    static func hm(_ minutes: Int?) -> String { minutes.map(Analysis.clock) ?? "—" }
    static func pct(_ x: Int?) -> String { x.map { "\($0)" } ?? "—" }
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// "+6 vs avg" style difference against a baseline.
    static func delta(_ value: Double?, _ baseline: Double?, unit: String = "", digits: Int = 0) -> String? {
        guard let value, let baseline else { return nil }
        let d = value - baseline
        let text = digits == 0 ? "\(Int(abs(d).rounded()))" : String(format: "%.\(digits)f", abs(d))
        if text == "0" || text == "0.0" { return "= avg" }
        return "\(d > 0 ? "+" : "−")\(text)\(unit) vs avg"
    }
}
