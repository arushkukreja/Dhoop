import SwiftUI

/// Every explanation in the app lives here, so the screens themselves stay short.
struct FAQEntry: Identifiable {
    let id: String
    let question: String
    let answer: String
}

enum FAQ {
    static let sections: [(title: String, entries: [FAQEntry])] = [
        ("Your numbers", [
            FAQEntry(id: Metric.readiness.rawValue, question: "What is Readiness?",
                     answer: "How ready your body is today, 1–99. It compares last night's HRV, resting heart rate, breathing rate and sleep with your own last 30 nights, with HRV counting most. It needs 4 recorded nights to start."),
            FAQEntry(id: Metric.hrv.rawValue, question: "What is HRV?",
                     answer: "Heart-rate variability: how much the gap between heartbeats changes. Dhoop measures it (RMSSD) for each calm minute and shows the average over your last full day. Minutes with movement or missed beats are left out, because they read far too high. Above your own average usually means you've recovered well. Compare it only with yourself; normal ranges differ a lot between people."),
            FAQEntry(id: "hrvToday", question: "What is HRV today?",
                     answer: "One average for the day so far, from the minutes you were sitting or lying still. Daytime HRV runs lower than overnight HRV, so compare it with other days, not with last night."),
            FAQEntry(id: Metric.restingHR.rawValue, question: "What is resting heart rate?",
                     answer: "Your average heart rate across the time you were asleep. It drifts up with illness, alcohol, late meals and hard training, and down as fitness improves."),
            FAQEntry(id: Metric.respiratory.rawValue, question: "What is respiratory rate?",
                     answer: "Breaths per minute while asleep, counted from the rise and fall of your heart rate with each breath. It's steady for most people, so a jump can be an early sign of illness."),
            FAQEntry(id: Metric.effort.rawValue, question: "What is Effort?",
                     answer: "Strain on your heart and lungs over the day, on a 0–21 scale, from minutes in each heart-rate zone. Higher zones count more, and each step up is harder than the last. The target range on Today is higher when Readiness is high."),
            FAQEntry(id: "stress", question: "What is Stress?",
                     answer: "0–3 from your last 15 still minutes. A heart rate above your resting rate and an HRV below last night's both raise it. Minutes when you're moving are ignored, so it only shows after about 10 still minutes."),
            FAQEntry(id: "zones", question: "How are heart-rate zones set?",
                     answer: "From your max heart rate: 208 − 0.7 × your age. Set your age in Band. Auto raises the max if the strap ever records a higher rate, or you can pick it yourself."),
            FAQEntry(id: "range", question: "What is the shaded band on charts?",
                     answer: "Your normal range: your average plus or minus one standard deviation over the period shown. Drag across any chart to read a single day."),
        ]),
        ("Sleep", [
            FAQEntry(id: Metric.sleep.rawValue, question: "How is sleep measured?",
                     answer: "From the strap's motion sensor and heart rate. Night sleep is a stretch of at least 2 hours, mostly between midnight and 10 AM, with a heart rate near your usual sleeping rate. Still and restless minutes count as asleep; awake minutes don't. Without motion data it relies on heart rate alone, so times are approximate. You can correct them on Today."),
            FAQEntry(id: "naps", question: "How do naps work?",
                     answer: "Naps are listed separately and don't change your night's sleep, resting heart rate or readiness. Dhoop may ask if a stretch was a nap when your heart rate drops to its sleeping level in the daytime; it only counts if you say yes. You can also add one yourself."),
            FAQEntry(id: "stages", question: "What are Still, Restless and Awake?",
                     answer: "Still: lying quietly, usually your deepest sleep. Restless: asleep but moving a little. Awake: moving or with a raised heart rate. These aren't the deep/REM stages a lab measures; the strap can't see brain waves."),
            FAQEntry(id: "need", question: "How is sleep need worked out?",
                     answer: "Your baseline (set in Band), plus about a third of last night's shortfall as sleep debt (up to an hour), plus extra after a hard day (Effort above 10)."),
            FAQEntry(id: "efficiency", question: "What are efficiency and consistency?",
                     answer: "Efficiency is the share of your time in bed that you were asleep. Consistency is how alike your bed and wake times are across this night and the three before it."),
            FAQEntry(id: "alarm", question: "How does the wake alarm work?",
                     answer: "The time is stored on the strap itself, which vibrates to wake you. It works even if your phone is asleep or out of range, and makes no sound."),
        ]),
        ("Journal", [
            FAQEntry(id: "journal", question: "How does the journal work?",
                     answer: "Answer yes or no for the day you're describing; tap an answer again to clear it, or tap a question to add a note. Its effect shows in the next morning's Readiness, so each insight compares the morning after your yes days with the morning after your no days. It shows once a question has at least 5 of each. It's a comparison, not proof of cause."),
            FAQEntry(id: "journalEdit", question: "Can I change the questions?",
                     answer: "Yes, in Journal › Edit questions. Add your own, tap one to rename it (past answers move with it), switch one off to stop asking it, drag to reorder, or swipe to delete it with its answers. Importing a WHOOP export adds its questions too."),
        ]),
        ("The strap", [
            FAQEntry(id: "firmware", question: "Why does Dhoop only record while connected?",
                     answer: "On strap firmware 50.43.x the history stored on the strap stays locked without a WHOOP membership. Dhoop records live instead, so keep it running in the background and the phone within Bluetooth range."),
            FAQEntry(id: "marks", question: "What are marked moments?",
                     answer: "Double-tap the strap to drop a mark at that minute, for example when you have coffee. Marks show on Today and can be labelled."),
            FAQEntry(id: "workouts", question: "How are workouts found?",
                     answer: "Automatically, from stretches of raised heart rate. Nothing needs to be started."),
        ]),
        ("Your data", [
            FAQEntry(id: "import", question: "What does importing do?",
                     answer: "It fills in days from before Dhoop. Days Dhoop recorded itself keep their own numbers; only empty ones are filled. Importing again replaces the earlier copy from that source. Apple Health brings sleep, resting heart rate and breathing rate. Its HRV is measured differently, so it's left out."),
            FAQEntry(id: "whoopExport", question: "How do I get my WHOOP export?",
                     answer: "In the WHOOP app, open your profile or More, then App Settings, then Data Export (names differ by version). WHOOP emails a zip file. Save it to Files and unzip it, then in Band tap From a WHOOP export and pick physiological_cycles.csv (sleeps.csv too, if you like). Recovery becomes Readiness and Day Strain becomes Effort."),
            FAQEntry(id: "privacy", question: "Where is my data kept?",
                     answer: "Only on this iPhone. Nothing is uploaded. Export as CSV gives you every minute, beat interval and mark."),
            FAQEntry(id: "medical", question: "Is this medical advice?",
                     answer: "No. Every number is an estimate from heart rate, beat intervals and motion."),
        ]),
    ]
}

struct FAQView: View {
    var focus: String? = nil
    @State private var open: Set<String> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Questions").font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(FAQ.sections, id: \.title) { section in
                        GroupList(title: section.title) {
                            ForEach(Array(section.entries.enumerated()), id: \.element.id) { i, entry in
                                row(entry, first: i == 0).id(entry.id)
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
            .onAppear {
                guard let focus, open.isEmpty else { return }
                open = [focus]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    withAnimation { proxy.scrollTo(focus, anchor: .top) }
                }
            }
        }
    }

    private func row(_ e: FAQEntry, first: Bool) -> some View {
        let isOpen = open.contains(e.id)
        return VStack(alignment: .leading, spacing: 0) {
            if !first { Hairline() }
            Button {
                withAnimation(Theme.spring) {
                    if isOpen { open.remove(e.id) } else { open.insert(e.id) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(e.question).font(.body).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            if isOpen {
                Text(e.answer)
                    .font(.subheadline).foregroundStyle(Theme.text2).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
    }
}

/// A single quiet link into the FAQ, used where an explanation used to sit.
struct HelpLink: View {
    let title: String
    let focus: String

    var body: some View {
        NavigationLink {
            FAQView(focus: focus)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle")
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(Theme.text2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
