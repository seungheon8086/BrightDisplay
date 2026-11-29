import Foundation

// `probe ramp`가 모으는 줄의 모양과 CSV 글자. (#88)

/// 레지스트리에서 한 번 읽은 레벨·cap. 값은 16.16 고정소수점 정수 그대로(raw)다.
struct RampLevelReading: Equatable, Sendable {
    var levelRaw: Int64?
    var capRaw: Int64?
    var error: String?

    /// 16.16 고정소수점: 위 16비트가 정수부, 아래 16비트가 소수부이므로 65536으로 나누면 nit다.
    static func nits(fromRaw raw: Int64) -> Double {
        Double(raw) / 65536
    }

    var levelNits: Double? { levelRaw.map(Self.nits(fromRaw:)) }
    var capNits: Double? { capRaw.map(Self.nits(fromRaw:)) }
}

struct RampSliderReading: Equatable, Sendable {
    var value: Double?
    var error: String?
}

struct RampLevelRow: Equatable, Sendable {
    let ns: UInt64
    let reading: RampLevelReading
}

struct RampSliderRow: Equatable, Sendable {
    let ns: UInt64
    let reading: RampSliderReading
}

/// 바뀔 때만 쓰는 규칙: 첫 값은 쓰고, 앞에 본 값과 같으면 건너뛴다. 오류도 값 하나로 본다(같은 오류가 이어지면 한 줄).
struct ChangeOnlyFilter<Value: Equatable> {
    private var last: Value?

    /// 이 값을 줄로 써야 하면 true.
    mutating func shouldWrite(_ value: Value) -> Bool {
        if let last, last == value { return false }
        last = value
        return true
    }
}

enum RampCSV {
    static let levelsHeader = csvLine(["t_ms", "wall", "level_raw", "level_nits", "cap_raw", "cap_nits", "error"])
    static let sliderHeader = csvLine(["t_ms", "wall", "slider", "error"])
    static let keysHeader = csvLine(["t_ms", "wall", "key", "state", "repeat", "fine"])

    static func levelLine(_ row: RampLevelRow, clock: RampClock) -> String {
        let reading = row.reading
        return csvLine([
            clock.tMsText(row.ns), clock.wallText(row.ns),
            reading.levelRaw.map { String($0) } ?? "", reading.levelNits.map { String($0) } ?? "",
            reading.capRaw.map { String($0) } ?? "", reading.capNits.map { String($0) } ?? "",
            reading.error ?? "",
        ])
    }

    static func sliderLine(_ row: RampSliderRow, clock: RampClock) -> String {
        csvLine([
            clock.tMsText(row.ns), clock.wallText(row.ns),
            row.reading.value.map { String($0) } ?? "", row.reading.error ?? "",
        ])
    }

    static func keyLine(_ record: RampKeyRecord, clock: RampClock) -> String {
        let time = [clock.tMsText(record.ns), clock.wallText(record.ns)]
        switch record.kind {
        case .key(let event):
            return csvLine(time + [event.key.rawValue, event.state.rawValue, event.isRepeat ? "true" : "false", event.modifiers.label])
        case .tapReenabled:
            return csvLine(time + ["tap-reenabled", "", "", ""])
        }
    }
}

/// `log.ndjson`에서 JSON 줄(`{`로 시작)만 센다. `log stream`이 맨 앞에 붙이는 안내 줄은 세지 않는다.
func countNDJSONLines(in data: Data) -> Int {
    data.split(separator: UInt8(ascii: "\n")).filter { $0.first == UInt8(ascii: "{") }.count
}
