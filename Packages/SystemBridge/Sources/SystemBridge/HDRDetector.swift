/// 스냅숏 하나를 보고 "지금 HDR 콘텐츠가 화면에 보이는가"를 판단한다. (R5 S3-1 A: 감지는 SystemBridge, 대응은 엔진)
///
/// 감지만 한다. 보이면 무엇을 할지(물러나기 등)는 BoostEngines의 `HDRResponsePolicy`가 정한다.
/// 판단 규칙을 바꾸려면 이 프로토콜을 따르는 새 타입을 만들어 `PeriodicSnapshotSource`에 넣는다.
public protocol HDRDetecting: Sendable {
    /// HDR이 보이면 true, 아니면 false. 판단에 쓸 값이 하나도 없으면 nil
    func isHDRVisible(in snapshot: DisplaySnapshot) -> Bool?
}

/// headroom 문턱 감지. (#41 "HDR 신호", 2026-11-25)
///
/// ## 규칙
/// - `NSScreen` headroom(`screenHeadroom`, 0.25초마다)이 문턱 1.5를 **넘으면** HDR이다.
/// - CoreBrightness `RequestedHeadroom`(1초마다)이 문턱을 넘어도 HDR이다. 둘 중 **하나라도** 넘으면 HDR로 본다(S3-3 ★).
///   물러나는 쪽으로 틀리는 편이 안전하기 때문이다(P2: macOS에 맡김).
/// - `RequestedHeadroom`은 읽은 지 2초가 넘었으면 쓰지 않는다(1초 주기 읽기가 한 번 밀려도 버티는 값).
///
/// ## 근거 (`Claude outputs/hdr-signal-results.md`, H1·H2)
/// - HDR이 없으면 두 값 모두 1.2였다(슬라이더 맨 위, 내려도 같음). 그래서 기획서의 "> 1.0" 규칙은 쓸 수 없다.
/// - HDR 영상에서 `RequestedHeadroom`은 16으로 바로 뛰었고, NSScreen 값은 약 2초에 걸쳐 올라가 0.15초쯤 뒤 1.5를 넘었다.
/// - 1.5는 1.2와 16 사이에서 1.2 쪽에 가까운 값이다. HDR 시작을 빨리 알아채기 위해서다.
///
/// ## 바꿀 때 볼 것
/// - 실사용 보고로 오탐(HDR이 아닌데 물러남)이 많으면: 둘 다 넘을 때만 HDR로 보거나(`requireBoth`), 문턱을 올린다.
/// - 놓침(HDR인데 안 물러남)이 많으면: 문턱을 1.2에 더 가깝게 내린다. 1.2 자체는 HDR 없이도 나오는 값이라 넘지 않게 한다.
/// - D가 레벨을 직접 쓰는 중에 NSScreen 값이 어떻게 움직이는지는 R5 실측 전에는 모른다.
public struct HeadroomThresholdDetector: HDRDetecting {
    public static let defaultThreshold: Double = 1.5
    public static let defaultMaxRequestedAge: Duration = .seconds(2)

    public var threshold: Double
    public var maxRequestedAge: Duration
    /// true면 두 값이 모두 문턱을 넘을 때만 HDR이다. 기본은 false(하나라도).
    public var requireBoth: Bool

    public init(threshold: Double = defaultThreshold, maxRequestedAge: Duration = defaultMaxRequestedAge, requireBoth: Bool = false) {
        self.threshold = threshold
        self.maxRequestedAge = maxRequestedAge
        self.requireBoth = requireBoth
    }

    public func isHDRVisible(in snapshot: DisplaySnapshot) -> Bool? {
        let screen = snapshot.screenHeadroom.map { $0 > threshold }
        let requested = snapshot.cbdRequestedHeadroom.flatMap { timed in
            snapshot.takenAt - timed.readAt <= maxRequestedAge ? timed.value > threshold : nil
        }
        switch (screen, requested) {
        case (nil, nil): return nil
        case (let one?, nil), (nil, let one?): return one
        case (let a?, let b?): return requireBoth ? (a && b) : (a || b)
        }
    }
}
