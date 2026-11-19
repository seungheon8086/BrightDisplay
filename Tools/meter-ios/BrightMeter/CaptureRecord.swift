import Foundation
import MeterCore

struct CaptureRecord {
    var fields: [String: String]
    var notes: [String]
    let greenPercent: Double?

    init(shot: Shot, id: Int, burst: Int, index: Int, iso: Float, n: Int, filter: String,
         clock: MeterClock) throws {
        guard let stats = shot.stats, let cfa = shot.info.cfa else { throw MeterError("raw_statistics_missing") }
        let info = shot.info
        let black = cfa.blackLevels(info.black)
        var row = shot.actual.fields
        row.merge([
            "capture_id": String(id), "burst_id": String(burst), "shot_in_burst": String(index), "mode": "fixed_raw",
            "requested_at": clock.string(shot.requested), "will_capture_at": clock.string(shot.willCapture),
            "delivered_at": clock.string(shot.delivered), "iso_requested": String(iso),
            "exposure_s_requested": String(Exposure.seconds(n: n)), "filter": filter,
            "raw_width": String(info.width), "raw_height": String(info.height), "raw_pixel_format": info.format,
            "cfa_pattern": cfa.rawValue, "roi_x": String(stats.roi.x), "roi_y": String(stats.roi.y),
            "roi_w": String(stats.roi.size), "roi_h": String(stats.roi.size), "g_rowmean_std": String(stats.greenRowMeanStd)
        ]) { _, new in new }
        row["thermal_state"] = shot.thermal
        row["system_pressure"] = shot.pressure
        row["white_level"] = info.white.map { String($0) }
        var warnings: [String] = []
        if stats.channels.values.contains(where: { ($0.sat ?? 0) > 0 }) { warnings.append("saturated") }
        if Exposure.mismatches(actual: Double(shot.actual.iso), requested: Double(iso)) ||
            Exposure.mismatches(actual: shot.actual.exposure, requested: Exposure.seconds(n: n)) {
            warnings.append("settings_mismatch")
        }
        if black.isEmpty { warnings.append("black_level_unknown") }
        if stats.channels[.r]?.sat == nil { warnings.append("white_level_unknown") }

        for channel in Channel.allCases {
            guard let values = stats.channels[channel] else { throw MeterError("raw_statistics_missing") }
            let suffix = String(describing: channel)
            row["black_" + suffix] = black[channel].map { String($0) }
            row["n_" + suffix] = String(values.n)
            row["mean_" + suffix] = String(values.mean)
            row["std_" + suffix] = String(values.std)
            row["min_" + suffix] = String(values.min)
            row["max_" + suffix] = String(values.max)
            row["sat_" + suffix] = values.sat.map { String($0) }
        }
        fields = row
        notes = warnings
        if let g1 = stats.channels[.g1], let g2 = stats.channels[.g2], let b1 = black[.g1], let b2 = black[.g2],
           let white = info.white, white > (b1 + b2) / 2 {
            let b = (b1 + b2) / 2
            greenPercent = 100 * ((g1.mean + g2.mean) / 2 - b) / (white - b)
        } else { greenPercent = nil }
    }

    mutating func storeDNG(_ data: Data?, id: Int, folder: URL) async {
        let relative = String(format: "dng/%04lld.dng", Int64(id))
        do {
            guard let data else { throw MeterError("dng_save_failed") }
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: folder.appending(path: relative), options: .atomic)
            }.value
            fields["dng_file"] = relative
        } catch { notes.append("dng_save_failed") }
        fields["note"] = notes.joined(separator: ";")
    }
}
