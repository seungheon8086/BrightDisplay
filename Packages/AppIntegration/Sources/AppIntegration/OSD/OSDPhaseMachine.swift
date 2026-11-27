import Foundation

/// OSD가 나타나고 사라지는 흐름. 창이나 시계 없이 계산만 한다. (#63 Q5, #78)
///
/// 숨음 → 기다림 → 나타나는 중 → 보임 → 사라지는 중 → 숨음. `show`에서 `appearDelay` 뒤에 나타나기 시작하고,
/// 마지막 `show`에서 `hold` 뒤에 사라지기 시작해 `disappearDuration` 뒤에 창을 내린다.
/// 연속 `show`는 창을 한 번만 나타내고 사라질 시각만 다시 센다. 사라지는 중의 `show`는 지금 값에서 나타남을 다시 한다.
/// 하는 일은 `Effect`로 돌려주고, 실제로 창을 바꾸고 타이머를 맞추는 것은 `OSDSequencer`가 한다.
struct OSDPhaseMachine: Equatable {
    enum Phase: Equatable { case hidden, waiting, appearing, visible, disappearing }

    /// 이름 있는 타이머. 같은 이름의 타이머는 하나뿐이다.
    enum Timer: Equatable, Hashable { case appearStart, appearEnd, disappearStart, disappearEnd }

    enum Effect: Equatable {
        /// 위치를 정하고, 막대를 그리고, 앞으로 가져와 나타나기 시작한다.
        /// `animated`가 거짓이면 곧바로 다 보인다. `fromCurrent`가 참이면 사라지는 중이던 창의 지금 값에서 이어 나타난다.
        case appear(animated: Bool, fromCurrent: Bool)
        /// `animated`가 거짓이면 창은 그대로 두고(내리는 것은 `orderOut`), 참이면 사라지는 애니메이션을 시작한다.
        case disappear(animated: Bool)
        case orderOut
        case start(Timer, after: Duration)
        case cancel(Timer)
        case cancelAll
    }

    struct Timing: Equatable {
        /// 나타남·사라짐을 애니메이션으로 하는가(거짓이면 곧바로)
        var animates: Bool
        /// `show` → 나타남 시작
        var appearDelay: Duration
        var appearDuration: Duration
        /// 마지막 `show` → 사라짐 시작
        var hold: Duration
        /// 사라짐 시작 → 창 내림
        var disappearDuration: Duration

        /// 진짜 OSD를 잰 값(`anim-results-1.md`)에 시각을 재측정(`anim-results-2.md`)으로 맞춘 값. 앱의 `show()`는 키 눌림 뒤 약 25ms에 불린다.
        static let animated = Timing(
            animates: true,
            appearDelay: .milliseconds(80),
            appearDuration: .milliseconds(OSDAnimationCurve.appearOpacityEnd),
            hold: .milliseconds(1135),
            disappearDuration: .milliseconds(450)
        )
        /// 동작 줄이기: 지연·머묾은 같고, 나타남·사라짐은 곧바로다.
        /// 창은 애니메이션 투명도가 0.5를 지나는 때(사라짐 시작 뒤 80ms)에 내린다.
        static let instant = Timing(
            animates: false,
            appearDelay: .milliseconds(80),
            appearDuration: .zero,
            hold: .milliseconds(1135),
            disappearDuration: .milliseconds(80)
        )
    }

    private(set) var phase: Phase = .hidden
    private var timing = Timing.animated

    mutating func show(timing: Timing) -> [Effect] {
        self.timing = timing
        switch phase {
        case .hidden:
            phase = .waiting
            return [.start(.appearStart, after: timing.appearDelay), .start(.disappearStart, after: timing.hold)]
        case .waiting, .appearing, .visible:
            return [.start(.disappearStart, after: timing.hold)]
        case .disappearing:
            var effects: [Effect] = [.cancel(.disappearEnd), .appear(animated: timing.animates, fromCurrent: true)]
            effects += beginAppearing()
            effects.append(.start(.disappearStart, after: timing.hold))
            return effects
        }
    }

