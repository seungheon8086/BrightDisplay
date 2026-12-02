import Foundation

/// 밝기 상태 머신. 사건을 받아 다음 상태와 앱이 할 일을 정한다. 실제 호출은 하지 않는다. (R6 A)
///
/// ## 쓰는 법
/// 앱은 이 값을 하나 들고, 사건마다 `handle(_:)`을 부른 뒤 돌려받은 할 일을 순서대로 실행한다.
///
/// ## 지키는 것
/// - 위치: 일반 0.0–1.0, 부스트 1.0 초과 2.0 이하. NaN이 들어가지 않는다 (Q7).
/// - `applyBoost`의 nit는 N100 이상 1000 이하 (P6, NFR-3).
/// - 긴급 해제·엔진 실패·종료는 어떤 상태에서든 `resetBoost`를 낸다 (P5, Q6).
/// - 사용자가 키·메뉴 슬라이더로 부스트에서 100% 이하로 갈 때만 `releaseBoost`를 낸다(보통 끄기, #97). 부스트 중 잠자기는 `suspendBoost`(프리셋은 두고 레벨만 되돌림, G2)를 낸다. 나머지 나가는 길은 `resetBoost`다.
/// - 배터리·전원·발열 사건은 받지 않는다 (P1).
/// - HDR 판단은 엔진이 한다. 상태 머신은 결과만 `hdrYielding`으로 든다 (FR-6, Q3-1).
public struct BrightnessStateMachine: Sendable {
    public let n100: NativeMaxNits
    /// 설정 "macOS 자동 밝기를 따름" (FR-7). false(기본값)면 자동 밝기가 켜진 동안 부스트하지 않는다.
    public let followsSystemAutoBrightness: Bool

    public private(set) var state: BrightnessState
    /// macOS 자동 밝기가 켜져 있는지(마지막으로 들은 값)
    public private(set) var autoBrightnessOn: Bool
    /// 엔진을 쓸 수 있는지(마지막으로 들은 값)
    public private(set) var engineAvailable: Bool
    /// 마지막으로 들었거나 상태 머신이 쓰라고 낸 macOS 슬라이더 값(0.0–1.0). 부스트로 들어가면 1.0이다.
    /// 일시 정지 뒤 깨어날 때 본다 (Q5-2, #58).
    private var systemBrightness: Double

    /// - Parameter systemBrightness: 시작할 때의 macOS 슬라이더 값. 부스트 없이 이 위치에서 시작한다 (FR-8, Q3-4).
    ///   범위 밖은 0.0–1.0으로 맞추고, NaN이면 1.0으로 본다.
    public init(
        n100: NativeMaxNits,
        followsSystemAutoBrightness: Bool,
        systemBrightness: Double,
        autoBrightnessOn: Bool,
        engineAvailable: Bool
    ) {
        self.n100 = n100
        self.followsSystemAutoBrightness = followsSystemAutoBrightness
        self.autoBrightnessOn = autoBrightnessOn
        self.engineAvailable = engineAvailable
        let start = systemBrightness.isNaN ? 1.0 : Self.clamp(systemBrightness, to: 1.0)
        self.systemBrightness = start
        self.state = .normal(position: start)
    }

    /// 지금 부스트에 들어갈 수 없는 이유. 없으면 nil.
    public var boostBlocker: BrightnessNotice? {
        if !engineAvailable { return .engineUnavailable }
        if autoBrightnessOn, !followsSystemAutoBrightness { return .autoBrightnessOn }
        return nil
    }

