import SwiftData
import SwiftUI

/// Effort details shown on Today: time in zones, auto-detected workouts and double-tap marks.
struct EffortSections: View {
    let minutes: [MinuteSample]
    let maxHR: Int
    @Query private var markers: [Marker]
    @State private var labelling: Marker?
    @State private var labelText = ""

    init(minutes: [MinuteSample], maxHR: Int) {
        self.minutes = minutes
        self.maxHR = maxHR
        let start = Calendar.current.startOfDay(for: .now)
        _markers = Query(filter: #Predicate<Marker> { $0.date >= start }, sort: \Marker.date, order: .reverse)
    }

    var body: some View {
        let zones = Analysis.zones(minutes, maxHR: maxHR)
        let workouts = Analysis.workouts(minutes, maxHR: maxHR)

        ZonesSection(zones: zones, maxHR: maxHR)

        if !workouts.isEmpty {
            SectionBlock(title: "Workouts", detail: "found automatically") {
                ForEach(Array(workouts.enumerated()), id: \.element.id) { i, w in
                    MetricRow(name: "\(Format.time(w.start)) – \(Format.time(w.end))", value: Format.one(w.effort), unit: "effort",
                              sub: "\(w.minutes) min · avg \(Int(w.avgHR.rounded())) bpm", first: i == 0, tappable: false)
                }
                NavigationLink { WorkoutsPage() } label: {
                    MetricRow(name: "All workouts", value: "")
                }
                .buttonStyle(.plain)
            }
        }

        if !markers.isEmpty {
            SectionBlock(title: "Marked moments", detail: "double-tap the strap") {
                ForEach(Array(markers.enumerated()), id: \.element.id) { i, m in
                    Button {
                        labelText = m.label ?? ""
                        labelling = m
                    } label: {
                        MetricRow(name: m.label ?? "Add a label", value: hr(at: m.date).map { "\($0)" } ?? "—", unit: "bpm",
                                  sub: Format.time(m.date), first: i == 0)
                            .opacity(m.label == nil ? 0.75 : 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .alert("Label this moment", isPresented: Binding(get: { labelling != nil }, set: { if !$0 { labelling = nil } })) {
                TextField("e.g. Coffee", text: $labelText)
                Button("Save") {
                    labelling?.label = labelText.isEmpty ? nil : labelText
                    labelling = nil
                }
                Button("Cancel", role: .cancel) { labelling = nil }
            }
        }
    }

    private func hr(at date: Date) -> Int? {
        minutes.last { $0.start <= date && date.timeIntervalSince($0.start) < 120 }.map { Int($0.avgHR.rounded()) }
    }
}

/// Time in each heart-rate zone today, highest zone first.
private struct ZonesSection: View {
    let zones: Analysis.Zones
    let maxHR: Int

    var body: some View {
        let ranges = Analysis.zoneRanges(maxHR: maxHR)
        let longest = max(zones.minutes.max() ?? 1, 1)
        SectionBlock(title: "Heart-rate zones", detail: "max \(maxHR) bpm") {
            VStack(spacing: 12) {
                ForEach((0...5).reversed(), id: \.self) { i in
                    HStack(spacing: 12) {
                        Text("\(i)").font(.subheadline.weight(.semibold)).monospacedDigit().frame(width: 12)
                        Text(i == 0 ? "under \(ranges[1].lowerBound)" : i == 5 ? "\(ranges[i].lowerBound)+" : "\(ranges[i].lowerBound)–\(ranges[i].upperBound)")
                            .font(.footnote).monospacedDigit().foregroundStyle(Theme.text2)
                            .frame(width: 66, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.track)
                                Capsule().fill(Color.primary.opacity(0.45 + 0.11 * Double(i)))
                                    .frame(width: zones.minutes[i] == 0 ? 0 : max(4, geo.size.width * Double(zones.minutes[i]) / Double(longest)))
                            }
                        }
                        .frame(height: 4)
                        Text(Analysis.clock(zones.minutes[i]))
                            .font(.footnote).monospacedDigit().foregroundStyle(zones.minutes[i] == 0 ? Theme.text3 : Color.primary)
                            .frame(width: 40, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 10)
        }
    }
}
