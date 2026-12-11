import Foundation
import HealthKit
import SwiftData

/// One day of history from another app, in OpenBand's units. Sleep fields describe the night that ended on `day`.
struct ImportedDay {
    var day: Date
    var readiness: Int?
    var restingHR: Double?
    var hrv: Double?            // RMSSD, ms (WHOOP only; Apple's SDNN is not comparable)
    var respiratoryRate: Double?
    var effort: Double?         // 0–21
    var sleepMinutes: Int?
    var inBedMinutes: Int?
    var awakeMinutes: Int?
    var sleepNeedMinutes: Int?
    var sleepStart: Date?
    var sleepEnd: Date?
    var avgHR: Double?
    var maxHR: Int?

    init(day: Date) { self.day = Calendar.current.startOfDay(for: day) }

    var isEmpty: Bool {
        readiness == nil && restingHR == nil && hrv == nil && respiratoryRate == nil && effort == nil && sleepMinutes == nil
    }
}

struct ImportResult {
    var added = 0       // new days
    var filled = 0      // days already there that gained or updated numbers
    var first: Date?
    var last: Date?

    var summary: String {
        guard added + filled > 0, let first, let last else { return "Nothing new to import." }
        let span = "\(first.formatted(.dateTime.month(.abbreviated).day().year())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        var parts = ["\(added) days added"]
        if filled > 0 { parts.append("\(filled) updated") }
        return parts.joined(separator: ", ") + " · " + span
    }
}

enum HistoryImport {
    enum Source: String { case whoop, health }

    enum Failure: LocalizedError {
        case notWhoop(String)
        case unreadable(String)
        case healthUnavailable
        case nothingFound

        var errorDescription: String? {
            switch self {
            case .notWhoop(let name): "\(name) isn't a WHOOP export file. Pick physiological_cycles.csv or sleeps.csv."
            case .unreadable(let name): name.hasPrefix("Couldn") || name.contains(" ") ? name : "Couldn't read \(name)."
            case .healthUnavailable: "Apple Health isn't available on this device."
            case .nothingFound: "No sleep, resting heart rate or breathing data found. Check Settings › Health › Data Access & Devices › Dhoop."
            }
        }
    }

    // MARK: Save

    /// Adds days OpenBand doesn't have. Days it recorded itself keep their own numbers; only empty fields are filled.
    /// A day imported earlier from the same app is replaced with the newer copy.
    @MainActor
    static func save(_ days: [ImportedDay], source: Source, context: ModelContext) throws -> ImportResult {
        let existing = (try? context.fetch(FetchDescriptor<DaySummary>())) ?? []
        var byDay = Dictionary(existing.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        let today = Calendar.current.startOfDay(for: .now)
        var result = ImportResult()

        for d in days.sorted(by: { $0.day < $1.day }) where d.day < today && !d.isEmpty {
            if let row = byDay[d.day] {
                let overwrite = row.source == source.rawValue
                guard apply(d, to: row, overwrite: overwrite) else { continue }
                result.filled += 1
            } else {
                let row = DaySummary(day: d.day, recordedMinutes: 0, restingHR: nil, sleepMinutes: nil, stillPercent: nil, nightRMSSD: nil, effort: 0)
                row.version = Analysis.summaryVersion
                row.source = source.rawValue
                _ = apply(d, to: row, overwrite: true)
                context.insert(row)
                byDay[d.day] = row
                result.added += 1
            }
            result.first = min(result.first ?? d.day, d.day)
            result.last = max(result.last ?? d.day, d.day)
        }
        try context.save()
        return result
    }

    /// Copies fields across; returns whether anything changed.
    private static func apply(_ d: ImportedDay, to row: DaySummary, overwrite: Bool) -> Bool {
        var changed = false
        func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<DaySummary, T?>, _ v: T?) {
            guard let v, overwrite || row[keyPath: kp] == nil, row[keyPath: kp] != v else { return }
            row[keyPath: kp] = v
            changed = true
        }
        set(\.readiness, d.readiness)
        set(\.restingHR, d.restingHR)
        set(\.nightRMSSD, d.hrv)
        set(\.respiratoryRate, d.respiratoryRate)
        set(\.effortScore, d.effort)
        set(\.sleepMinutes, d.sleepMinutes)
        set(\.inBedMinutes, d.inBedMinutes)
        set(\.awakeMinutes, d.awakeMinutes)
        set(\.sleepNeedMinutes, d.sleepNeedMinutes)
        set(\.sleepStart, d.sleepStart)
        set(\.sleepEnd, d.sleepEnd)
        set(\.avgHR, d.avgHR)
        set(\.maxHR, d.maxHR)
        return changed
    }

