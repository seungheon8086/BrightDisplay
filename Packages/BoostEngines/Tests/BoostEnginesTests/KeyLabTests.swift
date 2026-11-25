import Foundation
import LabSupport
import SystemBridge
import Testing
@testable import key_lab

// key-lab 시험 (R6 B). 가짜 탭으로 시험한다. 실제 키 입력은 건드리지 않는다.

@MainActor
final class FakeKeyTap: KeyTapControlling {
    var onStatusChange: (@MainActor (BrightnessKeyTapStatus) -> Void)?
    var onDiagnostic: (@MainActor (BrightnessKeyDiagnostic) -> Void)?
    var startResult: BrightnessKeyTapStatus = .running
    private(set) var handler: (@MainActor (BrightnessKeyEvent) -> KeyDisposition)?
    private(set) var stopCount = 0

    func start(handler: @escaping @MainActor (BrightnessKeyEvent) -> KeyDisposition) -> BrightnessKeyTapStatus {
        self.handler = handler
        return startResult
    }

    func stop() { stopCount += 1 }

    func press(_ direction: BrightnessKeyDirection, modifiers: BrightnessKeyModifiers = []) -> KeyDisposition? {
        handler?(BrightnessKeyEvent(direction: direction, isRepeat: false, modifiers: modifiers, timestamp: .now))
    }
}

@MainActor
final class FakeKeyLabSink: KeyLabSink {
    private(set) var rows: [KeyLabRow] = []
    var failing = false
    struct WriteFailure: Error {}
    func append(_ row: KeyLabRow) throws {
        if failing { throw WriteFailure() }
        rows.append(row)
    }
}

/// 예약한 일을 모아 두고 테스트가 `fireAll`로 부른다.
@MainActor
final class FakeLabScheduler {
    private var works: [(id: Int, delay: Duration, action: @MainActor () -> Void)] = []
    private var nextID = 0
    var pending: [Duration] { works.map(\.delay) }

    func schedule(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) {
        let id = nextID
        nextID += 1
        works.append((id, delay, action))
        return { [unowned self] in works.removeAll { $0.id == id } }
    }

    func fireAll() {
        let current = works
        works = []
        current.forEach { $0.action() }
    }
}

@MainActor
final class KeyLabRig {
    let tap = FakeKeyTap()
    let sink = FakeKeyLabSink()
    let scheduler = FakeLabScheduler()
    var slider: Float? = 0.5
    private(set) var exits: [Int32] = []
    var session: KeyLabSession!

    init(swallow: SwallowMode = .none) {
        let scheduler = scheduler
        session = KeyLabSession(
            tap: tap, swallow: swallow, sink: sink, readSlider: { [unowned self] in slider },
            schedule: { scheduler.schedule($0, $1) }, wallClock: { Date(timeIntervalSince1970: 0) },
            say: { _ in }, sayError: { _ in }, onExit: { [unowned self] in exits.append($0) }
        )
    }

    var kinds: [String] { sink.rows.map(\.kind.rawValue) }
}

func rawRecord(
    source: BrightnessKeyRawRecord.Source = .systemDefined, keyType: Int = 2, isDown: Bool = true,
    isRepeat: Bool = false, modifiers: BrightnessKeyModifiers = [], data1: Int? = 0x20A00,
    disposition: KeyDisposition = .pass, handlerDuration: Duration? = .microseconds(42)
) -> BrightnessKeyRawRecord {
    BrightnessKeyRawRecord(
        source: source, keyType: keyType, isDown: isDown, isRepeat: isRepeat, modifiers: modifiers, data1: data1,
        eventTimestampNanoseconds: 123, receivedAt: .now, disposition: disposition, handlerDuration: handlerDuration
    )
}

