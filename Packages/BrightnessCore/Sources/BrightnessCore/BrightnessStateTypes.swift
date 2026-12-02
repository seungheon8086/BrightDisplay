import Foundation

/// 상태 머신의 상태. 기획서 "상태 흐름"의 4상태 가운데 머무는 3개다. (R6 A Q1, Q1-2)
///
/// 안전 복귀는 지나가는 상태라 여기 없다. 오류·긴급 해제를 받으면 `resetBoost`와 알림을 내고 곧바로 `.normal(1.0)`이 된다.
public enum BrightnessState: Equatable, Sendable {
    /// 일반(0–16칸). 위치 0.0–1.0 = macOS 슬라이더 값.
    case normal(position: Double)
    /// 부스트(17–32칸). 위치 1.0 초과 2.0 이하. macOS 슬라이더는 1.0이다.
    /// `hdrYielding`: 엔진이 HDR 때문에 물러나 있다(FR-6). 표시용이고 할 일을 바꾸지 않는다 (Q3-1).
    case boosting(position: Double, hdrYielding: Bool)
    /// 일시 정지. 부스트 중 잠자기·잠금으로 들어온다. 깨어나면 `resumePosition`으로 돌아간다 (FR-8, Q5-1).
    case paused(resumePosition: Double)

    /// 지금 위치(0.0–2.0). 일시 정지 중에는 돌아갈 위치.
    public var position: Double {
        switch self {
        case .normal(let position), .boosting(let position, _): position
        case .paused(let resumePosition): resumePosition
        }
    }
}

/// 상태 머신에 들어오는 사건. 앱(C)이 키·메뉴·시스템·엔진 알림을 이 값으로 바꿔 넣는다. (Q3)
public enum BrightnessEvent: Equatable, Sendable {
    /// 밝기 키. `fine`은 Option+Shift 세밀 조절(FR-2).
    case key(BrightnessKeyDirection, fine: Bool)
    /// 메뉴 2색 슬라이더를 움직였다. 0.0–2.0. 칸에 맞추지 않는다 (Q4-3).
    case menuSliderMoved(to: Double)
    /// macOS 슬라이더 값이 바뀌었다(Control Center, 자동 밝기 등). 0.0–1.0.
    case systemBrightnessChanged(to: Double)
    /// 엔진이 스스로 꺼졌거나 `apply`를 거부했다 (Q3-3).
    case engineStopped(BoostStopReason)
    /// 엔진이 HDR 때문에 물러났다(`backedOffForHDR`).
    case engineYieldedToHDR
    /// 엔진이 HDR이 끝나 다시 올렸다(`resumedAfterHDR`).
    case engineResumedAfterHDR
    /// macOS 자동 밝기가 켜지거나 꺼졌다.
    case autoBrightnessChanged(isOn: Bool)
    /// 엔진을 쓸 수 있는지가 바뀌었다(`probe()` 결과 등).
    case engineAvailabilityChanged(isAvailable: Bool)
    /// 긴급 해제 단축키 (P5, FR-8).
    case emergencyRelease
    /// 잠자기·잠금.
    case willSleep
    /// 깨어남·잠금 해제.
    case didWake
    /// 앱 종료.
    case willTerminate
}

/// 엔진이 멈춘 이유. 엔진의 이유(`DirectTurnOffReason`, `UnavailableReason`)를 앱이 이 가운데 하나로 바꿔 넣는다. (Q3-3)
public enum BoostStopReason: Equatable, Sendable {
    /// 사용자가 macOS 슬라이더를 맨 위 아래로 내렸다(`sliderBelowTop`). 값은 그 슬라이더 값(0.0–1.0).
    case systemSliderMoved(to: Double)
    /// 자동 밝기가 켜져 있어 엔진이 멈췄다(`autoBrightnessOn`).
    case autoBrightnessOn
    /// 엔진을 쓸 수 없다(`unavailable`).
    case unavailable
    /// 그 밖의 실패(쓰기 실패, 다시 읽기 불일치, 다시 적용 한도 등). 안전 복귀로 간다.
    case failure
    /// 켤 때 프리셋 바꾸기가 확인되지 않아 엔진이 부스트하지 않았다(#104 결정 7).
    case presetSwitchFailed
    /// 부스트 중 시스템 설정에서 프리셋이 바뀌어 엔진이 껐다(F5).
    case presetChangedOutside
    /// 지금 프리셋이 XDR·P3-500이 아니라 엔진이 켜지 않았다(#104 R1). `unavailable`과 달리 엔진 자체는 쓸 수 있는 채로 둔다.
    case unsupportedPreset
}

