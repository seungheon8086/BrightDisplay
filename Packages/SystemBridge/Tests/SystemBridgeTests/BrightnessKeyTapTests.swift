import CoreGraphics
import Testing
@testable import SystemBridge

// 밝기 키 탭 시험 (R6 B). 실제 탭 없이 가짜 시스템으로 시험한다. 번호는 Issue "테스트" 목록이다.

@MainActor
final class FakeTapHandle: EventTapHandle {
    private(set) var enableCalls: [Bool] = []
    private(set) var invalidateCount = 0
    func setEnabled(_ enabled: Bool) { enableCalls.append(enabled) }
    func invalidate() { invalidateCount += 1 }
}

@MainActor
final class FakeEventTapSystem: EventTapSystem {
    var trusted = true
    var failCreate = false
    private(set) var requestCount = 0
    private(set) var handles: [FakeTapHandle] = []
    private(set) var includeKeyEvents: [Bool] = []

    func isTrusted() -> Bool { trusted }
    func requestTrust() { requestCount += 1 }
    func createTap(includeKeyEvents: Bool, process: @escaping @MainActor (TapInput) -> Bool) -> (any EventTapHandle)? {
        self.includeKeyEvents.append(includeKeyEvents)
        guard !failCreate else { return nil }
        let handle = FakeTapHandle()
        handles.append(handle)
        return handle
    }
}

/// 권한 확인 타이머 대신. 테스트가 `fire()`로 직접 부른다.
@MainActor
final class FakePermissionTimer {
    private(set) var action: (@MainActor () -> Void)?
    private(set) var cancelCount = 0
    func schedule(_ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) {
        self.action = action
        return { [unowned self] in
            cancelCount += 1
            self.action = nil
        }
    }
    func fire() { action?() }
}

/// 시스템 정의 사건 `data1`을 만든다(널리 알려진 배치).
func auxData1(keyType: Int, down: Bool, repeating: Bool = false) -> Int {
    (keyType << 16) | ((down ? 0xA : 0xB) << 8) | (repeating ? 1 : 0)
}

func auxInput(keyType: Int, down: Bool, repeating: Bool = false, flags: CGEventFlags = [], subtype: Int16 = 8) -> TapInput {
    .systemDefined(subtype: subtype, data1: auxData1(keyType: keyType, down: down, repeating: repeating),
                   flags: flags.rawValue, timestampNanoseconds: 1)
}

let upKey = 2
let downKey = 3

@MainActor
final class TapRig {
    let system = FakeEventTapSystem()
    let timer = FakePermissionTimer()
    let clock = ManualClock()
    let tap: BrightnessKeyTap
    private(set) var statuses: [BrightnessKeyTapStatus] = []
    private(set) var diagnostics: [BrightnessKeyDiagnostic] = []
    private(set) var events: [BrightnessKeyEvent] = []
    var decide: (BrightnessKeyEvent) -> KeyDisposition = { _ in .pass }

    init(observeKeyCodeEvents: Bool = false) {
        let clock = clock
        let timer = timer
        tap = BrightnessKeyTap(
            system: system, observeKeyCodeEvents: observeKeyCodeEvents, now: { clock.now },
            schedulePermissionCheck: { timer.schedule($0) }
        )
        tap.onStatusChange = { [unowned self] in statuses.append($0) }
        tap.onDiagnostic = { [unowned self] in diagnostics.append($0) }
    }

    @discardableResult
    func start() -> BrightnessKeyTapStatus {
        tap.start { [unowned self] event in
            events.append(event)
            return decide(event)
        }
    }

    var raws: [BrightnessKeyRawRecord] {
        diagnostics.compactMap { if case .raw(let record) = $0 { record } else { nil } }
    }
}

