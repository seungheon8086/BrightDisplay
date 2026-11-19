import Foundation

public enum Exposure {
    public static func seconds(n: Int) -> Double { Double(n) / 120 }

    public static func range(minimum: Double, maximum: Double) -> ClosedRange<Int>? {
        let low = (minimum * 120).nextDown.rounded(.up)
        let high = (maximum * 120).nextUp.rounded(.down)
        guard minimum >= 0, minimum <= maximum, high >= 1, low <= high, high < Double(Int.max) else { return nil }
        return max(1, Int(low))...Int(high)
    }

    public static func mismatches(actual: Double, requested: Double) -> Bool {
        actual < requested * 0.99 || actual > requested * 1.01
    }
}

public enum CaptureCSV {
    public static let columns = [
        "capture_id", "burst_id", "shot_in_burst", "mode", "requested_at", "will_capture_at", "delivered_at",
        "iso_requested", "iso_actual", "exposure_s_requested", "exposure_s_actual", "lens_position",
        "wb_gain_r", "wb_gain_g", "wb_gain_b", "filter", "raw_pixel_format", "raw_width", "raw_height",
        "cfa_pattern", "black_r", "black_g1", "black_g2", "black_b", "white_level",
        "roi_x", "roi_y", "roi_w", "roi_h"
    ] + ["r", "g1", "g2", "b"].flatMap { channel in
        ["n", "mean", "std", "min", "max", "sat"].map { "\($0)_\(channel)" }
    } + ["g_rowmean_std", "thermal_state", "system_pressure", "dng_file", "note"]

    public static func line(_ values: [String: String]) -> String {
        csvLine(columns.map { values[$0] ?? "" })
    }
}

public func csvLine(_ fields: [String]) -> String {
    fields.map { field in
        guard field.rangeOfCharacter(from: CharacterSet(charactersIn: ",\"\r\n")) != nil else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }.joined(separator: ",")
}

public struct MeterClock {
    private let timestamp = ISO8601DateFormatter()
    private let session = DateFormatter()

    public init(timeZone: TimeZone = .current) {
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        timestamp.timeZone = timeZone
        session.locale = Locale(identifier: "en_US_POSIX")
        session.calendar = Calendar(identifier: .gregorian)
        session.timeZone = timeZone
        session.dateFormat = "'m1-'yyyyMMdd-HHmm"
    }

    public func string(_ date: Date) -> String { timestamp.string(from: date) }
    public func sessionName(_ date: Date) -> String { session.string(from: date) }
}

public func availableSessionName(_ base: String, exists: (String) throws -> Bool) rethrows -> String {
    var name = base
    var index = 1
    while try exists(name) {
        index += 1
        name = "\(base)-\(index)"
    }
    return name
}
