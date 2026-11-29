import Foundation

// `probe ramp-smooth`의 `## Smooth 호출별` 표. 통합 로그 줄 풀이와 칸 계산. 모두 순수 함수라 시험한다. (#88)
//
// 로그 시각과 기록 시계 맞추기: `log stream`의 `timestamp`(예: `2026-11-29 05:03:18.831620+0900`)는 벽시계라서
// 기록 시계(`RampClock`, 시작할 때 잡은 (mach, 벽시계) 짝)의 벽시계 값으로 바꿔 기록 시작 기준 ms로 만든다.
// `calls.csv`의 `wall` 칸과 같은 시계다. 로그를 파싱하는 것은 이 표를 위한 이 곳뿐이다.

/// 로그의 `smoothing brightness transition a -> b` 한 줄. `tMs`는 기록 시작 기준 ms.
struct RampSmoothTransition: Equatable, Sendable {
    let tMs: Double
    let from: Double
    let to: Double
}

/// 표를 만들 때 쓰는 호출 하나(`Set` 포함). `tMs`는 함수를 부르기 직전의 기록 시작 기준 ms.
struct RampSmoothCallPoint: Equatable, Sendable {
    let tMs: Double
    let function: RampSmoothFunction
    let label: String
    /// 넘긴 float.
    let value: Float
}

/// 표의 한 줄(`Smooth` 호출 하나). 값이 없으면 nil이고 글로는 `-`다.
struct RampSmoothTableRow: Equatable, Sendable {
    let tMs: Double
    let label: String
    let delta: Float
    let sliderBefore: Double?
    let logFrom: Double?
    let logTo: Double?
    let sliderEnd: Double?
    let rampMs: Double?
}

enum RampSmoothTable {
    /// 호출 뒤 이 시간(ms) 안에 로그가 없으면 `-`.
    static let logWindowMs: Double = 300
    /// `slider_end`와 `ramp_ms`를 보는 창의 위쪽 끝: 다음 호출 직전, 다만 호출 뒤 이 시간(ms)을 넘기지 않는다.
    /// 호출 사이가 2초라서 마지막 호출도 1.5초면 값이 자리를 잡는다.
    static let settleWindowMs: Double = 1500

    // MARK: 로그 풀이

    /// `eventMessage`에서 `smoothing brightness transition 0.500000 -> 1.062500`의 두 수를 꺼낸다. 음수도 받는다.
    static func parseTransition(message: String) -> (from: Double, to: Double)? {
        let number = "(-?[0-9]+(?:\\.[0-9]+)?)"
        let pattern = "smoothing brightness transition \(number) -> \(number)"
        guard let range = message.range(of: pattern, options: .regularExpression) else { return nil }
        let parts = message[range].components(separatedBy: " ")
        // ["smoothing", "brightness", "transition", a, "->", b]
        guard parts.count == 6, let from = Double(parts[3]), let to = Double(parts[5]) else { return nil }
        return (from, to)
    }

    /// `2026-11-29 05:03:18.831620+0900`을 1970년부터 마이크로초로. 소수부는 6자리까지 쓰고, 시간대는 `+0900`이나 `+09:00`.
    static func parseTimestamp(_ text: String) -> Int64? {
        let halves = text.split(separator: " ", maxSplits: 1).map(String.init)
        guard halves.count == 2 else { return nil }
        let date = halves[0].split(separator: "-").compactMap { Int($0) }
        guard date.count == 3 else { return nil }
        // 시간 글에는 부호가 없으므로 첫 `+`·`-`부터가 시간대다.
        let rest = halves[1]
        guard let zoneStart = rest.firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        let timeText = String(rest[..<zoneStart])
        let zoneText = rest[zoneStart...].replacingOccurrences(of: ":", with: "")
        guard zoneText.count == 5, let zoneHours = Int(zoneText.dropFirst().prefix(2)),
              let zoneMinutes = Int(zoneText.dropFirst(3)) else { return nil }
        let zoneSign = zoneText.hasPrefix("-") ? -1 : 1
        let zoneSeconds = zoneSign * (zoneHours * 3600 + zoneMinutes * 60)

        let timeParts = timeText.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard timeParts.count <= 2 else { return nil }
        let clock = timeParts[0].split(separator: ":").compactMap { Int($0) }
        guard clock.count == 3 else { return nil }
        var micros = 0
        if timeParts.count == 2 {
            let digits = timeParts[1]
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let value = Int(digits.prefix(6)) else { return nil }
            micros = value * Int(pow(10, Double(6 - min(digits.count, 6))))
        }

        var calendar = Calendar(identifier: .gregorian)
        guard let gmt = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = gmt
        let components = DateComponents(
            year: date[0], month: date[1], day: date[2], hour: clock[0], minute: clock[1], second: clock[2]
        )
        guard let utcLike = calendar.date(from: components) else { return nil }
        let seconds = Int64(utcLike.timeIntervalSince1970) - Int64(zoneSeconds)
        return seconds * 1_000_000 + Int64(micros)
    }

