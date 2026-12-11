import Foundation

/// One Heart Rate Measurement (0x2A37) from the standard Bluetooth Heart Rate service.
public struct WhoopStandardHeartRate: Sendable, Equatable {
    public let bpm: Int
    /// Beat-to-beat intervals in milliseconds, when the strap includes them.
    public let rrIntervalsMs: [Double]

    init?(measurement data: Data) {
        let b = Array(data)
        guard b.count >= 2 else { return nil }
        let flags = b[0]
        var i = 1
        let bpm: Int
        if flags & 0x01 != 0 {
            guard b.count >= 3 else { return nil }
            bpm = Int(b[1]) | Int(b[2]) << 8
            i = 3
        } else {
            bpm = Int(b[1])
            i = 2
        }
        if flags & 0x08 != 0 { i += 2 } // energy expended
        var rr: [Double] = []
        if flags & 0x10 != 0 {
            while i + 1 < b.count {
                rr.append(Double(Int(b[i]) | Int(b[i + 1]) << 8) * 1000 / 1024)
                i += 2
            }
        }
        self.bpm = bpm
        self.rrIntervalsMs = rr
    }
}