    /// 사건 하나를 처리하고 할 일을 돌려준다.
    public mutating func handle(_ event: BrightnessEvent) -> [BrightnessAction] {
        switch event {
        case .key(let direction, let fine):
            return handleKey(direction, fine: fine)
        case .menuSliderMoved(let value):
            guard !value.isNaN else { return [] }
            return moveBySlider(to: Self.clamp(value, to: maxPosition))
        case .systemBrightnessChanged(let value):
            guard !value.isNaN else { return [] }
            return handleSystemBrightness(Self.clamp(value, to: 1.0))
        case .engineStopped(let reason):
            return handleEngineStopped(reason)
        case .engineYieldedToHDR:
            if case .boosting(let position, _) = state { state = .boosting(position: position, hdrYielding: true) }
            return []
        case .engineResumedAfterHDR:
            if case .boosting(let position, _) = state { state = .boosting(position: position, hdrYielding: false) }
            return []
        case .autoBrightnessChanged(let isOn):
            autoBrightnessOn = isOn
            return blockIfBoosting()
        case .engineAvailabilityChanged(let isAvailable):
            engineAvailable = isAvailable
            return blockIfBoosting()
        case .emergencyRelease:
            return safeReturn(.emergencyReleased)
        case .willSleep:
            guard case .boosting(let position, _) = state else { return [] }
            state = .paused(resumePosition: position)
            return [.suspendBoost]
        case .didWake:
            return wake()
        case .willTerminate:
            if case .normal = state { return [.resetBoost] }
            state = .normal(position: 1.0)
            return [.resetBoost]
        }
    }

    // MARK: - 키·슬라이더

    private mutating func handleKey(_ direction: BrightnessKeyDirection, fine: Bool) -> [BrightnessAction] {
        guard !isPaused, let next = nextPosition(from: state.position, direction: direction, fine: fine) else { return [] }
        return move(to: next, showsOSD: true)
    }

    private mutating func moveBySlider(to position: Double) -> [BrightnessAction] {
        guard !isPaused else { return [] }
        return move(to: position, showsOSD: false)
    }

    /// 일반·부스트에서 새 위치로 간다. 1.0 경계를 넘는 처리는 여기 한 곳에 있다 (Q4).
    private mutating func move(to target: Double, showsOSD: Bool) -> [BrightnessAction] {
        var actions: [BrightnessAction] = []
        let current = state.position
        let wasBoosting = isBoosting
        var reached = target

        if target > 1.0 {
            if !wasBoosting, let blocker = boostBlocker {
                reached = 1.0
                if current != 1.0 { actions.append(.setSystemBrightness(1.0)) }
                systemBrightness = 1.0  // 쓰든 안 쓰든 슬라이더는 1.0이다 (#58)
                setNormal(1.0)
                if showsOSD { actions.append(.showOSD(position: 1.0)) }
                actions.append(.notify(blocker))
                return actions
            }
            if !wasBoosting {
                if current != 1.0 { actions.append(.setSystemBrightness(1.0)) }
                systemBrightness = 1.0  // 일반 → 부스트: 슬라이더는 1.0에 있다 (#58)
            }
            if !wasBoosting || target != current { actions.append(.applyBoost(nits: nits(at: target))) }
            state = .boosting(position: target, hdrYielding: hdrYielding)
        } else {
            // 키·메뉴 슬라이더로 부스트를 보통으로 끈다. 엔진이 곡선으로 내려오고 흔들지 않는다(#97, Q12–Q13).
            if wasBoosting { actions.append(.releaseBoost) }
            if target != (wasBoosting ? 1.0 : current) {
                actions.append(.setSystemBrightness(target))
                systemBrightness = target  // 쓰라고 낸 값을 기억한다 (#58)
            }
            setNormal(target)
        }
        if showsOSD { actions.append(.showOSD(position: reached)) }
        return actions
    }

    // MARK: - 시스템·엔진

    private mutating func handleSystemBrightness(_ value: Double) -> [BrightnessAction] {
        systemBrightness = value
        switch state {
        case .normal:
            state = .normal(position: value)
            return []
        case .boosting(_, let yielding):
            // 맨 위면 그대로. HDR로 물러난 동안에는 엔진이 슬라이더를 흔들므로 엔진의 판단(engineStopped)을 기다린다.
            guard value < 1.0, !yielding else { return [] }
            return leaveBoost(to: value, notice: nil)
        case .paused:
            return []
        }
    }