    /// `log.ndjson` 전체에서 `smoothing brightness transition` 줄을 시각 순서로 모은다. JSON 줄(`{`로 시작)만 본다.
    static func transitions(fromNDJSON data: Data, clock: RampClock) -> [RampSmoothTransition] {
        var result: [RampSmoothTransition] = []
        for line in data.split(separator: UInt8(ascii: "\n")) where line.first == UInt8(ascii: "{") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let message = object["eventMessage"] as? String,
                  let parsed = parseTransition(message: message),
                  let stamp = object["timestamp"] as? String,
                  let epoch = parseTimestamp(stamp) else { continue }
            result.append(
                RampSmoothTransition(tMs: clock.milliseconds(epochMicroseconds: epoch), from: parsed.from, to: parsed.to)
            )
        }
        return result.sorted { $0.tMs < $1.tMs }
    }

    // MARK: 칸 계산

    /// `Smooth` 호출마다 한 줄. `calls`는 모든 호출(`Set` 포함, 시각순)이다. 다음 호출은 함수와 상관없이 센다.
    ///
    /// - `slider_before`: 호출 시각 이전(같은 시각 포함)에 마지막으로 읽은 슬라이더.
    /// - `log_from`·`log_to`: 호출 뒤 `logWindowMs`(포함) 안에서, 다음 호출 전(미포함)에 처음 나온 로그 줄의 두 수. 없으면 nil.
    ///   다음 호출 전까지로 끊어 두어 한 줄이 두 호출에 붙지 않게 한다.
    /// - 창 끝: 다음 호출 시각, 없으면 호출 + `settleWindowMs`. 다음 호출이 더 멀면 호출 + `settleWindowMs`.
    /// - `slider_end`: 창 끝 직전에 마지막으로 읽은 슬라이더.
    /// - `ramp_ms`: 창 안에서 슬라이더가 처음 바뀐 때부터 마지막으로 바뀐 때까지. 안 바뀌었으면 nil.
    ///   `sliders`는 바뀐 줄만 있는 기록이라 행 시각이 바뀐 때다(읽기 간격 20ms 안에서).
    static func rows(
        calls: [RampSmoothCallPoint], sliders: [RampSliderPoint], transitions: [RampSmoothTransition]
    ) -> [RampSmoothTableRow] {
        let calls = calls.sorted { $0.tMs < $1.tMs }
        var result: [RampSmoothTableRow] = []
        for (index, call) in calls.enumerated() where call.function == .smooth {
            let next: Double? = index + 1 < calls.count ? calls[index + 1].tMs : nil
            let settleEnd = min(call.tMs + settleWindowMs, next ?? .infinity)
            let logEnd = call.tMs + logWindowMs

            let before = sliders.last { $0.tMs <= call.tMs }?.value
            let end = sliders.last { $0.tMs < settleEnd }?.value
            let log = transitions.first { $0.tMs >= call.tMs && $0.tMs <= logEnd && $0.tMs < (next ?? .infinity) }
            let changes = sliders.filter { $0.tMs > call.tMs && $0.tMs < settleEnd }
            let ramp: Double? = {
                guard let first = changes.first, let last = changes.last else { return nil }
                return last.tMs - first.tMs
            }()
            result.append(
                RampSmoothTableRow(
                    tMs: call.tMs, label: call.label, delta: call.value, sliderBefore: before,
                    logFrom: log?.from, logTo: log?.to, sliderEnd: end, rampMs: ramp
                )
            )
        }
        return result
    }

    // MARK: 글

    static let header = "| t_ms | label | delta | slider_before | log_from | log_to | slider_end | ramp_ms |"
    static let separator = "|---|---|---|---|---|---|---|---|"

    static func line(_ row: RampSmoothTableRow) -> String {
        func number(_ value: Double?, _ format: String) -> String { value.map { String(format: format, $0) } ?? "-" }
        let cells = [
            String(format: "%.1f", row.tMs), row.label, String(row.delta),
            number(row.sliderBefore, "%.4f"), number(row.logFrom, "%.6f"), number(row.logTo, "%.6f"),
            number(row.sliderEnd, "%.4f"), number(row.rampMs, "%.1f"),
        ]
        return "| " + cells.joined(separator: " | ") + " |"
    }

    /// `summary.txt`에 붙는 절.
    static func lines(_ rows: [RampSmoothTableRow]) -> [String] {
        var out = ["## Smooth 호출별 (\(rows.count)개)"]
        out.append(
            "slider_before: 호출 직전 마지막으로 읽은 슬라이더 · log_from/to: 호출 뒤 \(Int(logWindowMs)) ms 안(다음 호출 전)에 처음 나온 `smoothing brightness transition a -> b` · "
                + "slider_end: 다음 호출 직전(없거나 \(Int(settleWindowMs)) ms보다 멀면 \(Int(settleWindowMs)) ms 뒤) 슬라이더 · ramp_ms: 그 창에서 슬라이더가 처음 바뀐 때부터 마지막으로 바뀐 때까지. 없으면 `-`"
        )
        out.append(header)
        out.append(separator)
        out += rows.map(line)
        return out
    }
}
