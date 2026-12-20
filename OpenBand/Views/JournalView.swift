import SwiftData
import SwiftUI

/// Journal tab: answer your own yes/no questions for a day, and see how each one lines up with the next morning's readiness.
struct JournalView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \JournalQuestion.order) private var questions: [JournalQuestion]
    @State private var day = Calendar.current.startOfDay(for: .now)

    static let starterQuestions = [
        "Consumed caffeine?", "Have any alcoholic drinks?", "Ate food close to bedtime?",
        "Read (non-screened device) while in bed?", "Feeling sick or ill?", "Worked out?",
    ]

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        TabRoot {
            Page(title: "Journal", subtitle: label(day, today: today)) {
                HStack(spacing: 4) {
                    stepButton("chevron.left", by: -1, disabled: false)
                    stepButton("chevron.right", by: 1, disabled: day >= today)
                }
            } content: {
                JournalDay(day: day, questions: questions.filter(\.active))
                    .id(day)

                JournalInsights(questions: questions.filter(\.active))

                GroupList(title: "Customize") {
                    NavigationLink { QuestionEditor() } label: {
                        GroupRow(title: "Edit questions", sub: "\(questions.filter(\.active).count) asked daily", first: true) { chevron }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    NavigationLink { JournalHistory() } label: {
                        GroupRow(title: "Past entries") { chevron }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                HelpLink(title: "About the journal", focus: "journal").padding(.top, 26)
            }
        }
        .task {
            // A first set of questions, only if there's nothing yet (an import brings its own).
            if questions.isEmpty, ((try? context.fetchCount(FetchDescriptor<JournalAnswer>())) ?? 0) == 0 {
                for (i, q) in Self.starterQuestions.enumerated() { context.insert(JournalQuestion(text: q, order: i)) }
            }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text3)
    }

    private func stepButton(_ symbol: String, by days: Int, disabled: Bool) -> some View {
        Button {
            withAnimation(Theme.spring) { day = Calendar.current.date(byAdding: .day, value: days, to: day)! }
        } label: {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .frame(width: 36, height: 34)
                .background(Theme.fill2, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .sensoryFeedback(.selection, trigger: day)
        .accessibilityLabel(days < 0 ? "Previous day" : "Next day")
    }

    private func label(_ d: Date, today: Date) -> String {
        let cal = Calendar.current
        if d == today { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: today), d == y { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct JournalPrompt: Identifiable {
    let day: Date
    var id: Date { day }
}

/// Pop-up check-in for one day, opened after waking or from the journal notification.
struct JournalPromptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \JournalQuestion.order) private var questions: [JournalQuestion]
    let day: Date

    var body: some View {
        NavigationStack {
            ScrollView {
                JournalDay(day: day, questions: questions.filter(\.active))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
            }
            .background(Theme.background)
            .navigationTitle(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// The questions for one day with Yes / No buttons and an optional note.
private struct JournalDay: View {
    @Environment(\.modelContext) private var context
    let day: Date
    let questions: [JournalQuestion]
    @Query private var answers: [JournalAnswer]
    @State private var noteFor: String?
    @State private var noteText = ""

    init(day: Date, questions: [JournalQuestion]) {
        self.day = day
        self.questions = questions
        _answers = Query(filter: #Predicate<JournalAnswer> { $0.day == day })
    }

    var body: some View {
        let byQuestion = Dictionary(answers.map { ($0.question, $0) }, uniquingKeysWith: { a, _ in a })
        SectionBlock(title: "Check-in", detail: "\(questions.filter { byQuestion[$0.text] != nil }.count) of \(questions.count)") {
            if questions.isEmpty {
                Text("No questions yet. Add some under Edit questions.")
                    .font(.subheadline).foregroundStyle(Theme.text2).padding(.vertical, 14)
            }
            ForEach(Array(questions.enumerated()), id: \.element.text) { i, q in
                row(q.text, answer: byQuestion[q.text], first: i == 0)
            }
        }
        .alert("Note", isPresented: Binding(get: { noteFor != nil }, set: { if !$0 { noteFor = nil } })) {
            TextField("Add a note", text: $noteText, axis: .vertical)
            Button("Save") { saveNote() }
            Button("Cancel", role: .cancel) { noteFor = nil }
        } message: {
            Text(noteFor ?? "")
        }
    }

    private func row(_ question: String, answer: JournalAnswer?, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Hairline() }
            HStack(alignment: .center, spacing: 12) {
                Button {
                    noteText = answer?.note ?? ""
                    noteFor = question
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(question).font(.body).multilineTextAlignment(.leading)
                        if let note = answer?.note {
                            Text(note).font(.footnote).foregroundStyle(Theme.text2).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Adds a note")

                choice("No", on: answer?.yes == false) { set(question, false, answer) }
                choice("Yes", on: answer?.yes == true) { set(question, true, answer) }
            }
            .padding(.vertical, 12)
        }
    }

    private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .frame(width: 52, height: 34)
                .foregroundStyle(on ? (title == "Yes" ? Theme.onAccent : Color.black) : Color.primary)
                .background(on ? (title == "Yes" ? Theme.accent : Color.white) : Theme.fill2, in: Capsule())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Tapping the chosen answer again clears it.
    private func set(_ question: String, _ yes: Bool, _ existing: JournalAnswer?) {
        withAnimation(Theme.spring) {
            if let existing {
                if existing.yes == yes, existing.note == nil { context.delete(existing) }
                else { existing.yes = yes; existing.source = nil }
            } else {
                context.insert(JournalAnswer(day: day, question: question, yes: yes))
            }
        }
    }

    private func saveNote() {
        guard let q = noteFor else { return }
        let text = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = answers.first(where: { $0.question == q }) {
            a.note = text.isEmpty ? nil : text
        } else if !text.isEmpty {
            // A note on an unanswered question records it as a yes; tap No to change it.
            context.insert(JournalAnswer(day: day, question: q, yes: true, note: text))
        }
        noteFor = nil
    }
}

/// For each question: average readiness the morning after a "yes" day, compared with "no" days.
private struct JournalInsights: View {
    let questions: [JournalQuestion]
    @Query private var answers: [JournalAnswer]
    @Query private var days: [DaySummary]

    struct Insight: Identifiable {
        var id: String { question }
        let question: String
        let diff: Double
        let yesDays: Int
        let noDays: Int
    }

    @State private var cached: [Insight] = []

    private func compute() -> [Insight] {
        let cal = Calendar.current
        let readiness = Dictionary(days.compactMap { d in d.readiness.map { (d.day, Double($0)) } }, uniquingKeysWith: { a, _ in a })
        let active = Set(questions.map(\.text))
        var yes: [String: [Double]] = [:], no: [String: [Double]] = [:]
        for a in answers where active.contains(a.question) {
            guard let next = cal.date(byAdding: .day, value: 1, to: a.day), let r = readiness[next] else { continue }
            if a.yes { yes[a.question, default: []].append(r) } else { no[a.question, default: []].append(r) }
        }
        func mean(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(xs.count) }
        return questions.compactMap { q in
            guard let y = yes[q.text], let n = no[q.text], y.count >= 5, n.count >= 5 else { return nil }
            return Insight(question: q.text, diff: mean(y) - mean(n), yesDays: y.count, noDays: n.count)
        }
        .sorted { abs($0.diff) > abs($1.diff) }
    }

    var body: some View {
        let items = cached
        SectionBlock(title: "Next-day readiness", detail: items.isEmpty ? nil : "yes vs no days") {
            if items.isEmpty {
                Text("Shows once a question has at least 5 yes and 5 no days with readiness the next morning.")
                    .font(.subheadline).foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 14)
            } else {
                let top = max(items.map { abs($0.diff) }.max() ?? 1, 1)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    InsightRow(item: item, scale: top, first: i == 0)
                }
            }
        }
        // Recalculated only when answers, questions or readiness days change, not on every redraw.
        .task(id: "\(answers.count)-\(answers.filter(\.yes).count)-\(questions.map(\.text).joined())-\(days.count)") {
            cached = compute()
        }
    }
}

/// Question, a bar that grows left (lower) or right (higher) from the middle, and the difference.
private struct InsightRow: View {
    let item: JournalInsights.Insight
    let scale: Double
    let first: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Hairline() }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.question).font(.body)
                    Spacer(minLength: 8)
                    Text(signed).font(.system(size: 20, weight: .regular)).monospacedDigit()
                        .foregroundStyle(abs(item.diff) < 2 ? Theme.text2 : Color.primary)
                }
                GeometryReader { g in
                    let half = g.size.width / 2
                    let w = half * min(1, abs(item.diff) / scale)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Rectangle().fill(Theme.text3).frame(width: 1).offset(x: half)
                        Capsule().fill(Theme.line).frame(width: max(w, 2))
                            .offset(x: item.diff >= 0 ? half : half - w)
                    }
                }
                .frame(height: 4)
                Text("\(item.yesDays) yes · \(item.noDays) no").font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
            }
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.question): readiness \(signed) points on yes days, from \(item.yesDays) yes and \(item.noDays) no days")
    }

    private var signed: String {
        let v = Int(item.diff.rounded())
        return v == 0 ? "0" : (v > 0 ? "+\(v)" : "−\(-v)")
    }
}

