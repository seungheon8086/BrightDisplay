import SystemBridge
import BoostEngines
import Foundation
import LabSupport

/// events.csv의 사건 종류 (#34)
enum DirectEvent: String, CaseIterable {
    case start, write, reject, readback, confirm
    case unconfirmedRevert = "unconfirmed_revert"
    case overwritten
    case unstableSkip = "unstable_skip"
    case restore
    case restoreCheck = "restore_check"
    case detach, sample, status, note, extend, timeout, hotkey, signal, quit, error
}

/// 쓴 상태. `written`은 쓰고 아직 확인하지 않은 상태, `confirmed`는 확인한 상태다.
enum DirectState: String, Equatable {
    case idle, written, confirmed
}

/// events.csv 한 줄. 형식 규칙(time, LF, 바로 저장, 숫자 표기)은 overlay-lab과 같다.
struct DirectEventRow: Equatable {
    static let columns = [
        "time", "event", "stage", "key", "requested_nits", "level_nits", "cap_nits",
        "original_level_nits", "original_cap_nits", "display_brightness_cap", "slider", "state", "detail",
    ]

    var time: Date
    var event: DirectEvent
    var stage: LabStage
    /// 명령이 요청한 키(`level`·`cap`). 없으면 빈 칸
    var key: FramebufferKey?
    var requestedNits: Double?
    /// 그 순간 다시 읽은 값. 읽지 못하면 빈 칸
    var levelNits: Double?
    var capNits: Double?
    var originalLevelNits: Double
    var originalCapNits: Double
    var displayBrightnessCap: Double?
    /// 슬라이더 위치(0–1). 읽지 못하면 빈 칸
    var slider: Float?
    var state: DirectState
    var detail: String = ""

    func line(formatter: TimestampFormatter) -> String {
        csvLine([
            formatter.string(from: time),
            event.rawValue,
            String(stage.rawValue),
            key.map(Self.keyName) ?? "",
            Self.number(requestedNits),
            Self.number(levelNits),
            Self.number(capNits),
            Self.number(originalLevelNits),
            Self.number(originalCapNits),
            Self.number(displayBrightnessCap),
            Self.number(slider.map { Double($0) }),
            state.rawValue,
            detail,
        ])
    }

    /// 명령 이름과 같은 짧은 이름(`level`, `cap`)
    static func keyName(_ key: FramebufferKey) -> String {
        key == .level ? "level" : "cap"
    }

    /// Swift 기본 표기(왕복 가능한 가장 짧은 십진수). NaN·∞는 nan, inf, -inf로 쓴다.
    static func number(_ value: Double?) -> String {
        value.map { "\($0)" } ?? ""
    }
}
