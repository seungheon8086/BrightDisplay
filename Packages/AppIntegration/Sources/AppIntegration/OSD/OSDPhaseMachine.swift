import Foundation

/// OSD가 나타나고 사라지는 흐름. 창이나 시계 없이 계산만 한다. (#63 Q5)
///
/// 숨음 → 나타나는 중 → 보임 → 사라지는 중 → 숨음. 마지막 `show`에서 `totalDuration`(1.55초) 뒤에 사라짐이 끝난다
/// (0.1초 나타남, 1.15초 머묾, 0.3초 사라짐). 연속 `show`는 창을 한 번만 나타내고 사라질 시각만 다시 센다.
/// 하는 일은 `Effect`로 돌려주고, 실제로 창을 바꾸고 타이머를 맞추는 것은 `OSDSequencer`가 한다.
struct OSDPhaseMachine: Equatable {
    enum Phase: Equatable { case hidden, fadingIn, visible, fadingOut }

    /// 이름 있는 타이머. 같은 이름의 타이머는 하나뿐이다.
    enum Timer: Equatable, Hashable { case fadeInEnd, fadeOutStart, fadeOutEnd }

    enum Effect: Equatable {
        /// 위치를 정하고, 막대를 그리고, 투명하게 앞으로 가져와 `fade` 동안 불투명해진다(0이면 바로)
        case appear(fade: Duration)
        /// 사라지는 중이던 창을 곧바로 다시 불투명하게
        case reopaque
        case disappear(fade: Duration)
        case orderOut
        case start(Timer, after: Duration)
        case cancel(Timer)
        case cancelAll
    }

    struct Timing: Equatable {
        var fadeIn: Duration
        var fadeOut: Duration

        static let totalDuration: Duration = .milliseconds(1550)
        static let animated = Timing(fadeIn: .milliseconds(100), fadeOut: .milliseconds(300))
        /// 동작 줄이기: 페이드 없이 바로 나타나고 사라진다. 보이는 시간은 그대로다.
        static let instant = Timing(fadeIn: .zero, fadeOut: .zero)

        /// 마지막 `show`에서 사라짐이 시작될 때까지
        var holdEnd: Duration { Self.totalDuration - fadeOut }
    }

    private(set) var phase: Phase = .hidden
    private var timing = Timing.animated

    mutating func show(timing: Timing) -> [Effect] {
        self.timing = timing
        switch phase {
        case .hidden:
            var effects: [Effect] = [.appear(fade: timing.fadeIn)]
            if timing.fadeIn > .zero {
                phase = .fadingIn
                effects.append(.start(.fadeInEnd, after: timing.fadeIn))
            } else {
                phase = .visible
            }
            effects.append(.start(.fadeOutStart, after: timing.holdEnd))
            return effects
        case .fadingIn, .visible:
            return [.start(.fadeOutStart, after: timing.holdEnd)]
        case .fadingOut:
            phase = .visible
            return [.cancel(.fadeOutEnd), .reopaque, .start(.fadeOutStart, after: timing.holdEnd)]
        }
    }

    mutating func fire(_ timer: Timer) -> [Effect] {
        switch (timer, phase) {
        case (.fadeInEnd, .fadingIn):
            phase = .visible
            return []
        case (.fadeOutStart, .fadingIn), (.fadeOutStart, .visible):
            let cancelFadeIn: [Effect] = phase == .fadingIn ? [.cancel(.fadeInEnd)] : []
            guard timing.fadeOut > .zero else {
                phase = .hidden
                return cancelFadeIn + [.orderOut]
            }
            phase = .fadingOut
            return cancelFadeIn + [.disappear(fade: timing.fadeOut), .start(.fadeOutEnd, after: timing.fadeOut)]
        case (.fadeOutEnd, .fadingOut):
            phase = .hidden
            return [.orderOut]
        default:
            // 이미 지난 타이머(취소가 늦은 경우)는 무시한다.
            return []
        }
    }

    /// 곧바로 숨긴다. 이미 숨어 있으면 할 일이 없다.
    mutating func hide() -> [Effect] {
        guard phase != .hidden else { return [] }
        phase = .hidden
        return [.cancelAll, .orderOut]
    }
}

/// 흐름이 정한 일을 하는 쪽. 실제는 창, 테스트는 가짜.
@MainActor
protocol OSDSurface: AnyObject {
    func setBar(_ bar: OSDBar)
    /// 위치를 정하고 앞으로 가져온다. `fade`가 0이면 바로 불투명, 아니면 그 시간 동안 불투명해진다.
    func appear(fade: Duration)
    func reopaque()
    func disappear(fade: Duration)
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
            case .appear(let fade): surface.appear(fade: fade)
            case .reopaque: surface.reopaque()
            case .disappear(let fade): surface.disappear(fade: fade)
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
