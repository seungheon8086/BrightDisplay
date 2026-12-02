import BoostEngines

/// `--hdr-policy`로 고르는 HDR 대응 (#102 시험)
///
/// 값은 `rawValue` 그대로(소문자) 받고 기록한다. 고른 값을 `DirectEngineConfiguration(makeHDRPolicy:)`에 넣어 엔진에 전한다.
/// **XDR 프리셋(와 프리셋을 모를 때)의 정책만 바꾼다.** SDR·그 밖의 프리셋 정책(`makeSDRPresetHDRPolicy`)은 늘 기본(`StayWhileHDR`)이다. (#104)
enum HDRPolicyChoice: String, Equatable, CaseIterable {
    /// 지금 앱 동작: HDR이 보이면 물러나고 3초 안 보이면 다시 올린다(`BackOffWhileHDR`). 기본값
    case backOff = "back-off"
    /// 시험용: HDR이 보여도 물러나지 않는다(`StayWhileHDR`, BoostEngines 것). XDR 프리셋에서는 앱 동작과 다르다
    case stay

    /// 엔진이 켜질 때와 `reset()` 때마다 부른다(`DirectEngineConfiguration.makeHDRPolicy`와 같은 계약).
    @MainActor
    func makePolicy() -> any HDRResponsePolicy {
        switch self {
        case .backOff: BackOffWhileHDR()
        case .stay: StayWhileHDR()
        }
    }

    /// 시작할 때 터미널에 보여 주는 글
    var startupText: String {
        switch self {
        case .backOff: "back-off(HDR이 보이면 물러남, 기본)"
        case .stay: "stay(HDR이 보여도 물러나지 않음)"
        }
    }
}
