import BoostEngines
import BrightnessCore
import SystemBridge
import Testing
@testable import AppIntegration

/// Issue 테스트 5. 바꿔 넣기 표(Q7-2) 줄마다, `apply` 안에서 온 `onEvent`가 배열이 끝난 뒤 처리된다.
@Suite("바꿔 넣기 표")
@MainActor
struct TranslationTableTests {
    /// 엔진 사건 → 상태 머신 사건. 슬라이더는 0.75다.
    nonisolated static let engineRows: [(DirectEngineEvent, BrightnessEvent?)] = [
        (.turnedOff(.sliderBelowTop), .engineStopped(.systemSliderMoved(to: 0.75))),
        (.turnedOff(.autoBrightnessOn), .engineStopped(.autoBrightnessOn)),
        (.turnedOff(.reapplyLimit), .engineStopped(.failure)),
        (.turnedOff(.headroomMismatch), .engineStopped(.failure)),
        (.turnedOff(.readbackMismatch(key: "level", wrote: 720, read: nil)), .engineStopped(.failure)),
        (.turnedOff(.writeFailed("가짜")), .engineStopped(.failure)),
        (.turnedOff(.presetSwitchFailed), .engineStopped(.presetSwitchFailed)),
        (.turnedOff(.presetChangedOutside), .engineStopped(.presetChangedOutside)),
        (.backedOffForHDR, .engineYieldedToHDR),
        (.resumedAfterHDR, .engineResumedAfterHDR),
        (.osCapLimited(capNits: 1200), nil),
        (.overwritten(level: 700, cap: 700), nil),
        (.reapplied(countInWindow: 1), nil),
        (.autoBrightnessActive, nil),
        (.resetUnverified(level: 600, cap: 650), nil),
        // 상태 머신 사건이 없는 프리셋·HDR 표시 사건. 컨트롤러가 메뉴 표시로 따로 처리한다(#104)
        (.presetSwitched(to: .sdr), nil),
        (.presetSwitchUnconfirmed(target: .xdr), nil),
        (.hdrVisibilityChanged(visible: true), nil),
    ]

    @Test("엔진 사건 줄마다", arguments: engineRows)
    func engineEvents(row: (DirectEngineEvent, BrightnessEvent?)) {
        #expect(EventTranslation.event(for: row.0, sliderValue: { 0.75 }) == row.1)
    }

    @Test("슬라이더를 읽지 못하면 sliderBelowTop도 안전 복귀로 간다")
    func unreadableSliderIsFailure() {
        #expect(EventTranslation.event(for: .turnedOff(.sliderBelowTop), sliderValue: { nil }) == .engineStopped(.failure))
    }

    nonisolated static let errorRows: [(BoostEngineError, EventTranslation.ApplyFailure)] = [
        (.targetOutOfRange(2000), .event(.engineStopped(.failure))),
        (.systemFailure(reason: "가짜"), .event(.engineStopped(.failure))),
        (.unavailable(.autoBrightnessOn), .event(.engineStopped(.autoBrightnessOn))),
        (.unavailable(.sliderNotAtTop), .sliderNotAtTop),
        (.unavailable(.unsupportedPreset), .event(.engineStopped(.unsupportedPreset))),
        (.unavailable(.notProbed), .event(.engineStopped(.unavailable))),
        (.unavailable(.noBuiltInDisplay), .event(.engineStopped(.unavailable))),
        (.unavailable(.capUnreadable), .event(.engineStopped(.unavailable))),
        (.unavailable(.invalidNativeMaxNits), .event(.engineStopped(.unavailable))),
        (.unavailable(.unsupportedModel("X")), .event(.engineStopped(.unavailable))),
    ]

    @Test("apply 오류 줄마다", arguments: errorRows)
    func applyErrors(row: (BoostEngineError, EventTranslation.ApplyFailure)) {
        #expect(EventTranslation.failure(for: row.0) == row.1)
    }

    @Test("probe 결과는 engineAvailabilityChanged로 간다")
    func availability() {
        #expect(EventTranslation.event(for: .available) == .engineAvailabilityChanged(isAvailable: true))
        #expect(EventTranslation.event(for: .unavailable(.capUnreadable)) == .engineAvailabilityChanged(isAvailable: false))
        #expect(EventTranslation.unavailableReason(of: .available) == nil)
        #expect(EventTranslation.unavailableReason(of: .unavailable(.capUnreadable)) == .capUnreadable)
    }

