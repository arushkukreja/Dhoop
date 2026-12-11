#if DEBUG
import Foundation
import SwiftData

/// Fills an in-memory store with three weeks of plausible data so every screen can be
/// checked in the simulator. Launch with `-demoHistory` to use it; never touches the real store.
enum DemoHistory {
    @MainActor
    static func fill(_ context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        var rng = SystemRandomNumberGenerator()
        for dayOffset in (0...21).reversed() {
            let day = cal.date(byAdding: .day, value: -dayOffset, to: today)!
            let skipNight = dayOffset == 9
            let bedtime = day.addingTimeInterval(-(30 + Double(Int.random(in: 0...60, using: &rng))) * 60)
            let wake = day.addingTimeInterval((6.8 + Double.random(in: 0...0.8, using: &rng)) * 3600)
            // Each night has its own HRV level and breathing rate so readiness varies day to day.
            let nightHRV = exp(log(55) + Double.random(in: -0.3...0.3, using: &rng))
            let breathsPerMinute = Double.random(in: 13.5...15.5, using: &rng)
            let end = dayOffset == 0 ? Date.now : day.addingTimeInterval(22.5 * 3600)
            var t = day.addingTimeInterval(-4 * 3600)
            while t < end {
                defer { t.addTimeInterval(60) }
                let hour = t.timeIntervalSince(day) / 3600
                let asleep = t >= bedtime && t < wake
                if asleep && skipNight { continue }
                if hour > 14.2 && hour < 15 { continue } // a daily gap
                let workout = hour > 6.9 + Double(dayOffset % 3) * 0.1 && hour < 7.6 && dayOffset % 2 == 0
                var hr: Double
                if asleep {
                    let depth = sin((t.timeIntervalSince(bedtime) / wake.timeIntervalSince(bedtime)) * .pi)
                    hr = 58 - 9 * depth + Double.random(in: -1.5...1.5, using: &rng)
                } else if workout {
                    hr = 140 + 25 * sin((hour - 6.9) * 9) + Double.random(in: -5...5, using: &rng)
                } else {
                    hr = 72 + 10 * sin(hour) + Double.random(in: -6...10, using: &rng)
                }
                let m = MinuteSample(start: t, avgHR: hr, minHR: Int(hr) - 4, maxHR: Int(hr) + 6, beatCount: Int(hr), rmssd: asleep ? nightHRV * Double.random(in: 0.85...1.15, using: &rng) : Double.random(in: 20...45, using: &rng))
                if asleep {
                    // Beats that speed up on each in-breath (respiratory sinus arrhythmia).
                    var rr: [Double] = []
                    var elapsed = 0.0
                    let base = 60_000 / hr
                    while elapsed < 60_000 {
                        let phase = 2 * Double.pi * elapsed / (60_000 / breathsPerMinute)
                        let beat = base + nightHRV / 1.6 * sin(phase) + Double.random(in: -4...4, using: &rng)
                        rr.append(beat)
                        elapsed += beat
                    }
                    m.rrData = MinuteSample.encode(rr)
                }
                m.cleanBeatCount = Int(hr) - 2
                let restless = asleep && Int.random(in: 0..<10, using: &rng) == 0
                let wakeBlip = asleep && Int.random(in: 0..<120, using: &rng) == 0
                m.stillSeconds = asleep ? (restless ? 30 : (wakeBlip ? 5 : 60)) : Int.random(in: 0...20, using: &rng)
                m.activity = asleep ? (wakeBlip ? 120 : (restless ? 25 : 4)) : (workout ? 400 : Double.random(in: 40...160, using: &rng))
                m.orientationChange = asleep ? 2 : 60
                context.insert(m)
            }
        }
        context.insert(Marker(date: today.addingTimeInterval(9.5 * 3600), label: "Coffee"))
        context.insert(Marker(date: today.addingTimeInterval(11 * 3600)))
        try? context.save()
    }
}
#endif