@Suite("밝기 키 사건 해석")
struct BrightnessKeyDecodingTests {
    @Test("1. data1에서 위·아래, 누름·뗌, 반복을 꺼낸다")
    func decodesData1() {
        #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: upKey, down: true))
            == AuxKeyData(keyType: 2, isDown: true, isRepeat: false))
        #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: downKey, down: false))
            == AuxKeyData(keyType: 3, isDown: false, isRepeat: false))
        #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: upKey, down: true, repeating: true))?.isRepeat == true)
        #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: upKey, down: true))?.direction == .up)
        #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: downKey, down: true))?.direction == .down)
        // 누름·뗌 값이 0xA·0xB가 아니면 해석하지 않는다.
        #expect(AuxKeyData(subtype: 8, data1: (2 << 16) | (0xC << 8)) == nil)
    }

    @Test("2. 밝기가 아닌 키 종류와 다른 하위 종류는 밝기 사건이 아니다")
    func otherKeysAreNotBrightness() {
        for keyType in [0, 1, 16, 21, 22, 23] {  // 소리 위·아래, 재생, 키보드 조명
            #expect(AuxKeyData(subtype: 8, data1: auxData1(keyType: keyType, down: true))?.direction == nil)
        }
        for subtype: Int16 in [0, 1, 7, 10] {  // 기본, 전원 키, 보조 마우스 버튼, 꺼내기
            #expect(AuxKeyData(subtype: subtype, data1: auxData1(keyType: upKey, down: true)) == nil)
        }
    }

    @Test("3. Option+Shift만 isFine이다")
    func fineOnlyWithOptionShift() {
        func event(_ flags: CGEventFlags) -> BrightnessKeyEvent {
            BrightnessKeyEvent(direction: .up, isRepeat: false, modifiers: BrightnessKeyModifiers(eventFlags: flags.rawValue),
                               timestamp: .now)
        }
        #expect(event([.maskAlternate, .maskShift]).isFine)
        #expect(event([.maskAlternate, .maskShift, .maskSecondaryFn]).isFine)  // fn은 세지 않는다
        #expect(!event([]).isFine)
        #expect(!event([.maskAlternate]).isFine)
        #expect(!event([.maskShift]).isFine)
        #expect(!event([.maskAlternate, .maskShift, .maskCommand]).isFine)
        #expect(!event([.maskAlternate, .maskShift, .maskControl]).isFine)
    }

    @Test("CGEventFlags에서 수식키를 꺼낸다")
    func modifiersFromFlags() {
        let flags: CGEventFlags = [.maskAlternate, .maskShift, .maskControl, .maskCommand, .maskSecondaryFn]
        #expect(BrightnessKeyModifiers(eventFlags: flags.rawValue) == [.option, .shift, .control, .command, .function])
        #expect(BrightnessKeyModifiers(eventFlags: CGEventFlags.maskAlphaShift.rawValue) == [])
    }
}

