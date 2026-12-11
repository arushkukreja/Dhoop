import Foundation
import SwiftData

/// Writes everything stored on the phone to CSV files in a temporary folder.
enum Exporter {
    @MainActor
    static func export(_ context: ModelContext) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Dhoop-export", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter()

        let minutes = try context.fetch(FetchDescriptor<MinuteSample>(sortBy: [SortDescriptor(\.start)]))
        var m = "start,avg_hr,min_hr,max_hr,beats,clean_beats,rmssd_ms,activity_mg,still_seconds,rotation_deg\n"
        var b = "minute_start,index,rr_ms\n"
        for row in minutes {
            m += [iso.string(from: row.start), fmt(row.avgHR), "\(row.minHR)", "\(row.maxHR)", "\(row.beatCount)",
                  row.cleanBeatCount.map(String.init) ?? "", row.rmssd.map(fmt) ?? "", row.activity.map(fmt) ?? "",
                  row.stillSeconds.map(String.init) ?? "", row.orientationChange.map(fmt) ?? ""].joined(separator: ",") + "\n"
            let start = iso.string(from: row.start)
            for (i, rr) in row.intervals.enumerated() { b += "\(start),\(i),\(Int(rr))\n" }
        }

        let readings = try context.fetch(FetchDescriptor<HRVReading>(sortBy: [SortDescriptor(\.date)]))
        var r = "date,duration_s,resting_hr,rmssd_ms,sdnn_ms,clean_beats\n"
        for x in readings {
            r += "\(iso.string(from: x.date)),\(x.durationSeconds),\(fmt(x.restingHR)),\(fmt(x.rmssd)),\(fmt(x.sdnn)),\(x.beatCount)\n"
        }

        let markers = try context.fetch(FetchDescriptor<Marker>(sortBy: [SortDescriptor(\.date)]))
        var k = "date,label\n"
        for x in markers {
            k += "\(iso.string(from: x.date)),\"\((x.label ?? "").replacingOccurrences(of: "\"", with: "\"\""))\"\n"
        }

        let files = [("minutes.csv", m), ("beats.csv", b), ("hrv_readings.csv", r), ("markers.csv", k)]
        return try files.map { name, text in
            let url = dir.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private static func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
}
