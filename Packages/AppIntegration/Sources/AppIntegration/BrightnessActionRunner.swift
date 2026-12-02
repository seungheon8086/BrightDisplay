import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge

/// 상태 머신이 낸 할 일 배열을 순서대로 실행한다. 기다리기와 취소도 맡는다. (R6 C1 Q1, Q4, Q5, Q7)
///
/// 상태 머신은 계산만 하고, 실제 호출(슬라이더 쓰기, 엔진 apply·reset)은 여기서만 한다.
/// 배열 실행 중 생긴 사건(apply 오류)은 `hooks.emit`으로 돌려준다. 컨트롤러가 줄에 넣어 배열이 끝난 뒤 차례로 처리한다(Q7-1).
@MainActor
final class BrightnessActionRunner {
    /// 컨트롤러로 돌려주는 길
    struct Hooks {
        var emit: @MainActor (BrightnessEvent) -> Void
        var notice: @MainActor (BrightnessNotice) -> Void
        /// `apply`가 `unavailable(이유)`를 던져 `engineStopped(.unavailable)`로 바꿔 넣을 때, 메뉴에 보일 이유
        var engineUnavailable: @MainActor (UnavailableReason) -> Void
        /// 배열 밖에서 엔진을 부를 때(기다리다 apply) 감싸는 곳. 엔진이 `apply` 안에서 동기로 부르는 `onEvent`가
        /// 그 자리에서 처리되지 않고 줄에 들어가게 한다. (Q7-1)
        var execute: @MainActor (@MainActor () -> Void) -> Void
    }

    // MARK: Claude가 정한 내부 값 / 결정 값

    /// 슬라이더가 이 값 이상이면 맨 위로 본다. 엔진(`DirectEngine.sliderTopTolerance` = 1/128)과 같은 기준인데,
    /// 엔진의 상수를 가져다 쓰지 않고 앱 쪽에 따로 둔다. (R6 C1 지시 4번)
    static let topThreshold: Float = 1 - 1.0 / 128
    /// 슬라이더를 쓴 뒤 apply까지 기다리는 시간. macOS 밝기 램프(0.25–0.3초)와 엔진 쓰기가 겹치지 않게 한다. (Q4, 0-3)
    static let settleDelay: Duration = .milliseconds(300)
    /// 이 시간이 지나도 슬라이더가 맨 위가 아니면 포기한다. (Q4)
    static let waitLimit: Duration = .seconds(1)
    /// 기다리는 동안 슬라이더를 읽는 간격
    static let pollInterval: Duration = .milliseconds(50)

    var engine: any BoostEngineDriver

    private let slider: (any SliderAccess)?
    private let scheduler: any AppScheduler
    private let osd: any OSDPresenting
    private let hooks: Hooks
    private var pending: PendingApply?
    /// 마지막으로 슬라이더를 쓴 시각(쓰기가 성공한 때). 이 시각에서 `settleDelay` 안에 온 `applyBoost`는 미룬다. (C2 Q3-3, #61)
    private var lastWriteAt: ContinuousClock.Instant?
    /// 슬라이더 쓰기가 `set`으로 물러난 일을 처음 보는지 판단한다. 처음만 notice, 그 뒤는 debug. (#91)
    private var instantFallbackNotice = FirstTimeFlag()

    /// 슬라이더를 쓰고 미뤄 둔 apply
    private struct PendingApply {
        var nits: Double
        /// 슬라이더 값을 쓴 시각. 0.3초와 1초를 이 시각부터 센다.
        let wroteAt: ContinuousClock.Instant
        var work: (any ScheduledWork)?
    }

    init(engine: any BoostEngineDriver, slider: (any SliderAccess)?, scheduler: any AppScheduler, osd: any OSDPresenting, hooks: Hooks) {
        self.engine = engine
        self.slider = slider
        self.scheduler = scheduler
        self.osd = osd
        self.hooks = hooks
    }

    /// 미뤄 둔 apply가 있는가
    var hasPendingApply: Bool { pending != nil }

    /// 지금 macOS 슬라이더 값(0.0–1.0). 읽지 못하면 nil.
    func currentSliderValue() -> Double? {
        readSlider().map(Double.init)
    }

    /// 미뤄 둔 apply를 취소한다. 없으면 아무것도 하지 않는다.
    func cancelPending() {
        pending?.work?.cancel()
        pending = nil
    }

    // MARK: - 실행