/// Add, rename, reorder, pause and delete questions.
struct QuestionEditor: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \JournalQuestion.order) private var questions: [JournalQuestion]
    @State private var newText = ""
    @State private var renaming: JournalQuestion?
    @State private var renameText = ""
    @State private var deleting: JournalQuestion?

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("New question, e.g. Took a nap?", text: $newText)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .fontWeight(.semibold)
                        .disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                ForEach(questions) { q in
                    HStack {
                        Button {
                            renameText = q.text
                            renaming = q
                        } label: {
                            Text(q.text).foregroundStyle(q.active ? Color.primary : Theme.text2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        Toggle("Ask daily", isOn: Binding(get: { q.active }, set: { q.active = $0 }))
                            .labelsHidden()
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { deleting = q }
                    }
                }
                .onMove(perform: move)
            } header: {
                Text("Questions")
            } footer: {
                Text("Tap to rename, switch off to stop asking, drag to reorder, swipe to delete.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .environment(\.editMode, .constant(.active))
        .tint(Theme.accent)
        .navigationTitle("Questions")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Rename question", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Question", text: $renameText)
            Button("Save") { rename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete this question?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete question and its answers", role: .destructive) { delete() }
            Button("Just stop asking it") { deleting?.active = false; deleting = nil }
        } message: {
            Text("Deleting also removes every past answer to it. Stopping keeps them.")
        }
    }

    private func add() {
        let text = newText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !questions.contains(where: { $0.text == text }) else { return }
        context.insert(JournalQuestion(text: text, order: (questions.map(\.order).max() ?? -1) + 1))
        newText = ""
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var list = questions
        list.move(fromOffsets: from, toOffset: to)
        for (i, q) in list.enumerated() { q.order = i }
    }

    /// Renaming carries every past answer across to the new wording.
    private func rename() {
        guard let q = renaming else { return }
        let text = renameText.trimmingCharacters(in: .whitespaces)
        renaming = nil
        guard !text.isEmpty, text != q.text, !questions.contains(where: { $0.text == text }) else { return }
        let old = q.text
        let answers = (try? context.fetch(FetchDescriptor<JournalAnswer>(predicate: #Predicate { $0.question == old }))) ?? []
        for a in answers {
            context.insert(JournalAnswer(day: a.day, question: text, yes: a.yes, note: a.note, source: a.source))
            context.delete(a)
        }
        let replacement = JournalQuestion(text: text, order: q.order, active: q.active)
        context.delete(q)
        context.insert(replacement)
    }

    private func delete() {
        guard let q = deleting else { return }
        let text = q.text
        try? context.delete(model: JournalAnswer.self, where: #Predicate { $0.question == text })
        context.delete(q)
        deleting = nil
    }
}

/// Days with answers, newest first: what you said yes to and any notes.
private struct JournalHistory: View {
    @Query(sort: \JournalAnswer.day, order: .reverse) private var answers: [JournalAnswer]

    var body: some View {
        let byDay = Dictionary(grouping: answers, by: \.day).sorted { $0.key > $1.key }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Past entries").font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                if byDay.isEmpty {
                    Text("Nothing yet.").foregroundStyle(Theme.text2).padding(.top, 12)
                }
                ForEach(Array(byDay.enumerated()), id: \.element.key) { i, entry in
                    let yes = entry.value.filter(\.yes).map(\.question).sorted()
                    let notes = entry.value.compactMap { a in a.note.map { "\(a.question) \($0)" } }
                    VStack(alignment: .leading, spacing: 4) {
                        if i > 0 { Hairline().padding(.bottom, 10) }
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.key.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                                .font(.body)
                            Spacer()
                            Text("\(yes.count) yes").font(.footnote).foregroundStyle(Theme.text2).monospacedDigit()
                        }
                        Text(yes.isEmpty ? "All no" : yes.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(notes, id: \.self) { n in
                            Text(n).font(.footnote).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 10)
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
}
