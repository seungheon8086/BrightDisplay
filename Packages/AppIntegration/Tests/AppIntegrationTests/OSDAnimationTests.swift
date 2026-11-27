import AppKit
import Foundation
import Testing
@testable import AppIntegration

// MARK: - 곡선(순수)

@Suite("OSD 애니메이션 곡선")
struct OSDAnimationCurveTests {
    private func expectEqual(
        _ a: OSDAnimationValues, _ b: OSDAnimationValues, tolerance: Double = 1e-9, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(a.opacity - b.opacity) <= tolerance, "opacity \(a.opacity) vs \(b.opacity)", sourceLocation: sourceLocation)
        #expect(abs(a.scale - b.scale) <= tolerance, "scale \(a.scale) vs \(b.scale)", sourceLocation: sourceLocation)
        #expect(abs(a.lift - b.lift) <= tolerance, "lift \(a.lift) vs \(b.lift)", sourceLocation: sourceLocation)
    }

    @Test("나타남 t=0: 투명, 0.92배, 위 3.25pt")
    func appearStart() {
        expectEqual(OSDAnimationCurve.appear(at: 0), OSDAnimationValues(opacity: 0, scale: 0.92, lift: 3.25))
        #expect(OSDAnimationValues.appearStart == OSDAnimationCurve.appear(at: 0))
    }

    @Test("나타남 투명도: t=83에서 1 − 2/e, t=550에서 1")
    func appearOpacity() {
        #expect(abs(OSDAnimationCurve.appear(at: 83).opacity - (1 - 2 / M_E)) < 1e-12)
        #expect(OSDAnimationCurve.appear(at: 83).opacity > 0.26 && OSDAnimationCurve.appear(at: 83).opacity < 0.27)
        #expect(OSDAnimationCurve.appear(at: 550).opacity >= 0.99)
        #expect(OSDAnimationCurve.appear(at: 550).opacity == 1)
        #expect(OSDAnimationCurve.appear(at: 549).opacity > 0.98)
        #expect(OSDAnimationCurve.appear(at: 5000).opacity == 1)
    }

    @Test("나타남 크기는 410ms에 1, 위치는 360ms에 0")
    func appearScaleAndLift() {
        #expect(abs(OSDAnimationCurve.appear(at: 410).scale - 1) < 1e-12)
        #expect(OSDAnimationCurve.appear(at: 409).scale < 1)
        #expect(OSDAnimationCurve.appear(at: 360).lift == 0)
        #expect(OSDAnimationCurve.appear(at: 359).lift > 0)
        // 끝난 뒤에는 그대로다
        #expect(OSDAnimationCurve.appear(at: 1000).scale == 1)
        #expect(OSDAnimationCurve.appear(at: 1000).lift == 0)
    }

    @Test("사라짐 t=48에서 투명도 2/e, t=400에서 0")
    func disappearOpacity() {
        #expect(OSDAnimationCurve.disappear(at: 0).opacity == 1)
        #expect(abs(OSDAnimationCurve.disappear(at: 48).opacity - 2 / M_E) < 1e-12)
        #expect(OSDAnimationCurve.disappear(at: 399).opacity > 0)
        #expect(OSDAnimationCurve.disappear(at: 400).opacity == 0)
    }

    @Test("사라짐 크기는 40ms 뒤부터 줄어 490ms에 0.905, 위치는 25ms 뒤부터 올라 335ms에 3.75")
    func disappearScaleAndLift() {
        #expect(OSDAnimationCurve.disappear(at: 40).scale == 1)
        #expect(OSDAnimationCurve.disappear(at: 41).scale < 1)
        #expect(abs(OSDAnimationCurve.disappear(at: 490).scale - 0.905) < 1e-12)
        #expect(OSDAnimationCurve.disappear(at: 25).lift == 0)
        #expect(OSDAnimationCurve.disappear(at: 26).lift > 0)
        #expect(OSDAnimationCurve.disappear(at: 335).lift == 3.75)
        #expect(OSDAnimationCurve.disappear(at: 1000).lift == 3.75)
    }

    @Test("t가 음수여도 시작 값이다")
    func negativeTime() {
        #expect(OSDAnimationCurve.appear(at: -10) == OSDAnimationCurve.appear(at: 0))
        #expect(OSDAnimationCurve.disappear(at: -10) == OSDAnimationCurve.disappear(at: 0))
    }

    @Test("나타남 투명도는 시간에 따라 늘기만 한다")
    func appearMonotonic() {
        var last = -1.0
        for t in stride(from: 0.0, through: 600, by: 1) {
            let o = OSDAnimationCurve.appear(at: t).opacity
            #expect(o >= last)
            last = o
        }
    }

    @Test("역함수: 투명도에서 시각을 찾아 다시 넣으면 같은 투명도가 나온다", arguments: [0.01, 0.1, 0.264, 0.5, 0.736, 0.9, 0.95, 0.98])
    func inverse(opacity: Double) {
        let t = OSDAnimationCurve.appearTime(forOpacity: opacity)
        #expect(t > 0 && t < 550)
        #expect(abs(OSDAnimationCurve.appear(at: t).opacity - opacity) < 1e-9)
    }

    @Test("역함수의 끝: 0 이하는 0, 1 근처는 550")
    func inverseEdges() {
        #expect(OSDAnimationCurve.appearTime(forOpacity: 0) == 0)
        #expect(OSDAnimationCurve.appearTime(forOpacity: -1) == 0)
        #expect(OSDAnimationCurve.appearTime(forOpacity: 0.995) == 550)
        #expect(OSDAnimationCurve.appearTime(forOpacity: 1) == 550)
        // 83ms의 값에서 83을 되찾는다
        #expect(abs(OSDAnimationCurve.appearTime(forOpacity: 1 - 2 / M_E) - 83) < 1e-6)
    }

    @Test("다시 나타남: 사라짐 중 어느 시점에서 끊어도 시작 순간 값이 같고, 끝은 (1, 1, 0)이다", arguments: [0.0, 10, 25, 40, 48, 80, 125, 200, 300, 399, 400])
    func reappearIsContinuous(cutAt: Double) {
        let cut = OSDAnimationCurve.disappear(at: cutAt)
        let reappear = OSDAnimationCurve.Reappear(from: cut)
        expectEqual(reappear.values(after: 0), cut, tolerance: 0.001)
        expectEqual(reappear.values(after: reappear.duration), .shown, tolerance: 1e-12)
        expectEqual(reappear.values(after: reappear.duration + 100), .shown, tolerance: 1e-12)
    }

    @Test("다시 나타남: 투명도는 늘기만 하고, 크기는 늘고 위치는 줄기만 한다", arguments: [0.0, 25, 48, 80, 200, 400])
    func reappearMonotonic(cutAt: Double) {
        let reappear = OSDAnimationCurve.Reappear(from: OSDAnimationCurve.disappear(at: cutAt))
        var last = reappear.values(after: 0)
        for elapsed in stride(from: 1.0, through: reappear.duration + 5, by: 1) {
            let now = reappear.values(after: elapsed)
            #expect(now.opacity >= last.opacity - 1e-12)
            #expect(now.scale >= last.scale - 1e-12)
            #expect(now.lift <= last.lift + 1e-12)
            #expect(now.scale <= 1 && now.lift >= 0)
            last = now
        }
    }

    @Test("다시 나타남: 투명도가 이미 거의 1이면 곧바로 끝난다")
    func reappearNearlyOpaque() {
        let reappear = OSDAnimationCurve.Reappear(from: OSDAnimationCurve.disappear(at: 5))
        #expect(reappear.duration == 0)
        expectEqual(reappear.values(after: reappear.duration), .shown, tolerance: 1e-12)
    }
}

