import Foundation

/// 타이머 하나로 0.25초마다 읽고, 4틱마다 CoreBrightness를 읽는다. (#41 "일괄 주기 읽기")
///
/// - 시작하자마자 첫 틱을 읽는다(첫 틱에 CoreBrightness 읽기도 시작한다).
/// - CoreBrightness 읽기는 다른 큐에서 돈다(도구 실행). 앞 읽기가 안 끝났으면 이번 차례는 건너뛴다.
///   결과는 다음 틱 스냅숏부터 들어간다.
/// - `stop()` 뒤에 도착한 CoreBrightness 결과는 버린다.
@MainActor
public final class PeriodicSnapshotSource: SnapshotSource {
    public static let interval: Duration = .milliseconds(250)
    /// 이 틱 수마다 CoreBrightness를 읽는다(0.25초 × 4 = 1초).
    public static let slowEveryTicks = 4

    private let framebuffer: (any FramebufferAccess)?
    private let slider: (any SliderAccess)?
    private let screen: any ScreenHeadroomReading
    private let coreBrightness: any CoreBrightnessStatusReading
    private let hdrDetector: any HDRDetecting
    private let now: @MainActor () -> ContinuousClock.Instant

    private var timer: Timer?
    private var mode: SnapshotMode = .boosting
    private var onSnapshot: (@MainActor (DisplaySnapshot) -> Void)?
    private var tickCount = 0
    /// `stop()`마다 바뀐다. 이전 회차의 늦은 결과를 가려낸다.
    private var generation = 0
    private var slowReadInFlight = false
    private var lastSlow: (status: CoreBrightnessStatus, readAt: ContinuousClock.Instant)?

    /// - Parameters:
    ///   - framebuffer: nil이면 `level`·`nitsCap`이 늘 nil이다(`AppleCLCD2`를 못 찾음 등).
    ///   - slider: nil이면 `sliderPosition`이 늘 nil이다(DisplayServices를 못 불러옴 등).
    public init(
        framebuffer: (any FramebufferAccess)?, slider: (any SliderAccess)?,
        screen: any ScreenHeadroomReading, coreBrightness: any CoreBrightnessStatusReading,
        hdrDetector: any HDRDetecting = HeadroomThresholdDetector(),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.framebuffer = framebuffer
        self.slider = slider
        self.screen = screen
        self.coreBrightness = coreBrightness
        self.hdrDetector = hdrDetector
        self.now = now
    }

    public func start(mode: SnapshotMode, onSnapshot: @escaping @MainActor (DisplaySnapshot) -> Void) {
        self.mode = mode
        self.onSnapshot = onSnapshot
        guard timer == nil else { return }
        tickCount = 0
        lastSlow = nil
        let timer = Timer(timeInterval: Self.interval.seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        onSnapshot = nil
        generation += 1
        slowReadInFlight = false
        lastSlow = nil
    }

    /// 한 틱. 테스트가 타이머 없이 직접 부른다.
    func tick() {
        guard let onSnapshot else { return }
        if tickCount % Self.slowEveryTicks == 0 { startSlowRead() }
        tickCount += 1
        onSnapshot(makeSnapshot())
    }

    // MARK: - 내부

    private func makeSnapshot() -> DisplaySnapshot {
        var snapshot = DisplaySnapshot(takenAt: now())
        snapshot.screenHeadroom = screen.currentHeadroom()
        if let lastSlow {
            snapshot.cbdRequestedHeadroom = lastSlow.status.requestedHeadroom.map { Timed($0, readAt: lastSlow.readAt) }
        }
        snapshot.hdrVisible = hdrDetector.isHDRVisible(in: snapshot)
        guard mode == .boosting else { return snapshot }

        snapshot.level = try? framebuffer?.read(.level)
        snapshot.nitsCap = try? framebuffer?.read(.cap)
        snapshot.sliderPosition = try? slider?.get()
        if let lastSlow {
            let status = lastSlow.status
            snapshot.brightnessCap = status.displayBrightnessCap.map { Timed($0, readAt: lastSlow.readAt) }
            snapshot.cbdHeadroom = status.headroom.map { Timed($0, readAt: lastSlow.readAt) }
            snapshot.cbdEffectiveHeadroom = status.effectiveHeadroom.map { Timed($0, readAt: lastSlow.readAt) }
            snapshot.autoBrightness = status.autoBrightnessEnabled.map { Timed($0, readAt: lastSlow.readAt) }
        }
        return snapshot
    }

    private func startSlowRead() {
        guard !slowReadInFlight else { return }
        slowReadInFlight = true
        let started = generation
        coreBrightness.read { [weak self] result in
            guard let self, self.generation == started else { return }
            self.slowReadInFlight = false
            switch result {
            case .success(let status): self.lastSlow = (status, self.now())
            // 실패하면 이전 값을 쓰지 않는다. cap을 모르는 채로 쓰지 않게 하기 위해서다(P2).
            case .failure: self.lastSlow = nil
            }
        }
    }
}

private extension Duration {
    var seconds: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
