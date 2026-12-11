import Foundation
import WhoopBLE

/// Turns the strap's ~100 Hz accelerometer/gyro stream into per-second and per-minute
/// movement numbers. Fed off the main actor; read from BandManager under a lock.
final class MotionAccumulator: @unchecked Sendable {
    struct MinuteMotion {
        let activity: Double     // mean per-second acceleration range, milli-g
        let stillSeconds: Int
    }

    struct Live: Equatable {
        var accel: (x: Float, y: Float, z: Float) = (0, 0, 0)
        var gyro: (x: Float, y: Float, z: Float) = (0, 0, 0)
        var samplesPerSecond: Int = 0
        var stillForSeconds: Int = 0

        static func == (a: Live, b: Live) -> Bool {
            a.samplesPerSecond == b.samplesPerSecond && a.stillForSeconds == b.stillForSeconds
                && a.accel == b.accel && a.gyro == b.gyro
        }
    }

    private struct Second {
        var start: Int
        var minMag: Float = .greatestFiniteMagnitude
        var maxMag: Float = 0
        var maxGyro: Float = 0
        var count = 0
    }

    private let lock = NSLock()
    private var second: Second?
    private var minutes: [Date: (rangeSum: Double, seconds: Int, still: Int)] = [:]
    private var live = Live()
    private var stillRun = 0

    /// Movement under these limits within one second counts as still.
    private let stillRangeG: Float = 0.03
    private let stillGyro: Float = 0.15

    func add(_ s: WhoopImuSample, at now: Date = Date()) {
        let mag = (s.accelerometerX * s.accelerometerX + s.accelerometerY * s.accelerometerY + s.accelerometerZ * s.accelerometerZ).squareRoot()
        let gyro = (s.gyroscopeX * s.gyroscopeX + s.gyroscopeY * s.gyroscopeY + s.gyroscopeZ * s.gyroscopeZ).squareRoot()
        let sec = Int(now.timeIntervalSince1970)
        lock.lock(); defer { lock.unlock() }
        live.accel = (s.accelerometerX, s.accelerometerY, s.accelerometerZ)
        live.gyro = (s.gyroscopeX, s.gyroscopeY, s.gyroscopeZ)
        if let current = second, current.start != sec { close(current) }
        if second == nil || second!.start != sec { second = Second(start: sec) }
        second!.minMag = min(second!.minMag, mag)
        second!.maxMag = max(second!.maxMag, mag)
        second!.maxGyro = max(second!.maxGyro, gyro)
        second!.count += 1
    }

    private func close(_ s: Second) {
        guard s.count >= 5 else { return }
        let range = Double(s.maxMag - s.minMag) * 1000
        let still = s.maxMag - s.minMag < stillRangeG && s.maxGyro < stillGyro
        stillRun = still ? stillRun + 1 : 0
        live.samplesPerSecond = s.count
        live.stillForSeconds = stillRun
        let date = Date(timeIntervalSince1970: TimeInterval(s.start))
        let minute = Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
        var m = minutes[minute] ?? (0, 0, 0)
        m.rangeSum += range
        m.seconds += 1
        if still { m.still += 1 }
        minutes[minute] = m
    }

    /// Removes and returns the movement summary for a finished minute.
    func takeMinute(_ start: Date) -> MinuteMotion? {
        lock.lock(); defer { lock.unlock() }
        if let current = second, current.start < Int(start.timeIntervalSince1970) + 60, current.start >= Int(start.timeIntervalSince1970) {
            close(current); second = nil
        }
        // Drop anything older than the requested minute so the dictionary can't grow.
        minutes = minutes.filter { $0.key >= start }
        guard let m = minutes.removeValue(forKey: start), m.seconds >= 10 else { return nil }
        return MinuteMotion(activity: m.rangeSum / Double(m.seconds), stillSeconds: Int((Double(m.still) / Double(m.seconds) * 60).rounded()))
    }

    var snapshot: Live {
        lock.lock(); defer { lock.unlock() }
        return live
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        second = nil
        minutes = [:]
        live = Live()
        stillRun = 0
    }
}

/// Unit quaternion helpers for the orientation carried in every realtime sample.
struct Orientation: Equatable {
    var w: Float, x: Float, y: Float, z: Float

    var isValid: Bool {
        let n = w * w + x * x + y * y + z * z
        return n > 0.5 && n < 1.5
    }

    /// Rotation between two orientations, in degrees.
    func degrees(to other: Orientation) -> Double {
        let dot = abs(Double(w * other.w + x * other.x + y * other.y + z * other.z))
        return 2 * acos(min(dot, 1)) * 180 / .pi
    }

    /// Tilt of the strap's face away from straight up, in degrees (0 = face up, 180 = face down).
    var tilt: Double {
        // Third column of the rotation matrix = the strap's z axis in world coordinates.
        let zz = 1 - 2 * (x * x + y * y)
        return acos(Double(max(-1, min(1, zz)))) * 180 / .pi
    }
}
