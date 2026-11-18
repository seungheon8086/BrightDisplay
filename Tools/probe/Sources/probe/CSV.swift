import Foundation

/// watch 기록(CSV)의 열 구성. 첫 열은 time이고, 나머지는 시작할 때 정한 순서다. (#8)
struct CSVLayout: Equatable, Sendable {
    let columns: [String]

    var header: String {
        csvLine(["time"] + columns)
    }

    /// 한 줄. 값이 없는 열은 빈 칸, 열에 없는 값은 쓰지 않는다.
    func line(time: String, values: [String: ProbeValue]) -> String {
        csvLine([time] + columns.map { values[$0]?.text ?? "" })
    }
}

/// 칸들을 쉼표로 잇는다. 쉼표·따옴표·줄바꿈이 든 칸만 따옴표로 감싼다 (RFC 4180).
func csvLine(_ fields: [String]) -> String {
    fields.map(csvField).joined(separator: ",")
}

private func csvField(_ text: String) -> String {
    let special: Set<Unicode.Scalar> = [",", "\"", "\n", "\r"]
    guard text.unicodeScalars.contains(where: special.contains) else { return text }
    return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

/// time 열 형식: ISO 8601, 밀리초, 지역 시간대. 예: 2026-11-18T14:30:05.123+09:00 (#8)
struct TimestampFormatter {
    private let formatter = ISO8601DateFormatter()

    init(timeZone: TimeZone = .current) {
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
    }

    func string(from date: Date) -> String {
        formatter.string(from: date)
    }
}