// MARK: - 애니메이터

@MainActor
final class FakeFrameSource: OSDFrameSource {
    private(set) var isRunning = false
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var tick: (@MainActor () -> Void)?

    func start(_ tick: @escaping @MainActor () -> Void) {
        isRunning = true
        startCount += 1
        self.tick = tick
    }

    func stop() {
        isRunning = false
        stopCount += 1
        tick = nil
    }

    /// 화면 새로 고침 한 번. 돌고 있을 때만 `tick`이 불린다.
    func refresh() { tick?() }
}

/// 손으로 움직이는 시계
@MainActor
final class FakeClock {
    private(set) var now = ContinuousClock.now
    func advance(_ milliseconds: Int) { now += .milliseconds(milliseconds) }
}

@Suite("OSD 애니메이터")
@MainActor
struct OSDAnimatorTests {
    let clock = FakeClock()
    let frames = FakeFrameSource()
    let applied: Applied
    let animator: OSDAnimator

    @MainActor
    final class Applied {
        var values: [OSDAnimationValues] = []
    }

    init() {
        let applied = Applied()
        let clock = clock
        self.applied = applied
        animator = OSDAnimator(clock: { clock.now }, frames: frames, apply: { applied.values.append($0) })
    }

    /// 시계를 `ms`만큼 가고 새로 고침 한 번
    private func step(_ ms: Int) {
        clock.advance(ms)
        frames.refresh()
    }