    @Test("키 방향과 세밀 조절을 바꿔 넣는다")
    func keys() {
        func event(_ d: SystemBridge.BrightnessKeyDirection, _ m: BrightnessKeyModifiers) -> BrightnessKeyEvent {
            BrightnessKeyEvent(direction: d, isRepeat: false, modifiers: m, timestamp: .now)
        }
        #expect(EventTranslation.event(for: event(.up, [])) == .key(.up, fine: false))
        #expect(EventTranslation.event(for: event(.down, [.option, .shift])) == .key(.down, fine: true))
        #expect(EventTranslation.event(for: event(.up, [.option])) == .key(.up, fine: false))
        #expect(EventTranslation.event(for: event(.up, [.option, .shift, .function])) == .key(.up, fine: true))
    }

    /// 읽은 값 → 상태 머신에 넣는 값. 기준은 `BrightnessActionRunner.topThreshold`(0.9921875)다.
    nonisolated static let wakeSliderRows: [(read: Double, expected: Double)] = [
        (1.0, 1.0),                                      // 맨 위
        (Double(Float(1).nextDown), 1.0),                // Float 끝자리
        (0.9921875, 1.0),                                // 기준과 같으면 맨 위
        (Double(Float(0.9921875).nextDown), Double(Float(0.9921875).nextDown)),  // 기준 바로 아래
        (0.984375, 0.984375),                            // 흔들기 값(1 − 1/64)은 맨 위가 아님
        (0.0, 0.0),                                      // 맨 아래
    ]

    @Test("깨어날 때 읽은 슬라이더 값 경계: 기준 이상이면 1.0, 아니면 그대로 (#82)", arguments: wakeSliderRows)
    func wakeSliderValueBoundaries(row: (read: Double, expected: Double)) {
        #expect(BrightnessActionRunner.topThreshold == 0.9921875)
        #expect(EventTranslation.wakeSliderValue(row.read) == row.expected)
    }
}

@Suite("엔진 사건이 컨트롤러를 거쳐 가는 길")
@MainActor
struct EngineEventFlowTests {
    private func boosting() async -> Harness {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        return h
    }