@Suite("밝기 키 삼킴 결정")
@MainActor
struct BrightnessKeyDispositionTests {
    @Test("4. 처리 함수가 swallow면 버리고, pass면 넘긴다")
    func handlerDecides() {
        let rig = TapRig()
        rig.decide = { $0.direction == .up ? .swallow : .pass }
        rig.start()
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)) == false)
        #expect(rig.tap.process(auxInput(keyType: downKey, down: true)) == true)
        #expect(rig.events.map(\.direction) == [.up, .down])
        #expect(rig.events.allSatisfy { !$0.isRepeat })
    }

    @Test("처리 함수는 반복과 수식키, 시각을 받는다")
    func handlerReceivesDetails() {
        let rig = TapRig()
        rig.start()
        rig.tap.process(auxInput(keyType: upKey, down: true, repeating: true, flags: [.maskAlternate, .maskShift]))
        #expect(rig.events.count == 1)
        #expect(rig.events[0].isRepeat)
        #expect(rig.events[0].isFine)
        #expect(rig.events[0].timestamp == rig.clock.now)
    }

    @Test("5. 처리 함수가 없으면(시작 전, 멈춘 뒤) 늘 넘긴다")
    func noHandlerPasses() {
        let rig = TapRig()
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)))
        rig.decide = { _ in .swallow }
        rig.start()
        rig.tap.stop()
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)))
        #expect(rig.events.isEmpty)
    }

    @Test("6. 삼킨 누름의 뗌은 삼키고, 넘긴 누름의 뗌은 넘긴다. 짝 없는 뗌은 넘긴다")
    func releaseFollowsPress() {
        let rig = TapRig()
        rig.decide = { $0.direction == .up ? .swallow : .pass }
        rig.start()
        #expect(rig.tap.process(auxInput(keyType: downKey, down: false)) == true)  // 짝 없음
        rig.tap.process(auxInput(keyType: upKey, down: true))
        rig.tap.process(auxInput(keyType: downKey, down: true))
        #expect(rig.tap.process(auxInput(keyType: upKey, down: false)) == false)
        #expect(rig.tap.process(auxInput(keyType: downKey, down: false)) == true)
        // 뗌은 처리 함수에 보내지 않는다.
        #expect(rig.events.count == 2)
        // 한 번 쓴 짝은 지운다. 다음 뗌은 짝이 없다.
        #expect(rig.tap.process(auxInput(keyType: upKey, down: false)) == true)
    }

    // 뗌 규칙(#60): 한 번 누름 안에서 넘긴 누름이 하나라도 있으면 뗌을 넘기고, 모두 삼켰을 때만 삼킨다.
    // 아래 도우미는 방향의 누름 → 반복들 → 뗌을 차례로 보내고 (누름들의 반환, 뗌의 반환)을 돌려준다.

    /// `answers`는 누름(첫 누름, 반복들) 하나하나에 처리 함수가 줄 결정이다. 뗌은 처리 함수를 부르지 않는다.
    private func press(
        _ rig: TapRig, keyType: Int, _ answers: [KeyDisposition]
    ) -> (presses: [Bool], release: Bool) {
        var remaining = answers
        let before = rig.decide
        rig.decide = { _ in remaining.removeFirst() }
        defer { rig.decide = before }
        var passes: [Bool] = []
        for index in answers.indices {
            passes.append(rig.tap.process(auxInput(keyType: keyType, down: true, repeating: index > 0)))
        }
        return (passes, rig.tap.process(auxInput(keyType: keyType, down: false)))
    }

    @Test("넘김 → 삼킴 반복 → 뗌은 넘긴다 (누른 채 100%를 넘는 위 키, #60)")
    func passThenSwallowedRepeatsReleasePasses() {
        let rig = TapRig()
        rig.start()
        let result = press(rig, keyType: upKey, [.pass, .swallow, .swallow])
        #expect(result.presses == [true, false, false])
        #expect(result.release == true)
        #expect(rig.raws.last?.disposition == .pass)
    }

    @Test("삼킴 → 넘김 반복 → 뗌은 넘긴다 (누른 채 100% 아래로 가는 아래 키)")
    func swallowThenPassedRepeatReleasePasses() {
        let rig = TapRig()
        rig.start()
        let result = press(rig, keyType: downKey, [.swallow, .swallow, .pass, .pass])
        #expect(result.presses == [false, false, true, true])
        #expect(result.release == true)
    }

    @Test("모두 삼키면 뗌도 삼킨다 (부스트 안에서만 누름)")
    func allSwallowedReleaseSwallowed() {
        let rig = TapRig()
        rig.start()
        let result = press(rig, keyType: upKey, [.swallow, .swallow, .swallow])
        #expect(result.presses == [false, false, false])
        #expect(result.release == false)
        #expect(rig.raws.last?.disposition == .swallow)
    }

    @Test("모두 넘기면 뗌도 넘긴다 (일반 구간에서만 누름)")
    func allPassedReleasePasses() {
        let rig = TapRig()
        rig.start()
        let result = press(rig, keyType: upKey, [.pass, .pass, .pass])
        #expect(result.presses == [true, true, true])
        #expect(result.release == true)
    }

    @Test("위·아래가 섞여도 방향마다 따로 센다")
    func directionsAreCountedSeparately() {
        let rig = TapRig()
        rig.start()
        // 위: 넘김 → 삼킴(뗌 넘김). 아래: 모두 삼킴(뗌 삼킴). 두 키를 겹쳐 누른다.
        func decide(_ disposition: KeyDisposition) { rig.decide = { _ in disposition } }
        decide(.pass)
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)))
        decide(.swallow)
        #expect(!rig.tap.process(auxInput(keyType: downKey, down: true)))
        #expect(!rig.tap.process(auxInput(keyType: upKey, down: true, repeating: true)))
        #expect(!rig.tap.process(auxInput(keyType: downKey, down: true, repeating: true)))
        #expect(rig.tap.process(auxInput(keyType: upKey, down: false)))
        #expect(!rig.tap.process(auxInput(keyType: downKey, down: false)))
    }

    @Test("뗌을 놓친 채 새 누름이 오면 앞의 누름은 이어 세지 않는다")
    func newPressStartsFresh() {
        let rig = TapRig()
        rig.start()
        // 앞의 누름은 넘겼는데 뗌이 오지 않았다.
        _ = rig.tap.process(auxInput(keyType: upKey, down: true))
        // 반복이 아닌 새 누름을 삼키면 그 누름의 뗌은 삼킨다.
        rig.decide = { _ in .swallow }
        #expect(!rig.tap.process(auxInput(keyType: upKey, down: true)))
        #expect(!rig.tap.process(auxInput(keyType: upKey, down: false)))
    }

    @Test("뗌 뒤의 새 누름도 처음부터 센다")
    func countResetsAfterRelease() {
        let rig = TapRig()
        rig.start()
        #expect(press(rig, keyType: upKey, [.pass, .swallow]).release == true)
        #expect(press(rig, keyType: upKey, [.swallow, .swallow]).release == false)
    }

    @Test("stop() 뒤에는 세던 누름을 버린다. 다시 시작한 뒤의 뗌은 짝이 없어 넘긴다")
    func stopClearsPressTracking() {
        let rig = TapRig()
        rig.decide = { _ in .swallow }
        rig.start()
        _ = rig.tap.process(auxInput(keyType: upKey, down: true))
        rig.tap.stop()
        rig.start()
        #expect(rig.tap.process(auxInput(keyType: upKey, down: false)))
    }

    @Test("7. 밝기와 상관없는 사건은 처리 함수를 부르지 않고 넘긴다")
    func unrelatedEventsPass() {
        let rig = TapRig()
        rig.decide = { _ in .swallow }
        rig.start()
        #expect(rig.tap.process(auxInput(keyType: 0, down: true)))  // 소리 위
        #expect(rig.tap.process(auxInput(keyType: 21, down: true)))  // 키보드 조명
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true, subtype: 7)))  // 보조 마우스 버튼
        #expect(rig.tap.process(.other))
        #expect(rig.tap.process(.keyboard(keyCode: 144, isDown: true, isRepeat: false, flags: 0, timestampNanoseconds: 1)))
        #expect(rig.events.isEmpty)
    }

    @Test("느린 처리 함수를 알린다")
    func slowHandlerReported() {
        let rig = TapRig()
        rig.decide = { [unowned rig] _ in
            rig.clock.advance(.milliseconds(80))
            return .pass
        }
        rig.start()
        rig.tap.process(auxInput(keyType: upKey, down: true))
        #expect(rig.diagnostics.contains(.slowHandler(.milliseconds(80))))
        #expect(rig.raws.first?.handlerDuration == .milliseconds(80))
    }
}

