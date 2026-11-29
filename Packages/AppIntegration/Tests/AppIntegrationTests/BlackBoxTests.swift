import AppKit
import BoostEngines
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// #77 블랙박스. 스냅숏 소스·시계·로그 받는 곳을 가짜로 바꿔 확인한다(os_log를 읽지 않는다).
/// 하네스의 시계는 손으로 움직이고, 스냅숏은 `feed`로 0.25초마다 흘려 넣는다.
@Suite("블랙박스 (#77)")
@MainActor
struct BlackBoxTests {
    private static let overwritten = DirectEngineEvent.overwritten(level: 1000, cap: 1200)

    /// 부스트 중인 하네스. 가짜 소스가 돌고 있다.
    private func boosting() async -> Harness {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        return h
    }

    // MARK: - 테스트 1

    @Test("부를 사건이 없으면 스냅숏이 와도 줄을 쓰지 않는다")
    func quietWithoutEvent() async {
        let h = await boosting()
        #expect(h.blackBoxSource.isRunning)
        h.feed(60)
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)
    }

    @Test("부스트가 아니면 읽지 않고, 부스트가 시작되면 전체 모드로 읽기 시작한다")
    func readsOnlyWhileBoosting() async {
        let h = Harness(slider: 1.0)
        await h.start()
        #expect(h.blackBoxSource.startCount == 0)
        h.boost(to: 1.5)
        #expect(h.blackBoxSource.isRunning)
        #expect(h.blackBoxSource.modes == [.boosting])
        h.controller.emergencyRelease()
        #expect(!h.blackBoxSource.isRunning)
    }

    // MARK: - 테스트 2

    @Test("들고 있는 스냅숏은 10초치다. 오래된 것은 버린다")
    func ringKeepsTenSeconds() async {
        let h = await boosting()
        h.feed(50)  // 0.25초 × 50 = 12.5초
        h.engineEvent(Self.overwritten)
        let lines = h.blackBoxSink.blackBoxLines
        #expect(lines.first?.contains("앞 구간 41개") == true)
        #expect(h.blackBoxSink.snapshotLines.count == 41)
        #expect(h.blackBoxSink.snapshotLines.first?.contains("#1 -10.00초") == true)
        #expect(h.blackBoxSink.snapshotLines.last?.contains("#1 +0.00초") == true)
    }

    // MARK: - 테스트 3

    @Test("부르는 사건이 나면 머리 줄, 앞 구간 전체, 뒤 10초, 끝 줄을 쓴다")
    func triggerWritesFrontAndBack() async {
        let h = await boosting()
        h.feed(8)
        h.engineEvent(Self.overwritten)
        let afterEvent = h.blackBoxSink.blackBoxLines
        #expect(afterEvent.count == 1 + 8)  // 머리 줄 + 앞 구간(앱이 갑자기 끝나도 남도록 사건 때 쓴다)
        #expect(afterEvent[0].hasPrefix("블랙박스 #1 사건 overwritten"))
        #expect(afterEvent[0].hasSuffix("앞 구간 8개"))

        h.feed(39)  // 뒤 구간 +0.25 … +9.75초
        #expect(h.blackBoxSink.snapshotLines.count == 8 + 39)
        #expect(h.blackBoxSink.snapshotLines.last?.contains("+9.75초") == true)
        #expect(!h.blackBoxSink.blackBoxLines.contains { $0.contains("끝:") })

        h.advance(.milliseconds(250))  // 사건에서 10초
        let end = h.blackBoxSink.blackBoxLines.last
        #expect(end == "블랙박스 #1 끝: 시간 다 됨, 사건 1개, 뒤 구간 39개")
    }

    @Test("부르지 않는 사건만으로는 쓰지 않는다")
    func nonTriggersWriteNothing() async {
        let h = await boosting()
        h.feed(8)
        h.engineEvent(.reapplied(countInWindow: 1))
        h.engineEvent(.osCapLimited(capNits: 1200))
        h.engineEvent(.autoBrightnessActive)
        h.engineEvent(.backedOffForHDR)
        h.engineEvent(.resumedAfterHDR)
        h.feed(8)
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)
    }

    @Test("기록을 부르는 사건의 목록")
    func triggerList() {
        #expect(BlackBoxRecorder.isTrigger(.overwritten(level: nil, cap: nil)))
        #expect(BlackBoxRecorder.isTrigger(.resetUnverified(level: nil, cap: nil)))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.reapplyLimit)))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.headroomMismatch)))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.readbackMismatch(key: "BLNitsCap", wrote: 1200, read: nil))))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.writeFailed("x"))))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.autoBrightnessOn)))
        #expect(BlackBoxRecorder.isTrigger(.turnedOff(.sliderBelowTop)))
        #expect(!BlackBoxRecorder.isTrigger(.reapplied(countInWindow: 2)))
        #expect(!BlackBoxRecorder.isTrigger(.osCapLimited(capNits: 1200)))
        #expect(!BlackBoxRecorder.isTrigger(.autoBrightnessActive))
        #expect(!BlackBoxRecorder.isTrigger(.backedOffForHDR))
        #expect(!BlackBoxRecorder.isTrigger(.resumedAfterHDR))
    }

    // MARK: - 테스트 4

    @Test("뒤 구간 안에 부르는 사건이 또 나면 같은 덩어리에 이어 붙이고 뒤 구간이 늘어난다")
    func secondEventExtends() async {
        let h = await boosting()
        h.feed(4)
        h.engineEvent(Self.overwritten)
        h.feed(8)  // +2.00초
        h.engineEvent(.overwritten(level: 900, cap: 1200))
        let lines = h.blackBoxSink.blackBoxLines
        #expect(lines.filter { $0.contains("앞 구간") }.count == 1)  // 머리 줄은 하나
        #expect(lines.contains { $0.hasPrefix("블랙박스 #1 +2.00초 사건 overwritten") })
        #expect(!lines.contains { $0.hasPrefix("블랙박스 #2") })

        // 첫 사건에서 11.75초가 지나도(원래는 10초에 끝남) 둘째 사건에서 10초가 안 되었으니 끝나지 않는다.
        h.feed(39)
        #expect(!h.blackBoxSink.blackBoxLines.contains { $0.contains("끝:") })
        h.advance(.milliseconds(250))
        let ends = h.blackBoxSink.blackBoxLines.filter { $0.contains("끝:") }
        #expect(ends == ["블랙박스 #1 끝: 시간 다 됨, 사건 2개, 뒤 구간 47개"])
    }

    @Test("덩어리가 끝난 뒤 나는 사건은 새 덩어리(#2)를 연다")
    func eventAfterCloseOpensNewChunk() async {
        let h = await boosting()
        h.feed(4)
        h.engineEvent(Self.overwritten)
        h.feed(40)
        #expect(h.blackBoxSink.blackBoxLines.contains { $0.contains("#1 끝:") })
        h.engineEvent(Self.overwritten)
        #expect(h.blackBoxSink.blackBoxLines.contains { $0.hasPrefix("블랙박스 #2 사건") })
    }

    // MARK: - 테스트 5

    @Test("뒤 구간이 끝나기 전에 앱이 끝나면 끝 줄을 쓰고 읽기를 멈춘다. 종료는 늦어지지 않는다")
    func terminationClosesChunk() async {
        let h = await boosting()
        h.feed(4)
        h.engineEvent(Self.overwritten)
        h.feed(4)
        var completed = false
        h.controller.shutDown { completed = true }
        #expect(completed)  // 엔진 예약이 없으면 기다리지 않고 바로 끝난다
        let lines = h.blackBoxSink.blackBoxLines
        #expect(h.blackBoxSink.snapshotLines.count == 8)  // 앞 4 + 뒤 4
        #expect(lines.last == "블랙박스 #1 끝: 앱 종료, 사건 1개, 뒤 구간 4개")
        #expect(!h.blackBoxSource.isRunning)
        #expect(h.scheduler.pendingCount == 0)
        // 끝난 뒤에는 더 쓰지 않는다.
        h.blackBoxSource.emit(h.snapshot())
        h.engineEvent(Self.overwritten)
        #expect(h.blackBoxSink.blackBoxLines == lines)
    }

    @Test("종료 때 열린 덩어리가 없으면 줄 없이 읽기만 멈춘다")
    func terminationWithoutChunk() async {
        let h = await boosting()
        h.feed(8)
        h.controller.shutDown {}
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)
        #expect(!h.blackBoxSource.isRunning)
    }

    @Test("종료 중 엔진이 기다리는 동안 난 사건도 덩어리에 들어간다")
    func eventDuringShutdownWait() async {
        let h = await boosting()
        h.engine.pendingWorkCount = 1  // reset 흔들기가 남았다
        var completed = false
        h.controller.shutDown { completed = true }
        #expect(!completed)
        h.engineEvent(.resetUnverified(level: 600, cap: 700))
        #expect(h.blackBoxSink.blackBoxLines.first?.contains("resetUnverified") == true)
        h.engine.pendingWorkCount = 0
        h.advance(.milliseconds(100))
        #expect(completed)
        #expect(h.blackBoxSink.blackBoxLines.last?.contains("끝: 앱 종료") == true)
    }

    // MARK: - 테스트 6

    @Test("엔진이 꺼져도 앞 구간을 쓰고 뒤 10초 동안 읽는다. 뒤 구간이 끝나면 멈춘다")
    func engineOffKeepsReadingForBackWindow() async {
        let h = await boosting()
        h.feed(8)
        h.engineEvent(.turnedOff(.reapplyLimit))
        // 엔진이 꺼져 부스트가 끝났다.
        #expect(h.controller.engineStatus != .boosting)
        #expect(h.blackBoxSink.snapshotLines.count == 8)
        #expect(h.blackBoxSource.isRunning)

        h.feed(39)
        #expect(h.blackBoxSink.snapshotLines.count == 8 + 39)
        #expect(h.blackBoxSource.isRunning)
        h.advance(.milliseconds(250))
        #expect(h.blackBoxSink.blackBoxLines.last?.contains("끝: 시간 다 됨") == true)
        #expect(!h.blackBoxSource.isRunning)
        #expect(h.blackBoxSource.startCount == 1)
    }

    @Test("sliderBelowTop 꺼짐도 덩어리를 열고 머리 줄에 이유가 들어간다")
    func sliderBelowTopOpensChunk() async {
        let h = await boosting()
        h.feed(8)
        h.engineEvent(.turnedOff(.sliderBelowTop))
        let lines = h.blackBoxSink.blackBoxLines
        #expect(lines.count == 1 + 8)
        #expect(lines[0].hasPrefix("블랙박스 #1 사건 turnedOff"))
        #expect(lines[0].contains("sliderBelowTop"))
        #expect(lines[0].hasSuffix("앞 구간 8개"))
    }

    @Test("부스트가 끝나는데 열린 덩어리가 없으면 바로 멈춘다")
    func boostEndWithoutChunkStopsImmediately() async {
        let h = await boosting()
        h.feed(8)
        h.engineEvent(.reapplied(countInWindow: 1))
        h.controller.emergencyRelease()
        #expect(!h.blackBoxSource.isRunning)
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)
    }

    @Test("부스트가 끝난 뒤 부르는 사건이 나면 앞 구간을 쓰고 뒤 10초를 다시 읽은 뒤 멈춘다")
    func eventAfterBoostEndReadsBackWindowAgain() async {
        let h = await boosting()
        h.feed(8)  // 부스트 중 2.00초
        h.controller.emergencyRelease()  // 부스트 끝
        #expect(!h.blackBoxSource.isRunning)
        #expect(h.blackBoxSource.startCount == 1)

        h.advance(.milliseconds(1500))
        h.engineEvent(.resetUnverified(level: 600, cap: 700))  // reset 흔들기가 끝난 뒤 난 사건
        #expect(h.blackBoxSource.startCount == 2)  // 다시 읽기 시작
        #expect(h.blackBoxSource.isRunning)
        // 앞 구간: 부스트 때 읽은 8개가 그대로 나온다. 읽기가 멈춰 있던 1.5초가 상대 시각의 틈으로 보인다.
        #expect(h.blackBoxSink.blackBoxLines.first?.hasSuffix("앞 구간 8개") == true)
        #expect(h.blackBoxSink.snapshotLines.count == 8)
        #expect(h.blackBoxSink.snapshotLines.first?.contains("#1 -3.25초") == true)
        #expect(h.blackBoxSink.snapshotLines.last?.contains("#1 -1.50초") == true)

        // 뒤 구간: 새 소스의 첫 틱(+0.00초)부터 들어오는 대로 쓴다.
        h.blackBoxSource.emit(h.snapshot())
        h.feed(4)
        #expect(h.blackBoxSink.snapshotLines.count == 8 + 5)
        #expect(h.blackBoxSink.snapshotLines.last?.contains("#1 +1.00초") == true)

        h.feed(35)  // +9.75초
        #expect(h.blackBoxSource.isRunning)
        h.advance(.milliseconds(250))  // 사건에서 10초
        #expect(h.blackBoxSink.blackBoxLines.last == "블랙박스 #1 끝: 시간 다 됨, 사건 1개, 뒤 구간 40개")
        #expect(!h.blackBoxSource.isRunning)
    }

    @Test("부스트가 끝난 뒤 연 덩어리 동안 부스트가 다시 시작되면 소스를 이어 쓰고, 덩어리가 끝나도 멈추지 않는다")
    func boostRestartsDuringLateChunk() async {
        let h = await boosting()
        h.feed(4)
        h.controller.emergencyRelease()
        h.advance(.milliseconds(1500))
        h.engineEvent(.resetUnverified(level: 600, cap: 700))
        #expect(h.blackBoxSource.startCount == 2)

        h.boost(to: 1.5)  // 덩어리가 열려 있는 동안 부스트가 다시 시작된다
        #expect(h.controller.engineStatus == .boosting)
        #expect(h.blackBoxSource.startCount == 2)  // 새로 만들지 않는다

        h.advance(.seconds(10))
        #expect(h.blackBoxSink.blackBoxLines.last?.contains("끝: 시간 다 됨") == true)
        #expect(h.blackBoxSource.isRunning)  // 부스트 중이라 멈추지 않는다
        #expect(h.blackBoxSource.stopCount == 1)  // 처음 부스트가 끝날 때의 한 번뿐
    }

    @Test("앱이 끝난 뒤 난 사건은 소스를 시작하지 않는다")
    func eventAfterTerminationDoesNotStartSource() async {
        let h = await boosting()
        h.feed(4)
        h.controller.shutDown {}
        #expect(!h.blackBoxSource.isRunning)
        h.engineEvent(.resetUnverified(level: 600, cap: 700))
        #expect(h.blackBoxSource.startCount == 1)
        #expect(!h.blackBoxSource.isRunning)
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)
    }

    // MARK: - 테스트 7

    @Test("Space·앞 앱 바뀜은 부스트와 관계없이 한 줄씩 쓴다")
    func contextLinesAlways() async {
        let h = Harness(slider: 0.5)  // 부스트가 아니다
        await h.start()
        h.blackBox.noteContext(.spaceChanged)
        h.blackBox.noteContext(.frontAppChanged(bundleIdentifier: "com.apple.Safari"))
        h.blackBox.noteContext(.frontAppChanged(bundleIdentifier: nil))
        #expect(h.blackBoxSink.contextLines == ["맥락 Space 바뀜", "맥락 앞 앱 com.apple.Safari", "맥락 앞 앱 -"])
        #expect(h.blackBoxSink.blackBoxLines.isEmpty)  // 열린 덩어리가 없다
    }

    @Test("덩어리가 열려 있으면 덩어리 안에도 같은 내용을 넣는다")
    func contextLinesInsideChunk() async {
        let h = await boosting()
        h.feed(4)
        h.engineEvent(Self.overwritten)
        h.feed(2)
        h.blackBox.noteContext(.spaceChanged)
        h.blackBox.noteContext(.frontAppChanged(bundleIdentifier: "com.apple.Safari"))
        let lines = h.blackBoxSink.blackBoxLines
        #expect(lines.contains("블랙박스 #1 +0.50초 Space 바뀜"))
        #expect(lines.contains("블랙박스 #1 +0.50초 앞 앱 com.apple.Safari"))
        #expect(h.blackBoxSink.contextLines.count == 2)
    }

    @Test("WorkspaceContextSource는 Space·앞 앱 알림을 ContextEvent로 바꾼다")
    func workspaceContextSource() async throws {
        let center = NotificationCenter()
        let source = WorkspaceContextSource(center: center)
        var received: [ContextEvent] = []
        source.onEvent = { received.append($0) }
        source.start()

        center.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.post(
            name: NSWorkspace.didActivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]
        )
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)  // 앱 정보 없음
        for _ in 0..<100 where received.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(received == [
            .spaceChanged,
            .frontAppChanged(bundleIdentifier: NSRunningApplication.current.bundleIdentifier),
            .frontAppChanged(bundleIdentifier: nil),
        ])

        source.stop()
        center.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(received.count == 3)
    }

    // MARK: - 덤: 읽기만 한다

    @Test("블랙박스 읽기 소스는 프레임버퍼 쓰기·슬라이더 쓰기를 부르지 않는다")
    func sourceNeverWrites() {
        let framebuffer = FakeFramebuffer()
        let slider = FakeSlider(1.0)
        let source = LiveBlackBoxSource.assemble(
            framebuffer: framebuffer, slider: slider, screen: FakeScreenHeadroom(), coreBrightness: FakeStatusReader()
        )
        var snapshots: [DisplaySnapshot] = []
        source.start(mode: .boosting) { snapshots.append($0) }  // 첫 틱은 start 안에서 읽는다
        source.stop()
        #expect(snapshots.count == 1)
        #expect(snapshots.first?.level == 1200)
        #expect(snapshots.first?.sliderPosition == 1.0)
        #expect(!framebuffer.reads.isEmpty)
        #expect(framebuffer.writes.isEmpty)
        #expect(slider.smoothSets.isEmpty)
    }

    @Test("프레임버퍼·슬라이더가 없어도 소스는 만들어지고 그 값만 비어 있다")
    func sourceWithoutParts() {
        let source = LiveBlackBoxSource.assemble(
            framebuffer: nil, slider: nil, screen: FakeScreenHeadroom(), coreBrightness: FakeStatusReader()
        )
        var snapshots: [DisplaySnapshot] = []
        source.start(mode: .boosting) { snapshots.append($0) }
        source.stop()
        #expect(snapshots.first?.level == nil)
        #expect(snapshots.first?.sliderPosition == nil)
        #expect(snapshots.first?.screenHeadroom == 1.2)
    }

    // MARK: - 줄 모양

    @Test("스냅숏 줄: 모든 값과 1초 값의 나이를 넣고, 없는 값은 -")
    func snapshotLineShape() {
        let origin = ContinuousClock.now
        let taken = origin - .milliseconds(1250)
        let readAt = taken - .milliseconds(400)
        let full = DisplaySnapshot(
            takenAt: taken, level: 1200, nitsCap: 1200, screenHeadroom: 1.2, sliderPosition: 1.0, hdrVisible: false,
            brightnessCap: Timed(1600, readAt: readAt), cbdHeadroom: Timed(1.2, readAt: readAt),
            cbdRequestedHeadroom: Timed(1.2, readAt: readAt), autoBrightness: Timed(false, readAt: readAt)
        )
        #expect(
            BlackBoxRecorder.line(for: full, number: 3, origin: origin)
                == "블랙박스 #3 -1.25초 level=1200.0 cap=1200.0 screen=1.200 slider=1.000 hdr=0 dbc=1600(0.4초 전) cbd=1.200/1.200(0.4초 전) auto=0(0.4초 전)"
        )

        let empty = DisplaySnapshot(takenAt: origin + .milliseconds(500))
        #expect(
            BlackBoxRecorder.line(for: empty, number: 1, origin: origin)
                == "블랙박스 #1 +0.50초 level=- cap=- screen=- slider=- hdr=- dbc=- cbd=-/- auto=-"
        )
        #expect(BlackBoxRecorder.line(for: full, number: 3, origin: origin).count < 400)
    }
}
