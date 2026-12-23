import SwiftData
import SwiftUI

/// What the sleep sheet was opened to do.
enum SleepEntry: Identifiable {
    case night(Analysis.Sleep?)
    case nap(Settings.Nap?)
    var id: String {
        switch self {
        case .night: "night"
        case .nap(let n): "nap-\(n?.start.timeIntervalSince1970 ?? 0)"
        }
    }
}

/// Lets the user set when they slept, as a night or as a nap. The two are stored apart:
/// a night replaces automatic detection and feeds readiness; a nap is listed on its own.
/// Neither can end in the future.
struct SleepTimesSheet: View {
    let entry: SleepEntry

    private enum Kind: String, CaseIterable { case night = "Night sleep", nap = "Nap" }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \DaySummary.day) private var days: [DaySummary]
    @State private var kind = Kind.night
    @State private var start = Date()
    @State private var end = Date()
    @State private var loaded = false
    /// Fixed when the sheet opens, so the picker limits don't move under the user's finger.
    @State private var now = Date()

    private var cal: Calendar { .current }
    private var editingNap: Settings.Nap? { if case .nap(let n) = entry { n } else { nil } }
    /// A night belongs to the day you woke up on.
    private var nightDay: Date { cal.startOfDay(for: end) }
    private var earliest: Date { cal.date(byAdding: .day, value: -14, to: cal.startOfDay(for: now))! }

    /// Why the times can't be saved, or nil when they are fine.
    private var problem: String? {
        let length = end.timeIntervalSince(start)
        if end > now { return "The wake-up time is in the future." }
        if length <= 0 { return "The end has to be after the start." }
        if kind == .night {
            if length < 3600 { return "Under an hour. Add it as a nap instead." }
            if length > 16 * 3600 { return "That's over 16 hours. Check the dates." }
            if Settings.naps.contains(where: { $0.overlaps(start, end) }) { return "This overlaps a nap you added." }
        } else {
            if length < 5 * 60 { return "A nap needs at least 5 minutes." }
            if length > 5 * 3600 { return "Over 5 hours. Add it as night sleep instead." }
            if Settings.naps.contains(where: { $0 != editingNap && $0.overlaps(start, end) }) { return "This overlaps another nap." }
            if overlapsNight { return "This overlaps your night sleep." }
        }
        return nil
    }

    private var overlapsNight: Bool {
        if case .night(let s?) = entry, start < s.end, s.start < end { return true }
        for day in [cal.startOfDay(for: start), cal.startOfDay(for: end)] {
            if let n = Settings.sleepOverride(for: day), start < n.end, n.start < end { return true }
        }
        return days.contains { d in d.sleepStart.map { $0 < end } == true && d.sleepEnd.map { $0 > start } == true }
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(editingNap != nil ? "Edit nap" : "Add or edit sleep").font(.title3.bold())

            if editingNap == nil {
                Picker("Type", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: kind) { setDefaults() }
            }

            Text(kind == .night
                 ? "For the night ending \(nightDay.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())). Used for resting heart rate and readiness."
                 : "Listed separately. Doesn't change your night's sleep or readiness.")
                .font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                DatePicker(kind == .night ? "Bedtime" : "Fell asleep", selection: $start, in: earliest...now,
                           displayedComponents: [.date, .hourAndMinute])
                    .frame(minHeight: 48)
                Hairline()
                DatePicker("Woke up", selection: $end, in: earliest...now,
                           displayedComponents: [.date, .hourAndMinute])
                    .frame(minHeight: 48)
            }
            .padding(.horizontal, 16)
            .background(Theme.fill2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(problem ?? Format.hours(Int(end.timeIntervalSince(start) / 60)))
                .font(.footnote).foregroundStyle(problem == nil ? Theme.text2 : Theme.warning).monospacedDigit()

            Button(action: save) {
                Text("Save").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .foregroundStyle(Theme.onAccent)
            .disabled(problem != nil)

            if let editingNap {
                SecondaryButton(title: "Delete nap") { Settings.removeNap(editingNap); dismiss() }
            } else if kind == .night, Settings.sleepOverride(for: nightDay) != nil {
                SecondaryButton(title: "Use automatic detection") { setNight(nil) }
            } else {
                SecondaryButton(title: "Cancel") { dismiss() }
            }
        }
        .padding(24)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            now = Date()
            if case .nap = entry { kind = .nap }
            setDefaults()
        }
    }

    private func setDefaults() {
        if kind == .nap {
            if let editingNap { (start, end) = (editingNap.start, editingNap.end); return }
            end = now
            start = now.addingTimeInterval(-30 * 60)
            return
        }
        let today = cal.startOfDay(for: now)
        if let m = Settings.sleepOverride(for: today), m.end <= now { (start, end) = (m.start, m.end); return }
        if case .night(let s?) = entry, s.end <= now { (start, end) = (s.start, s.end); return }
        // 11 PM to 7 AM. Before 7 AM that night isn't over, so offer the one before.
        let seven = cal.date(bySettingHour: 7, minute: 0, second: 0, of: today)!
        end = seven <= now ? seven : cal.date(byAdding: .day, value: -1, to: seven)!
        start = end.addingTimeInterval(-8 * 3600)
        if let m = Settings.sleepOverride(for: end) { (start, end) = (m.start, m.end) }
    }

    private func save() {
        guard problem == nil else { return }
        if kind == .nap {
            Settings.addNap(.init(start: start, end: end), replacing: editingNap)
            dismiss()
        } else {
            setNight((start: start, end: end))
        }
    }

    private func setNight(_ window: (start: Date, end: Date)?) {
        let day = nightDay
        // Summaries from this night on were built from the old times; drop them so they are rebuilt.
        for row in days where row.day >= day && row.source == nil { context.delete(row) }
        try? context.save()
        Settings.setSleepOverride(window, for: day)
        dismiss()
    }
}

/// Confirmed naps, any stretch today that looks like one, and a way to add your own.
struct NapsSection: View {
    let naps: [Settings.Nap]
    let possible: [Settings.Nap]
    let open: (SleepEntry) -> Void

    var body: some View {
        SectionBlock(title: "Naps") {
            VStack(spacing: 0) {
                ForEach(naps) { nap in
                    Button { open(.nap(nap)) } label: {
                        MetricRow(name: "Nap", value: Format.hours(nap.minutes), sub: times(nap), first: nap == naps.first)
                    }
                }
                ForEach(possible) { nap in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Was this a nap?").font(.system(size: 17, weight: .medium))
                            Text("\(times(nap)) · \(Format.hours(nap.minutes))").font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                        }
                        Spacer(minLength: 6)
                        Button("No") { Settings.dismissNap(nap) }.modifier(NapChip())
                        Button("Yes") { Settings.addNap(nap) }.modifier(NapChip())
                    }
                    .frame(minHeight: 62)
                }
                Button { open(.nap(nil)) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                        Text("Add a nap")
                        Spacer()
                    }
                    .font(.subheadline).foregroundStyle(Theme.accent)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func times(_ n: Settings.Nap) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(n.start) ? "" : cal.isDateInYesterday(n.start) ? "Yesterday · "
            : n.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " · "
        return "\(day)\(Format.time(n.start))–\(Format.time(n.end))"
    }
}

private struct NapChip: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).frame(minHeight: 34)
            .background(Theme.fill2, in: Capsule())
    }
}
