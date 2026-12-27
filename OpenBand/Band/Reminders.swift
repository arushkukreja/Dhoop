import Foundation
import Observation
import SwiftData
import UserNotifications

/// Local notifications: charge-the-strap alerts and the morning journal check-in.
/// Everything is scheduled on the phone; no server is involved.
@MainActor
@Observable
final class Reminders: NSObject {
    static let shared = Reminders()

    /// The day the journal pop-up should show, or nil when there is none.
    var journalDay: Date?

    private let center = UNUserNotificationCenter.current()
    private var defaults: UserDefaults { .standard }

    private static let batteryNotifiedKey = "batteryNotifiedLevel"
    private static let batteryWaitingKey = "batteryWaitingReading"
    private static let chargedNotifiedKey = "batteryChargedNotified"
    private static let journalPromptedKey = "journalPromptedDay"
    private static let journalShownKey = "journalShownDay"
    /// Used when no wake-up could be detected (app closed overnight, strap flat).
    private static let fallbackHour = 11

    /// Call as early as possible so taps that launch the app are delivered.
    func start() { center.delegate = self }

    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    // MARK: Stopped recording

    private static let stoppedID = "stopped-recording"
    private var stoppedArmed: (at: Date, charging: Bool)?

    /// Call for every recorded minute. Keeps one alert scheduled a little over 30 minutes ahead and
    /// moves it along while data arrives. iOS holds the alert, so it still arrives if Dhoop was closed.
    func recording(charging: Bool, now: Date = .now) {
        guard Self.shouldRearm(last: stoppedArmed, charging: charging, now: now) else { return }
        stoppedArmed = (now, charging)
        let content = UNMutableNotificationContent()
        content.title = "Dhoop stopped recording"
        content.body = charging
            ? "No heart rate since your strap went on the charger. Put it back on and open Dhoop."
            : "No heart rate for about 30 minutes. If you're wearing your strap, open Dhoop to reconnect."
        content.sound = .default
        center.removeDeliveredNotifications(withIdentifiers: [Self.stoppedID])
        center.add(UNNotificationRequest(identifier: Self.stoppedID, content: content, trigger:
            UNTimeIntervalNotificationTrigger(timeInterval: Self.stoppedDelay(charging: charging), repeats: false)))
    }

    /// The user tapped Disconnect, so silence is expected.
    func stoppedOnPurpose() {
        stoppedArmed = nil
        center.removePendingNotificationRequests(withIdentifiers: [Self.stoppedID])
    }

    /// Moved along at most every 5 minutes, so it fires 30–35 minutes after the last data.
    nonisolated static func shouldRearm(last: (at: Date, charging: Bool)?, charging: Bool, now: Date) -> Bool {
        guard let last else { return true }
        return last.charging != charging || now.timeIntervalSince(last.at) >= 5 * 60 || now < last.at
    }

    nonisolated static func stoppedDelay(charging: Bool) -> TimeInterval { charging ? 3 * 3600 : 35 * 60 }

    // MARK: Battery