    // MARK: WHOOP files

    static let lastMessageKey = "import.lastMessage"

    /// Reads WHOOP export files (physiological_cycles, sleeps, workouts and journal_entries),
    /// merges them per day and saves. Returns a one-line summary.
    @MainActor
    static func importWhoop(_ urls: [URL], context: ModelContext) throws -> String {
        var days: [ImportedDay] = []
        var workouts: [ImportedWorkout] = []
        var journal: [JournalRow] = []
        var problems: [String] = []
        let known = ["physiological_cycles", "sleeps", "workouts", "journal_entries"]
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                if let w = parseWhoopWorkouts(text) { workouts += w; continue }
                if let j = parseWhoopJournal(text) { journal += j; continue }
                days += try parseWhoop(text, name: url.lastPathComponent)
            } catch {
                if known.contains(where: name.hasPrefix) || urls.count == 1 {
                    problems.append((error as? LocalizedError)?.errorDescription ?? "Couldn't read \(url.lastPathComponent).")
                }
            }
        }
        // physiological_cycles.csv and sleeps.csv describe the same nights; merge them per day.
        var merged: [Date: ImportedDay] = [:]
        for d in days {
            guard var m = merged[d.day] else { merged[d.day] = d; continue }
            m.readiness = m.readiness ?? d.readiness; m.restingHR = m.restingHR ?? d.restingHR; m.hrv = m.hrv ?? d.hrv
            m.respiratoryRate = m.respiratoryRate ?? d.respiratoryRate; m.effort = m.effort ?? d.effort
            m.sleepMinutes = m.sleepMinutes ?? d.sleepMinutes; m.inBedMinutes = m.inBedMinutes ?? d.inBedMinutes
            m.awakeMinutes = m.awakeMinutes ?? d.awakeMinutes; m.sleepNeedMinutes = m.sleepNeedMinutes ?? d.sleepNeedMinutes
            m.sleepStart = m.sleepStart ?? d.sleepStart; m.sleepEnd = m.sleepEnd ?? d.sleepEnd
            m.avgHR = m.avgHR ?? d.avgHR; m.maxHR = m.maxHR ?? d.maxHR
            merged[d.day] = m
        }
        guard !merged.isEmpty || !workouts.isEmpty || !journal.isEmpty else { throw Failure.unreadable(problems.first ?? "that file") }
        var parts: [String] = []
        if !merged.isEmpty { parts.append(try save(Array(merged.values), source: .whoop, context: context).summary) }
        if !workouts.isEmpty { parts.append("\(try saveWorkouts(workouts, context: context)) workouts") }
        if !journal.isEmpty { parts.append("\(try saveJournal(journal, context: context)) journal days") }
        return "WHOOP: " + parts.joined(separator: " · ") + (problems.isEmpty ? "" : " · " + problems.joined(separator: " "))
    }

    /// Imports any WHOOP export dropped into the app's folder (Files › On My iPhone › Dhoop),
    /// then moves those files into an "Imported" folder so they're read once.
    @MainActor
    static func importInbox(context: ModelContext) {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
              let walker = fm.enumerator(at: docs, includingPropertiesForKeys: nil) else { return }
        let done = docs.appendingPathComponent("Imported", isDirectory: true)
        var found: [URL] = []
        for case let url as URL in walker {
            // Compare resolved paths: on device /var and /private/var name the same folder.
            if url.resolvingSymlinksInPath().path.hasPrefix(done.resolvingSymlinksInPath().path) { walker.skipDescendants(); continue }
            let name = url.lastPathComponent.lowercased()
            if url.pathExtension.lowercased() == "csv", ["physiological_cycles", "sleeps", "workouts", "journal_entries"].contains(where: name.hasPrefix) {
                found.append(url)
            }
        }
        guard !found.isEmpty else { return }
        let message: String
        do { message = try importWhoop(found, context: context) } catch { message = error.localizedDescription }
        UserDefaults.standard.set(message, forKey: lastMessageKey)
        try? fm.createDirectory(at: done, withIntermediateDirectories: true)
        for url in found {
            let target = done.appendingPathComponent(url.lastPathComponent)
            guard url.resolvingSymlinksInPath() != target.resolvingSymlinksInPath() else { continue }
            try? fm.removeItem(at: target)
            try? fm.moveItem(at: url, to: target)
        }
    }

    // MARK: WHOOP journal

    struct JournalRow {
        let day: Date
        let question: String
        let yes: Bool
        let note: String?
    }

    /// Reads journal_entries.csv. Returns nil if the file isn't a journal file.
    /// WHOOP files each answer under its cycle, which starts at sleep onset; the day is the one that cycle covers.
    static func parseWhoopJournal(_ text: String) -> [JournalRow]? {
        let rows = CSV.parse(text)
        guard let header = rows.first else { return nil }
        let cols = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ key: String) -> Int? { cols.firstIndex { $0.contains(key) } }
        guard let q = col("question text"), let a = col("answered yes"), let start = col("cycle start") else { return nil }
        let notes = col("notes")
        return rows.dropFirst().compactMap { r in
            guard r.count > max(q, a, start), let s = WhoopDate.parse(r[start].trimmingCharacters(in: .whitespaces)) else { return nil }
            let question = r[q].trimmingCharacters(in: .whitespaces)
            guard !question.isEmpty else { return nil }
            let note = notes.flatMap { $0 < r.count ? r[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil }
            return JournalRow(day: s.addingTimeInterval(6 * 3600), question: question,
                              yes: r[a].trimmingCharacters(in: .whitespaces).lowercased() == "true",
                              note: note?.isEmpty == false ? note : nil)
        }
    }

    /// Saves imported answers and adds any new questions. Answers typed in Dhoop are never overwritten.
    /// Returns the number of days covered.
    @MainActor
    static func saveJournal(_ rows: [JournalRow], context: ModelContext) throws -> Int {
        let answers = (try? context.fetch(FetchDescriptor<JournalAnswer>())) ?? []
        var byKey = Dictionary(answers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let questions = (try? context.fetch(FetchDescriptor<JournalQuestion>())) ?? []
        var known = Set(questions.map(\.text))
        var order = (questions.map(\.order).max() ?? -1) + 1
        // New questions go in by how often they were answered.
        let counts = Dictionary(grouping: rows, by: \.question).mapValues(\.count)
        for (text, _) in counts.sorted(by: { $0.value > $1.value }) where !known.contains(text) {
            context.insert(JournalQuestion(text: text, order: order))
            order += 1
            known.insert(text)
        }
        var days = Set<Date>()
        for r in rows {
            let key = JournalAnswer.key(r.day, r.question)
            if let old = byKey[key] {
                guard old.source != nil else { continue }
                old.yes = r.yes
                old.note = r.note ?? old.note
            } else {
                let new = JournalAnswer(day: r.day, question: r.question, yes: r.yes, note: r.note, source: Source.whoop.rawValue)
                context.insert(new)
                byKey[key] = new
            }
            days.insert(Calendar.current.startOfDay(for: r.day))
        }
        try context.save()
        return days.count
    }

    // MARK: WHOOP workouts

    /// Reads workouts.csv. Returns nil if the file isn't a workouts file.
    static func parseWhoopWorkouts(_ text: String) -> [ImportedWorkout]? {
        let rows = CSV.parse(text)
        guard let header = rows.first else { return nil }
        let cols = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ key: String) -> Int? { cols.firstIndex { $0.contains(key) } }
        guard let startCol = col("workout start time") else { return nil }
        let endCol = col("workout end time"), name = col("activity name"), strain = col("activity strain"),
            cal = col("energy burned"), maxHR = col("max hr"), avgHR = col("average hr"), dur = col("duration")
        let zoneCols = (1...5).map { col("hr zone \($0)") }

        var out: [ImportedWorkout] = []
        for r in rows.dropFirst() {
            func str(_ i: Int?) -> String? {
                guard let i, i < r.count else { return nil }
                let s = r[i].trimmingCharacters(in: .whitespaces)
                return s.isEmpty ? nil : s
            }
            func num(_ i: Int?) -> Double? { str(i).flatMap { Double($0) } }
            guard let start = str(startCol).flatMap(WhoopDate.parse) else { continue }
            let end = str(endCol).flatMap(WhoopDate.parse) ?? start.addingTimeInterval((num(dur) ?? 0) * 60)
            out.append(ImportedWorkout(
                start: start, end: end, activity: str(name) ?? "Workout",
                strain: num(strain), calories: num(cal),
                maxHR: num(maxHR).map { Int($0.rounded()) }, avgHR: num(avgHR).map { Int($0.rounded()) },
                zones: zoneCols.map { num($0) ?? 0 }, source: Source.whoop.rawValue))
        }
        return out
    }

    /// Adds workouts, replacing any earlier import with the same start time. Returns how many were saved.
    @MainActor
    static func saveWorkouts(_ workouts: [ImportedWorkout], context: ModelContext) throws -> Int {
        let existing = (try? context.fetch(FetchDescriptor<ImportedWorkout>())) ?? []
        let byStart = Dictionary(existing.map { ($0.start, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<Date>()
        for w in workouts where seen.insert(w.start).inserted {
            if let old = byStart[w.start] { context.delete(old) }
            context.insert(w)
        }
        try context.save()
        return seen.count
    }

    // MARK: WHOOP

    /// Reads WHOOP's data export: physiological_cycles.csv (recovery, HRV, strain and sleep) or sleeps.csv.
    static func parseWhoop(_ text: String, name: String) throws -> [ImportedDay] {
        let rows = CSV.parse(text)
        guard let header = rows.first else { throw Failure.unreadable(name) }
        let cols = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func col(_ key: String) -> Int? { cols.firstIndex { $0.contains(key) } }

        let wake = col("wake onset")
        let cycleStart = col("cycle start")
        guard wake != nil || col("recovery score") != nil else { throw Failure.notWhoop(name) }

        let c = (recovery: col("recovery score"), rhr: col("resting heart rate"), hrv: col("heart rate variability"),
                 strain: col("day strain"), maxHR: col("max hr"), avgHR: col("average hr"),
                 onset: col("sleep onset"), resp: col("respiratory rate"), asleep: col("asleep duration"),
                 inBed: col("in bed duration"), awake: col("awake duration"), need: col("sleep need"), nap: col("nap"))

        var out: [Date: ImportedDay] = [:]
        for r in rows.dropFirst() {
            func str(_ i: Int?) -> String? {
                guard let i, i < r.count else { return nil }
                let s = r[i].trimmingCharacters(in: .whitespaces)
                return s.isEmpty ? nil : s
            }
            func num(_ i: Int?) -> Double? { str(i).flatMap { Double($0) } }
            if str(c.nap)?.lowercased() == "true" { continue }

            // The day is the morning you woke up; strain for that cycle belongs to the same day.
            let end = str(wake).flatMap(WhoopDate.parse)
            let start = str(cycleStart).flatMap(WhoopDate.parse)
            guard let anchor = end ?? start.map({ $0.addingTimeInterval(12 * 3600) }) else { continue }
            var d = out[Calendar.current.startOfDay(for: anchor)] ?? ImportedDay(day: anchor)

            d.readiness = num(c.recovery).map { Int($0.rounded()) } ?? d.readiness
            d.restingHR = num(c.rhr) ?? d.restingHR
            d.hrv = num(c.hrv) ?? d.hrv
            d.effort = num(c.strain) ?? d.effort
            d.maxHR = num(c.maxHR).map { Int($0.rounded()) } ?? d.maxHR
            d.avgHR = num(c.avgHR) ?? d.avgHR
            d.respiratoryRate = num(c.resp) ?? d.respiratoryRate
            d.sleepMinutes = num(c.asleep).map { Int($0.rounded()) } ?? d.sleepMinutes
            d.inBedMinutes = num(c.inBed).map { Int($0.rounded()) } ?? d.inBedMinutes
            d.awakeMinutes = num(c.awake).map { Int($0.rounded()) } ?? d.awakeMinutes
            d.sleepNeedMinutes = num(c.need).map { Int($0.rounded()) } ?? d.sleepNeedMinutes
            d.sleepStart = str(c.onset).flatMap(WhoopDate.parse) ?? d.sleepStart
            d.sleepEnd = end ?? d.sleepEnd
            out[d.day] = d
        }
        return Array(out.values)
    }

    // MARK: Apple Health

    static var healthAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Sleep, resting heart rate and breathing rate for the last `days` days.
    /// HRV is left out on purpose: Apple stores SDNN, which doesn't compare with OpenBand's RMSSD.
    static func readHealth(days: Int = 365) async throws -> [ImportedDay] {
        guard healthAvailable else { throw Failure.healthUnavailable }
        let store = HKHealthStore()
        let rhrType = HKQuantityType(.restingHeartRate)
        let respType = HKQuantityType(.respiratoryRate)
        let sleepType = HKCategoryType(.sleepAnalysis)
        try await store.requestAuthorization(toShare: [], read: [rhrType, respType, sleepType])

        let cal = Calendar.current
        let end = cal.startOfDay(for: .now)
        let start = cal.date(byAdding: .day, value: -days, to: end)!
        var out: [Date: ImportedDay] = [:]

        // Daily averages for the two quantities.
        let bpm = HKUnit.count().unitDivided(by: .minute())
        for (type, assign) in [(rhrType, { (d: inout ImportedDay, v: Double) in d.restingHR = v }),
                               (respType, { (d: inout ImportedDay, v: Double) in d.respiratoryRate = v })] {
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: HKSamplePredicate.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
                options: .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
            let collection = try await query.result(for: store)
            collection.enumerateStatistics(from: start, to: end) { stats, _ in
                guard let v = stats.averageQuantity()?.doubleValue(for: bpm) else { return }
                let day = cal.startOfDay(for: stats.startDate)
                var d = out[day] ?? ImportedDay(day: day)
                assign(&d, v)
                out[day] = d
            }
        }

        // Sleep: group each night's samples by the app that wrote them and keep the most complete one,
        // so an iPhone estimate and a Watch recording of the same night aren't added together.
        let sleepQuery = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-12 * 3600), end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = try await sleepQuery.result(for: store)
        var nights: [Date: [String: [HKCategorySample]]] = [:]
        for s in samples {
            // A night belongs to the day you woke up; anything ending after 6 PM counts toward tomorrow.
            let wakeDay = cal.component(.hour, from: s.endDate) >= 18
                ? cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: s.endDate))!
                : cal.startOfDay(for: s.endDate)
            nights[wakeDay, default: [:]][s.sourceRevision.source.bundleIdentifier, default: []].append(s)
        }
        let asleepValues: Set<Int> = [HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                                      HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                                      HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                                      HKCategoryValueSleepAnalysis.asleepREM.rawValue]
        func minutes(_ xs: [HKCategorySample]) -> Int { Int(xs.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } / 60) }

        for (day, bySource) in nights where day < end {
            let best = bySource.values.max { minutes($0.filter { asleepValues.contains($0.value) }) < minutes($1.filter { asleepValues.contains($0.value) }) } ?? []
            let asleep = best.filter { asleepValues.contains($0.value) }
            guard !asleep.isEmpty else { continue }
            let awake = best.filter { $0.value == HKCategoryValueSleepAnalysis.awake.rawValue }
            let inBed = best.filter { $0.value == HKCategoryValueSleepAnalysis.inBed.rawValue }
            let first = best.map(\.startDate).min()!, last = best.map(\.endDate).max()!
            var d = out[day] ?? ImportedDay(day: day)
            d.sleepMinutes = minutes(asleep)
            d.awakeMinutes = minutes(awake)
            d.inBedMinutes = max(inBed.isEmpty ? 0 : minutes(inBed), Int(last.timeIntervalSince(first) / 60))
            d.sleepStart = asleep.map(\.startDate).min()
            d.sleepEnd = asleep.map(\.endDate).max()
            out[day] = d
        }

        let result = out.values.filter { !$0.isEmpty }
        if result.isEmpty { throw Failure.nothingFound }
        return Array(result)
    }
}

/// WHOOP writes local times like "2024-03-05 22:41:07".
private enum WhoopDate {
    static let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "MM/dd/yyyy HH:mm:ss", "MM/dd/yyyy HH:mm"]
    static let formatters: [DateFormatter] = formats.map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        return f
    }
    static func parse(_ s: String) -> Date? {
        for f in formatters { if let d = f.date(from: s) { return d } }
        return try? Date(s, strategy: .iso8601)
    }
}

/// A small CSV reader: quoted fields, doubled quotes, commas and newlines inside quotes.
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = text.makeIterator()
        var pending: Character?
        while let ch = pending ?? chars.next() {
            pending = nil
            if quoted {
                if ch == "\"" {
                    if let next = chars.next() {
                        if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                    } else { quoted = false }
                } else { field.append(ch) }
            } else {
                switch ch {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n", "\r":
                    row.append(field); field = ""
                    if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                    row = []
                default: field.append(ch)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        // Strip a byte-order mark from the first header cell.
        if var first = rows.first, let h = first.first, h.hasPrefix("\u{FEFF}") {
            first[0] = String(h.dropFirst()); rows[0] = first
        }
        return rows
    }
}