    private mutating func handleEngineStopped(_ reason: BoostStopReason) -> [BrightnessAction] {
        switch reason {
        case .failure:
            return safeReturn(.engineFailed)
        case .systemSliderMoved(let value):
            guard !value.isNaN else { return [] }
            let clamped = Self.clamp(value, to: 1.0)
            systemBrightness = clamped
            switch state {
            case .boosting: return leaveBoost(to: clamped, notice: nil)
            case .normal: state = .normal(position: clamped); return []
            case .paused: return []
            }
        case .autoBrightnessOn:
            autoBrightnessOn = true
            guard isBoosting else { return [] }
            return leaveBoost(to: 1.0, notice: .autoBrightnessOn)
        case .unavailable:
            engineAvailable = false
            guard isBoosting else { return [] }
            return leaveBoost(to: 1.0, notice: .engineUnavailable)
        case .presetSwitchFailed:
            guard isBoosting else { return [] }
            return leaveBoost(to: 1.0, notice: .presetSwitchFailed)
        case .presetChangedOutside:
            guard isBoosting else { return [] }
            return leaveBoost(to: 1.0, notice: .presetChangedOutside)
        case .unsupportedPreset:
            // `unavailable`과 달리 `engineAvailable`은 그대로 둔다. XDR로 돌아가면 바로 다시 부스트할 수 있어야 한다.
            guard isBoosting else { return [] }
            return leaveBoost(to: 1.0, notice: .unsupportedPreset)
        }
    }

    /// 부스트 중 막는 이유가 생기면 일반 1.0으로 (FR-7, Q3-2). 일시 정지 중이면 깨어날 때 본다.
    private mutating func blockIfBoosting() -> [BrightnessAction] {
        guard isBoosting, let blocker = boostBlocker else { return [] }
        return leaveBoost(to: 1.0, notice: blocker)
    }

    private mutating func wake() -> [BrightnessAction] {
        guard case .paused(let position) = state else { return [] }
        // 부스트를 되살리지 않는 두 갈래는 `resetBoost`를 낸다. 잠들 때 엔진이 프리셋을 둔 채라
        // 여기서 되돌려야 한다(G3). `reset()`은 어떤 상태에서도 안전하다(P5).
        if systemBrightness < 1.0 {
            setNormal(systemBrightness)
            return [.resetBoost]
        }
        if let blocker = boostBlocker {
            setNormal(1.0)
            return [.resetBoost, .notify(blocker)]
        }
        state = .boosting(position: position, hdrYielding: false)
        return [.applyBoost(nits: nits(at: position))]
    }

    // MARK: - 나가는 길

    /// 안전 복귀(지나가는 상태, Q1-2). 일반에서는 위치를 두고 reset만 한다 (Q6).
    private mutating func safeReturn(_ notice: BrightnessNotice) -> [BrightnessAction] {
        switch state {
        case .normal:
            return [.resetBoost]
        case .boosting:
            return leaveBoost(to: 1.0, notice: notice)
        case .paused:
            setNormal(1.0)
            return [.resetBoost, .notify(notice)]
        }
    }

    /// 부스트에서 일반으로 나간다. `resetBoost`를 먼저 낸다 (Q4-1).
    private mutating func leaveBoost(to position: Double, notice: BrightnessNotice?) -> [BrightnessAction] {
        setNormal(position)
        var actions: [BrightnessAction] = [.resetBoost, .showOSD(position: position)]
        if let notice { actions.append(.notify(notice)) }
        return actions
    }

    // MARK: - 도움

    private var isBoosting: Bool {
        if case .boosting = state { true } else { false }
    }

    private var isPaused: Bool {
        if case .paused = state { true } else { false }
    }

    private var hdrYielding: Bool {
        if case .boosting(_, let yielding) = state { yielding } else { false }
    }

    private mutating func setNormal(_ position: Double) {
        state = .normal(position: position)
    }

    /// 위치의 목표 nit. `boostFactor`가 이미 ≤ 1000을 보장하지만 여기서 한 번 더 자른다 (NFR-3, Q7).
    private func nits(at position: Double) -> Double {
        min(boostFactor(at: position, n100: n100) * n100.value, sdrNitsCap)
    }

    private static func clamp(_ value: Double, to upper: Double) -> Double {
        min(max(value, 0.0), upper)
    }
}