    @Test("sliderBelowTop: 슬라이더 값으로 일반 구간에 돌아간다. 알림은 없다")
    func sliderBelowTop() async {
        let h = await boosting()
        h.slider.value = 0.625
        h.engine.onEvent?(.turnedOff(.sliderBelowTop))
        #expect(h.controller.state == .normal(position: 0.625))
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.latestNotice == nil)
    }

    @Test("쓰기 실패 같은 실패는 안전 복귀하고 알린다", arguments: [
        DirectTurnOffReason.reapplyLimit, .headroomMismatch, .writeFailed("가짜"),
        .readbackMismatch(key: "level", wrote: 720, read: 700),
    ])
    func failures(reason: DirectTurnOffReason) async {
        let h = await boosting()
        h.engine.onEvent?(.turnedOff(reason))
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.engineFailed))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("자동 밝기가 켜져 엔진이 껐다")
    func autoBrightnessOff() async {
        let h = await boosting()
        h.engine.onEvent?(.turnedOff(.autoBrightnessOn))
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))
        #expect(h.controller.autoBrightnessOn)
    }

    @Test("HDR 때문에 물러났다가 다시 올라온다")
    func hdr() async {
        let h = await boosting()
        h.engine.onEvent?(.backedOffForHDR)
        #expect(h.controller.engineStatus == .yieldedToHDR)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: true))
        h.engine.onEvent?(.resumedAfterHDR)
        #expect(h.controller.engineStatus == .boosting)
    }

    @Test("사건이 없는 엔진 알림은 기록만 한다", arguments: [
        DirectEngineEvent.osCapLimited(capNits: 1000), .overwritten(level: nil, cap: nil), .reapplied(countInWindow: 2),
        .autoBrightnessActive, .resetUnverified(level: nil, cap: nil), .presetSwitched(to: .sdr), .presetSwitchUnconfirmed(target: .xdr),
    ])
    func logOnly(event: DirectEngineEvent) async {
        let h = await boosting()
        let applied = h.engine.applied.count
        h.engine.onEvent?(event)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.applied.count == applied)
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("apply 오류 줄마다 컨트롤러가 처리한다", arguments: [
        (BoostEngineError.targetOutOfRange(2000), BrightnessNotice.engineFailed),
        (.systemFailure(reason: "가짜"), .engineFailed),
        (.unavailable(.autoBrightnessOn), .autoBrightnessOn),
        (.unavailable(.capUnreadable), .engineUnavailable),
    ])
    func applyErrors(error: BoostEngineError, notice: BrightnessNotice) async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.applyError = error
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(notice))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("R1: apply가 unsupportedPreset을 던지면 일반 1.0으로 돌아가고 알림이 뜬다. 엔진은 사용 가능한 채라 다음에 받아 주면 바로 부스트된다")
    func unsupportedPresetThenRecovers() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.applyError = .unavailable(.unsupportedPreset)
        #expect(h.press(.up) == .swallow)
        h.flush()
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.unsupportedPreset))
        #expect(h.controller.engineAvailable)
        #expect(h.controller.engineStatus == .ready)
        #expect(h.engine.count(.reset) == 1)

        // 프리셋이 XDR로 돌아왔다고 본다: 다시 probe하지 않아도 위 키로 바로 부스트된다.
        let probes = h.engine.count(.probe)
        h.engine.applyError = nil
        #expect(h.press(.up) == .swallow)
        h.flush()
        if case .boosting = h.controller.state {} else { Issue.record("부스트로 가야 한다: \(h.controller.state)") }
        #expect(h.engine.count(.probe) == probes)
        #expect(!h.engine.applied.isEmpty)
    }

    @Test("R1: unsupportedPreset 알림은 위 키를 0.5초 간격으로 세 번 눌러도 한 번만 띄운다 (blockerNoticeInterval)")
    func unsupportedPresetNoticeShownOnceWhileKeyRepeats() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.applyError = .unavailable(.unsupportedPreset)
        for _ in 0..<3 {
            #expect(h.press(.up) == .swallow)
            h.flush()
            #expect(h.controller.latestNotice == .brightness(.unsupportedPreset))
            h.advance(.milliseconds(500))
        }
        // 알림 아이콘은 처음 띄운 때(0초)부터 3초 동안만 깜빡인다. 반복 알림이 시계를 다시 맞췄다면 이때 아직 켜져 있다.
        h.advance(.milliseconds(1500))
        #expect(!h.controller.isNoticeFlashing)
        #expect(h.engine.count(.reset) == 3)  // 알림만 거르고 엔진은 늘 되돌린다(P5)
    }

    @Test("엔진을 쓸 수 없다는 오류의 이유가 메뉴에 보인다")
    func unavailableReasonShown() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.engine.applyError = .unavailable(.capUnreadable)
        _ = h.press(.up)
        h.flush()
        #expect(!h.controller.engineAvailable)
        #expect(h.controller.engineStatus == .unavailable(.capUnreadable))
    }

    @Test("apply 안에서 온 onEvent는 줄에 들어가고, 배열이 끝난 뒤 처리된다")
    func reentrantEventIsQueued() async {
        let h = Harness(slider: 1.0)
        await h.start()
        var stateInsideApply: BrightnessState?
        var queuedInsideApply = 0
        h.engine.onApply = { [h] _ in
            h.engine.onEvent?(.turnedOff(.writeFailed("apply 안에서")))
            stateInsideApply = h.controller.state
            queuedInsideApply = h.controller.eventQueue.count
        }
        #expect(h.press(.up) == .swallow)
        h.flush()
        // apply 안에서는 아직 처리되지 않았다
        #expect(stateInsideApply == .boosting(position: 1.0625, hdrYielding: false))
        #expect(queuedInsideApply == 1)
        // 배열이 끝난 뒤 처리되었다
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.engineFailed))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("기다리다 부른 apply 안에서 온 onEvent도 줄에 들어간다")
    func reentrantEventDuringDeferredApply() async {
        let h = Harness(slider: 0.5)
        await h.start()
        var stateInsideApply: BrightnessState?
        h.engine.onApply = { [h] _ in
            h.engine.onEvent?(.turnedOff(.writeFailed("apply 안에서")))
            stateInsideApply = h.controller.state
        }
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(300))
        #expect(stateInsideApply == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("옛 엔진의 사건은 무시한다")
    func ignoresRetiredEngine() async {
        let h = await boosting()
        let old = h.engine
        h.controller.setNativeMaxNits(700)
        await h.settle()
        old.onEvent?(.turnedOff(.writeFailed("옛 엔진")))
        #expect(h.controller.latestNotice == nil)
        #expect(h.controller.state == .normal(position: 1.0))
    }
}