@Suite("밝기 키 진단 기록")
@MainActor
struct BrightnessKeyRawTests {
    @Test("밝기 키와 키보드 조명 키만 원값을 남긴다")
    func rawOnlyForBrightnessAndIllumination() {
        let rig = TapRig()
        rig.decide = { _ in .swallow }
        rig.start()
        rig.tap.process(auxInput(keyType: upKey, down: true, flags: [.maskAlternate]))
        rig.tap.process(auxInput(keyType: upKey, down: false))
        rig.tap.process(auxInput(keyType: 22, down: true))  // 조명 아래
        rig.tap.process(auxInput(keyType: 0, down: true))  // 소리: 기록 안 함
        let raws = rig.raws
        #expect(raws.count == 3)
        #expect(raws[0].keyType == 2 && raws[0].isDown && raws[0].disposition == .swallow)
        #expect(raws[0].modifiers == [.option])
        #expect(raws[0].data1 == auxData1(keyType: upKey, down: true))
        #expect(raws[1].keyType == 2 && !raws[1].isDown && raws[1].disposition == .swallow && raws[1].handlerDuration == nil)
        #expect(raws[2].keyType == 22 && raws[2].disposition == .pass)
    }

    @Test("키 코드 사건은 진단 옵션을 켰을 때 144·145만 남긴다")
    func keyCodesOnlyWhenObserving() {
        func keyInput(_ code: Int64) -> TapInput {
            .keyboard(keyCode: code, isDown: true, isRepeat: false, flags: 0, timestampNanoseconds: 7)
        }
        let off = TapRig()
        off.start()
        off.tap.process(keyInput(144))
        #expect(off.raws.isEmpty)
        #expect(off.system.includeKeyEvents == [false])

        let on = TapRig(observeKeyCodeEvents: true)
        on.start()
        on.tap.process(keyInput(144))
        on.tap.process(keyInput(145))
        on.tap.process(keyInput(0))  // A 키: 기록 안 함
        on.tap.process(keyInput(122))  // F1: 기록 안 함
        #expect(on.raws.map(\.keyType) == [144, 145])
        #expect(on.raws.allSatisfy { $0.source == .keyDown && $0.data1 == nil && $0.eventTimestampNanoseconds == 7 })
        #expect(on.system.includeKeyEvents == [true])
        #expect(on.events.isEmpty)
    }
}

