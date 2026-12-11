import SwiftData
import SwiftUI

/// Lets the user set when they went to bed and woke up for the night ending on `day`.
/// The times replace automatic detection for that night; "Use automatic" puts detection back.
struct SleepTimesSheet: View {
    let day: Date
    let detected: Analysis.Sleep?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var bed = Date()
    @State private var wake = Date()
    @State private var loaded = false

    private var dayStart: Date { Calendar.current.startOfDay(for: day) }

    var body: some View {
        VStack(spacing: 18) {
            Text("Sleep and wake times").font(.title3.bold())
            Text("Used for last night's sleep, resting heart rate and breathing rate.")
                .font(.subheadline).foregroundStyle(Theme.text2).multilineTextAlignment(.center)

            VStack(spacing: 0) {
                DatePicker("Went to bed", selection: $bed,
                           in: dayStart.addingTimeInterval(-18 * 3600)...dayStart.addingTimeInterval(14 * 3600),
                           displayedComponents: [.date, .hourAndMinute])
                    .frame(minHeight: 48)
                Hairline()
                DatePicker("Woke up", selection: $wake,
                           in: bed.addingTimeInterval(30 * 60)...dayStart.addingTimeInterval(20 * 3600),
                           displayedComponents: [.date, .hourAndMinute])
                    .frame(minHeight: 48)
            }
            .padding(.horizontal, 16)
            .background(Theme.fill2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Button {
                save((bed, wake))
            } label: {
                Text("Save").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .foregroundStyle(Theme.onAccent)
            .disabled(wake <= bed)

            if Settings.sleepOverride(for: day) != nil {
                SecondaryButton(title: "Use automatic detection") { save(nil) }
            } else {
                SecondaryButton(title: "Cancel") { dismiss() }
            }
        }
        .padding(24)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let m = Settings.sleepOverride(for: day) { (bed, wake) = (m.start, m.end) }
            else if let d = detected { (bed, wake) = (d.start, d.end) }
            else {
                bed = dayStart.addingTimeInterval(-1 * 3600)   // 11 PM the evening before
                wake = dayStart.addingTimeInterval(7 * 3600)   // 7 AM
            }
        }
    }

    private func save(_ window: (Date, Date)?) {
        Settings.setSleepOverride(window.map { (start: $0.0, end: $0.1) }, for: day)
        // The stored summary for this night was built from the old times; drop it so it is rebuilt.
        let start = dayStart
        if let old = try? context.fetch(FetchDescriptor<DaySummary>(predicate: #Predicate { $0.day == start })) {
            for row in old where row.source == nil { context.delete(row) }
            try? context.save()
        }
        dismiss()
    }
}