/// 앱이 할 일. 배열 순서대로 실행한다. (Q2-2)
public enum BrightnessAction: Equatable, Sendable {
    /// macOS 슬라이더를 이 값(0.0–1.0)으로 쓴다.
    case setSystemBrightness(Double)
    /// 엔진 `apply(targetNits:)`. 값은 N100 이상 1000 이하다 (NFR-3의 Core 쪽 확인). 1.0 바로 위 위치에서는 반올림으로 N100과 같을 수 있고, 엔진은 이것을 "끔"으로 받는다(D1).
    case applyBoost(nits: Double)
    /// 엔진 `reset()`. 비상용 되돌리기(슬라이더 흔들기)다. 긴급 해제·엔진 실패·종료·자동 밝기·엔진 사용 불가,
    /// macOS 슬라이더가 밖에서 내려가 부스트가 끝날 때, 그리고 깨어나 부스트를 되살리지 못할 때(G3) 낸다(P5).
    /// 부스트 중 잠자기는 `suspendBoost`를 낸다(G2).
    case resetBoost
    /// 잠자기 때문에 부스트를 잠시 끈다(G2). 엔진은 레벨·cap을 되돌리고 프리셋은 둔다.
    /// 부스트 중 `willSleep`이 낸다. 깨어나면 다시 켜거나(`applyBoost`) 못 켜면 `resetBoost`로 프리셋을 되돌린다(G3).
    case suspendBoost
    /// 엔진 `release()`. 사용자가 키·메뉴 슬라이더로 부스트에서 100% 이하로 갈 때만 낸다(#97, Q13).
    /// 엔진은 macOS 100% 값까지 곡선으로 내려오고, 확인되면 흔들지 않는다. 확인이 안 되면 `reset()`과 같이 되돌린다.
    case releaseBoost
    /// OSD 막대를 이 위치(0.0–2.0)로 보인다 (FR-4).
    /// 키 입력, 안전 복귀, 그리고 사용자가 메뉴 슬라이더를 움직이지 않았는데 부스트가 끝날 때
    /// (macOS 슬라이더가 맨 위 아래로 내려감, 자동 밝기, 엔진 사용 불가) 낸다.
    /// 메뉴 슬라이더 조작에는 내지 않는다. 메뉴 자체가 막대이기 때문이다 (Q4-2, Q4 표).
    case showOSD(position: Double)
    /// 사용자에게 이유를 알린다. 문장은 앱이 만든다.
    case notify(BrightnessNotice)
}

/// 사용자에게 알릴 이유.
public enum BrightnessNotice: Equatable, Sendable {
    /// 자동 밝기가 켜져 있어 부스트하지 않는다(FR-7 "따름" 끔).
    case autoBrightnessOn
    /// 엔진을 쓸 수 없어 부스트하지 않는다.
    case engineUnavailable
    /// 엔진 오류로 원래 밝기로 돌아갔다(안전 복귀).
    case engineFailed
    /// 긴급 해제로 원래 밝기로 돌아갔다(안전 복귀).
    case emergencyReleased
    /// 프리셋을 바꾸지 못해 부스트를 켜지 않았다(#104 결정 7).
    case presetSwitchFailed
    /// 시스템 설정에서 프리셋이 바뀌어 부스트를 껐다(F5). 사용자가 한 일이라 오류가 아니다.
    case presetChangedOutside
    /// 지금 프리셋이 XDR·P3-500이 아니라 부스트하지 않았다(#104 R1).
    case unsupportedPreset
}