@Suite("밝기 키 탭 실패 경로")
@MainActor
struct BrightnessKeyTapFailureTests {
    @Test("8. 권한이 없으면 요청을 한 번 하고 permissionDenied를 돌려준다")
    func permissionDenied() {
        let rig = TapRig()
        rig.system.trusted = false
        #expect(rig.start() == .permissionDenied)
        #expect(rig.system.requestCount == 1)
        #expect(rig.system.handles.isEmpty)
        #expect(rig.timer.action == nil)
        // 처리 함수를 붙잡지 않는다.
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)))
        #expect(rig.events.isEmpty)
        // 허용 뒤 다시 부르면 시작한다.
        rig.system.trusted = true
        #expect(rig.start() == .running)
        #expect(rig.statuses == [.permissionDenied, .running])
    }

    @Test("9. 탭 만들기가 실패하면 tapCreationFailed")
    func tapCreationFailed() {
        let rig = TapRig()
        rig.system.failCreate = true
        #expect(rig.start() == .tapCreationFailed)
        #expect(rig.tap.status == .tapCreationFailed)
        #expect(rig.timer.action == nil)
    }

    @Test("10. 꺼짐은 10초 안에 3번까지 다시 켜고, 4번째에 탭을 내린다")
    func reenableLimit() {
        let rig = TapRig()
        rig.start()
        let handle = rig.system.handles[0]
        for _ in 0..<3 {
            rig.clock.advance(.seconds(1))
            #expect(rig.tap.process(.tapTurnedOff(.timeout)))
        }
        #expect(handle.enableCalls == [true, true, true])
        #expect(rig.tap.status == .running)
        #expect(rig.diagnostics.filter { $0 == .tapReenabled(.timeout) }.count == 3)

        rig.clock.advance(.seconds(1))
        rig.tap.process(.tapTurnedOff(.timeout))
        #expect(rig.tap.status == .disabled(.tooManyTimeouts))
        #expect(handle.enableCalls.count == 3)
        #expect(handle.invalidateCount == 1)
        #expect(rig.timer.cancelCount == 1)
    }

    @Test("10. 10초가 지난 꺼짐은 세지 않는다. 사용자 입력 꺼짐은 따로 센다")
    func reenableWindowSlides() {
        let rig = TapRig()
        rig.start()
        for _ in 0..<6 {
            rig.tap.process(.tapTurnedOff(.timeout))
            rig.clock.advance(.seconds(4))  // 10초 안에는 늘 3번 이하
        }
        #expect(rig.tap.status == .running)
        for _ in 0..<3 { rig.tap.process(.tapTurnedOff(.userInput)) }
        #expect(rig.tap.status == .running)
        rig.tap.process(.tapTurnedOff(.userInput))
        #expect(rig.tap.status == .disabled(.tooManyUserInputDisables))
    }

    @Test("11. 돌고 있는 동안 권한이 빠지면 탭을 내린다")
    func permissionRevoked() {
        let rig = TapRig()
        rig.decide = { _ in .swallow }
        rig.start()
        rig.timer.fire()
        #expect(rig.tap.status == .running)
        rig.system.trusted = false
        rig.timer.fire()
        #expect(rig.tap.status == .disabled(.permissionRevoked))
        #expect(rig.system.handles[0].invalidateCount == 1)
        #expect(rig.tap.process(auxInput(keyType: upKey, down: true)))  // 내려간 뒤에는 넘긴다
    }

    @Test("내려간 뒤 start()를 다시 부르면 처음부터 시작한다")
    func restartAfterDisabled() {
        let rig = TapRig()
        rig.start()
        rig.system.trusted = false
        rig.timer.fire()
        rig.system.trusted = true
        #expect(rig.start() == .running)
        #expect(rig.system.handles.count == 2)
    }

    @Test("12. stop()은 언제 몇 번 불러도 안전하고, start()를 두 번 불러도 탭은 하나다")
    func stopAndStartAreIdempotent() {
        let rig = TapRig()
        rig.tap.stop()
        #expect(rig.tap.status == .stopped)
        #expect(rig.statuses.isEmpty)

        rig.start()
        rig.decide = { _ in .swallow }
        #expect(rig.start() == .running)
        #expect(rig.system.handles.count == 1)
        // 두 번째 start의 처리 함수로 바뀐다.
        #expect(!rig.tap.process(auxInput(keyType: upKey, down: true)))

        rig.tap.stop()
        rig.tap.stop()
        #expect(rig.system.handles[0].invalidateCount == 1)
        #expect(rig.tap.status == .stopped)
        #expect(rig.statuses == [.running, .stopped])
    }

    @Test("멈춘 뒤 온 꺼짐 사건은 무시한다")
    func turnOffAfterStopIgnored() {
        let rig = TapRig()
        rig.start()
        rig.tap.stop()
        rig.tap.process(.tapTurnedOff(.timeout))
        #expect(rig.system.handles[0].enableCalls.isEmpty)
        #expect(rig.tap.status == .stopped)
    }
}