@Suite("key-lab 시작 인자")
struct KeyLabParseTests {
    @Test("13. 기본은 넘김, --swallow 값, --out, 도움말")
    func parsesArguments() {
        #expect(KeyLabInvocation.parse([]) == .success(.run(KeyLabOptions())))
        for mode in SwallowMode.allCases {
            #expect(KeyLabInvocation.parse(["--swallow", mode.rawValue]) == .success(.run(KeyLabOptions(swallow: mode))))
        }
        #expect(KeyLabInvocation.parse(["--out", "/tmp/k", "--swallow", "up"])
            == .success(.run(KeyLabOptions(swallow: .up, outputFolder: "/tmp/k"))))
        #expect(KeyLabInvocation.parse(["--help"]) == .success(.help))
    }

    @Test("13. 잘못된 인자는 거부한다(종료 코드 64)")
    func rejectsBadArguments() {
        for arguments in [["--swallow"], ["--swallow", "left"], ["--swallow", "up", "--swallow", "down"], ["--x"], ["--out"]] {
            guard case .failure = KeyLabInvocation.parse(arguments) else {
                Issue.record("거부해야 한다: \(arguments)")
                continue
            }
        }
        #expect(LabExitCode.usage == 64)
    }

    @Test("삼킴 모드는 방향만 본다")
    func swallowModes() {
        #expect(!SwallowMode.none.swallows(.up) && !SwallowMode.none.swallows(.down))
        #expect(SwallowMode.up.swallows(.up) && !SwallowMode.up.swallows(.down))
        #expect(!SwallowMode.down.swallows(.up) && SwallowMode.down.swallows(.down))
        #expect(SwallowMode.all.swallows(.up) && SwallowMode.all.swallows(.down))
    }
}

