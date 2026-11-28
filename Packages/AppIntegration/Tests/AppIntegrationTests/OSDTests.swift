import CoreGraphics
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

// MARK: - 칸 계산

@Suite("OSD 막대 칸 계산")
struct OSDBarTests {
    @Test("위치 → 기본 칸·덧입힘 칸 (1/4칸 단위)", arguments: [(Double, Double, Double)]([
        (0.0, 0.0, 0.0),
        (1.0 / 64, 0.25, 0.0),
        (1.0 / 128, 0.25, 0.0),  // 1/8칸은 올린다
        (0.5, 8, 0),
        (0.515625, 8.25, 0),
        (Double(Float(1).nextDown), 16, 0),  // 슬라이더 Float 오차
        (1.0, 16, 0),
        (1.015625, 16, 0.25),
        (1.0625, 16, 1),
        (1.5, 16, 8),
        (2.0, 16, 16),
    ]))
    func fills(position: Double, base: Double, boost: Double) {
        let bar = OSDBar(position: position)
        #expect(bar.baseFill == base)
        #expect(bar.boostFill == boost)
    }

    @Test("NaN은 빈 막대, 음수는 0, 2 초과는 2로 자른다")
    func outOfRange() {
        #expect(OSDBar(position: .nan) == OSDBar(position: 0))
        #expect(OSDBar(position: .nan).baseFill == 0)
        #expect(OSDBar(position: -3) == OSDBar(position: 0))
        #expect(OSDBar(position: 2.5) == OSDBar(position: 2))
        #expect(OSDBar(position: .infinity) == OSDBar(position: 2))
        #expect(OSDBar(position: -.infinity) == OSDBar(position: 0))
    }
}

// MARK: - 실행기·컨트롤러 연결

@Suite("OSD 연결")
@MainActor
struct OSDWiringTests {
    @Test("키로 위치가 바뀌면 showOSD가 가짜 OSD에 같은 OSDBar로 한 번 간다")
    func keyShowsOSD() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.osd.shown.isEmpty)
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.osd.shown == [OSDBar(position: 1.0625)])
    }

    @Test("메뉴 슬라이더 조작에는 OSD를 띄우지 않는다")
    func menuSliderDoesNotShow() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.menuSliderMoved(to: 0.5)
        h.controller.menuSliderMoved(to: 1.25)
        h.advance(.milliseconds(300))
        #expect(h.osd.shown.isEmpty)
    }

    @Test("바깥 일(제어 센터 슬라이더를 내림)로 부스트가 끝나면 OSD를 띄운다")
    func outsideEndShows() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.osd.shown.isEmpty)
        h.controller.send(.systemBrightnessChanged(to: 0.6))
        #expect(h.controller.state == .normal(position: 0.6))
        #expect(h.osd.shown == [OSDBar(position: 0.6)])
    }

    @Test("잠금·화면 꺼짐·잠자기 이유가 생기면 hide, 이유가 풀릴 때는 부르지 않는다")
    func hidesOnSleepReasons() async {
        let h = Harness(slider: 0.5)
        await h.start()
        #expect(h.osd.hideCount == 0)
        h.controller.handle(.screenLocked)
        #expect(h.osd.hideCount == 1)
        h.controller.handle(.screensDidSleep)  // 이미 다른 이유가 있어도 숨긴다
        #expect(h.osd.hideCount == 2)
        h.controller.handle(.screensDidWake)
        h.controller.handle(.screenUnlocked)
        #expect(h.osd.hideCount == 2)
        h.controller.handle(.willSleep)
        #expect(h.osd.hideCount == 3)
    }

    @Test("종료 때 hide")
    func hidesOnShutDown() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.shutDown {}
        #expect(h.osd.hideCount == 1)
    }
}

// MARK: - 표시 규칙

@MainActor
final class FakeSurface: OSDSurface {
    private(set) var events: [String] = []
    private(set) var bars: [OSDBar] = []

    func setBar(_ bar: OSDBar) { bars.append(bar) }
    func appear(animated: Bool, fromCurrent: Bool) { events.append("appear(\(animated),\(fromCurrent))") }
    func disappear(animated: Bool) { events.append("disappear(\(animated))") }
    func orderOut() { events.append("orderOut") }
    func count(_ name: String) -> Int { events.filter { $0.hasPrefix(name) }.count }
}

