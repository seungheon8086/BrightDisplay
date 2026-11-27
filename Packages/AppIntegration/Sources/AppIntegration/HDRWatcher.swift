import BoostEngines
import Foundation
import SystemBridge

/// 부스트 밖에서 "HDR 화면이 보이는가"를 0.5초마다 읽어 알린다. (FR-6, NFR-6, #84 Q3)
///
/// ## 하는 일
/// 화면 밝기 여유값(NSScreen headroom)만 읽는다. `HeadroomThresholdDetector`가 문턱(1.5)으로 판단한다.
/// 값이 nil이면 "안 보임"이다. 읽기만 하고 아무것도 쓰지 않는다(P3·P4).
///
/// ## 언제 돌리는가는 이 타입이 정하지 않는다
/// 컨트롤러가 `start`·`stop`을 부른다. 부스트 중에는 엔진이 이미 읽으므로 돌리지 않고, 잠자기·잠금 중과 종료 뒤에도 돌리지 않는다.
///
/// ## 반복
/// `AppScheduler`는 한 번짜리 예약이다. 읽은 뒤 다음 예약을 다시 거는 방식으로 반복한다. `stop`은 걸려 있는 예약을 취소한다.
@MainActor
final class HDRWatcher {
    /// 읽는 간격. HDR 시작을 빨리 알아채되 대기 중 비용을 작게 두려는 값이다(Q3-1).
    static let interval: Duration = .milliseconds(500)

    private let reader: any ScreenHeadroomReading
    private let detector: any HDRDetecting
    private let scheduler: any AppScheduler
    private var work: (any ScheduledWork)?
    private var onChange: (@MainActor (Bool) -> Void)?

    /// 마지막으로 알린 값. 멈추면 false로 돌아간다.
    private(set) var isHDRVisible = false
    var isRunning: Bool { onChange != nil }

    init(reader: any ScreenHeadroomReading, detector: any HDRDetecting = HeadroomThresholdDetector(), scheduler: any AppScheduler) {
        self.reader = reader
        self.detector = detector
        self.scheduler = scheduler
    }

    /// 읽기를 시작한다. 바로 한 번 읽고 이어서 `interval`마다 읽는다. 이미 돌고 있으면 무시한다.
    /// `onChange`는 값이 **바뀔 때만** 불린다.
    func start(onChange: @escaping @MainActor (Bool) -> Void) {
        guard !isRunning else { return }
        self.onChange = onChange
        poll()
    }

    /// 읽기를 멈춘다. 값이 true였다면 false로 알린다. 여러 번 불러도 된다.
    func stop() {
        work?.cancel()
        work = nil
        let notify = onChange
        onChange = nil
        if isHDRVisible {
            isHDRVisible = false
            notify?(false)
        }
    }

    private func poll() {
        guard isRunning else { return }
        let snapshot = DisplaySnapshot(takenAt: scheduler.now(), screenHeadroom: reader.currentHeadroom())
        let visible = detector.isHDRVisible(in: snapshot) ?? false
        if visible != isHDRVisible {
            isHDRVisible = visible
            onChange?(visible)
        }
        // `onChange` 안에서 `stop()`이 불렸을 수 있다. 그때는 다시 걸지 않는다.
        guard isRunning else { return }
        work = scheduler.schedule(after: Self.interval) { [weak self] in self?.poll() }
    }
}
