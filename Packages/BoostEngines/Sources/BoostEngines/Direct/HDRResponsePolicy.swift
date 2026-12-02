/// HDR이 보이고 안 보이는 것에 D 엔진이 어떻게 대응할지 정한다. (R5 Q7, S3-1 A, FR-6)
///
/// ## 왜 따로 뗐나
/// HDR 대응은 실사용 보고에 따라 자주 바뀔 수 있다(#41 Q7). 그래서 엔진은 "무엇을 할지"를 이 정책에게만 묻는다.
/// 감지("HDR이 보이는가")는 SystemBridge의 `HDRDetecting`이 하고, 정책은 그 결과(`hdrVisible`)와 시각만 받는다.
///
/// ## 정책을 바꾸는 법
/// 이 프로토콜을 따르는 새 타입을 만들어 `DirectEngineConfiguration.makeHDRPolicy`에 넣는다. 엔진 코드는 고치지 않는다.
/// 예:
/// - 물러나지 않고 계속 부스트: 늘 `.stay`를 돌려주는 정책
/// - 물러나기 전에도 디바운스(짧은 HDR 깜빡임 무시): 보인 지 N초가 지나야 `.backOff`
/// - 사용자에게 묻기: 앱이 `.backOff` 대신 알림을 띄우게 하려면 `HDRAction`에 케이스를 더하고 엔진의 처리 한 곳을 고친다.
///
/// ## 계약
/// - `update`는 스냅숏마다(0.25초) 한 번, 시각이 늘어나는 순서로 불린다.
/// - `hdrVisible`이 nil(판단할 값 없음)이면 엔진은 이전 판단을 그대로 둔다고 보고 `update`를 부르지 않는다.
/// - 엔진이 꺼질 때(`reset()`) 정책은 처음 상태로 새로 만든다.
public protocol HDRResponsePolicy {
    mutating func update(hdrVisible: Bool, at now: ContinuousClock.Instant) -> HDRAction
}

/// 정책이 엔진에게 시키는 일
public enum HDRAction: Sendable, Equatable {
    /// 지금 상태 그대로(부스트 중이면 계속, 물러나 있으면 계속 물러나 있음)
    case stay
    /// 부스트를 내려 macOS에 맡긴다(밝기를 macOS 값으로 되돌린다). 목표 밝기는 기억한다.
    case backOff
    /// 기억한 목표 밝기로 다시 올린다.
    case resume
}

/// 첫 정책: HDR이 보이면 바로 물러나고, `resumeDelay`(기본 3초) 동안 계속 안 보이면 다시 올린다. (#41 "HDR 신호")
///
/// - 물러날 때 디바운스를 두지 않는 이유: HDR 하이라이트와 부스트한 SDR의 관계가 틀어지는 시간을 줄이려고(P4에 가까운 문제).
/// - 다시 올릴 때 3초를 기다리는 이유: 영상 사이 짧은 SDR 구간이나 감지 값의 흔들림마다 밝기가 오르내리지 않게.
public struct BackOffWhileHDR: HDRResponsePolicy {
    public static let defaultResumeDelay: Duration = .seconds(3)

    public let resumeDelay: Duration
    private var backedOff = false
    /// 물러나 있는 동안 HDR이 마지막으로 안 보이기 시작한 시각
    private var clearSince: ContinuousClock.Instant?

    public init(resumeDelay: Duration = defaultResumeDelay) {
        self.resumeDelay = resumeDelay
    }

    public mutating func update(hdrVisible: Bool, at now: ContinuousClock.Instant) -> HDRAction {
        if hdrVisible {
            clearSince = nil
            guard !backedOff else { return .stay }
            backedOff = true
            return .backOff
        }
        guard backedOff else { return .stay }
        guard let since = clearSince else {
            clearSince = now
            return .stay
        }
        guard now - since >= resumeDelay else { return .stay }
        backedOff = false
        clearSince = nil
        return .resume
    }
}

/// 늘 `.stay`. HDR이 보여도 물러나지 않는다. (#102 Q1, #104 d2-p3500 측정)
///
/// P3-500 같은 SDR 프리셋은 HDR이 보일 때 백라이트를 더 올리지 않아서, 부스트한 SDR과 HDR 하이라이트의 관계가 틀어지지 않는다.
/// 그래서 물러날 이유가 없다. 측정에서 HDR 재생 내내 레벨 1000, cap 1200을 유지했고 덮어쓰기를 한 번도 당하지 않았다.
/// `DirectEngineConfiguration.makeSDRPresetHDRPolicy`의 기본값이다.
///
/// `hdrVisible`을 받는 감지(스냅숏의 `hdr_visible`)는 그대로 돈다. 엔진이 물러나지 않을 뿐이다.
/// 상태가 없어서 엔진이 새로 만들어도 달라지는 것이 없다.
public struct StayWhileHDR: HDRResponsePolicy {
    public init() {}

    public mutating func update(hdrVisible: Bool, at now: ContinuousClock.Instant) -> HDRAction {
        .stay
    }
}