extension Duration {
    var milliseconds: Int {
        let (seconds, attoseconds) = components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

@Suite("OSD 표시 규칙")
@MainActor
struct OSDDisplayRuleTests {
    let surface = FakeSurface()
    let scheduler = FakeScheduler()
    let sequencer: OSDSequencer

    init(timing: OSDPhaseMachine.Timing = .animated) {
        sequencer = OSDSequencer(surface: surface, scheduler: scheduler, timing: { timing })
    }

    @Test("show 뒤 80ms에 나타나고, 마지막 show에서 1135ms 뒤 사라지기 시작해 450ms 뒤 창을 내린다")
    func timeline() {
        sequencer.show(OSDBar(position: 0.5))
        #expect(surface.events.isEmpty)
        #expect(sequencer.phase == .waiting)
        scheduler.advance(.milliseconds(79))
        #expect(surface.events.isEmpty)
        scheduler.advance(.milliseconds(1))  // 80ms: 나타남 시작
        #expect(surface.events == ["appear(true,false)"])
        #expect(sequencer.phase == .appearing)
        scheduler.advance(.milliseconds(549))  // 629ms
        #expect(sequencer.phase == .appearing)
        scheduler.advance(.milliseconds(1))  // 630ms: 나타남 끝
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(504))  // 1134ms
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1))  // 1135ms: 사라짐 시작
        #expect(sequencer.phase == .disappearing)
        #expect(surface.events == ["appear(true,false)", "disappear(true)"])
        scheduler.advance(.milliseconds(449))
        #expect(sequencer.phase == .disappearing)
        scheduler.advance(.milliseconds(1))  // 1585ms: 창 내림
        #expect(sequencer.phase == .hidden)
        #expect(surface.events == ["appear(true,false)", "disappear(true)", "orderOut"])
    }

    @Test("연속 show는 한 번만 나타나고 막대만 바뀌며 사라질 시각을 다시 센다")
    func repeatedShow() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(1000))
        sequencer.show(OSDBar(position: 0.5625))
        scheduler.advance(.milliseconds(1000))
        sequencer.show(OSDBar(position: 0.625))
        #expect(surface.count("appear") == 1)
        #expect(surface.bars == [OSDBar(position: 0.5), OSDBar(position: 0.5625), OSDBar(position: 0.625)])
        // 마지막 show(2.0초)에서 1135ms 뒤인 3.135초에 사라지기 시작한다
        scheduler.advance(.milliseconds(1134))
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1))
        #expect(sequencer.phase == .disappearing)
        scheduler.advance(.milliseconds(450))
        #expect(sequencer.phase == .hidden)
        #expect(surface.count("orderOut") == 1)
    }

    @Test("기다리는 중에 show가 오면 나타남은 한 번이고 사라질 시각만 다시 센다")
    func showWhileWaiting() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(20))
        sequencer.show(OSDBar(position: 0.6))
        #expect(surface.events.isEmpty)
        scheduler.advance(.milliseconds(60))  // 처음 show에서 80ms: 나타남 시작(타이머는 다시 세지 않는다)
        #expect(surface.events == ["appear(true,false)"])
        // 마지막 show(20ms)에서 1135ms 뒤 = 1155ms에 사라짐 시작
        scheduler.advance(.milliseconds(1074))  // 1154ms
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1))
        #expect(sequencer.phase == .disappearing)
    }

    @Test("나타나는 중에 show가 와도 나타남은 한 번이고 곧 보임이 된다")
    func showWhileAppearing() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(180))  // 나타남 시작(80ms) 뒤 100ms
        #expect(sequencer.phase == .appearing)
        sequencer.show(OSDBar(position: 0.6))
        #expect(surface.count("appear") == 1)
        scheduler.advance(.milliseconds(450))  // 630ms
        #expect(sequencer.phase == .visible)
    }

    @Test("사라지는 중 show가 오면 지금 값에서 나타남을 다시 하고 옛 창 내림은 취소된다")
    func showWhileDisappearing() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(1235))  // 사라짐 시작(1135ms) 뒤 100ms
        #expect(sequencer.phase == .disappearing)
        sequencer.show(OSDBar(position: 0.6))
        #expect(sequencer.phase == .appearing)
        #expect(surface.events.suffix(1) == ["appear(true,true)"])
        scheduler.advance(.milliseconds(500))  // 1735ms: 옛 창 내림(1585ms)이 지났다. 내리면 안 된다
        #expect(surface.count("orderOut") == 0)
        #expect(sequencer.phase == .appearing)
        scheduler.advance(.milliseconds(50))  // 1785ms: 다시 나타남 끝
        #expect(sequencer.phase == .visible)
        // 다시 센 사라짐 시작: 1235 + 1135 = 2370ms
        scheduler.advance(.milliseconds(584))
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1))
        #expect(sequencer.phase == .disappearing)
        scheduler.advance(.milliseconds(450))
        #expect(sequencer.phase == .hidden)
        #expect(surface.events.filter { $0 == "appear(true,false)" }.count == 1)
        #expect(surface.count("orderOut") == 1)
    }

    @Test("hide는 곧바로 숨기고 타이머를 취소한다")
    func hideNow() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(80))
        sequencer.hide()
        #expect(sequencer.phase == .hidden)
        #expect(surface.events == ["appear(true,false)", "orderOut"])
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(.seconds(3))
        #expect(surface.events == ["appear(true,false)", "orderOut"])
        // 숨어 있을 때 또 hide해도 아무 일도 없다
        sequencer.hide()
        #expect(surface.count("orderOut") == 1)
        // 다시 show하면 다시 나타난다
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(80))
        #expect(surface.count("appear") == 2)
    }

    @Test("기다리는 중 hide는 창을 띄우지 않고 끝낸다")
    func hideWhileWaiting() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(10))
        sequencer.hide()
        #expect(sequencer.phase == .hidden)
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(.seconds(3))
        #expect(surface.events.isEmpty)
        // 다시 show하면 처음처럼 나타난다
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(80))
        #expect(surface.events == ["appear(true,false)"])
    }

    @Test("사라지는 중에 hide해도 곧바로 숨는다")
    func hideWhileDisappearing() {
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(1300))
        sequencer.hide()
        #expect(sequencer.phase == .hidden)
        scheduler.advance(.seconds(1))
        #expect(surface.count("orderOut") == 1)
    }
}

