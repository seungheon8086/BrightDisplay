/// 1초 값처럼 매 틱 새로 읽지 않는 값. 값과 실제로 읽은 시각을 함께 넘긴다. (R5 S1)
public struct Timed<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var readAt: ContinuousClock.Instant

    public init(_ value: Value, readAt: ContinuousClock.Instant) {
        self.value = value
        self.readAt = readAt
    }
}

/// 주기 읽기 한 번의 결과. 읽기는 SystemBridge가 하고, 판단은 엔진이 한다. (#41 "일괄 주기 읽기", R5 S1 A)
///
/// - 0.25초 값은 매 틱 새로 읽는다. 이번 틱에 못 읽었으면 nil이다.
/// - 1초 값은 4틱마다 읽고, 사이 틱에는 마지막 값과 읽은 시각(`Timed`)을 넘긴다. 마지막 읽기가 실패했으면 nil이다.
/// - `.hdrOnly` 모드에서는 HDR 판단에 쓰는 값(`screenHeadroom`, `cbdRequestedHeadroom`, `hdrVisible`)만 읽고 나머지는 nil이다.
public struct DisplaySnapshot: Sendable, Equatable {
    /// 이 스냅숏을 만든 시각
    public var takenAt: ContinuousClock.Instant

    // MARK: 0.25초 값

    /// IORegistry `AppleCLCD2`의 `IOMFBBrightnessLevel`(nit)
    public var level: Double?
    /// IORegistry `AppleCLCD2`의 `BLNitsCap`(nit)
    public var nitsCap: Double?
    /// `NSScreen.maximumExtendedDynamicRangeColorComponentValue`
    public var screenHeadroom: Double?
    /// 밝기 슬라이더 위치 0–1(`DisplayServicesGetBrightness`)
    public var sliderPosition: Float?
    /// HDR 콘텐츠가 보이는가. `HDRDetecting`이 이 스냅숏의 다른 값으로 판단한다. 판단할 값이 없으면 nil
    public var hdrVisible: Bool?

    // MARK: 1초 값 (CoreBrightness)

    /// `DisplayBrightnessCap`(nit)
    public var brightnessCap: Timed<Double>?
    /// `EDRState.Headroom`
    public var cbdHeadroom: Timed<Double>?
    /// `EDRState.RequestedHeadroom`
    public var cbdRequestedHeadroom: Timed<Double>?
    /// `min(EDRState.Headroom, EDRState.AvailableHeadroom)`. 엔진이 NSScreen 값과 교차 확인(D2)할 때 쓴다. (#104)
    /// `AvailableHeadroom`이 없거나 유한한 양수가 아니면 `Headroom` 그대로, `Headroom`이 없으면 nil이다.
    /// P3-500 프리셋에서는 `Headroom`이 1.2로 남아 있어도 NSScreen은 1.0을 주는데, 이 값은 1.0이라 맞는다.
    public var cbdEffectiveHeadroom: Timed<Double>?
    /// macOS 자동 밝기가 켜져 있는지
    public var autoBrightness: Timed<Bool>?

    public init(
        takenAt: ContinuousClock.Instant,
        level: Double? = nil, nitsCap: Double? = nil, screenHeadroom: Double? = nil, sliderPosition: Float? = nil, hdrVisible: Bool? = nil,
        brightnessCap: Timed<Double>? = nil, cbdHeadroom: Timed<Double>? = nil,
        cbdRequestedHeadroom: Timed<Double>? = nil, autoBrightness: Timed<Bool>? = nil,
        cbdEffectiveHeadroom: Timed<Double>? = nil
    ) {
        self.takenAt = takenAt
        self.level = level
        self.nitsCap = nitsCap
        self.screenHeadroom = screenHeadroom
        self.sliderPosition = sliderPosition
        self.hdrVisible = hdrVisible
        self.brightnessCap = brightnessCap
        self.cbdHeadroom = cbdHeadroom
        self.cbdRequestedHeadroom = cbdRequestedHeadroom
        self.autoBrightness = autoBrightness
        self.cbdEffectiveHeadroom = cbdEffectiveHeadroom
    }
}

/// 무엇을 읽을지. (#41)
public enum SnapshotMode: Sendable, Equatable {
    /// 부스트 중: 전체를 읽는다.
    case boosting
    /// 대기 중인데 "HDR 항상 표시"가 켜져 있음: HDR 판단에 쓰는 값만 읽는다(NFR-6).
    case hdrOnly
}

/// 주기 읽기를 돌리고 스냅숏을 넘긴다. 실제 구현은 `PeriodicSnapshotSource`, 테스트는 가짜로 바꾼다. (R5 S1-2 A)
@MainActor
public protocol SnapshotSource: AnyObject {
    /// 읽기를 시작한다. 이미 돌고 있으면 모드와 받는 곳을 바꾸고 계속 돈다.
    /// `onSnapshot`은 메인 액터에서 틱마다 한 번 불린다.
    func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void)
    /// 읽기를 멈춘다. 멈춘 뒤에는 `onSnapshot`을 부르지 않는다. 여러 번 불러도 된다.
    func stop()
}
