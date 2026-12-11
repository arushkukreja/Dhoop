import Foundation

enum HRVMath {
    /// Drops implausible intervals and artefacts: anything over 25% away from the median of its
    /// neighbours (a missed beat shows up as roughly double, a spurious one as a short interval).
    static func clean(_ intervals: [Double]) -> [Double] {
        let valid = intervals.filter { (300...2000).contains($0) }
        guard valid.count >= 10 else { return [] }
        var result: [Double] = []
        for i in valid.indices {
            let window = valid[max(0, i - 5)...min(valid.count - 1, i + 5)].sorted()
            let median = window[window.count / 2]
            if abs(valid[i] - median) / median <= 0.25 { result.append(valid[i]) }
        }
        return result
    }

    /// RMSSD of one minute of beats after cleaning, or nil unless at least 20 clean beats remain.
    static func minuteRMSSD(_ intervals: [Double]) -> Double? {
        let c = clean(intervals)
        guard c.count >= 20, let r = rmssd(c), r < 250 else { return nil }
        return r
    }

    /// Root mean square of successive differences, in ms.
    static func rmssd(_ rr: [Double]) -> Double? {
        guard rr.count >= 10 else { return nil }
        var sum = 0.0
        for i in 1..<rr.count {
            let d = rr[i] - rr[i - 1]
            sum += d * d
        }
        return (sum / Double(rr.count - 1)).squareRoot()
    }

    /// Standard deviation of intervals, in ms.
    static func sdnn(_ rr: [Double]) -> Double? {
        guard rr.count >= 10 else { return nil }
        let mean = rr.reduce(0, +) / Double(rr.count)
        let variance = rr.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(rr.count - 1)
        return variance.squareRoot()
    }

    /// Mean heart rate implied by intervals.
    static func heartRate(_ rr: [Double]) -> Double? {
        guard !rr.isEmpty else { return nil }
        return 60000 / (rr.reduce(0, +) / Double(rr.count))
    }

    /// Where today's reading sits against the personal baseline (previous readings), as a 0–100 score.
    /// 50 = at baseline; each standard deviation of ln(RMSSD) moves it 25 points.
    static func baselineScore(today: Double, history: [Double]) -> Int? {
        let logs = history.filter { $0 > 0 }.map { log($0) }
        guard logs.count >= 3, today > 0 else { return nil }
        let mean = logs.reduce(0, +) / Double(logs.count)
        let sd = max((logs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(logs.count - 1)).squareRoot(), 0.05)
        let z = (log(today) - mean) / sd
        return Int(min(max(50 + 25 * z, 0), 100).rounded())
    }
}