@Suite("OSD 표시 규칙: 동작 줄이기")
@MainActor
struct OSDReduceMotionTests {
    @Test("지연·머묾은 같고, 나타남·사라짐은 곧바로이며, 사라짐 시작 뒤 80ms에 창을 내린다")
    func instant() {
        let surface = FakeSurface()
        let scheduler = FakeScheduler()
        let sequencer = OSDSequencer(surface: surface, scheduler: scheduler, timing: { .instant })
        sequencer.show(OSDBar(position: 0.5))
        #expect(sequencer.phase == .waiting)
        scheduler.advance(.milliseconds(79))
        #expect(surface.events.isEmpty)
        scheduler.advance(.milliseconds(1))  // 80ms
        #expect(surface.events == ["appear(false,false)"])
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1054))  // 1134ms
        #expect(sequencer.phase == .visible)
        scheduler.advance(.milliseconds(1))  // 1135ms: 사라짐 시작
        #expect(sequencer.phase == .disappearing)
        #expect(surface.events == ["appear(false,false)", "disappear(false)"])
        scheduler.advance(.milliseconds(79))
        #expect(sequencer.phase == .disappearing)
        scheduler.advance(.milliseconds(1))  // 1215ms: 창 내림
        #expect(sequencer.phase == .hidden)
        #expect(surface.events == ["appear(false,false)", "disappear(false)", "orderOut"])
    }

    @Test("동작 줄이기에서 사라지는 중 show가 와도 곧바로 다 보인 채 이어진다")
    func instantShowWhileDisappearing() {
        let surface = FakeSurface()
        let scheduler = FakeScheduler()
        let sequencer = OSDSequencer(surface: surface, scheduler: scheduler, timing: { .instant })
        sequencer.show(OSDBar(position: 0.5))
        scheduler.advance(.milliseconds(1150))
        #expect(sequencer.phase == .disappearing)
        sequencer.show(OSDBar(position: 0.6))
        #expect(sequencer.phase == .visible)
        #expect(surface.events.suffix(1) == ["appear(false,true)"])
        scheduler.advance(.milliseconds(100))  // 옛 창 내림(1215ms)이 지났다
        #expect(surface.count("orderOut") == 0)
    }

    @Test("동작 줄이기를 따르는 설정일 때만 곧바로다")
    func resolvedAnimates() {
        let on = OSDAccessibility(reduceMotion: true)
        #expect(OSDAppearance(followsReduceMotion: true).resolved(with: on).animates == false)
        #expect(OSDAppearance(followsReduceMotion: false).resolved(with: on).animates)
        #expect(OSDAppearance(followsReduceMotion: true).resolved(with: OSDAccessibility()).animates)
    }

    @Test("두 가지 시간표: 지연·머묾은 같고 나타남·사라짐만 다르다")
    func timings() {
        let animated = OSDPhaseMachine.Timing.animated
        let instant = OSDPhaseMachine.Timing.instant
        #expect(animated.animates && !instant.animates)
        #expect(animated.appearDelay == .milliseconds(80) && instant.appearDelay == .milliseconds(80))
        #expect(animated.hold == .milliseconds(1135) && instant.hold == .milliseconds(1135))
        #expect(animated.appearDuration == .milliseconds(550) && instant.appearDuration == .zero)
        #expect(animated.disappearDuration == .milliseconds(450) && instant.disappearDuration == .milliseconds(80))
    }
}

