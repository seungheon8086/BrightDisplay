import BoostEngines
import Foundation
import LabSupport
import SystemBridge

/// events.csv의 사건 (#46). 엔진 사건은 `DirectEngineEvent`의 케이스 이름을 그대로 쓴다.
enum EngineLabEvent: Equatable {
    case start, command, reject, sample, note
    /// 종료 사건
    case quit, timeout, hotkey, signal, error
    /// 엔진이 `onEvent`로 알린 사건
    case engine(DirectEngineEvent)

    /// 도구가 직접 쓰는 사건 이름. 엔진 사건 이름은 `DirectEngineEvent.caseName`이다.
    static let toolNames = ["start", "command", "reject", "sample", "note", "quit", "timeout", "hotkey", "signal", "error"]

    var name: String {
        switch self {
        case .start: "start"
        case .command: "command"
        case .reject: "reject"
        case .sample: "sample"
        case .note: "note"
        case .quit: "quit"
        case .timeout: "timeout"
        case .hotkey: "hotkey"
        case .signal: "signal"
        case .error: "error"
        case .engine(let event): event.caseName
        }
    }
}

/// events.csv 한 줄. 형식 규칙(time, LF, 바로 저장, 숫자 표기, 빈 칸)은 direct-lab `DirectEventRow`와 같다.
///
/// 값 열은 스냅숏 하나에서 채운다. 엔진이 켜져 있으면 엔진이 받은 마지막 스냅숏이고,
/// 꺼져 있으면 도구가 그 순간 직접 읽은 값(레벨·cap·슬라이더·NSScreen headroom만, 나머지는 빈 칸)이다.
struct EngineLabRow: Equatable {
    static let columns = [
        "time", "event", "target_nits", "level_nits", "cap_nits", "screen_headroom",
        "cbd_headroom", "cbd_requested_headroom", "display_brightness_cap", "slider", "hdr_visible", "auto_brightness",
        "detail",
        // #104에서 더한 열. 맨 뒤에 둔다(앞 열의 위치를 바꾸지 않으려고).
        "cbd_effective_headroom", "preset",
    ]

    var time: Date
    var event: EngineLabEvent
    /// 명령이 요청한 값(`command`·`reject`), 또는 켜져 있을 때의 목표. 없으면 빈 칸
    var targetNits: Double?
    var snapshot: DisplaySnapshot?
    var detail: String = ""
    /// 줄을 쓰는 순간의 프리셋 종류(`DirectEngine.presetKind()`). 읽지 못하면 nil이고 빈 칸이다. (#104)
    var preset: DisplayPresetKind?

    func line(formatter: TimestampFormatter) -> String {
        csvLine([
            formatter.string(from: time),
            event.name,
            Self.number(targetNits),
            Self.number(snapshot?.level),
            Self.number(snapshot?.nitsCap),
            Self.number(snapshot?.screenHeadroom),
            Self.number(snapshot?.cbdHeadroom?.value),
            Self.number(snapshot?.cbdRequestedHeadroom?.value),
            Self.number(snapshot?.brightnessCap?.value),
            Self.number(snapshot?.sliderPosition.map { Double($0) }),
            Self.flag(snapshot?.hdrVisible),
            Self.flag(snapshot?.autoBrightness?.value),
            detail,
            Self.number(snapshot?.cbdEffectiveHeadroom?.value),
            Self.presetName(preset),
        ])
    }

    /// Swift 기본 표기(왕복 가능한 가장 짧은 십진수). NaN·∞는 nan, inf, -inf로 쓴다. 없으면 빈 칸
    static func number(_ value: Double?) -> String {
        value.map { "\($0)" } ?? ""
    }

    /// 프리셋 종류 이름(`xdr`, `sdr`, `other`). 모르면 빈 칸
    static func presetName(_ kind: DisplayPresetKind?) -> String {
        switch kind {
        case .xdr: "xdr"
        case .sdr: "sdr"
        case .other: "other"
        case nil: ""
        }
    }

    /// 참·거짓은 overlay-lab `inset` 열처럼 1, 0. 없으면 빈 칸
    static func flag(_ value: Bool?) -> String {
        value.map { $0 ? "1" : "0" } ?? ""
    }
}

// MARK: - 엔진 값의 이름과 글 (도구 안에서만, S2: 엔진 enum에 description을 더하지 않는다)

