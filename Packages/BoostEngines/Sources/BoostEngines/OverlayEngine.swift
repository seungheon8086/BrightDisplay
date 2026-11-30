import os
import QuartzCore

/// B 엔진: 내장 화면에 EDR 오버레이를 덮어 SDR 흰색을 배율 k만큼 밝게 보이게 한다. (#22, 0-5 시제품)
///
/// - 배율 k = targetNits ÷ 500. 앱은 macOS 슬라이더가 1.0(500nit)일 때만 B를 켠다.
///   슬라이더가 더 낮으면 실제 흰색이 더 어두우므로 상한 쪽으로 안전하다.
/// - 받는 범위는 500 ≤ targetNits ≤ 1000이다. 500은 끔(reset과 같은 상태)이다.
/// - `apply`는 `probe()`가 `.available`을 돌려준 적이 있어야 한다.
/// - 어떤 오류 뒤에도 꺼진 상태다 (P5).
/// - 공개 API만 쓴다. 감마 테이블·ColorSync는 바꾸지 않는다 (P4).
@MainActor
public final class OverlayEngine: BoostEngine {
    /// 슬라이더 1.0의 SDR nit. 배율의 기준이다. 엔진 자기 상수다.
    nonisolated static let sliderNits: Double = 500
    /// SDR 흰색 상한 (P6, NFR-3). Core의 상수를 쓰지 않고 엔진이 따로 확인한다.
    nonisolated static let sdrNitsCap: Double = 1000
    /// 반투명 덧칠(source-over) 변형의 불투명도
    nonisolated static let overAlpha: Double = 0.5

    private static let logger = Logger(subsystem: "AlwaysBrightDisplay", category: "OverlayEngine")

    public let kind: EngineKind = .overlay
    /// 스크린샷·스포이드가 오버레이가 곱해진 화면을 볼 수 있고(T4 전), 곱하기가 HDR 픽셀도 키워 HDR 감지를 할 수 없다(FR-6).
    public let capabilities = EngineCapabilities(keepsPixelValues: false, canDetectHDR: false)
    public let configuration: OverlayConfiguration

    private let system: any OverlaySystem
    private var hasProbedAvailable = false
    /// 지금 화면에 띄운 내용. nil이면 꺼짐이다.
    private(set) var shownFrame: OverlayFrame?

    /// 켠 뒤 그린 횟수(처음 그리기 포함). `reset()`에서 0으로 돌아간다. (#26)
    public private(set) var framesDrawn = 0
    /// 켠 뒤 다시 그리려다 건너뛴 횟수(drawable을 얻지 못한 프레임 등). `reset()`에서 0으로 돌아간다. (#26)
    public private(set) var framesSkipped = 0

    /// 마지막 값 변경 시각과 마지막으로 그린 시각(`clock` 기준). 꺼져 있으면 nil.
    private var redrawTimes: (changedAt: TimeInterval, lastDrawnAt: TimeInterval)?
    private let clock: @MainActor () -> TimeInterval

    public convenience init(configuration: OverlayConfiguration = OverlayConfiguration()) {
        self.init(configuration: configuration, system: WindowOverlaySystem(), clock: { CACurrentMediaTime() })
    }

    /// 테스트는 가짜 system과 가짜 시계를 넣는다.
    init(
        configuration: OverlayConfiguration,
        system: any OverlaySystem,
        clock: @escaping @MainActor () -> TimeInterval = { CACurrentMediaTime() }
    ) {
        self.configuration = configuration
        self.system = system
        self.clock = clock
        if configuration.redraw != .once {
            system.onRefresh = { [weak self] in self?.refresh() }
        }
    }

    /// 내장 디스플레이가 있으면 `.available`. 화면을 바꾸지 않는다.
    /// NSScreen EDR 값은 판단에 쓰지 않고 통합 로그에만 남긴다(믿을 수 있는지 T1에서 본다).
    public func probe() async -> EngineAvailability {
        guard let screen = system.builtInScreen() else {
            return .unavailable(.noBuiltInDisplay)
        }
        Self.logger.info(
            "probe: available, NSScreen EDR current \(screen.edrCurrent) potential \(screen.edrPotential) reference \(screen.edrReference)"
        )
        hasProbedAvailable = true
        return .available
    }

    public func apply(targetNits: Double) throws(BoostEngineError) {
        try apply(targetNits: targetNits, content: configuration.content)
    }

    /// `apply(targetNits:)`와 같고, 그리는 내용만 호출마다 고른다. overlay-lab의 `edr` 명령이 쓴다.
    ///
    /// 검사 순서: 범위 → probe → 끔(500) → 띄우기. 어느 단계에서 멈춰도 꺼진 상태가 된다.
    public func apply(targetNits: Double, content: OverlayConfiguration.Content) throws(BoostEngineError) {
        guard let factor = Self.factor(forTargetNits: targetNits) else {
            reset()
            throw .targetOutOfRange(targetNits)
        }
        guard hasProbedAvailable else {
            reset()
            throw .unavailable(.notProbed)
        }
        guard factor > 1.0 else {
            reset()
            return
        }

        let frame = OverlayFrame(factor: factor, content: content, configuration: configuration)
        do throws(BoostEngineError) {
            try system.show(frame, configuration: configuration)
        } catch {
            reset()
            throw error
        }
        shownFrame = frame
        framesDrawn += 1
        let now = clock()
        redrawTimes = (changedAt: now, lastDrawnAt: now)

        // 4.4: k가 그 순간 가능한 headroom보다 크면 0-5에서는 기록만 한다.
        if let screen = system.builtInScreen(), factor > screen.edrCurrent {
            Self.logger.info("apply: factor \(factor) > NSScreen EDR current \(screen.edrCurrent)")
        }
    }

    public func reset() {
        system.hide()
        shownFrame = nil
        redrawTimes = nil
        framesDrawn = 0
        framesSkipped = 0
    }

    /// 보통 끄기. 오버레이는 곡선으로 내릴 것이 없어 `reset()`과 같다(#97, Q13).
    public func release() {
        reset()
    }

    /// 화면 갱신 신호를 받았을 때. 일정(`RedrawSchedule`)이 허락하면 마지막 내용을 다시 그린다.
    /// 꺼져 있으면 아무것도 하지 않는다. 다시 그리기 실패는 건너뛰고 세며, 오류로 끄지 않는다.
    private func refresh() {
        guard let frame = shownFrame, let times = redrawTimes else { return }
        let now = clock()
        guard let interval = RedrawSchedule.interval(redraw: configuration.redraw, elapsed: now - times.changedAt),
              now - times.lastDrawnAt >= interval
        else { return }
        if system.redraw(frame) {
            framesDrawn += 1
            redrawTimes?.lastDrawnAt = now
        } else {
            framesSkipped += 1
        }
    }

    /// 목표 nit의 배율. 받는 범위(500–1000, 유한한 값) 밖이면 nil이다.
    nonisolated static func factor(forTargetNits targetNits: Double) -> Double? {
        guard targetNits.isFinite, targetNits >= sliderNits, targetNits <= sdrNitsCap else { return nil }
        let factor = targetNits / sliderNits
        // 배율 × 500이 반올림 뒤에도 상한을 넘지 않는지 한 번 더 본다.
        guard factor * sliderNits <= sdrNitsCap else { return nil }
        return factor
    }
}