@Suite("OSD 흐름(순수)")
struct OSDPhaseMachineTests {
    @Test("숨음 → 기다림 → 나타나는 중 → 보임 → 사라지는 중 → 숨음")
    func cycle() {
        var machine = OSDPhaseMachine()
        #expect(machine.phase == .hidden)
        #expect(machine.show(timing: .animated) == [
            .start(.appearStart, after: .milliseconds(80)), .start(.disappearStart, after: .milliseconds(1135)),
        ])
        #expect(machine.phase == .waiting)
        #expect(machine.fire(.appearStart) == [
            .appear(animated: true, fromCurrent: false), .start(.appearEnd, after: .milliseconds(550)),
        ])
        #expect(machine.phase == .appearing)
        _ = machine.fire(.appearEnd)
        #expect(machine.phase == .visible)
        #expect(machine.fire(.disappearStart) == [.disappear(animated: true), .start(.disappearEnd, after: .milliseconds(450))])
        #expect(machine.phase == .disappearing)
        #expect(machine.fire(.disappearEnd) == [.orderOut])
        #expect(machine.phase == .hidden)
    }

    @Test("사라지는 중 show는 지금 값에서 나타남을 다시 하고 옛 창 내림을 취소한다")
    func showWhileDisappearing() {
        var machine = OSDPhaseMachine()
        _ = machine.show(timing: .animated)
        _ = machine.fire(.appearStart)
        _ = machine.fire(.appearEnd)
        _ = machine.fire(.disappearStart)
        #expect(machine.show(timing: .animated) == [
            .cancel(.disappearEnd), .appear(animated: true, fromCurrent: true),
            .start(.appearEnd, after: .milliseconds(550)), .start(.disappearStart, after: .milliseconds(1135)),
        ])
        #expect(machine.phase == .appearing)
        // 취소가 늦어 도착한 옛 창 내림은 무시한다
        #expect(machine.fire(.disappearEnd).isEmpty)
        #expect(machine.phase == .appearing)
    }

    @Test("기다리는 중 show는 사라짐 시작만 다시 센다. hide는 창 없이 끝낸다")
    func waiting() {
        var machine = OSDPhaseMachine()
        _ = machine.show(timing: .animated)
        #expect(machine.show(timing: .animated) == [.start(.disappearStart, after: .milliseconds(1135))])
        #expect(machine.phase == .waiting)
        #expect(machine.hide() == [.cancelAll])
        #expect(machine.phase == .hidden)
    }

    @Test("지난 타이머는 무시한다")
    func staleTimers() {
        var machine = OSDPhaseMachine()
        #expect(machine.fire(.appearStart).isEmpty)
        #expect(machine.fire(.disappearStart).isEmpty)
        #expect(machine.fire(.disappearEnd).isEmpty)
        _ = machine.show(timing: .animated)
        _ = machine.fire(.appearStart)
        _ = machine.hide()
        #expect(machine.fire(.appearEnd).isEmpty)
        #expect(machine.phase == .hidden)
    }
}

// MARK: - 위치

