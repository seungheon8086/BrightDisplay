import SystemBridge
import BoostEngines
import Foundation
import Testing
@testable import direct_lab

/// 테스트 3, 6–10 (#34): 상태 기계. 하드웨어와 시계는 모두 가짜다.
@MainActor
@Suite("direct-lab 상태 기계")
struct DirectSessionTests {
    private let delta = DirectSession.sliderDelta

    // MARK: 3. 거부된 명령은 쓰지 않는다

    @Test("거부된 명령은 쓰기 함수를 한 번도 부르지 않는다", arguments: [
        (LabStage.two, "level 399.9"), (.two, "level 1000.1"), (.two, "level nan"), (.two, "level inf"),
        (.two, "level 760"), (.two, "cap 620"), (.one, "level 600"), (.one, "level 620"), (.one, "cap 580"),
        (.three, "level 720"),
    ])
    func rejectedNeverWrites(stage: LabStage, line: String) {
        let rig = Rig(stage: stage)
        rig.session.handle(line: line)
        rig.advance(2)
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.count(.reject) == 1)
        #expect(rig.count(.write) == 0)
    }

    // MARK: 쓰기 흐름

    @Test("단계 ①: 쓰고, 다시 읽고, 15초 안에 확인한다")
    func writeFlow() {
        let rig = Rig(stage: .one)
        rig.session.handle(line: "level 580")
        rig.advance(0.4)
        #expect(rig.framebuffer.writes.isEmpty)  // 0.5초가 안 지났다
        rig.advance(0.3)
        #expect(rig.framebuffer.writes.count == 1)
        #expect(rig.framebuffer.writes[0].key == .level)
        #expect(rig.framebuffer.writes[0].nits == 580)
        #expect(rig.events.contains(.write))
        #expect(rig.sink.rows.first { $0.event == .readback }?.levelNits == 580)
        #expect(rig.session.state == .written)
        rig.session.handle(line: "")
        #expect(rig.session.state == .confirmed)
        #expect(rig.count(.confirm) == 1)
    }

    @Test("다시 읽은 값이 요청과 1nit 넘게 다르면 readback에 mismatch")
    func readbackMismatch() {
        let rig = Rig(stage: .one)
        rig.framebuffer.applyWrites = false  // 쓰기는 성공을 돌려주지만 값이 안 바뀐다
        rig.write("level 580")
        let readback = rig.sink.rows.first { $0.event == .readback }
        #expect(readback?.detail.contains("mismatch") == true)
        #expect(rig.session.state == .written)
    }

    @Test("쓰기가 거부되면(kern_return_t) 상태는 그대로이고 상태 코드를 기록한다")
    func writeRejectedByKernel() {
        let rig = Rig(stage: .one)
        rig.framebuffer.rejectStatus = 5
        rig.write("level 580")
        #expect(rig.session.state == .idle)
        #expect(rig.sink.rows.first { $0.event == .write }?.detail.contains("status=5") == true)
        #expect(rig.events.contains(.readback))  // 늘 다시 읽는다
    }

    @Test("단계 ③: cap은 DisplayBrightnessCap을 다시 읽어 검사한 뒤 쓰고, 그다음 level을 쓴다")
    func stageThreeFlow() {
        let rig = Rig(stage: .three, displayBrightnessCap: 800)
        rig.caps.holds = true
        rig.session.handle(line: "cap 720")
        rig.advance(1)
        #expect(rig.framebuffer.writes.isEmpty)  // 읽는 중이라 안 썼다
        rig.caps.release()
        rig.advance(0.6)
        #expect(rig.caps.readCount == 1)
        #expect(rig.framebuffer.writes.map(\.nits) == [720])
        rig.write("level 720")
        #expect(rig.framebuffer.writes.map(\.key) == [.cap, .level])
    }

    @Test("단계 ③: 다시 읽은 DisplayBrightnessCap보다 큰 cap은 거부, 읽기 실패도 거부")
    func stageThreeCapChecks() {
        let low = Rig(stage: .three, displayBrightnessCap: 700)
        low.session.handle(line: "cap 720")
        low.advance(1)
        #expect(low.framebuffer.writes.isEmpty)
        #expect(low.count(.reject) == 1)

        let broken = Rig(stage: .three)
        broken.caps.result = .failure(.toolFailed("시간 초과"))
        broken.session.handle(line: "cap 720")
        broken.advance(1)
        #expect(broken.framebuffer.writes.isEmpty)
        #expect(broken.count(.reject) == 1)
    }

    // MARK: 6. 안정 판정

    @Test("0.5초 안에 값이 바뀌면 쓰지 않고 unstable_skip")
    func unstable() {
        let rig = Rig(stage: .one)
        rig.session.handle(line: "level 580")
        rig.advance(0.3)
        rig.framebuffer.level = 590  // macOS가 값을 바꿨다
        rig.advance(1)
        #expect(rig.framebuffer.writes.isEmpty)
        #expect(rig.count(.unstableSkip) == 1)
        #expect(rig.session.state == .idle)
    }

    // MARK: 7. 덮어쓰기

    @Test("덮어쓰기를 감지하면 안 씀 상태로 물러나고, 원래 값을 갱신하고, 다시 쓰지 않는다")
    func overwritten() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.session.handle(line: "")
        #expect(rig.session.state == .confirmed)

        rig.framebuffer.level = 590  // macOS가 덮어썼다
        rig.advance(5)
        #expect(rig.count(.overwritten) == 1)
        #expect(rig.session.state == .idle)
        #expect(rig.session.original.level == 590)
        #expect(rig.framebuffer.writes.count == 1)  // 다시 쓰지 않았다
        #expect(rig.slider.sets.isEmpty)  // 덮어쓰기만으로는 restore하지 않는다
    }

    // MARK: 8. 15초 확인 타이머

    @Test("15초 안에 확인하면 그대로 둔다")
    func confirmedStays() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.advance(10)
        rig.session.handle(line: "ok")
        rig.advance(20)
        #expect(rig.count(.unconfirmedRevert) == 0)
        #expect(rig.slider.sets.isEmpty)
        #expect(rig.session.state == .confirmed)
    }

    @Test("15초 안에 확인하지 않으면 restore를 한 번 하고 계속 실행한다")
    func unconfirmedReverts() {
        let rig = Rig(stage: .one)
        rig.resendOriginalOnSliderReturn(level: 600, cap: 600)
        rig.write("level 580")
        rig.advance(15)
        #expect(rig.count(.unconfirmedRevert) == 1)
        rig.advance(2)
        #expect(rig.count(.restore) == 1)
        #expect(rig.sink.rows.last { $0.event == .restoreCheck }?.detail.hasPrefix("match") == true)
        #expect(rig.session.state == .idle)
        #expect(rig.exits.isEmpty)  // 종료하지 않는다
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
    }

    // MARK: 9. 종료 경로

    @Test("쓴 상태로 끝나는 경로마다 restore를 한 번 하고, 그다음 이유 사건과 종료 코드", arguments: [
        (DirectSession.ExitReason.quit, DirectEvent.quit, Int32(0)),
        (.eof, .quit, 0),
        (.timeout, .timeout, 2),
        (.hotkey, .hotkey, 3),
        (.signal(SIGINT), .signal, 130),
        (.signal(SIGTERM), .signal, 143),
        (.logFailure("디스크 가득"), .error, 1),
    ])
    func exitWhenWritten(reason: DirectSession.ExitReason, event: DirectEvent, code: Int32) {
        let rig = Rig(stage: .one)
        rig.resendOriginalOnSliderReturn(level: 600, cap: 600)
        rig.write("level 580")
        rig.session.handle(line: "ok")

        rig.session.terminate(reason)
        #expect(rig.exits.isEmpty)  // 흔드는 동안은 끝나지 않는다
        rig.advance(1.5)

        #expect(rig.exits == [code])
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
        if case .logFailure = reason { return }  // 기록이 안 되는 경로라 줄 순서는 건너뛴다
        #expect(Array(rig.events.suffix(3)) == [.restore, .restoreCheck, event])
        #expect(rig.sink.rows.last?.detail.contains("종료(코드 \(code))") == true)
    }

    @Test("쓴 뒤 덮어쓰기로 물러났어도 끝나는 경로마다 restore를 한 번 하고, 그다음 이유 사건과 종료 코드", arguments: [
        (DirectSession.ExitReason.quit, DirectEvent.quit, Int32(0)),
        (.eof, .quit, 0),
        (.timeout, .timeout, 2),
        (.hotkey, .hotkey, 3),
        (.signal(SIGINT), .signal, 130),
        (.signal(SIGTERM), .signal, 143),
    ])
    func exitAfterOverwrite(reason: DirectSession.ExitReason, event: DirectEvent, code: Int32) {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.session.handle(line: "ok")
        rig.framebuffer.level = 579.99  // kext·DCP가 값을 조금 고쳐 다시 내보냈다
        rig.advance(1)
        #expect(rig.count(.overwritten) == 1)
        #expect(rig.session.state == .idle)

        if reason == .timeout {
            rig.advance(DirectSession.autoExitSeconds - 1)  // 아직 120초 전
        } else {
            rig.session.terminate(reason)
        }
        #expect(rig.exits.isEmpty)  // 120초 전이거나 흔드는 중이라 아직 끝나지 않았다
        rig.advance(3)

        #expect(rig.exits == [code])
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
        #expect(rig.count(.restore) == 1)
        #expect(Array(rig.events.suffix(3)) == [.restore, .restoreCheck, event])
        #expect(rig.sink.rows.last?.detail.contains("종료(코드 \(code))") == true)
    }

    @Test("쓰고 restore를 마친 뒤 끝내면 restore를 또 하지 않는다")
    func exitAfterRestoreDone() {
        let rig = Rig(stage: .one)
        rig.resendOriginalOnSliderReturn(level: 600, cap: 600)
        rig.write("level 580")
        rig.session.handle(line: "restore")
        rig.advance(1.5)
        #expect(rig.count(.restore) == 1)
        #expect(rig.session.state == .idle)

        rig.session.terminate(.quit)
        #expect(rig.exits == [0])
        #expect(rig.slider.sets == [0.5 - delta, 0.5])  // 처음 restore 한 번뿐
        #expect(rig.count(.restore) == 1)
    }

    @Test("쓰기가 writeRejected로 끝났어도 끝낼 때 restore를 한 번 한다")
    func exitAfterWriteRejected() {
        let rig = Rig(stage: .one)
        rig.framebuffer.rejectStatus = 5
        rig.write("level 580")
        #expect(rig.session.state == .idle)

        rig.session.terminate(.quit)
        #expect(rig.exits.isEmpty)
        rig.advance(1.5)
        #expect(rig.exits == [0])
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
        #expect(rig.count(.restore) == 1)
    }

    @Test("검사에서 거부된 명령만 있었으면 끝낼 때 restore하지 않는다")
    func exitAfterOnlyRejected() {
        let rig = Rig(stage: .two)
        rig.write("level 1000.1")
        #expect(rig.count(.reject) == 1)
        rig.session.terminate(.quit)
        #expect(rig.exits == [0])
        #expect(rig.slider.sets.isEmpty)
        #expect(rig.count(.restore) == 0)
    }

    @Test("호출 전에 막힌 쓰기(notRepresentable 등)만 있었으면 끝낼 때 restore하지 않는다")
    func exitAfterBlockedBeforeCall() {
        let rig = Rig(stage: .one)
        rig.framebuffer.throwBeforeCall = .notRepresentable(.level, nits: 580)
        rig.write("level 580")
        #expect(rig.count(.error) == 1)
        rig.session.terminate(.quit)
        #expect(rig.exits == [0])
        #expect(rig.slider.sets.isEmpty)
        #expect(rig.count(.restore) == 0)
    }

    @Test("한 번도 쓰지 않고 끝나는 경로는 restore 없이 바로 끝난다", arguments: [
        DirectSession.ExitReason.quit, .eof, .timeout, .hotkey, .signal(SIGINT), .signal(SIGTERM),
    ])
    func exitWhenNeverWritten(reason: DirectSession.ExitReason) {
        let rig = Rig(stage: .one)
        rig.session.terminate(reason)
        #expect(rig.exits == [reason.code])
        #expect(rig.slider.sets.isEmpty)
        #expect(rig.count(.restore) == 0)
        #expect(rig.events == [reason.event])
    }

    @Test("quit 명령, 120초 자동 종료도 같은 경로를 탄다")
    func quitAndAutoExit() {
        let quit = Rig(stage: .one)
        quit.write("level 580")
        quit.session.handle(line: "quit")
        quit.advance(1.5)
        #expect(quit.exits == [0])
        #expect(quit.count(.restore) == 1)

        let idle = Rig(stage: .one)
        idle.advance(119)
        #expect(idle.exits.isEmpty)
        idle.advance(1.5)
        #expect(idle.exits == [2])
        #expect(idle.events.last == .timeout)
    }

    @Test("명령을 넣으면 120초 타이머가 연장된다")
    func commandExtendsAutoExit() {
        let rig = Rig(stage: .one)
        rig.advance(100)
        rig.session.handle(line: "status")
        rig.advance(100)
        #expect(rig.exits.isEmpty)
        rig.advance(21)
        #expect(rig.exits == [2])
    }

    @Test("흔드는 도중 종료 신호가 오면 슬라이더를 원래 위치로 쓰고 끝낸다")
    func signalDuringWiggle() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.session.handle(line: "restore")
        rig.advance(0.2)
        #expect(rig.slider.sets == [0.5 - delta])
        rig.session.terminate(.signal(SIGTERM))
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
        #expect(rig.slider.value == 0.5)
        #expect(rig.exits == [143])
        #expect(rig.count(.restore) == 1)
    }

    @Test("쓴 상태의 종료 중에 종료가 또 오면 기다리지 않고 슬라이더를 돌려놓고 끝낸다")
    func secondTerminateDuringExitRestore() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.session.terminate(.quit)
        rig.advance(0.2)
        rig.session.terminate(.hotkey)
        #expect(rig.exits == [3])
        #expect(rig.slider.value == 0.5)
        rig.advance(2)
        #expect(rig.exits == [3])  // 한 번만 끝난다
    }

    @Test("기록 쓰기가 실패하면 쓴 상태일 때 restore 하고 종료(코드 1)")
    func logFailureExit() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.sink.failing = true
        rig.session.handle(line: "note 안 보이는 글")
        rig.advance(1.5)
        #expect(rig.exits == [1])
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
    }

    // MARK: 10. 슬라이더 흔들기

    @Test("restore: s − δ → s 순서로 쓰고 끝 위치는 원래 s", arguments: [Float(0.5), 1.0, 0.25])
    func wiggleOrder(position: Float) {
        let rig = Rig(stage: .one, slider: position)
        rig.session.handle(line: "restore")
        rig.advance(0.4)
        #expect(rig.slider.sets == [position - delta])
        rig.advance(0.4)
        #expect(rig.slider.sets == [position - delta, position])
        rig.advance(0.6)
        #expect(rig.slider.value == position)
        #expect(rig.events.suffix(2) == [.restore, .restoreCheck])
    }

    @Test("restore: s < δ이면 위로 갔다 온다")
    func wiggleUp() {
        let small = delta / 2
        let rig = Rig(stage: .one, slider: small)
        rig.session.handle(line: "restore")
        rig.advance(1.5)
        #expect(rig.slider.sets == [small + delta, small])
    }

    @Test("restore 도중 restore가 또 들어오면 겹치지 않고 하나로 합친다")
    func restoreCoalesces() {
        let rig = Rig(stage: .one)
        rig.session.handle(line: "restore")
        rig.advance(0.2)
        rig.session.handle(line: "restore")
        rig.advance(1.5)
        #expect(rig.slider.sets == [0.5 - delta, 0.5])
        #expect(rig.count(.restore) == 1)
    }

    @Test("restore는 쓰지 않은 상태에서도 한다. 값이 원래와 다르면 안내한다")
    func restoreMismatch() {
        let rig = Rig(stage: .one)
        rig.framebuffer.level = 590
        rig.session.handle(line: "restore")
        rig.advance(1.5)
        #expect(rig.slider.sets.count == 2)
        let check = rig.sink.rows.last { $0.event == .restoreCheck }
        #expect(check?.detail.hasPrefix("mismatch") == true)
        #expect(rig.said.contains { $0.contains("밝기 키를 한 번 눌러 주세요") })
    }

    @Test("restore가 슬라이더를 읽지 못하면 던지지 않고 안내만 한다")
    func restoreSliderFailure() {
        let rig = Rig(stage: .one)
        rig.slider.getFails = true
        rig.session.handle(line: "restore")
        rig.advance(1)
        #expect(rig.slider.sets.isEmpty)
        #expect(rig.said.contains { $0.contains("밝기 키를 한 번 눌러 주세요") })
        #expect(rig.exits.isEmpty)
    }

    // MARK: detach

    @Test("detach: 단계 ①에서 쓴 값이 원래보다 낮으면 되돌리지 않고 종료")
    func detach() {
        let rig = Rig(stage: .one)
        rig.write("level 580")
        rig.session.handle(line: "detach")
        #expect(rig.exits == [0])
        #expect(rig.slider.sets.isEmpty)  // 되돌리지 않는다
        #expect(rig.events.last == .detach)
    }

    @Test("detach: 쓰지 않았거나 단계 ①이 아니면 거부")
    func detachRejected() {
        let idle = Rig(stage: .one)
        idle.session.handle(line: "detach")
        #expect(idle.exits.isEmpty)
        #expect(idle.count(.reject) == 1)

        let two = Rig(stage: .two)
        two.write("level 620")
        two.session.handle(line: "detach")
        #expect(two.exits.isEmpty)
        #expect(two.count(.reject) == 1)
    }

    // MARK: 기타

    @Test("sample은 1초마다, status와 note는 기록한다")
    func sampleStatusNote() {
        let rig = Rig(stage: .one)
        rig.advance(3.05)
        #expect(rig.count(.sample) == 3)
        rig.session.handle(line: "status")
        rig.session.handle(line: "note white")
        #expect(rig.count(.status) == 1)
        #expect(rig.sink.rows.last?.detail == "white")
    }

    @Test("해석할 수 없는 줄은 무시하고 error로 기록한다")
    func badLine() {
        let rig = Rig(stage: .one)
        rig.session.handle(line: "foo")
        #expect(rig.count(.error) == 1)
        #expect(rig.framebuffer.writes.isEmpty)
    }
}