@Suite("key-lab 기록 줄")
struct KeyLabRowTests {
    @Test("14. 열 순서와 key 줄")
    func keyRow() {
        let formatter = TimestampFormatter(timeZone: TimeZone(identifier: "Asia/Seoul")!)
        let row = KeyLabRow(
            time: Date(timeIntervalSince1970: 0), kind: .key,
            record: rawRecord(isRepeat: true, modifiers: [.option, .shift], disposition: .swallow), slider: 0.9375
        )
        #expect(KeyLabRow.columns == [
            "time", "event_ts_ns", "kind", "source", "key_type", "state", "repeat", "modifiers", "data1", "decision",
            "handler_us", "slider", "detail",
        ])
        #expect(row.line(formatter: formatter)
            == "1970-01-01T09:00:00.000+09:00,123,key,system_defined,2,down,1,opt+shift,0x20a00,swallow,42,0.9375,")
    }

    @Test("14. 사건 없는 줄은 값 열이 빈 칸이다")
    func plainRow() {
        let formatter = TimestampFormatter(timeZone: TimeZone(identifier: "Asia/Seoul")!)
        let row = KeyLabRow(time: Date(timeIntervalSince1970: 0), kind: .slowHandler, handlerDuration: .milliseconds(60))
        #expect(row.line(formatter: formatter) == "1970-01-01T09:00:00.000+09:00,,slow_handler,,,,,,,,60000,,")
    }

    @Test("14. 밝기·조명 키와 키 코드 144·145만 기록한다")
    func recordableKeys() {
        for keyType in [2, 3, 21, 22, 23] { #expect(KeyLabRow.isRecordable(rawRecord(keyType: keyType))) }
        for keyType in [0, 1, 16, 144] { #expect(!KeyLabRow.isRecordable(rawRecord(keyType: keyType))) }
        #expect(KeyLabRow.isRecordable(rawRecord(source: .keyDown, keyType: 144, data1: nil)))
        #expect(KeyLabRow.isRecordable(rawRecord(source: .keyUp, keyType: 145, data1: nil)))
        for keyCode in [0, 2, 122, 120] {  // A, D, F1, F2
            #expect(!KeyLabRow.isRecordable(rawRecord(source: .keyDown, keyType: keyCode, data1: nil)))
        }
    }

    @Test("수식키 글")
    func modifierText() {
        #expect(KeyLabRow.modifierText([]) == "")
        #expect(KeyLabRow.modifierText([.function, .command, .shift, .option, .control]) == "ctrl+opt+shift+cmd+fn")
    }
}

@Suite("key-lab 세션")
@MainActor
struct KeyLabSessionTests {
    @Test("기본(none)은 모두 넘기고, up 모드는 위만 삼킨다")
    func decisions() {
        let pass = KeyLabRig()
        #expect(pass.session.start(pid: 1, outputPath: "/tmp/x"))
        #expect(pass.tap.press(.up) == .pass)
        #expect(pass.tap.press(.down) == .pass)

        let up = KeyLabRig(swallow: .up)
        up.session.start(pid: 1, outputPath: "/tmp/x")
        #expect(up.tap.press(.up, modifiers: [.option, .shift]) == .swallow)
        #expect(up.tap.press(.down) == .pass)
    }

    @Test("진단 알림을 줄로 쓰고, 다른 키는 쓰지 않는다")
    func diagnosticsBecomeRows() {
        let rig = KeyLabRig()
        rig.session.start(pid: 1, outputPath: "/tmp/x")
        rig.tap.onDiagnostic?(.raw(rawRecord()))
        rig.tap.onDiagnostic?(.raw(rawRecord(keyType: 0)))  // 소리: 안 씀
        rig.tap.onDiagnostic?(.tapTurnedOff(.timeout))
        rig.tap.onDiagnostic?(.tapReenabled(.timeout))
        rig.tap.onDiagnostic?(.slowHandler(.milliseconds(70)))
        #expect(rig.kinds == ["start", "key", "tap_disabled", "tap_reenabled", "slow_handler"])
        #expect(rig.sink.rows[1].slider == 0.5)
        #expect(rig.sink.rows[2].detail == "timeout")
    }

    @Test("권한이 없거나 탭을 못 만들면 기록하고 종료 코드 1")
    func startFailure() {
        for status in [BrightnessKeyTapStatus.permissionDenied, .tapCreationFailed] {
            let rig = KeyLabRig()
            rig.tap.startResult = status
            #expect(!rig.session.start(pid: 1, outputPath: "/tmp/x"))
            #expect(rig.exits == [LabExitCode.failure])
            #expect(rig.kinds == ["start", "error"])
            #expect(rig.scheduler.pending.isEmpty)
        }
    }

    @Test("탭이 스스로 내려가면 기록하고 종료 코드 1")
    func disabledTerminates() {
        let rig = KeyLabRig(swallow: .all)
        rig.session.start(pid: 1, outputPath: "/tmp/x")
        rig.tap.onStatusChange?(.disabled(.permissionRevoked))
        #expect(rig.kinds == ["start", "status", "error"])
        #expect(rig.sink.rows[1].detail == "disabled(permission_revoked)")
        #expect(rig.exits == [LabExitCode.failure])
        #expect(rig.tap.stopCount == 1)
        // 종료 뒤에는 넘긴다.
        #expect(rig.tap.press(.up) == .pass)
    }

    @Test("자동 종료는 키와 명령마다 늦춰지고, 시간이 되면 종료 코드 2")
    func autoExit() {
        let rig = KeyLabRig()
        rig.session.start(pid: 1, outputPath: "/tmp/x")
        #expect(rig.scheduler.pending == [KeyLabSession.autoExit])
        _ = rig.tap.press(.up)
        rig.session.handle(line: "")
        #expect(rig.scheduler.pending.count == 1)
        rig.scheduler.fireAll()
        #expect(rig.exits == [LabExitCode.timeout])
        #expect(rig.kinds.last == "timeout")
        #expect(rig.tap.stopCount == 1)
    }

    @Test("note와 quit, 종료는 한 번만")
    func commands() {
        let rig = KeyLabRig()
        rig.session.start(pid: 1, outputPath: "/tmp/x")
        rig.session.handle(line: "note up-blocked")
        rig.session.handle(line: "hello")  // 모르는 명령: 줄 없음
        rig.session.handle(line: "quit")
        rig.session.terminate(.hotkey)
        #expect(rig.kinds == ["start", "note", "quit"])
        #expect(rig.sink.rows[1].detail == "up-blocked")
        #expect(rig.exits == [LabExitCode.normal])
        #expect(rig.scheduler.pending.isEmpty)
    }

    @Test("기록이 실패하면 탭을 내리고 종료 코드 1")
    func logFailure() {
        let rig = KeyLabRig()
        rig.session.start(pid: 1, outputPath: "/tmp/x")
        rig.sink.failing = true
        rig.tap.onDiagnostic?(.raw(rawRecord()))
        #expect(rig.exits == [LabExitCode.failure])
        #expect(rig.tap.stopCount == 1)
    }
}