@Suite("OSD 위치")
struct OSDPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    let size = OSDGeometry.defaultCapsuleSize

    @Test("항목이 있으면 캡슐 가운데 x는 항목 가운데 x, y는 화면 위에서 75pt")
    func anchored() {
        let item = CGRect(x: 1500, y: 1095, width: 30, height: 22)  // AppKit 좌표
        let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .anchor)
        #expect(result.frame.midX == item.midX)
        #expect(result.frame.midY == screen.maxY - 75)
        #expect(result.frame.size == CGSize(width: 305, height: 60))
    }

    @Test("항목이 없으면 고정 위치: 가운데 x는 화면 오른쪽 − 190.5")
    func fixed() {
        let result = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .fixed)
        #expect(result.frame.midX == screen.maxX - 190.5)
        #expect(result.frame.midY == screen.maxY - 75)
        #expect(result.frame.maxX == screen.maxX - 190.5 + 152.5)
    }

    @Test("항목이 다른 화면에 있으면 고정 위치")
    func otherScreen() {
        let other = CGRect(x: 2000, y: 1095, width: 30, height: 22)
        let result = OSDGeometry.windowFrame(placement: .anchor(other), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .fixed)
        #expect(result.frame.midX == screen.maxX - 190.5)
    }

    @Test("화면 틀이 원점에 있지 않아도(여러 화면) 그 화면 기준이다")
    func offsetScreen() {
        let second = CGRect(x: 1728, y: -200, width: 1920, height: 1080)
        let fixed = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: second, capsuleSize: size)
        #expect(fixed.frame.midX == second.maxX - 190.5)
        #expect(fixed.frame.midY == second.maxY - 75)
        #expect(second.maxY == 880)
        let item = CGRect(x: 3000, y: -200 + 1080 - 22, width: 30, height: 22)
        let anchored = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: second, capsuleSize: size)
        #expect(anchored.method == .anchor)
        #expect(anchored.frame.midX == item.midX)
        #expect(anchored.frame.midY == second.maxY - 75)
    }

    @Test("손쉬운 사용 좌표(왼쪽 위 원점)를 AppKit 좌표(왼쪽 아래 원점)로 바꾼다")
    func flip() {
        let ax = CGRect(x: 1500, y: 0, width: 30, height: 24)  // 화면 맨 위에 붙은 항목
        let frame = OSDGeometry.appKitFrame(fromAccessibilityFrame: ax, primaryScreenHeight: 1117)
        #expect(frame == CGRect(x: 1500, y: 1093, width: 30, height: 24))
        #expect(frame.maxY == 1117)
        // 같은 일을 두 번 하면 원래대로
        #expect(OSDGeometry.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: 1117) == ax)
    }

    @Test("제어 센터 항목은 AXIdentifier로 고르고, 틀을 읽지 못한 것은 건너뛴다")
    func pickControlCenter() {
        let clock = MenuBarItemInfo(identifier: "com.apple.menuextra.clock", frame: CGRect(x: 1600, y: 0, width: 80, height: 24))
        let control = MenuBarItemInfo(identifier: "com.apple.menuextra.controlcenter", frame: CGRect(x: 1560, y: 0, width: 30, height: 24))
        let noFrame = MenuBarItemInfo(identifier: "com.apple.menuextra.controlcenter", frame: nil)
        #expect(OSDGeometry.controlCenterItem(in: [clock, control]) == control)
        #expect(OSDGeometry.controlCenterItem(in: [noFrame, control]) == control)
        #expect(OSDGeometry.controlCenterItem(in: [clock, noFrame]) == nil)
        #expect(OSDGeometry.controlCenterItem(in: [MenuBarItemInfo(identifier: nil, frame: .zero)]) == nil)
        #expect(OSDGeometry.controlCenterItem(in: []) == nil)
    }

    /// macOS 27.2.1 MenuBarAgent 조사 결과(2026-11-27): 그룹 틀 5개, id는 자식에만 있다.
    static let menuBarAgentItems: [MenuBarItemInfo] = [
        ("com.apple.menuextra.now-playing", 1412, 17),
        ("com.apple.menuextra.battery", 1445, 26),
        ("com.apple.menuextra.wifi", 1487, 22),
        ("com.apple.menuextra.controlcenter", 1525, 26),
        ("com.apple.menuextra.clock", 1567, 141),
    ].map { id, x, width in
        MenuBarItemInfo.resolve(
            ownIdentifier: nil,
            ownFrame: CGRect(x: x, y: 0, width: width, height: 33),
            children: [MenuBarItemInfo(identifier: id, frame: CGRect(x: x, y: 0, width: width, height: 33))]
        )
    }

    @Test("MenuBarAgent 항목 5개에서 제어 센터는 x 1525 항목")
    func pickFromMenuBarAgent() {
        let picked = OSDGeometry.controlCenterItem(in: Self.menuBarAgentItems)
        #expect(picked?.identifier == "com.apple.menuextra.controlcenter")
        #expect(picked?.frame == CGRect(x: 1525, y: 0, width: 26, height: 33))
    }

    @Test("제어 센터 항목(1525, 0, 26, 33)이면 창 가운데 x 1538, 창 틀 x 1385.5")
    func realItemPlacement() {
        let ax = CGRect(x: 1525, y: 0, width: 26, height: 33)
        let item = OSDGeometry.appKitFrame(fromAccessibilityFrame: ax, primaryScreenHeight: 1117)
        let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .anchor)
        #expect(result.frame.midX == 1538)
        #expect(result.frame.minX == 1385.5)
        // 고정 위치(1385)와 0.5pt 차이
        #expect(result.frame.minX - OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: size).frame.minX == 0.5)
    }

    @Test("항목 가운데가 오른쪽 끝 근처면 캡슐 오른쪽 끝이 화면에서 11pt 안쪽 (시계를 좁힌 real-002)")
    func clampedRight() {
        let item = CGRect(x: 1604, y: 0, width: 26, height: 33)  // 가운데 1617
        let result = OSDGeometry.windowFrame(placement: .anchor(OSDGeometry.appKitFrame(fromAccessibilityFrame: item, primaryScreenHeight: 1117)), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .anchor)
        #expect(result.frame.maxX == 1717)
        #expect(result.frame.midX == 1564.5)
        #expect(screen.maxX - result.frame.maxX == OSDGeometry.screenEdgeInset)
    }

    @Test("항목 가운데가 왼쪽 끝 근처면 캡슐 왼쪽 끝이 화면에서 11pt 안쪽")
    func clampedLeft() {
        let item = CGRect(x: 0, y: 1084, width: 26, height: 33)  // AppKit 좌표, 가운데 13
        let result = OSDGeometry.windowFrame(placement: .anchor(item), screenFrame: screen, capsuleSize: size)
        #expect(result.method == .anchor)
        #expect(result.frame.minX == 11)
    }

    @Test("자르는 경계: 가운데가 딱 한계면 그대로, 1pt 넘으면 한계로")
    func clampBoundary() {
        let atLimit = CGRect(x: 1564.5 - 13, y: 1084, width: 26, height: 33)  // 가운데 1564.5
        #expect(OSDGeometry.windowFrame(placement: .anchor(atLimit), screenFrame: screen, capsuleSize: size).frame.midX == 1564.5)
        let beyond = CGRect(x: 1565.5 - 13, y: 1084, width: 26, height: 33)  // 가운데 1565.5
        #expect(OSDGeometry.windowFrame(placement: .anchor(beyond), screenFrame: screen, capsuleSize: size).frame.midX == 1564.5)
    }

    @Test("원점이 (−1440, 0)인 화면에서도 그 화면 안에서 자른다")
    func clampedOnOffsetScreen() {
        let left = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let nearRight = CGRect(x: -30, y: 870, width: 26, height: 30)  // 가운데 −17
        let r = OSDGeometry.windowFrame(placement: .anchor(nearRight), screenFrame: left, capsuleSize: size)
        #expect(r.method == .anchor)
        #expect(r.frame.maxX == left.maxX - 11)
        let nearLeft = CGRect(x: -1440, y: 870, width: 26, height: 30)  // 가운데 −1427
        #expect(OSDGeometry.windowFrame(placement: .anchor(nearLeft), screenFrame: left, capsuleSize: size).frame.minX == left.minX + 11)
    }

    @Test("고정 위치(앵커 없음)는 자르지 않는다: 이미 화면 안쪽")
    func fixedNotClamped() {
        let result = OSDGeometry.windowFrame(placement: .anchor(nil), screenFrame: screen, capsuleSize: size)
        #expect(result.frame.maxX == screen.maxX - 190.5 + 152.5)
        #expect(screen.maxX - result.frame.maxX >= OSDGeometry.screenEdgeInset)
    }
}

