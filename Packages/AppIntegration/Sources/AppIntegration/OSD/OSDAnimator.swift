import AppKit
import QuartzCore

/// 화면 새로 고침마다 `tick`을 부르는 쪽. 실제는 `NSView.displayLink`, 테스트는 가짜.
@MainActor
protocol OSDFrameSource: AnyObject {
    /// 새로 고침마다 `tick`을 부르기 시작한다. 이미 돌고 있으면 `tick`만 바꾼다.
    func start(_ tick: @escaping @MainActor () -> Void)
    func stop()
}

/// 나타남·사라짐의 세 값(투명도·크기·위치)을 한 곳에서 정한다. 창은 `apply`로 받아 그린다. (#78)
/// 애니메이션 중에만 `frames`를 돌린다. 시계를 주입받아 테스트가 `tick`을 직접 부를 수 있다.
@MainActor
final class OSDAnimator {
    private enum Run {
        case appear
        case disappear
        case reappear(OSDAnimationCurve.Reappear)

        /// 끝나는 시각(ms)과 그때의 값
        var duration: Double {
            switch self {
            case .appear: OSDAnimationCurve.appearOpacityEnd
            case .disappear: OSDAnimationCurve.disappearOpacityEnd
            case .reappear(let reappear): reappear.duration
            }
        }

        func values(at elapsed: Double) -> OSDAnimationValues {
            switch self {
            case .appear: OSDAnimationCurve.appear(at: elapsed)
            case .disappear: OSDAnimationCurve.disappear(at: elapsed)
            case .reappear(let reappear): reappear.values(after: elapsed)
            }
        }
    }

    private let clock: @MainActor () -> ContinuousClock.Instant
    private let frames: any OSDFrameSource
    private let apply: @MainActor (OSDAnimationValues) -> Void
    private var run: (kind: Run, start: ContinuousClock.Instant)?
    /// 프레임 원본에 건 `tick`. 다시 걸 때 같은 것을 쓴다.
    private var frameHandler: (@MainActor () -> Void)?

    /// 마지막으로 그린 값(화면에 보이는 값)
    private(set) var current = OSDAnimationValues.shown
    var isRunning: Bool { run != nil }

    init(
        clock: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        frames: any OSDFrameSource,
        apply: @escaping @MainActor (OSDAnimationValues) -> Void
    ) {
        self.clock = clock
        self.frames = frames
        self.apply = apply
    }

    /// 진행 중인 애니메이션을 멈추고 이 값으로 바로 정한다.
    func set(_ values: OSDAnimationValues) {
        stop()
        draw(values)
    }

    /// 나타남을 시작한다. 시작 값은 `OSDAnimationValues.appearStart`(호출한 쪽이 먼저 `set`한다).
    func startAppear() { begin(.appear) }

    /// 사라짐을 시작한다.
    func startDisappear() { begin(.disappear) }

    /// 사라지는 중이던 지금 값에서 나타남을 다시 시작한다. 시작 순간에 값이 튀지 않는다.
    func startReappear() { begin(.reappear(OSDAnimationCurve.Reappear(from: current))) }

    /// 값은 그대로 두고 멈춘다.
    func stop() {
        run = nil
        frameHandler = nil
        frames.stop()
    }

    /// 프레임 원본을 다시 건다. 창의 바닥 뷰가 바뀌어 옛 뷰에 걸린 링크가 멈출 수 있을 때 부른다.
    /// 돌고 있을 때만 하며, 진행 시각은 그대로라 곡선이 이어진다. 안 돌면 아무것도 하지 않는다.
    func reattachFrames() {
        guard run != nil, let frameHandler else { return }
        frames.stop()
        frames.start(frameHandler)
    }

    /// 새로 고침마다 부른다. 끝나면 마지막 값을 정하고 멈춘다.
    func tick() {
        guard let run else { return }
        let elapsed = Self.milliseconds(from: run.start, to: clock())
        if elapsed >= run.kind.duration {
            let final: OSDAnimationValues
            switch run.kind {
            case .appear, .reappear: final = .shown
            case .disappear: final = OSDAnimationCurve.disappear(at: OSDAnimationCurve.disappearOpacityEnd)
            }
            stop()
            draw(final)
        } else {
            draw(run.kind.values(at: elapsed))
        }
    }

    private func begin(_ kind: Run) {
        run = (kind, clock())
        let handler: @MainActor () -> Void = { [weak self] in self?.tick() }
        frameHandler = handler
        frames.start(handler)
    }

    private func draw(_ values: OSDAnimationValues) {
        current = values
        apply(values)
    }

    private static func milliseconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Double {
        let (seconds, attoseconds) = (end - start).components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }
}

/// 창의 바닥 뷰에 `NSView.displayLink`를 걸어 화면 새로 고침마다 부른다(macOS 14+). 애니메이션 중에만 돈다.
/// 링크는 시작할 때마다 새로 만든다(창이 화면에 올라온 뒤라야 화면을 알 수 있다).
@MainActor
final class OSDDisplayLinkSource: NSObject, OSDFrameSource {
    private let view: @MainActor () -> NSView?
    private var link: CADisplayLink?
    private var tick: (@MainActor () -> Void)?

    init(view: @escaping @MainActor () -> NSView?) {
        self.view = view
    }

    func start(_ tick: @escaping @MainActor () -> Void) {
        self.tick = tick
        guard link == nil, let view = view() else { return }
        // CADisplayLink는 target(self)을 붙잡는다. `stop()`의 invalidate로 끊는다.
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        tick?()
    }
}
