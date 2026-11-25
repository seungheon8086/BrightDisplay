import Foundation
import LabSupport
import SystemBridge

/// events.csv의 사건 종류 (R6 B)
enum KeyLabKind: String, Equatable {
    case start
    case key
    case tapDisabled = "tap_disabled"
    case tapReenabled = "tap_reenabled"
    case status
    case slowHandler = "slow_handler"
    case note
    /// 종료 사건
    case quit, timeout, hotkey, signal, error
}

/// events.csv 한 줄. 형식 규칙(time, LF, 바로 저장, 빈 칸)은 다른 lab과 같다.
struct KeyLabRow: Equatable {
    static let columns = [
        "time", "event_ts_ns", "kind", "source", "key_type", "state", "repeat", "modifiers", "data1", "decision",
        "handler_us", "slider", "detail",
    ]

    var time: Date
    var kind: KeyLabKind
    var record: BrightnessKeyRawRecord?
    /// 그 순간 macOS 슬라이더 값(읽기만). 못 읽으면 빈 칸
    var slider: Float?
    /// `slow_handler` 줄의 걸린 시간. `key` 줄은 `record.handlerDuration`을 쓴다.
    var handlerDuration: Duration?
    var detail: String = ""

    /// 기록해도 되는 원값인가. 밝기 키(2·3), 키보드 조명 키(21–23), 일반 키 코드 144·145만 된다.
    /// SystemBridge가 이미 거르지만, 다른 키가 파일에 남지 않도록 여기서도 한 번 더 거른다.
    static func isRecordable(_ record: BrightnessKeyRawRecord) -> Bool {
        switch record.source {
        case .systemDefined: [2, 3, 21, 22, 23].contains(record.keyType)
        case .keyDown, .keyUp: [144, 145].contains(record.keyType)
        }
    }

    func line(formatter: TimestampFormatter) -> String {
        csvLine([
            formatter.string(from: time),
            record.map { "\($0.eventTimestampNanoseconds)" } ?? "",
            kind.rawValue,
            record.map { Self.sourceName($0.source) } ?? "",
            record.map { "\($0.keyType)" } ?? "",
            record.map { $0.isDown ? "down" : "up" } ?? "",
            record.map { $0.isRepeat ? "1" : "0" } ?? "",
            record.map { Self.modifierText($0.modifiers) } ?? "",
            record?.data1.map { "0x" + String(UInt32(truncatingIfNeeded: $0), radix: 16) } ?? "",
            record.map { $0.disposition == .pass ? "pass" : "swallow" } ?? "",
            (handlerDuration ?? record?.handlerDuration).map { "\(Self.microseconds($0))" } ?? "",
            slider.map { "\($0)" } ?? "",
            detail,
        ])
    }

    static func sourceName(_ source: BrightnessKeyRawRecord.Source) -> String {
        switch source {
        case .systemDefined: "system_defined"
        case .keyDown: "key_down"
        case .keyUp: "key_up"
        }
    }

    /// 예: `opt+shift`. 없으면 빈 칸
    static func modifierText(_ modifiers: BrightnessKeyModifiers) -> String {
        let names: [(BrightnessKeyModifiers, String)] = [
            (.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"), (.function, "fn"),
        ]
        return names.filter { modifiers.contains($0.0) }.map(\.1).joined(separator: "+")
    }

    static func microseconds(_ duration: Duration) -> Int64 {
        let (seconds, attoseconds) = duration.components
        return seconds * 1_000_000 + attoseconds / 1_000_000_000_000
    }
}
