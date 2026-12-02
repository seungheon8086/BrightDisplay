import BoostEngines
import BrightnessCore
import SystemBridge

/// 패키지끼리 다른 타입이 만나는 곳. 바꿔 넣기는 모두 이 파일 한 곳에 둔다. (R6 C1 Q9, Q7-2)
///
/// BrightnessCore와 SystemBridge에 같은 이름의 `BrightnessKeyDirection`이 있어 모듈 이름을 붙여 쓴다.
enum EventTranslation {
    // MARK: - 밝기 키

    static func direction(_ direction: SystemBridge.BrightnessKeyDirection) -> BrightnessCore.BrightnessKeyDirection {
        switch direction {
        case .up: .up
        case .down: .down
        }
    }

    /// 밝기 키 → 상태 머신 사건. 세밀 조절은 `BrightnessKeyEvent.isFine`을 그대로 따른다.
    static func event(for key: BrightnessKeyEvent) -> BrightnessEvent {
        .key(direction(key.direction), fine: key.isFine)
    }

    // MARK: - 엔진 사건

    /// 엔진 사건 → 상태 머신 사건. 사건이 없으면 nil이고 기록만 한다.
    ///
    /// - Parameter sliderValue: 지금 macOS 슬라이더 값(0.0–1.0). 필요할 때만 부른다. 읽지 못하면 nil이고,
    ///   그러면 값을 모르는 채로 "슬라이더가 내려갔다"고 하지 않고 안전 복귀(`.failure`)로 보낸다.
    static func event(for engineEvent: DirectEngineEvent, sliderValue: () -> Double?) -> BrightnessEvent? {
        switch engineEvent {
        case .turnedOff(let reason):
            switch reason {
            case .sliderBelowTop: sliderMoved(sliderValue())
            case .autoBrightnessOn: .engineStopped(.autoBrightnessOn)
            case .reapplyLimit, .headroomMismatch, .readbackMismatch, .writeFailed: .engineStopped(.failure)
            // 프리셋 자동 전환(#104)이 끈 경우. 알림을 따로 보이려고 이유를 나눠 넣는다(H1).
            case .presetSwitchFailed: .engineStopped(.presetSwitchFailed)
            case .presetChangedOutside: .engineStopped(.presetChangedOutside)
            }
        case .backedOffForHDR: .engineYieldedToHDR
        case .resumedAfterHDR: .engineResumedAfterHDR
        case .osCapLimited, .overwritten, .reapplied, .autoBrightnessActive, .resetUnverified: nil
        // 프리셋 바꾸기 확인·경고와 부스트 중 HDR 표시(#104). 상태 머신 사건이 아니다. 컨트롤러가 메뉴 표시로 따로 처리한다.
        case .presetSwitched, .presetSwitchUnconfirmed, .hdrVisibilityChanged: nil
        }
    }

    /// `engineStopped(.systemSliderMoved)`. 슬라이더 값을 모르면 `.failure`다.
    static func sliderMoved(_ value: Double?) -> BrightnessEvent {
        guard let value else { return .engineStopped(.failure) }
        return .engineStopped(.systemSliderMoved(to: value))
    }

    // MARK: - 깨어날 때 슬라이더 (#82)

    /// 깨어날 때 읽은 슬라이더 값을 상태 머신에 넣을 값으로 맞춘다.
    /// 러너의 "맨 위" 기준(`BrightnessActionRunner.topThreshold`) 이상이면 1.0, 아니면 읽은 값 그대로다.
    @MainActor static func wakeSliderValue(_ value: Double) -> Double {
        Float(value) >= BrightnessActionRunner.topThreshold ? 1.0 : value
    }

    // MARK: - apply 오류

    /// `apply`가 던진 오류를 어떻게 다룰지.
    enum ApplyFailure: Equatable {
        /// 이 사건을 상태 머신에 넣는다.
        case event(BrightnessEvent)
        /// 슬라이더가 맨 위가 아니다. 미뤄 둔 apply라면 기다리기를 이어 가고(Q4), 아니면 슬라이더 값으로 사건을 만든다.
        case sliderNotAtTop
    }

    static func failure(for error: BoostEngineError) -> ApplyFailure {
        switch error {
        case .unavailable(.sliderNotAtTop): .sliderNotAtTop
        case .unavailable(.autoBrightnessOn): .event(.engineStopped(.autoBrightnessOn))
        case .unavailable(.unsupportedPreset): .event(.engineStopped(.unsupportedPreset))
        case .unavailable: .event(.engineStopped(.unavailable))
        case .targetOutOfRange, .systemFailure: .event(.engineStopped(.failure))
        }
    }

    // MARK: - probe 결과

    static func event(for availability: EngineAvailability) -> BrightnessEvent {
        .engineAvailabilityChanged(isAvailable: availability == .available)
    }

    /// 사용 불가 이유. 사용할 수 있으면 nil.
    static func unavailableReason(of availability: EngineAvailability) -> UnavailableReason? {
        if case .unavailable(let reason) = availability { reason } else { nil }
    }
}