    @Test("나타남은 시작할 때만 frames를 돌리고, 끝나면 (1, 1, 0)을 정하고 멈춘다")
    func appearRunsAndStops() {
        animator.set(.appearStart)
        #expect(!frames.isRunning)
        animator.startAppear()
        #expect(frames.isRunning && animator.isRunning)
        step(83)
        let mid = animator.current
        #expect(abs(mid.opacity - (1 - 2 / M_E)) < 1e-9)
        step(300)  // 383
        #expect(frames.isRunning)
        step(167)  // 550
        #expect(animator.current == .shown)
        #expect(!frames.isRunning && !animator.isRunning)
        // 멈춘 뒤의 새로 고침은 아무것도 그리지 않는다
        let count = applied.values.count
        frames.refresh()
        step(100)
        #expect(applied.values.count == count)
    }

    @Test("사라짐은 400ms에 투명도 0으로 끝난다")
    func disappearEnds() {
        animator.startDisappear()
        step(48)
        #expect(abs(animator.current.opacity - 2 / M_E) < 1e-9)
        step(352)  // 400
        #expect(animator.current.opacity == 0)
        #expect(animator.current == OSDAnimationCurve.disappear(at: 400))
        #expect(!frames.isRunning)
    }

    @Test("다시 나타남: 사라짐 도중 끊어도 첫 tick 값이 끊기 전 값과 같고 끝은 (1, 1, 0)", arguments: [20, 48, 100, 250, 380])
    func reappearFromCurrent(cutAt: Int) {
        animator.startDisappear()
        step(cutAt)
        let before = animator.current
        animator.startReappear()
        // 시간이 안 간 채 첫 tick
        frames.refresh()
        #expect(abs(animator.current.opacity - before.opacity) < 0.001)
        #expect(abs(animator.current.scale - before.scale) < 0.001)
        #expect(abs(animator.current.lift - before.lift) < 0.001)
        step(700)
        #expect(animator.current == .shown)
        #expect(!frames.isRunning)
    }

    @Test("set은 진행 중인 애니메이션을 멈추고 그 값을 정한다")
    func setStops() {
        animator.startAppear()
        step(50)
        animator.set(.shown)
        #expect(animator.current == .shown)
        #expect(!frames.isRunning && !animator.isRunning)
        step(100)
        #expect(animator.current == .shown)
    }

    @Test("reattachFrames: 도는 중이면 stop → start가 한 번씩 불리고 다음 tick 값이 끊김 없이 이어진다")
    func reattachWhileRunning() {
        animator.startAppear()
        step(100)
        let starts = frames.startCount, stops = frames.stopCount
        animator.reattachFrames()
        #expect(frames.startCount == starts + 1 && frames.stopCount == stops + 1)
        #expect(frames.isRunning && animator.isRunning)
        // 진행 시각은 그대로: 같은 시계에서의 첫 tick은 곡선의 100ms 값, 이어서 곡선을 따른다
        frames.refresh()
        #expect(animator.current == OSDAnimationCurve.appear(at: 100))
        step(200)
        #expect(animator.current == OSDAnimationCurve.appear(at: 300))
        step(250)
        #expect(animator.current == .shown)
        #expect(!frames.isRunning)
    }

    @Test("reattachFrames: 안 돌 때는 start도 stop도 부르지 않는다")
    func reattachWhileIdle() {
        let starts = frames.startCount, stops = frames.stopCount
        animator.reattachFrames()
        #expect(frames.startCount == starts && frames.stopCount == stops)
        animator.startAppear()
        step(600)  // 끝남
        let starts2 = frames.startCount, stops2 = frames.stopCount
        animator.reattachFrames()
        #expect(frames.startCount == starts2 && frames.stopCount == stops2)
        #expect(!frames.isRunning)
    }

    @Test("새 애니메이션이 이전 것을 대신한다")
    func replacesRun() {
        animator.startAppear()
        step(100)
        animator.startDisappear()
        step(48)
        #expect(abs(animator.current.opacity - 2 / M_E) < 1e-9)
    }
}

// MARK: - 창

@Suite("OSD 창 애니메이션")
@MainActor
struct OSDWindowAnimationTests {
    let clock = FakeClock()
    let frames = FakeFrameSource()
    let window: OSDWindow
    let base = NSRect(x: 1000, y: 900, width: 305, height: 60)

    init() {
        let clock = clock
        window = OSDWindow(clock: { clock.now }, frameSource: frames)
        window.place(frame: base)
    }

    private func step(_ ms: Int) {
        clock.advance(ms)
        frames.refresh()
    }

    private var transform: CATransform3D { window.contentView?.layer?.transform ?? CATransform3DIdentity }

