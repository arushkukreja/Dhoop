import SwiftData
import SwiftUI

/// Every imported workout, newest first, grouped by month, with an activity filter.
struct WorkoutsPage: View {
    @Query(sort: \ImportedWorkout.start, order: .reverse) private var all: [ImportedWorkout]
    @State private var activity: String?

    var body: some View {
        let shown = activity.map { a in all.filter { $0.activity == a } } ?? all
        let since = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
        let recent = shown.filter { $0.start >= since }
        let lastMonth = recent.isEmpty ? shown.filter { $0.start >= Calendar.current.date(byAdding: .day, value: -30, to: shown.first?.start ?? .now)! } : recent
        let months = Dictionary(grouping: shown) { Calendar.current.dateInterval(of: .month, for: $0.start)!.start }
            .sorted { $0.key > $1.key }

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(shown.count) in total").font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
                        Text("Workouts").font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 8)
                    if !all.isEmpty { filter.padding(.bottom, 7) }
                }

                if all.isEmpty {
                    Hero(label: "No workouts yet", value: "—",
                         sentence: Text("Import a WHOOP export in Band to see past workouts here."))
                } else {
                    Hero(label: recent.isEmpty ? "30 days to \(shown.first?.start.formatted(.dateTime.month(.abbreviated).day()) ?? "")" : "Last 30 days", value: "\(lastMonth.count)",
                         unit: lastMonth.count == 1 ? "workout" : "workouts",
                         sentence: sentence(lastMonth))

                    ForEach(months, id: \.key) { month, items in
                        SectionBlock(title: month.formatted(.dateTime.month(.wide).year()), detail: "\(items.count)") {
                            ForEach(Array(items.enumerated()), id: \.element.start) { i, w in
                                WorkoutRow(workout: w, first: i == 0)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
    }

    private var filter: some View {
        let names = Dictionary(grouping: all, by: \.activity).sorted { $0.value.count > $1.value.count }.map(\.key)
        return Menu {
            Picker("Activity", selection: $activity.animation(Theme.spring)) {
                Text("All activities").tag(String?.none)
                ForEach(names, id: \.self) { Text($0).tag(String?.some($0)) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(activity ?? "All")
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Theme.fill2, in: Capsule())
        }
        .sensoryFeedback(.selection, trigger: activity)
    }

    /// "9 h 20 in total, average effort 8.4. Mostly Cricket."
    private func sentence(_ ws: [ImportedWorkout]) -> Text {
        var p = Prose()
        guard !ws.isEmpty else { p.add("None in this period."); return p.text }
        p.figure(Format.hours(ws.map(\.minutes).reduce(0, +))); p.add(" in total")
        let strains = ws.compactMap(\.strain)
        if !strains.isEmpty {
            p.add(", average effort "); p.figure(Format.one(strains.reduce(0, +) / Double(strains.count)))
        }
        p.add(".")
        if activity == nil, let top = Dictionary(grouping: ws, by: \.activity).max(by: { $0.value.count < $1.value.count }), ws.count > 1 {
            p.add(" Mostly "); p.figure(top.key); p.add(".")
        }
        return p.text
    }
}

/// Activity, when, how long and how hard, with a strip of time in each zone.
private struct WorkoutRow: View {
    let workout: ImportedWorkout
    let first: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Hairline() }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.activity).font(.body)
                        Text(sub).font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Format.one(workout.strain))
                            .font(.system(size: 24, weight: .regular)).monospacedDigit()
                        Text("effort").font(.footnote).foregroundStyle(Theme.text2)
                    }
                }
                ZoneStrip(zones: workout.zones).frame(height: 4)
            }
            .padding(.vertical, 14)
        }
        .accessibilityElement(children: .combine)
    }

    private var sub: String {
        var parts = [workout.start.formatted(.dateTime.weekday(.abbreviated).day()), Format.time(workout.start), "\(workout.minutes) min"]
        if let hr = workout.avgHR { parts.append("avg \(hr) bpm") }
        return parts.joined(separator: " · ")
    }
}

/// Zones 1–5 as one thin bar, darker to brighter.
private struct ZoneStrip: View {
    let zones: [Double]
    var body: some View {
        GeometryReader { g in
            let total = max(zones.reduce(0, +), 1)
            HStack(spacing: 1) {
                ForEach(Array(zones.enumerated()), id: \.offset) { i, z in
                    if z > 0 {
                        Rectangle().fill(Theme.accent.opacity(0.25 + 0.17 * Double(i)))
                            .frame(width: max(0, g.size.width * z / total - 1))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .background(Theme.track)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