@Suite("메뉴바 항목 id·틀 고르기")
struct MenuBarItemResolveTests {
    let groupFrame = CGRect(x: 1525, y: 0, width: 26, height: 33)
    let childFrame = CGRect(x: 1526, y: 2, width: 24, height: 29)

    @Test("그룹 id가 없고 자식 id가 있으면 그 id와 그룹 틀")
    func idFromChild() {
        let child = MenuBarItemInfo(identifier: "com.apple.menuextra.controlcenter", frame: childFrame)
        let result = MenuBarItemInfo.resolve(ownIdentifier: nil, ownFrame: groupFrame, children: [child])
        #expect(result == MenuBarItemInfo(identifier: "com.apple.menuextra.controlcenter", frame: groupFrame))
    }

    @Test("그룹 id가 있으면 자식 id보다 먼저")
    func ownIdFirst() {
        let child = MenuBarItemInfo(identifier: "child", frame: childFrame)
        let result = MenuBarItemInfo.resolve(ownIdentifier: "group", ownFrame: groupFrame, children: [child])
        #expect(result == MenuBarItemInfo(identifier: "group", frame: groupFrame))
    }

    @Test("자식 여러 개면 id가 있는 첫 자식")
    func firstChildWithID() {
        let children = [
            MenuBarItemInfo(identifier: nil, frame: .zero),
            MenuBarItemInfo(identifier: "", frame: .zero),
            MenuBarItemInfo(identifier: "first", frame: childFrame),
            MenuBarItemInfo(identifier: "second", frame: .zero),
        ]
        let result = MenuBarItemInfo.resolve(ownIdentifier: "", ownFrame: groupFrame, children: children)
        #expect(result.identifier == "first")
    }

    @Test("그룹 틀이 없으면 id를 준 자식의 틀")
    func frameFromChild() {
        let children = [
            MenuBarItemInfo(identifier: nil, frame: .zero),
            MenuBarItemInfo(identifier: "item", frame: childFrame),
        ]
        let result = MenuBarItemInfo.resolve(ownIdentifier: nil, ownFrame: nil, children: children)
        #expect(result == MenuBarItemInfo(identifier: "item", frame: childFrame))
    }

    @Test("id가 어디에도 없으면 id nil, 틀은 그룹 것")
    func noIdentifier() {
        #expect(MenuBarItemInfo.resolve(ownIdentifier: nil, ownFrame: groupFrame, children: [])
            == MenuBarItemInfo(identifier: nil, frame: groupFrame))
        #expect(MenuBarItemInfo.resolve(ownIdentifier: nil, ownFrame: nil, children: [MenuBarItemInfo(identifier: nil, frame: childFrame)])
            == MenuBarItemInfo(identifier: nil, frame: nil))
    }

    @Test("그룹이 id를 줬는데 그룹 틀이 없으면 틀 nil")
    func ownIdWithoutFrame() {
        let child = MenuBarItemInfo(identifier: "child", frame: childFrame)
        #expect(MenuBarItemInfo.resolve(ownIdentifier: "group", ownFrame: nil, children: [child])
            == MenuBarItemInfo(identifier: "group", frame: nil))
    }
}

// MARK: - 테두리·막대 모양

@Suite("OSD 테두리 계산")
struct OSDRimGeometryTests {
    private func expect(_ angle: Double, start: CGPoint, end: CGPoint) {
        let points = OSDGeometry.rimGradientPoints(angleDegrees: angle)
        #expect(abs(points.start.x - start.x) < 1e-9 && abs(points.start.y - start.y) < 1e-9, "각도 \(angle) 시작 \(points.start)")
        #expect(abs(points.end.x - end.x) < 1e-9 && abs(points.end.y - end.y) < 1e-9, "각도 \(angle) 끝 \(points.end)")
    }