    /// One alert each at 20, 10 and 5%, again after the strap has been charged.
    /// `charging` is nil until the strap has said whether it is on the charger.
    func batteryChanged(percent: Double, charging: Bool?, now: Date = .now) {
        let charged = Self.chargedStep(percent: percent, charging: charging,
                                       notified: defaults.object(forKey: Self.chargedNotifiedKey) as? Bool)
        defaults.set(charged.notified, forKey: Self.chargedNotifiedKey)
        if charged.alert {
            let content = UNMutableNotificationContent()
            content.title = "Strap charged"
            content.body = "Battery is at 100%. Put it back on to keep recording."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: "battery-full", content: content, trigger: nil))
        }
        let waiting = (defaults.object(forKey: Self.batteryWaitingKey) as? [Double]).flatMap {
            $0.count == 2 ? BatteryReading(percent: $0[0], at: Date(timeIntervalSince1970: $0[1])) : nil
        }
        let step = Self.batteryStep(.init(percent: percent, at: now), charging: charging,
                                    notified: defaults.object(forKey: Self.batteryNotifiedKey) as? Int, waiting: waiting)
        defaults.set(step.notified, forKey: Self.batteryNotifiedKey) // nil clears it
        defaults.set(step.waiting.map { [$0.percent, $0.at.timeIntervalSince1970] }, forKey: Self.batteryWaitingKey)
        guard step.alert else { return }
        let content = UNMutableNotificationContent()
        content.title = "Charge your strap"
        content.body = "Battery is at \(Int(percent))%."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "battery", content: content, trigger: nil))
    }

    /// One alert on reaching 100%, armed again once the strap drops below 95%.
    /// `notified` is nil before the first reading; a strap already full then only alerts if it is on the charger.
    nonisolated static func chargedStep(percent: Double, charging: Bool?, notified: Bool?) -> (notified: Bool, alert: Bool) {
        if percent >= 100 { return (true, notified == false || (notified == nil && charging == true)) }
        return (percent < 95 ? false : notified ?? false, false)
    }

    struct BatteryReading {
        let percent: Double
        let at: Date
    }

    /// `notified` is the lowest level already alerted since the last charge. `waiting` is a low
    /// reading taken while the charging state was unknown: it only alerts if a reading at least
    /// 4 minutes later hasn't gone up.
    nonisolated static func batteryStep(_ reading: BatteryReading, charging: Bool?, notified: Int?, waiting: BatteryReading?)
        -> (notified: Int?, alert: Bool, waiting: BatteryReading?) {
        let level = [5, 10, 20].first { reading.percent <= Double($0) }
        if charging == true || notified.map({ reading.percent >= Double($0 + 5) }) == true { return (level, false, nil) }
        guard let level, notified.map({ level < $0 }) ?? true else { return (notified, false, nil) }
        if charging == nil {
            guard let waiting else { return (notified, false, reading) }
            if reading.percent > waiting.percent { return (level, false, nil) } // rising: on the charger
            if reading.at.timeIntervalSince(waiting.at) < 4 * 60 { return (notified, false, waiting) }
        }
        return (level, true, nil)
    }

    // MARK: Journal

    /// Prompts for yesterday's journal once the night's sleep has ended. Safe to call often.
    func checkJournal(_ context: ModelContext, now: Date = .now) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today) else { return }
        let answered = ((try? context.fetchCount(FetchDescriptor<JournalAnswer>(
            predicate: #Predicate { $0.day == yesterday }))) ?? 0) > 0
        let hour = cal.component(.hour, from: now)
        var prompted = defaults.object(forKey: Self.journalPromptedKey) as? Date == today

        if !answered, !prompted, hour >= 5 {
            let from = today.addingTimeInterval(-6 * 3600)
            let minutes = (try? context.fetch(FetchDescriptor<MinuteSample>(
                predicate: #Predicate { $0.start >= from }, sortBy: [SortDescriptor(\.start)]))) ?? []
            let days = (try? context.fetch(FetchDescriptor<DaySummary>(
                predicate: #Predicate { $0.day < today }, sortBy: [SortDescriptor(\.day)]))) ?? []
            let sleep = Analysis.sleep(endingOn: now, minutes: minutes, usualHR: Analysis.usualSleepHR(days), now: now)
            // Awake for 20 minutes after at least 3 hours asleep, so a trip to the bathroom doesn't count.
            let woke = hour < 18 && sleep.map { $0.asleepMinutes >= 180 && now.timeIntervalSince($0.end) >= 20 * 60 } == true
            if woke {
                // Its own identifier, so clearing today's scheduled reminder below can't cancel it.
                post(journal: yesterday, id: "journal-now", trigger: nil)
            }
            // Past the fallback time the scheduled reminder has already been delivered.
            if woke || hour >= Self.fallbackHour {
                defaults.set(today, forKey: Self.journalPromptedKey)
                prompted = true
            }
        }

        scheduleFallbacks(today: today, now: now, skipToday: answered || prompted, cal: cal)

        if !answered, prompted, defaults.object(forKey: Self.journalShownKey) as? Date != today {
            journalDay = yesterday
        }
    }

    /// The pop-up appeared, so don't raise it again today.
    func journalShown() {
        defaults.set(Calendar.current.startOfDay(for: .now), forKey: Self.journalShownKey)
    }

    /// A week of 11 AM reminders, so the prompt still arrives if the app is closed.
    private func scheduleFallbacks(today: Date, now: Date, skipToday: Bool, cal: Calendar) {
        for offset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today),
                  let previous = cal.date(byAdding: .day, value: -1, to: day),
                  let fire = cal.date(bySettingHour: Self.fallbackHour, minute: 0, second: 0, of: day) else { continue }
            let id = Self.journalID(day, cal)
            if offset == 0, skipToday || fire <= now {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                continue
            }
            let parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            post(journal: previous, id: id, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
    }

    private static func journalID(_ day: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        return "journal-\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    private func post(journal day: Date, id: String, trigger: UNNotificationTrigger?) {
        let content = UNMutableNotificationContent()
        content.title = "Fill in your journal"
        content.body = "How was \(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))?"
        content.sound = .default
        content.userInfo = ["journalDay": day.timeIntervalSince1970]
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

extension Reminders: UNUserNotificationCenterDelegate {
    /// Show the banner even while Dhoop is on screen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if let stamp = response.notification.request.content.userInfo["journalDay"] as? Double {
            Task { @MainActor in Reminders.shared.journalDay = Date(timeIntervalSince1970: stamp) }
        }
        completionHandler()
    }
}