    func run(_ actions: [BrightnessAction]) {
        let ordered = Self.reordered(actions)
        AppLog.runner.notice("할 일 \(ordered.count)개: \(String(describing: ordered), privacy: .public)")
        var index = 0
        while index < ordered.count {
            switch ordered[index] {
            case .setSystemBrightness(let value):
                if writeSlider(value) {
                    lastWriteAt = scheduler.now()
                }
                // Q4: 슬라이더를 1.0으로 쓴 바로 다음 applyBoost는 미뤄 둔다. 쓰기가 성공했다면 아래 `applyBoost`의
                // "쓴 직후" 규칙과 같은 일이다. 쓰기가 실패해도 미룬다. 그러면 1초 제한에서 슬라이더를 읽어 사건으로 끝난다(#58 Q3).
                if value == 1.0, index + 1 < ordered.count, case .applyBoost(let nits) = ordered[index + 1] {
                    deferApply(nits: nits)
                    index += 2
                    continue
                }
            case .applyBoost(let nits):
                if pending != nil {
                    // 기다리는 중 다른 배열의 applyBoost는 목표만 바꾼다.
                    pending?.nits = nits
                    AppLog.runner.notice("기다리는 apply의 목표를 \(nits, privacy: .public)nit로 바꿈")
                } else if let wrote = lastWriteAt, scheduler.now() - wrote < Self.settleDelay {
                    // 슬라이더를 쓴 지 얼마 안 됐다. macOS 백라이트 램프(0.25–0.3초)가 끝나기 전에 엔진이 쓰면 겹친다. (#61)
                    // 같은 배열이 아니어도(키를 누른 채 1.0을 넘는 다음 누름) 같은 규칙이다.
                    deferApply(nits: nits, wroteAt: wrote)
                } else {
                    callApply(nits: nits, resuming: nil)
                }
            case .resetBoost:
                // 기다리는 apply가 있으면 취소한다. 엔진 reset은 늘 부른다(P5).
                cancelPending()
                engine.reset()
            case .suspendBoost:
                // 잠자기(G2). 기다리는 apply는 취소하고, 엔진은 레벨·cap만 되돌린다. 프리셋은 둔다(F4).
                cancelPending()
                engine.resetKeepingPreset()
            case .releaseBoost:
                // 보통 끄기(#97). 기다리는 apply는 취소하고, 엔진이 곡선으로 내려오게 한다.
                cancelPending()
                engine.release()
            case .showOSD(let position):
                AppLog.runner.info("OSD 표시: 위치 \(position, privacy: .public)")
                osd.show(OSDBar(position: position))
            case .notify(let notice):
                hooks.notice(notice)
            }
            index += 1
        }
    }

    /// 순서를 바꾸는 규칙(Q5): `[resetBoost, setSystemBrightness(x)]` 짝만 `setSystemBrightness(x)` 먼저, `resetBoost` 나중으로 실행한다.
    ///
    /// 이유: 엔진의 reset은 슬라이더를 살짝 흔들어 macOS가 자기 값을 다시 쓰게 하는데, 흔들 때 그 순간의 슬라이더 위치를
    /// 기억했다가 0.5초 뒤 그 위치로 되돌린다. `reset()`을 먼저 부르면 1.0을 기억해, 우리가 쓴 x를 0.5초 뒤 1.0으로 되돌린다.
    /// x를 먼저 쓰면 흔들기는 x 둘레에서 일어난다. 사용자가 Control Center로 슬라이더를 내린 것과 같은 경로라 엔진이 이미 다룬다.
    ///
    /// `[releaseBoost, setSystemBrightness(x)]` 짝도 같이 뒤집는다(#97). 슬라이더를 x로 먼저 쓰면 `release()`가
    /// "슬라이더가 내려감"을 보고 곡선을 쓰지 않고 바로 손을 뗀다. macOS가 x로 가는 자기 램프를 쓰고 있기 때문이다.
    /// 거꾸로 `release()`를 먼저 부르면 엔진이 100%로 내려오는 첫 단계를 쓴 뒤 슬라이더가 움직여, 두 램프가 잠깐 겹친다.
    /// 상태 머신(BrightnessCore)이 정한 순서를 앱이 뒤집는 곳은 여기 하나뿐이다.
    static func reordered(_ actions: [BrightnessAction]) -> [BrightnessAction] {
        var result = actions
        var index = 0
        while index + 1 < result.count {
            if Self.isBoostExit(result[index]), case .setSystemBrightness = result[index + 1] {
                result.swapAt(index, index + 1)
                index += 2
            } else {
                index += 1
            }
        }
        return result
    }

    /// 부스트를 끝내는 할 일(`resetBoost`, `releaseBoost`, `suspendBoost`)
    private static func isBoostExit(_ action: BrightnessAction) -> Bool {
        switch action {
        case .resetBoost, .releaseBoost, .suspendBoost: true
        default: false
        }
    }

    // MARK: - 슬라이더