extension DirectEngineEvent {
    /// 케이스 이름 그대로
    var caseName: String {
        switch self {
        case .backedOffForHDR: "backedOffForHDR"
        case .resumedAfterHDR: "resumedAfterHDR"
        case .osCapLimited: "osCapLimited"
        case .overwritten: "overwritten"
        case .reapplied: "reapplied"
        case .autoBrightnessActive: "autoBrightnessActive"
        case .turnedOff: "turnedOff"
        case .resetUnverified: "resetUnverified"
        case .presetSwitched: "presetSwitched"
        case .presetSwitchUnconfirmed: "presetSwitchUnconfirmed"
        case .hdrVisibilityChanged: "hdrVisibilityChanged"
        }
    }

    /// 연관값. 없으면 빈 글
    var valuesText: String {
        switch self {
        case .backedOffForHDR, .resumedAfterHDR, .autoBrightnessActive: ""
        case .osCapLimited(let cap): "capNits=\(cap)"
        case .overwritten(let level, let cap), .resetUnverified(let level, let cap):
            "level=\(EngineLabRow.number(level)) cap=\(EngineLabRow.number(cap))"
        case .reapplied(let count): "countInWindow=\(count)"
        case .turnedOff(let reason): reason.caseText
        case .presetSwitched(let kind): "to=\(EngineLabRow.presetName(kind))"
        case .presetSwitchUnconfirmed(let kind): "target=\(EngineLabRow.presetName(kind))"
        case .hdrVisibilityChanged(let visible): "visible=\(visible ? 1 : 0)"
        }
    }

    /// 터미널에 보일 한국어 문장
    var korean: String {
        switch self {
        case .backedOffForHDR: "HDR이 보여 물러났다(macOS 값으로)"
        case .resumedAfterHDR: "HDR이 끝나 다시 올린다"
        case .osCapLimited(let cap): "DisplayBrightnessCap 때문에 레벨을 \(cap)nit로 낮춰 쓴다"
        case .overwritten: "macOS가 쓴 값을 덮어썼다. 0.5초 동안 그대로면 다시 적용한다"
        case .reapplied(let count): "덮어쓰인 뒤 다시 적용했다(1분 안 \(count)번째)"
        case .autoBrightnessActive: "자동 밝기가 켜진 채 부스트 중이다"
        case .turnedOff(let reason): "엔진이 꺼졌다: \(reason.korean)"
        case .resetUnverified: "reset 뒤 BLNitsCap ≈ max(레벨, N100)이 맞지 않는다. 밝기 키를 한 번 눌러 주세요"
        case .presetSwitched(let kind): "프리셋이 \(kind.korean)로 바뀐 것을 확인했다"
        case .hdrVisibilityChanged(let visible): visible ? "부스트 중 HDR이 보이기 시작했다(표시용)" : "부스트 중 HDR이 더는 보이지 않는다(표시용)"
        case .presetSwitchUnconfirmed(let kind):
            "프리셋을 \(kind.korean)로 바꾸려 두 번 시도했지만 확인되지 않았다. 저장소의 원래 프리셋 ID는 그대로다(되돌리기였다면 다음 실행이 다시 시도)"
        }
    }
}

extension DirectTurnOffReason {
    var caseText: String {
        switch self {
        case .reapplyLimit: "reapplyLimit"
        case .headroomMismatch: "headroomMismatch"
        case .readbackMismatch(let key, let wrote, let read): "readbackMismatch key=\(key) wrote=\(wrote) read=\(EngineLabRow.number(read))"
        case .writeFailed(let message): "writeFailed \(message)"
        case .sliderBelowTop: "sliderBelowTop"
        case .autoBrightnessOn: "autoBrightnessOn"
        case .presetSwitchFailed: "presetSwitchFailed"
        case .presetChangedOutside: "presetChangedOutside"
        }
    }

    var korean: String {
        switch self {
        case .reapplyLimit: "1분 안에 3번 다시 적용했는데 또 덮어쓰였다"
        case .headroomMismatch: "NSScreen과 CoreBrightness headroom이 3번 연속 다르다"
        case .readbackMismatch: "쓴 뒤 다시 읽은 값이 다르다"
        case .writeFailed: "쓰기 호출이 실패했다"
        case .sliderBelowTop: "슬라이더가 맨 위 아래로 내려갔다"
        case .autoBrightnessOn: "자동 밝기가 켜졌다"
        case .presetSwitchFailed: "켤 때 SDR 프리셋으로 바꾸는 것이 확인되지 않아 부스트하지 않는다. 원래 프리셋으로 되돌린다"
        case .presetChangedOutside: "부스트 중 다른 곳에서 프리셋이 바뀌었다. 되돌리지 않고 끈다"
        }
    }
}

