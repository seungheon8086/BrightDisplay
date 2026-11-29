import BoostEngines
import Foundation
import LabSupport
import SystemBridge
import Testing
@testable import direct_lab

/// release-check 진행(지시서 §7): 단계 순서, 쓰기 순서, 비정상 종료. 하드웨어·앱·시계는 모두 가짜다.
@MainActor
@Suite("direct-lab release-check 진행")
struct ReleaseCheckSessionTests {
    private let delta = DirectSession.sliderDelta

    @Test("한 바퀴: 단계 순서, 쓰기 순서(boost cap → level, write_back level → cap), 판정, 코드 0")
    func oneRound() {
        let rig = ReleaseRig()
        rig.start()
        rig.runToEnd()

        #expect(rig.phases == ["baseline", "control_down", "control_up", "boost", "write_back", "hold", "test_down", "test_up", "finish"])
        #expect(rig.writes == ["cap 720.0", "level 720.0", "level 600.0", "cap 600.0"])
        #expect(rig.slider.smoothSets == [15.0 / 16, 1, 15.0 / 16, 1])
        #expect(rig.count(.restore) == 0)  // 끝 값이 B와 같아서 흔들지 않는다
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.caps.readCount == 2)  // cap을 쓸 때마다 DisplayBrightnessCap을 다시 읽는다
        #expect(rig.session.records.count == 1)
        #expect(rig.output.summary?.contains("결론: \(ReleaseVerdict.confirmed)") == true)
        #expect(rig.host.wakeLockHeld == false)  // 끝날 때 놓는다
        #expect(rig.session.wrote == false)
    }

    @Test("B가 16.16 눈금 값(599.99993896)이어도 부스트 cap·level을 쓰고 끝까지 간다(첫 실행 버그)")
    func fixedPointBaseline() throws {
        let rig = ReleaseRig(rounds: 2, macOSTop: ReleaseRig.measuredTop)
        rig.start()
        rig.runToEnd()
        #expect(rig.count(.reject) == 0)
        #expect(rig.exits == [LabExitCode.normal])
        let baseline = try #require(rig.session.baseline)
        #expect(baseline.level == ReleaseRig.measuredTop)
        let targets = try #require(rig.session.targets)
        // 쓴 값은 눈금 위라 그대로 다시 읽히고, level은 cap 이하다.
        let writes = rig.framebuffer.writes.map(\.nits)
        #expect(writes == [targets.cap, targets.level, baseline.level, baseline.cap, targets.cap, targets.level, baseline.level, baseline.cap])
        #expect(writes.allSatisfy { FakeFramebuffer.fixedPoint($0) == $0 })
        #expect(targets.level <= targets.cap)
        #expect(!rig.events.rows.contains { $0.event == .readback && !$0.detail.isEmpty })  // mismatch 없음
        #expect(rig.output.summary?.contains("결론: \(ReleaseVerdict.confirmed)") == true)
        #expect(rig.output.summary?.contains("낮춤") == false)  // 눈금 내림은 "규칙에 걸려 낮춤"이 아니다
    }

    @Test("단계마다 events.csv에 단계 줄이 하나씩 있고, 바퀴 안이면 바퀴 번호가 붙는다")
    func phaseRows() {
        let rig = ReleaseRig(rounds: 2)
        rig.start()
        rig.runToEnd()
        let rows = rig.events.rows.filter { $0.event == .note && $0.detail.hasPrefix("phase=") }.map(\.detail)
        #expect(rows.contains("phase=control_down round=1"))
        #expect(rows.contains("phase=control_down round=2"))
        #expect(rows.contains("phase=between"))
        #expect(rig.writes.count == 8)
        #expect(rig.session.records.map(\.round) == [1, 2])
        #expect(rig.exits == [LabExitCode.normal])
    }

    @Test("램프 단계는 4ms마다, 나머지는 50ms마다 samples.csv에 쓴다")
    func sampleRates() {
        let rig = ReleaseRig()
        rig.start()
        rig.runToEnd()
        let down = rig.output.samples.filter { $0.phase == .controlDown }
        let hold = rig.output.samples.filter { $0.phase == .hold }
        // 1초 램프 ≈ 250줄, 3초 hold ≈ 60줄
        #expect((240...260).contains(down.count))
        #expect((55...65).contains(hold.count))
        #expect(down.allSatisfy { $0.round == 1 && $0.brightnessScale == 65946 })
        #expect(rig.session.records.first.map { $0.controlDown.points.count >= 240 } == true)
    }

    @Test("시작 슬라이더가 1.0이 아니면 1.0으로 올리고, 끝에 시작 값으로 되돌린다")
    func sliderStartAndReturn() {
        let rig = ReleaseRig(slider: 0.5)
        rig.start()
        rig.runToEnd()
        #expect(rig.slider.smoothSets == [1, 15.0 / 16, 1, 15.0 / 16, 1, 0.5])
        #expect(rig.session.baseline?.slider == 1)
        #expect(rig.session.baseline?.level == 600)
        #expect(rig.exits == [LabExitCode.normal])
    }

    @Test("메뉴바 앱이 켜져 있으면 끄고 3초 기다린 뒤 진행하고, 끝에 다시 켠다")
    func appQuitAndRelaunch() {
        let rig = ReleaseRig(appRunning: true)
        rig.start()
        #expect(rig.host.quitCount == 1)
        rig.advance(2.9)
        #expect(rig.session.baseline == nil)  // 꺼진 뒤 3초가 안 지났다
        rig.runToEnd()
        #expect(rig.host.launchCount == 1)
        #expect(rig.exits == [LabExitCode.normal])
    }

    @Test("메뉴바 앱이 5초 안에 안 꺼지면 아무것도 쓰지 않고 코드 1, 켜져 있는 앱을 또 켜지 않는다")
    func appDoesNotQuit() {
        let rig = ReleaseRig(appRunning: true)
        rig.host.ignoresQuit = true
        rig.start()
        rig.runToEnd()
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.slider.smoothSets.isEmpty)
        #expect(rig.host.launchCount == 0)
        #expect(rig.exits == [LabExitCode.failure])
    }

    @Test("화면 잠자기를 못 막으면 쓰기 전에 코드 1")
    func wakeLockFailure() {
        let rig = ReleaseRig()
        rig.host.wakeLockFailure = "IOReturn -1"
        rig.start()
        rig.runToEnd()
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.exits == [LabExitCode.failure])
    }

    // MARK: 1.2배가 규칙에 걸릴 때

    @Test("DisplayBrightnessCap이 낮으면 cap·level을 규칙 안의 가장 큰 값으로 낮춰 쓰고 요약에 적는다")
    func clampedBoost() {
        let rig = ReleaseRig(displayBrightnessCap: 700)
        rig.start()
        rig.runToEnd()
        #expect(rig.writes == ["cap 700.0", "level 700.0", "level 600.0", "cap 600.0"])
        #expect(rig.output.summary?.contains("낮춤") == true)
        #expect(rig.exits == [LabExitCode.normal])
    }

    // MARK: 비정상 종료와 restore

    @Test("⌃⌥⌘B가 control_* 중이면(아직 안 씀) restore하지 않고 코드 3")
    func hotkeyDuringControl() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .controlUp }))
        rig.session.terminate(.hotkey)
        rig.advance(2)
        #expect(rig.count(.restore) == 0)
        #expect(rig.slider.sets.allSatisfy { $0 == 1 })  // 같은 값 다시 쓰기 확인만
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.exits == [LabExitCode.hotkey])
        #expect(rig.count(.hotkey) == 1)
    }

    @Test("⌃⌥⌘B가 boost 뒤(hold 중)면 restore를 한 번 하고 코드 3, 앱은 다시 켜지 않는다", arguments: [
        ReleasePhase.boost, .writeBack, .hold, .testDown, .testUp,
    ])
    func hotkeyAfterBoost(phase: ReleasePhase) {
        let rig = ReleaseRig(appRunning: true)
        rig.start()
        #expect(rig.run(until: { rig.session.phase == phase && !rig.framebuffer.writes.isEmpty }))
        let position = rig.slider.value
        rig.session.terminate(.hotkey)
        rig.advance(2)
        #expect(rig.count(.restore) == 1)
        #expect(rig.slider.sets.suffix(2) == [position - delta, position])
        #expect(rig.count(.restoreCheck) == 1)
        #expect(rig.exits == [LabExitCode.hotkey])
        #expect(rig.host.launchCount == 0)
        #expect(rig.output.summary?.contains("직접 켜 주세요") == true)
    }

    @Test("2바퀴째 control_* 중이면(test_up이 끝나 '쓴 적 없음') restore하지 않는다")
    func hotkeyInSecondRoundControl() {
        let rig = ReleaseRig(rounds: 2)
        rig.start()
        #expect(rig.run(until: { rig.session.round == 2 && rig.session.phase == .controlDown }))
        #expect(rig.session.wrote == false)
        rig.session.terminate(.hotkey)
        rig.advance(2)
        #expect(rig.count(.restore) == 0)
        #expect(rig.exits == [LabExitCode.hotkey])
    }

    @Test("SIGTERM도 boost 뒤면 restore하고 143")
    func signalAfterBoost() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .hold }))
        rig.session.terminate(.signal(SIGTERM))
        rig.advance(2)
        #expect(rig.count(.restore) == 1)
        #expect(rig.exits == [143])
    }

    @Test("restore 도중 다시 ⌃⌥⌘B가 오면 기다리지 않고 슬라이더를 제자리로 쓰고 끝낸다")
    func hotkeyDuringRestore() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .hold }))
        rig.session.terminate(.signal(SIGINT))
        rig.advance(0.1)
        #expect(rig.slider.sets.last == 1 - delta)
        rig.session.terminate(.hotkey)
        #expect(rig.slider.sets.last == 1)
        #expect(rig.exits == [LabExitCode.hotkey])
    }

    @Test("쓰기가 거부되면(kern_return_t) 실패로 적고 restore 후 코드 1, 앱을 다시 켠다")
    func writeRejected() {
        let rig = ReleaseRig(appRunning: true)
        rig.framebuffer.rejectStatus = 5
        rig.start()
        rig.runToEnd()
        #expect(rig.framebuffer.writes.count == 1)  // boost cap 하나에서 멈춘다
        #expect(rig.events.rows.first { $0.event == .write }?.detail.contains("status=5") == true)
        #expect(rig.count(.restore) == 1)
        #expect(rig.exits == [LabExitCode.failure])
        #expect(rig.host.launchCount == 1)
        #expect(rig.output.summary?.contains("판정 못 함") == true)
    }

    @Test("write_back 다시 읽기가 안 맞으면 실패로 적고 restore 후 코드 1")
    func writeBackMismatch() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .writeBack }))
        rig.framebuffer.applyWrites = false  // 쓰기는 성공을 돌려주지만 값이 안 바뀐다
        rig.runToEnd()
        #expect(rig.events.rows.contains { $0.event == .readback && $0.detail.contains("mismatch") })
        #expect(rig.count(.restore) == 1)
        #expect(rig.exits == [LabExitCode.failure])
    }

    @Test("규칙이 거부하면(B.level이 400 아래) reject를 적고 아무것도 쓰지 않고 코드 1")
    func ruleRejection() {
        let rig = ReleaseRig()
        rig.slider.onSet = { [framebuffer = rig.framebuffer] _ in
            framebuffer.level = 300
            framebuffer.cap = 300
        }
        rig.slider.onSmoothSet = rig.slider.onSet
        rig.framebuffer.level = 300
        rig.framebuffer.cap = 300
        rig.start()
        rig.runToEnd()
        #expect(rig.count(.reject) == 1)
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.count(.restore) == 0)
        #expect(rig.exits == [LabExitCode.failure])
    }

    @Test("끝 값이 B와 1nit 넘게 다르면 restore를 한 번 하고 요약에 적는다")
    func finalMismatchRestores() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .testUp }))
        // test_up 뒤 macOS가 다른 값을 보낸 것처럼 흉내 낸다(흔들기에서는 제 값으로 돌아온다).
        rig.slider.onSmoothSet = { [framebuffer = rig.framebuffer] _ in framebuffer.level = 610 }
        rig.framebuffer.level = 610
        rig.runToEnd()
        #expect(rig.count(.restore) == 1)
        #expect(rig.output.summary?.contains("B와 1nit 넘게 달라 restore") == true)
        #expect(rig.output.summary?.contains("다름") == true)
        #expect(rig.exits == [LabExitCode.normal])
    }

    @Test("기록 실패면 쓴 적이 있을 때 restore하고 코드 1")
    func logFailure() {
        let rig = ReleaseRig()
        rig.start()
        #expect(rig.run(until: { rig.session.phase == .hold }))
        rig.events.failing = true
        rig.runToEnd()
        #expect(rig.slider.sets.suffix(2) == [1 - delta, 1])
        #expect(rig.exits == [LabExitCode.failure])
    }
}