    @Test("각도 → 시작점(밝은 쪽)·끝점. 0° = 위가 밝음, 시계 방향. y는 위로 커진다")
    func gradientPoints() {
        expect(0, start: CGPoint(x: 0.5, y: 1), end: CGPoint(x: 0.5, y: 0))
        let d = 0.5 + 0.5 * (2.0).squareRoot() / 2
        let e = 0.5 - 0.5 * (2.0).squareRoot() / 2
        expect(45, start: CGPoint(x: d, y: d), end: CGPoint(x: e, y: e))
        expect(90, start: CGPoint(x: 1, y: 0.5), end: CGPoint(x: 0, y: 0.5))
        expect(180, start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 1))
        expect(270, start: CGPoint(x: 0, y: 0.5), end: CGPoint(x: 1, y: 0.5))
    }

    @Test("305×60, 두께 0.5 → 사각형 (0.25, 0.25, 304.5, 59.5), 반지름 29.75")
    func maskDefault() {
        let mask = OSDGeometry.rimMask(size: CGSize(width: 305, height: 60), width: 0.5)
        #expect(mask.rect == CGRect(x: 0.25, y: 0.25, width: 304.5, height: 59.5))
        #expect(mask.cornerRadius == 29.75)
    }

    @Test("너무 큰 두께에서도 음수 크기가 없다")
    func maskHuge() {
        for width in [3.0, 60.0, 61.0, 1000.0, .infinity] {
            let mask = OSDGeometry.rimMask(size: CGSize(width: 305, height: 60), width: width)
            #expect(mask.rect.width >= 0 && mask.rect.height >= 0, "두께 \(width)")
            #expect(mask.cornerRadius >= 0)
        }
        #expect(OSDGeometry.rimMask(size: CGSize(width: 305, height: 60), width: -1).rect == CGRect(x: 0, y: 0, width: 305, height: 60))
    }

    @Test("대비 증가는 테두리 on/off와 상관없이 1pt 알파 0.9 단색, 투명도 줄이기는 유리를 뺀다")
    func accessibilityLook() {
        let high = OSDAccessibility(increaseContrast: true)
        for on in [true, false] {
            let look = OSDAppearance(rim: .init(on: on)).resolved(with: high)
            #expect(look.rim == .solid(width: 1, alpha: 0.9))
        }
        #expect(OSDAppearance(rim: .init(on: false), followsIncreaseContrast: false).resolved(with: high).rim == .off)
        #expect(OSDAppearance().resolved(with: OSDAccessibility()).rim == .gradient(width: 0.5, top: 0.45, bottom: 0.08, angle: 0))
        let transparent = OSDAccessibility(reduceTransparency: true)
        #expect(OSDAppearance().resolved(with: transparent).showsGlass == false)
        #expect(OSDAppearance(followsReduceTransparency: false).resolved(with: transparent).showsGlass)
    }

    @Test("막대 틀과 칸 배치: 오른쪽 여백 30.5, 칸 16개, 사이 1pt")
    func barLayout() {
        let frame = OSDGeometry.barFrame(capsuleSize: OSDGeometry.defaultCapsuleSize)
        #expect(abs(frame.maxX - (305 - 30.5)) < 1e-9)
        #expect(frame.height == 4.5)
        let cells = OSDGeometry.cells(barWidth: frame.width, bar: OSDBar(position: 1.5))
        #expect(cells.count == 16)
        #expect(abs((cells[1].x - cells[0].x - cells[0].width) - 1) < 1e-9)
        #expect(abs(cells[15].x + cells[15].width - frame.width) < 1e-9)
        #expect(cells.allSatisfy { $0.baseFraction == 1 })
        #expect(cells.prefix(8).allSatisfy { $0.boostFraction == 1 } && cells.dropFirst(8).allSatisfy { $0.boostFraction == 0 })
        let partial = OSDGeometry.cells(barWidth: frame.width, bar: OSDBar(position: 0.515625))
        #expect(partial[8].baseFraction == 0.25 && partial[7].baseFraction == 1 && partial[9].baseFraction == 0)
        #expect(OSDGeometry.cells(barWidth: 10, bar: OSDBar(position: 1)).isEmpty)
    }
}

// MARK: - 설정 값

@Suite("OSDAppearance")
struct OSDAppearanceTests {
    private func decode(_ json: String) throws -> OSDAppearance {
        try JSONDecoder().decode(OSDAppearance.self, from: Data(json.utf8))
    }

    @Test("기본값")
    func defaults() {
        let a = OSDAppearance()
        #expect(a.glass == .clear)
        #expect(a.tint == -0.3)
        #expect(a.blur == 0)
        #expect(a.appearance == .dark)
        #expect(a.rim == .init(on: true, width: 0.5, top: 0.45, bottom: 0.08, angle: 0))
        #expect(a.followsReduceTransparency && a.followsIncreaseContrast && !a.followsReduceMotion)
        #expect(a.boostColor == "#FF9F0AFF")
        #expect(a.menuSliderUsesBoostColor)
        #expect(a.screen == .builtIn)
        #expect(a.showsOverFullScreen)
    }

    @Test("JSON 왕복")
    func roundTrip() throws {
        let custom = OSDAppearance(
            glass: .regular, tint: 0.5, blur: 0.6, appearance: .system,
            rim: .init(on: false, width: 2, top: 0.9, bottom: 0.1, angle: 45),
            followsReduceTransparency: false, followsIncreaseContrast: false, followsReduceMotion: true,
            boostColor: "#34C759CC", menuSliderUsesBoostColor: false, screen: .mouseScreen, showsOverFullScreen: false
        )
        let data = try JSONEncoder().encode(custom)
        #expect(try JSONDecoder().decode(OSDAppearance.self, from: data) == custom)
        let defaultData = try JSONEncoder().encode(OSDAppearance())
        #expect(try JSONDecoder().decode(OSDAppearance.self, from: defaultData) == OSDAppearance())
    }

