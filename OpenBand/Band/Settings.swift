import Foundation

/// UserDefaults keys and derived values shared across screens.
enum Settings {
    static let ageKey = "age"
    static let maxHRSeenKey = "maxHRSeen"
    static let maxHROverrideKey = "maxHROverride"
    static let motionKey = "recordMotion"
    static let doubleTapKey = "doubleTapMarkers"
    static let alarmOnKey = "alarmOn"
    static let alarmMinutesKey = "alarmMinutes" // minutes after midnight
    static let askedAgeKey = "askedAge"
    static let sleepNeedKey = "sleepNeedMinutes" // baseline sleep need
    /// True from the first successful Connect until the user taps Disconnect: the app then
    /// reconnects by itself at launch and after any drop.
    static let wantsConnectionKey = "wantsConnection"
    static let strapIDKey = "lastStrapID"
    static let strapNameKey = "lastStrapName"

    static let sleepOverridesKey = "sleepOverrides"
    /// Bumped whenever a manual sleep time changes, so screens know to rebuild their summaries.
    static let sleepOverrideRevisionKey = "sleepOverrideRevision"

    private static func dayKey(_ day: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// A sleep window the user entered for the night ending on `day`, if any.
    static func sleepOverride(for day: Date) -> (start: Date, end: Date)? {
        let all = UserDefaults.standard.dictionary(forKey: sleepOverridesKey) as? [String: [Double]] ?? [:]
        guard let v = all[dayKey(day)], v.count == 2, v[1] > v[0] else { return nil }
        return (Date(timeIntervalSince1970: v[0]), Date(timeIntervalSince1970: v[1]))
    }

    /// Sets (or with nil, clears) the sleep window for the night ending on `day`.
    static func setSleepOverride(_ window: (start: Date, end: Date)?, for day: Date) {
        var all = UserDefaults.standard.dictionary(forKey: sleepOverridesKey) as? [String: [Double]] ?? [:]
        if let window { all[dayKey(day)] = [window.start.timeIntervalSince1970, window.end.timeIntervalSince1970] }
        else { all.removeValue(forKey: dayKey(day)) }
        UserDefaults.standard.set(all, forKey: sleepOverridesKey)
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: sleepOverrideRevisionKey) + 1, forKey: sleepOverrideRevisionKey)
    }

    /// Older versions let a night be saved before it happened. Those can't be real, so drop them.
    static func removeFutureSleep(now: Date = .now) {
        let all = UserDefaults.standard.dictionary(forKey: sleepOverridesKey) as? [String: [Double]] ?? [:]
        let past = all.filter { ($0.value.last ?? 0) <= now.timeIntervalSince1970 }
        if past.count != all.count { UserDefaults.standard.set(past, forKey: sleepOverridesKey) }
    }

    // MARK: Naps

    static let napsKey = "naps"
    static let dismissedNapsKey = "dismissedNaps"

    struct Nap: Hashable, Identifiable {
        let start: Date
        let end: Date
        var id: Date { start }
        var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
        func overlaps(_ s: Date, _ e: Date) -> Bool { start < e && s < end }
    }

    private static func windows(_ key: String) -> [Nap] {
        (UserDefaults.standard.array(forKey: key) as? [[Double]] ?? [])
            .filter { $0.count == 2 && $0[1] > $0[0] }
            .map { Nap(start: Date(timeIntervalSince1970: $0[0]), end: Date(timeIntervalSince1970: $0[1])) }
            .sorted { $0.start < $1.start }
    }

    private static func store(_ naps: [Nap], _ key: String) {
        let d = UserDefaults.standard
        d.set(naps.map { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }, forKey: key)
        d.set(d.integer(forKey: sleepOverrideRevisionKey) + 1, forKey: sleepOverrideRevisionKey)
    }

    /// Naps the user added or confirmed, oldest first. Kept apart from night sleep.
    static var naps: [Nap] { windows(napsKey) }
    static var dismissedNaps: [Nap] { windows(dismissedNapsKey) }

    /// Naps from today and the `days` before it, newest first.
    static func naps(lastDays days: Int, now: Date = .now) -> [Nap] {
        let from = Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: now))!
        return naps.filter { $0.start >= from }.reversed()
    }

    static func addNap(_ nap: Nap, replacing old: Nap? = nil) { store(naps.filter { $0 != old } + [nap], napsKey) }
    static func removeNap(_ nap: Nap) { store(naps.filter { $0 != nap }, napsKey) }
    /// "Not a nap": the same stretch isn't suggested again.
    static func dismissNap(_ nap: Nap) { store(dismissedNaps.suffix(50) + [nap], dismissedNapsKey) }

    static func register() {
        UserDefaults.standard.register(defaults: [
            motionKey: true,
            doubleTapKey: true,
            alarmMinutesKey: 7 * 60,
            sleepNeedKey: 8 * 60,
        ])
    }

    /// Age-predicted maximum (208 − 0.7 × age), raised by the highest heart rate ever recorded.
    /// A manual value in Band settings wins over both.
    static func maxHR(age: Int, seen: Int, override: Int) -> Int {
        if override > 0 { return override }
        let predicted = age > 0 ? Int((208 - 0.7 * Double(age)).rounded()) : 190
        return max(predicted, seen)
    }

    static var currentMaxHR: Int {
        let d = UserDefaults.standard
        return maxHR(age: d.integer(forKey: ageKey), seen: d.integer(forKey: maxHRSeenKey), override: d.integer(forKey: maxHROverrideKey))
    }

    /// Next occurrence of a time of day, at least a minute away.
    static func nextAlarmDate(minutes: Int, from now: Date = .now) -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now).addingTimeInterval(TimeInterval(minutes * 60))
        return today > now.addingTimeInterval(60) ? today : cal.date(byAdding: .day, value: 1, to: today)!
    }
}