extension UnavailableReason {
    /// 케이스 이름(값이 있으면 괄호 안에)
    var caseText: String {
        switch self {
        case .noBuiltInDisplay: "noBuiltInDisplay"
        case .unsupportedModel(let model): "unsupportedModel(\(model))"
        case .missingSymbol(let symbol): "missingSymbol(\(symbol))"
        case .brightnessNotChangeable: "brightnessNotChangeable"
        case .registryKeyMissing(let key): "registryKeyMissing(\(key))"
        case .capUnreadable: "capUnreadable"
        case .notProbed: "notProbed"
        case .invalidNativeMaxNits: "invalidNativeMaxNits"
        case .autoBrightnessOn: "autoBrightnessOn"
        case .sliderNotAtTop: "sliderNotAtTop"
        case .unsupportedPreset: "unsupportedPreset"
        case .noBoostRange(let nits): "noBoostRange(\(EngineLabRow.number(nits)))"
        }
    }

    var korean: String {
        switch self {
        case .noBuiltInDisplay: "내장 디스플레이를 찾지 못했다"
        case .unsupportedModel(let model): "기종 허용 목록 밖이다(\(model))"
        case .missingSymbol(let symbol): "비공개 심볼을 불러오지 못했다(\(symbol))"
        case .brightnessNotChangeable: "DisplayServicesCanChangeBrightness가 거짓이다"
        case .registryKeyMissing(let key): "AppleCLCD2 밝기 키를 읽지 못했다(\(key))"
        case .capUnreadable: "DisplayBrightnessCap을 읽지 못했다"
        case .notProbed: "probe 전이다"
        case .invalidNativeMaxNits: "--native-max 값을 쓸 수 없다(0 < N100 < 1000)"
        case .autoBrightnessOn: "macOS 자동 밝기가 켜져 있다(--follow-auto-brightness 없음)"
        case .sliderNotAtTop: "밝기 슬라이더가 맨 위가 아니다"
        case .unsupportedPreset: "지금 프리셋이 XDR·SDR 짝이 아니라 부스트하지 않는다"
        case .noBoostRange(let nits): "macOS 최대 밝기가 이미 \(EngineLabRow.number(nits))nit라 넓힐 구간이 없다"
        }
    }
}

extension BoostEngineError {
    /// 케이스 이름(예: `targetOutOfRange(1200.0)`, `unavailable.sliderNotAtTop`)
    var caseText: String {
        switch self {
        case .targetOutOfRange(let nits): "targetOutOfRange(\(nits))"
        case .unavailable(let reason): "unavailable.\(reason.caseText)"
        case .systemFailure(let reason): "systemFailure(\(reason))"
        }
    }

    func korean(nativeMax: Double) -> String {
        switch self {
        case .targetOutOfRange: "범위 밖 목표(\(nativeMax)–\(DirectEngine.sdrNitsCap)nit만 받음)"
        case .unavailable(let reason): "사용 불가: \(reason.korean)"
        case .systemFailure(let reason): "시스템 실패: \(reason)"
        }
    }
}

extension DisplayPresetKind {
    /// 터미널 글에 넣는 이름
    var korean: String {
        switch self {
        case .xdr: "XDR 프리셋"
        case .sdr: "SDR 프리셋(P3-500)"
        case .other: "그 밖의 프리셋"
        }
    }
}

extension NativeMaxDecision {
    /// 케이스 이름(값이 있으면 괄호 안에)
    var caseText: String {
        switch self {
        case .preset(let nits): "preset(\(EngineLabRow.number(nits)))"
        case .fallback: "fallback"
        case .noBoostRange(let nits): "noBoostRange(\(EngineLabRow.number(nits)))"
        }
    }

    var korean: String {
        switch self {
        case .preset(let nits): "프리셋 값 \(EngineLabRow.number(nits))nit"
        case .fallback: "프리셋에서 읽지 못함(앱은 기본값 500nit를 씀)"
        case .noBoostRange(let nits): "프리셋 값 \(EngineLabRow.number(nits))nit ≥ 1000이라 넓힐 구간이 없음(앱은 사용 불가로 둠)"
        }
    }
}
