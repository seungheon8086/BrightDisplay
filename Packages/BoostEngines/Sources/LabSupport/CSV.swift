import Foundation

/// 칸들을 쉼표로 잇는다. 쉼표·따옴표·줄바꿈이 든 칸만 따옴표로 감싼다 (RFC 4180).
/// Tools/probe와 같은 규칙이다. 앱 패키지는 probe에 의존하지 않으므로 따로 둔다.
package func csvLine(_ fields: [String]) -> String {
    fields.map(csvField).joined(separator: ",")
}

private func csvField(_ text: String) -> String {
    let special: Set<Unicode.Scalar> = [",", "\"", "\n", "\r"]
    guard text.unicodeScalars.contains(where: special.contains) else { return text }
    return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

/// time 열 형식: ISO 8601, 밀리초, 지역 시간대. `probe watch`와 같다. 예: 2026-11-24T14:30:05.123+09:00
package struct TimestampFormatter {
    private let formatter = ISO8601DateFormatter()

    package init(timeZone: TimeZone = .current) {
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
    }

    package func string(from date: Date) -> String {
        formatter.string(from: date)
    }
}