    @Test("빈 객체는 기본값")
    func emptyObject() throws {
        #expect(try decode("{}") == OSDAppearance())
        #expect(try decode(#"{"rim": {}}"#) == OSDAppearance())
    }

    @Test("키 하나만 틀린 값이면 그 키만 기본값")
    func badKeyOnly() throws {
        let a = try decode(#"{"glass": "mirror", "tint": 0.5, "appearance": "light", "rim": {"width": "wide", "angle": 90}, "blur": null, "followsReduceMotion": "yes", "screen": 3}"#)
        #expect(a.glass == .clear)  // 모르는 값
        #expect(a.tint == 0.5)
        #expect(a.appearance == .light)
        #expect(a.rim.width == 0.5)  // 숫자가 아님
        #expect(a.rim.angle == 90)
        #expect(a.blur == 0)  // null
        #expect(a.followsReduceMotion == false)
        #expect(a.screen == .builtIn)
    }

    @Test("rim이 객체가 아니면 rim 전체가 기본값이고 다른 키는 그대로다")
    func badRim() throws {
        let a = try decode(#"{"rim": 5, "tint": 0.2}"#)
        #expect(a.rim == OSDAppearance.Rim())
        #expect(a.tint == 0.2)
    }

    @Test("범위 밖 숫자는 범위로 자른다")
    func clamps() throws {
        let a = try decode(#"{"tint": -4, "blur": 7, "rim": {"width": 0.01, "top": 2, "bottom": -1, "angle": 400}}"#)
        #expect(a.tint == -1)
        #expect(a.blur == 1)
        #expect(a.rim.width == 0.25)
        #expect(a.rim.top == 1)
        #expect(a.rim.bottom == 0)
        #expect(a.rim.angle == 360)
        #expect(try decode(#"{"blur": -0.5, "tint": 3}"#).blur == 0)
    }

    @Test("형식이 틀린 색은 기본값. 맞는 색은 대문자로 맞춘다")
    func colors() throws {
        for bad in ["orange", "#FF9F0A", "FF9F0AFF", "#GG9F0AFF", "#FF9F0AFF00", ""] {
            #expect(try decode(##"{"boostColor": "\##(bad)"}"##).boostColor == "#FF9F0AFF", "\(bad)")
        }
        #expect(try decode(##"{"boostColor": "#34c759cc"}"##).boostColor == "#34C759CC")
        let rgba = try #require(OSDRGBA(hex: "#FF000080"))
        #expect(rgba.red == 1 && rgba.green == 0 && abs(rgba.alpha - 128.0 / 255) < 1e-9)
        #expect(OSDAppearance().boostRGBA == OSDRGBA(red: 1, green: 159.0 / 255, blue: 10.0 / 255, alpha: 1))
    }

    @Test("모르는 키는 무시한다")
    func unknownKeys() throws {
        #expect(try decode(#"{"future": {"a": 1}, "tint": 0.1}"#).tint == 0.1)
    }

    @Test("색조: 음수는 검정, 양수는 흰색, 0은 없음. 알파는 |색조|×0.85")
    func tintComponents() throws {
        let cases: [(tint: Double, white: Double?, alpha: Double?)] = [
            (-1, 0, 0.85), (-0.25, 0, 0.2125), (0, nil, nil), (0.5, 1, 0.425), (1, 1, 0.85),
        ]
        for c in cases {
            let result = OSDAppearance(tint: c.tint).tintComponents
            #expect(result?.white == c.white, "tint \(c.tint)")
            if let alpha = c.alpha {
                #expect(abs(try #require(result).alpha - alpha) < 1e-12, "tint \(c.tint)")
            } else {
                #expect(result == nil)
            }
        }
    }

    @Test("배경 흐림 0…1은 반지름 0–40이고, 0.02 아래는 0(끔)")
    func blurRadius() {
        let cases: [(blur: Double, radius: Int)] = [
            (0, 0), (0.019, 0), (0.02, 1), (0.025, 1), (0.1, 4), (0.5, 20), (0.99, 40), (1, 40),
        ]
        for c in cases {
            #expect(OSDAppearance(blur: c.blur).blurRadius == c.radius, "blur \(c.blur)")
        }
    }

    @Test("옛 저장값의 opacity는 읽을 때 무시하고, 다시 저장하면 사라진다")
    func legacyOpacityIgnored() throws {
        let a = try decode(#"{"glass": "regular", "tint": 0.5, "opacity": 0.4, "rim": {"width": 2}}"#)
        #expect(a.glass == .regular && a.tint == 0.5 && a.rim.width == 2)
        #expect(a.blur == 0)
        #expect(a == OSDAppearance(glass: .regular, tint: 0.5, rim: .init(width: 2)))
        // 글자가 틀린 opacity도 디코딩을 깨뜨리지 않는다
        #expect(try decode(#"{"opacity": "high", "tint": 0.1}"#).tint == 0.1)
        let saved = try JSONEncoder().encode(a)
        #expect(!String(decoding: saved, as: UTF8.self).contains("opacity"))
    }
}