    private func expectShown(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(window.alphaValue == 1, sourceLocation: sourceLocation)
        #expect(CATransform3DIsIdentity(transform), sourceLocation: sourceLocation)
        #expect(window.frame == base, sourceLocation: sourceLocation)
    }

    @Test("바닥 뷰는 layer를 가진다(크기 변환을 걸 곳)")
    func baseViewHasLayer() {
        #expect(window.contentView?.layer != nil)
    }

    @Test("나타나기 시작할 때 투명·0.92배·위 3.25pt에서 시작한다")
    func startsFromHiddenLook() {
        window.appear(animated: true, fromCurrent: false)
        #expect(window.alphaValue == 0)
        #expect(abs(transform.m11 - 0.92) < 1e-9 && abs(transform.m22 - 0.92) < 1e-9)
        #expect(abs(window.frame.origin.y - (base.origin.y + 3.25)) <= 1)
        #expect(window.frame.origin.x == base.origin.x)
        #expect(frames.isRunning)
        window.hideNow()
    }

    @Test("크기는 캡슐 가운데 기준으로 줄어든다(가운데 점이 안 움직인다)")
    func scalesAboutCenter() throws {
        window.appear(animated: true, fromCurrent: false)
        let layer = try #require(window.contentView?.layer)
        let t = transform
        // 가운데 점을 변환해도 같은 자리여야 한다(anchorPoint 기준 좌표로 계산).
        let size = layer.bounds.size
        let anchor = CGPoint(x: layer.anchorPoint.x * size.width, y: layer.anchorPoint.y * size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let moved = CGPoint(
            x: anchor.x + (center.x - anchor.x) * t.m11 + t.m41,
            y: anchor.y + (center.y - anchor.y) * t.m22 + t.m42
        )
        #expect(abs(moved.x - center.x) < 1e-9 && abs(moved.y - center.y) < 1e-9)
        window.hideNow()
    }

    @Test("애니메이션이 끝나면 alpha 1·변환 없음·틀이 기준 틀과 같다")
    func appearEnds() {
        window.appear(animated: true, fromCurrent: false)
        step(200)
        #expect(window.alphaValue > 0 && window.alphaValue < 1)
        step(400)
        expectShown()
        #expect(!frames.isRunning)
        window.hideNow()
    }

    @Test("사라짐 중에는 위로 올라가며 줄어들고, 끝나면 투명하다. 창 틀은 기준 틀 위쪽에 있다")
    func disappearMoves() {
        window.appear(animated: false, fromCurrent: false)
        window.disappear(animated: true)
        step(335)
        #expect(window.alphaValue < 0.01)
        // 화면이 없는 환경에서는 창 원점이 정수로 맞춰질 수 있어 1pt 오차를 허용한다.
        #expect(abs(window.frame.origin.y - (base.origin.y + 3.75)) <= 1)
        #expect(transform.m11 < 1 && transform.m11 > 0.9)
        step(100)
        #expect(window.alphaValue == 0)
        window.hideNow()
        expectShown()
    }

    @Test("사라지는 중 다시 나타나면 지금 값에서 이어 가고 끝에 제자리로 돌아온다")
    func reappearEnds() {
        window.appear(animated: false, fromCurrent: false)
        window.disappear(animated: true)
        step(100)
        let alphaBefore = window.alphaValue
        let scaleBefore = transform.m11
        window.appear(animated: true, fromCurrent: true)
        frames.refresh()
        #expect(abs(window.alphaValue - alphaBefore) < 0.001)
        #expect(abs(transform.m11 - scaleBefore) < 0.001)
        step(700)
        expectShown()
        #expect(!frames.isRunning)
        window.hideNow()
    }

    @Test("애니메이션 없이 나타나면 곧바로 다 보인다. 사라짐은 모습을 바꾸지 않는다")
    func instant() {
        window.appear(animated: false, fromCurrent: false)
        expectShown()
        #expect(!frames.isRunning)
        window.disappear(animated: false)
        expectShown()
        #expect(!frames.isRunning)
        window.hideNow()
    }

    @Test("숨으면 변환·투명도·틀이 제자리로 돌아오고 애니메이션이 멈춘다")
    func hideResets() {
        window.appear(animated: true, fromCurrent: false)
        step(100)
        window.hideNow()
        expectShown()
        #expect(!frames.isRunning && !window.animator.isRunning)
        // 멈춘 뒤 새로 고침이 와도 바뀌지 않는다
        step(100)
        expectShown()
    }

    @Test("올라가 있는 중에 place(frame:)을 불러도 기준 틀을 다시 쓰고 끝나면 그 틀로 돌아온다")
    func placeWhileAnimating() {
        window.appear(animated: true, fromCurrent: false)
        step(50)
        let moved = NSRect(x: 1100, y: 800, width: 305, height: 60)
        window.place(frame: moved)
        #expect(window.baseFrame == moved)
        step(700)
        #expect(window.frame == moved)
        #expect(window.alphaValue == 1)
        window.hideNow()
    }

    @Test("올라가 있는 중에 크기가 바뀌어도 기준 틀 가운데는 그대로고 끝나면 새 기준 틀로 돌아온다")
    func resizeWhileAnimating() {
        window.appear(animated: true, fromCurrent: false)
        step(50)
        let size = CGSize(width: 372, height: 74)
        window.setCapsuleSize(size)
        #expect(window.baseFrame.size == size)
        #expect(abs(window.baseFrame.midX - base.midX) <= 0.5 && abs(window.baseFrame.midY - base.midY) <= 0.5)
        step(700)
        // 화면이 없는 환경에서는 창 원점이 정수로 맞춰질 수 있어 0.5pt 오차를 허용한다.
        #expect(abs(window.frame.origin.x - window.baseFrame.origin.x) <= 0.5)
        #expect(abs(window.frame.origin.y - window.baseFrame.origin.y) <= 0.5)
        #expect(window.frame.size == size)
        #expect(CATransform3DIsIdentity(transform))
        window.hideNow()
    }

    @Test("유리 ↔ 불투명이 바뀌어도 쓰지 않는 바닥 뷰에 변환이 남지 않는다")
    func baseSwitchClearsTransform() {
        let glassLook = OSDResolvedLook(showsGlass: true, rim: .off, animates: true)
        let solidLook = OSDResolvedLook(showsGlass: false, rim: .off, animates: true)
        window.appear(animated: true, fromCurrent: false)
        step(50)
        window.apply(OSDAppearance(), look: solidLook)
        #expect(window.contentView === window.solidView)
        #expect(CATransform3DIsIdentity(window.glassView.layer?.transform ?? CATransform3DIdentity))
        #expect(window.solidView.layer?.transform.m11 ?? 1 < 1)
        window.apply(OSDAppearance(), look: glassLook)
        #expect(CATransform3DIsIdentity(window.solidView.layer?.transform ?? CATransform3DIdentity))
        #expect(window.glassView.layer?.transform.m11 ?? 1 < 1)
        window.hideNow()
    }

    @Test("돌고 있는 중 바닥 뷰가 바뀌면 프레임 원본을 다시 걸고, 애니메이션은 끊김 없이 이어진다")
    func baseSwitchReattachesFrames() {
        let solidLook = OSDResolvedLook(showsGlass: false, rim: .off, animates: true)
        let glassLook = OSDResolvedLook(showsGlass: true, rim: .off, animates: true)
        window.appear(animated: true, fromCurrent: false)
        step(100)
        let alpha = window.alphaValue
        let starts = frames.startCount, stops = frames.stopCount
        window.apply(OSDAppearance(), look: solidLook)
        #expect(frames.startCount == starts + 1 && frames.stopCount == stops + 1)
        #expect(frames.isRunning)
        // 같은 모드로 apply하면 바닥 뷰가 안 바뀌므로 다시 걸지 않는다
        window.apply(OSDAppearance(), look: solidLook)
        #expect(frames.startCount == starts + 1)
        frames.refresh()
        #expect(abs(window.alphaValue - alpha) < 0.001)
        window.apply(OSDAppearance(), look: glassLook)
        #expect(frames.startCount == starts + 2 && frames.stopCount == stops + 2)
        step(600)
        expectShown()
        #expect(!frames.isRunning)
        window.hideNow()
    }

    @Test("안 돌 때 바닥 뷰가 바뀌어도 프레임 원본을 걸지 않는다")
    func baseSwitchWhileIdle() {
        let solidLook = OSDResolvedLook(showsGlass: false, rim: .off, animates: true)
        let starts = frames.startCount
        window.apply(OSDAppearance(), look: solidLook)
        #expect(window.contentView === window.solidView)
        #expect(frames.startCount == starts)
        #expect(!frames.isRunning)
    }

    @Test("유리 뷰의 alpha와 구조는 애니메이션 중에도 그대로다")
    func glassUntouched() {
        window.appear(animated: true, fromCurrent: false)
        step(100)
        #expect(window.glassView.alphaValue == 1)
        #expect(window.contentView === window.glassView)
        #expect(window.glassView.contentView === window.content)
        #expect(!window.content.wantsLayer)
        window.hideNow()
    }
}
