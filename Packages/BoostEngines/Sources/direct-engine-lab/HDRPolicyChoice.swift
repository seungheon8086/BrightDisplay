import BoostEngines

/// `--hdr-policy`로 고르는 HDR 대응 (#102 시험)
///
/// 값은 `rawValue` 그대로(소문자) 받고 기록한다. 패키지의 public 모양은 건드리지 않고, 고른 값을
/// `DirectEngineConfiguration(makeHDRPolicy:)`에 넣어 엔진에 전한다.
enum HDRPolicyChoice: String, Equatable, CaseIterable {
    /// 지금 앱 동작: HDR이 보이면 물러나고 3초 안 보이면 다시 올린다(`BackOffWhileHDR`). 기본값
    case backOff = "back-off"
    /// 시험용: HDR이 보여도 물러나지 않는다(`StayWhileHDR`). 앱 동작과 다르다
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

/// HDR이 보여도 늘 `.stay`를 돌려주는 시험용 정책. #102에서 "물러나지 않으면 무슨 일이 생기나"를 재려고 쓴다.
///
/// `hdrVisible`을 받는 감지(스냅숏의 `hdr_visible` 열)는 그대로 돈다. 엔진이 물러나지 않을 뿐이다.
/// 상태가 없어서 `reset()`이 새로 만들어도 달라지는 것이 없다.
struct StayWhileHDR: HDRResponsePolicy {
    mutating func update(hdrVisible: Bool, at now: ContinuousClock.Instant) -> HDRAction {
        .stay
    }
}
