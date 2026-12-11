import Foundation

/// Point-in-time view of what the strap has sent and acknowledged on this connection.
public struct WhoopBleDiagnostics: Sendable {
    public var state = "idle"
    public var bluetooth = "uninitialized"
    public var hasCommandChannel = false
    public var dataChannelNotifying = false
    /// Notifications on the data characteristic (heart rate, beats, optical, IMU).
    public var dataNotifications = 0
    public var dataBytes = 0
    public var lastDataAt: Date?
    public var lastDataHex: String?
    /// Frames on the events characteristic (alarm, double-tap, battery).
    public var eventFrames = 0
    public var watchdogRetries = 0
    /// Standard Bluetooth Heart Rate service: not checked / checking / absent / found / subscribed.
    public var standardHeartRateStatus = "not checked"
    public var standardHeartRateFrames = 0
    public var lastWriteError: String?
    /// Newest last, e.g. "03 heart-rate → ok".
    public var commandsSent: [String] = []
    public var responses: [String] = []

    /// Plain-text report for sharing.
    public var report: String {
        var lines = [
            "state: \(state)   bluetooth: \(bluetooth)",
            "command channel: \(hasCommandChannel)   data notifying: \(dataChannelNotifying)",
            "data notifications: \(dataNotifications) (\(dataBytes) bytes)",
            "last data: \(lastDataAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "never")",
            "event frames: \(eventFrames)   watchdog resends: \(watchdogRetries)",
            "standard heart-rate service: \(standardHeartRateStatus), frames: \(standardHeartRateFrames)",
            "last write error: \(lastWriteError ?? "none")",
        ]
        if let hex = lastDataHex { lines.append("last data frame: \(hex)") }
        lines.append("sent: " + (commandsSent.isEmpty ? "none" : commandsSent.joined(separator: ", ")))
        lines.append("replies:")
        lines += responses.map { "  " + $0 }
        return lines.joined(separator: "\n")
    }
}

/// Thread-safe recorder behind ``WhoopBleClient/diagnostics``.
final class WhoopBleDiagnosticsLog: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot = WhoopBleDiagnostics()

    func reset() {
        lock.withLock {
            snapshot = WhoopBleDiagnostics()
        }
    }

    func recordSent(_ command: UInt8) {
        lock.withLock {
            snapshot.commandsSent.append(Self.hex(command))
            if snapshot.commandsSent.count > 12 { snapshot.commandsSent.removeFirst() }
        }
    }

    func recordData(_ data: Data) {
        lock.withLock {
            snapshot.dataNotifications += 1
            snapshot.dataBytes += data.count
            snapshot.lastDataAt = Date()
            snapshot.lastDataHex = data.prefix(40).map { String(format: "%02x", $0) }.joined()
        }
    }

    func recordEvent() { lock.withLock { snapshot.eventFrames += 1 } }
    func recordStandardHeartRate() { lock.withLock { snapshot.standardHeartRateFrames += 1 } }
    func recordWatchdogRetry() { lock.withLock { snapshot.watchdogRetries += 1 } }

    /// Command replies read: type 0x24, then strap sequence, command, request sequence, result.
    func recordResponse(_ data: Data) {
        let b = Array(data)
        let text: String
        if b.count >= 13, b[0] == 0xAA, b[8] == 0x24 {
            let result = b[12]
            text = "cmd \(Self.hex(b[10])) request #\(b[11]) → result \(result)\(result == 1 ? " (ok)" : "")"
        } else {
            text = "\(b.count) bytes: " + b.prefix(24).map { String(format: "%02x", $0) }.joined()
        }
        lock.withLock {
            snapshot.responses.append(text)
            if snapshot.responses.count > 10 { snapshot.responses.removeFirst() }
        }
    }

    func read(_ fill: (inout WhoopBleDiagnostics) -> Void) -> WhoopBleDiagnostics {
        lock.withLock {
            var copy = snapshot
            fill(&copy)
            return copy
        }
    }

    private static func hex(_ byte: UInt8) -> String { String(format: "0x%02x", byte) }
}