    mutating func fire(_ timer: Timer) -> [Effect] {
        switch (timer, phase) {
        case (.appearStart, .waiting):
            return [.appear(animated: timing.animates, fromCurrent: false)] + beginAppearing()
        case (.appearEnd, .appearing):
            phase = .visible
            return []
        case (.disappearStart, .waiting):
            // 나타나기도 전에 사라질 때가 된 경우(지연이 머묾보다 긴 설정). 창을 띄우지 않고 끝낸다.
            phase = .hidden
            return [.cancel(.appearStart)]
        case (.disappearStart, .appearing), (.disappearStart, .visible):
            let cancelAppearEnd: [Effect] = phase == .appearing ? [.cancel(.appearEnd)] : []
            guard timing.disappearDuration > .zero else {
                phase = .hidden
                return cancelAppearEnd + [.orderOut]
            }
            phase = .disappearing
            return cancelAppearEnd + [.disappear(animated: timing.animates), .start(.disappearEnd, after: timing.disappearDuration)]
        case (.disappearEnd, .disappearing):
            phase = .hidden
            return [.orderOut]
        default:
            // 이미 지난 타이머(취소가 늦은 경우)는 무시한다.
            return []
        }
    }

    /// 곧바로 숨긴다. 이미 숨어 있으면 할 일이 없다. 기다리는 중이면 창을 띄우지 않고 끝낸다.
    mutating func hide() -> [Effect] {
        switch phase {
        case .hidden:
            return []
        case .waiting:
            phase = .hidden
            return [.cancelAll]
        case .appearing, .visible, .disappearing:
            phase = .hidden
            return [.cancelAll, .orderOut]
        }
    }

    /// 나타나는 중으로 들어간다. 애니메이션이 없으면 곧바로 보임이다.
    private mutating func beginAppearing() -> [Effect] {
        guard timing.appearDuration > .zero else {
            phase = .visible
            return []
        }
        phase = .appearing
        return [.start(.appearEnd, after: timing.appearDuration)]
    }
}

/// 흐름이 정한 일을 하는 쪽. 실제는 창, 테스트는 가짜.
@MainActor
protocol OSDSurface: AnyObject {
    func setBar(_ bar: OSDBar)
    /// 위치를 정하고 앞으로 가져와 나타난다. `animated`가 거짓이면 곧바로 다 보인다.
    /// `fromCurrent`가 참이면 사라지는 중이던 창의 지금 값에서 이어 나타난다(위치는 다시 정하지 않는다).
    func appear(animated: Bool, fromCurrent: Bool)
    func disappear(animated: Bool)
    func orderOut()
}

/// `OSDPhaseMachine`의 일을 창에 옮기고 타이머를 `AppScheduler`로 맞춘다.
@MainActor
final class OSDSequencer {
    private var machine = OSDPhaseMachine()
    private var timers: [OSDPhaseMachine.Timer: any ScheduledWork] = [:]
    private let surface: any OSDSurface
    private let scheduler: any AppScheduler
    private let timing: @MainActor () -> OSDPhaseMachine.Timing

    var phase: OSDPhaseMachine.Phase { machine.phase }

    /// - Parameter timing: `show`마다 부른다. 동작 줄이기가 바뀌어도 다음 `show`부터 반영된다.
    init(surface: any OSDSurface, scheduler: any AppScheduler, timing: @escaping @MainActor () -> OSDPhaseMachine.Timing) {
        self.surface = surface
        self.scheduler = scheduler
        self.timing = timing
    }

    func show(_ bar: OSDBar) {
        surface.setBar(bar)
        perform(machine.show(timing: timing()))
    }

    func hide() {
        perform(machine.hide())
    }

    private func perform(_ effects: [OSDPhaseMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .appear(let animated, let fromCurrent): surface.appear(animated: animated, fromCurrent: fromCurrent)
            case .disappear(let animated): surface.disappear(animated: animated)
            case .orderOut: surface.orderOut()
            case .start(let timer, let delay):
                timers[timer]?.cancel()
                timers[timer] = scheduler.schedule(after: delay) { [weak self] in
                    guard let self else { return }
                    timers[timer] = nil
                    perform(machine.fire(timer))
                }
            case .cancel(let timer):
                timers.removeValue(forKey: timer)?.cancel()
            case .cancelAll:
                for work in timers.values { work.cancel() }
                timers = [:]
            }
        }
    }
}