    private func readSlider() -> Float? {
        guard let slider else { return nil }
        do {
            return try slider.get()
        } catch {
            AppLog.runner.error("슬라이더 읽기 실패: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// 슬라이더를 macOS 키처럼 부드럽게 쓴다(#91). 쓰기가 실패하면 false다(부스트 진입은 기다리기 시간 제한에서 사건으로 끝난다).
    /// 부드러운 전환을 못 써서 바로 쓰기로 물러났어도 값은 쓴 것이라 true다.
    private func writeSlider(_ value: Double) -> Bool {
        guard let slider else { return false }
        do {
            let mode = try slider.setSmoothly(Float(value))
            if case .instant(let reason) = mode {
                if instantFallbackNotice.takeFirst() {
                    AppLog.runner.notice("슬라이더를 부드럽게 쓰지 못해 바로 씀: \(String(describing: reason), privacy: .public)")
                } else {
                    AppLog.runner.debug("슬라이더를 바로 씀: \(String(describing: reason), privacy: .public)")
                }
            }
            return true
        } catch {
            AppLog.runner.error("슬라이더 쓰기 실패: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // MARK: - apply와 기다리기 (Q4)

    /// - Parameter wroteAt: 슬라이더를 마지막으로 쓴 시각. 0.3초와 1초를 이 시각부터 센다. nil이면 지금.
    private func deferApply(nits: Double, wroteAt: ContinuousClock.Instant? = nil) {
        pending?.work?.cancel()
        var next = PendingApply(nits: nits, wroteAt: wroteAt ?? scheduler.now())
        next.work = scheduler.schedule(after: Self.pollInterval) { [weak self] in self?.poll() }
        pending = next
        AppLog.runner.notice("apply를 미룸: \(nits, privacy: .public)nit, 슬라이더가 맨 위가 되고 0.3초 뒤에 부른다")
    }

    private func poll() {
        hooks.execute { [self] in pollNow() }
    }

    private func pollNow() {
        guard var current = pending else { return }
        let now = scheduler.now()
        let elapsed = now - current.wroteAt
        let reading = readSlider()
        let atTop = (reading ?? 0) >= Self.topThreshold

        if atTop, elapsed >= Self.settleDelay {
            pending = nil
            AppLog.runner.notice("부스트 진입 지연: applyBoost를 낸 뒤 \(Self.milliseconds(elapsed), privacy: .public)ms에 apply를 부름")
            callApply(nits: current.nits, resuming: current)
            return
        }
        if elapsed >= Self.waitLimit {
            pending = nil
            AppLog.runner.error("슬라이더가 1초 안에 맨 위가 되지 않음: \(reading.map { Double($0) } ?? -1, privacy: .public)")
            hooks.emit(EventTranslation.sliderMoved(reading.map(Double.init)))
            return
        }
        current.work = scheduler.schedule(after: Self.pollInterval) { [weak self] in self?.poll() }
        pending = current
    }

    /// `apply`를 부른다. 오류는 사건으로 돌려준다.
    /// - Parameter resuming: 미뤄 둔 apply에서 온 호출이면 그 기다리기 정보. `sliderNotAtTop`이면 기다리기를 이어 간다.
    private func callApply(nits: Double, resuming: PendingApply?) {
        let began = scheduler.now()
        do {
            try engine.apply(targetNits: nits)
            let took = Self.milliseconds(scheduler.now() - began)
            AppLog.runner.notice("apply \(nits, privacy: .public)nit 성공 (\(took, privacy: .public)ms)")
        } catch {
            AppLog.runner.error("apply \(nits, privacy: .public)nit 오류: \(String(describing: error), privacy: .public)")
            switch EventTranslation.failure(for: error) {
            case .sliderNotAtTop:
                if var waiting = resuming, scheduler.now() - waiting.wroteAt < Self.waitLimit {
                    // 미뤄 둔 apply였다면 기다리기를 이어 간다(Q7-2). 1초가 지나면 poll이 사건으로 끝낸다.
                    waiting.work = scheduler.schedule(after: Self.pollInterval) { [weak self] in self?.poll() }
                    pending = waiting
                } else {
                    hooks.emit(EventTranslation.sliderMoved(currentSliderValue()))
                }
            case .event(let event):
                if case .unavailable(let reason) = error, event == .engineStopped(.unavailable) {
                    hooks.engineUnavailable(reason)
                }
                hooks.emit(event)
            }
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

/// 처음 한 번만 true를 돌려주는 표시. 같은 로그를 첫 번째만 눈에 띄게 남길 때 쓴다. (#91)
struct FirstTimeFlag {
    private var taken = false

    /// 처음 부르면 true, 그 뒤로는 false
    mutating func takeFirst() -> Bool {
        if taken { return false }
        taken = true
        return true
    }
}
