import Foundation
import LabSupport
import SystemBridge

/// key-lab이 쓰는 탭의 모양. 실제는 `BrightnessKeyTap`, 테스트는 가짜다.
@MainActor
protocol KeyTapControlling: AnyObject {
    var onStatusChange: (@MainActor (BrightnessKeyTapStatus) -> Void)? { get set }
    var onDiagnostic: (@MainActor (BrightnessKeyDiagnostic) -> Void)? { get set }
    @discardableResult
    func start(handler: @escaping @MainActor (BrightnessKeyEvent) -> KeyDisposition) -> BrightnessKeyTapStatus
    func stop()
}

extension BrightnessKeyTap: KeyTapControlling {}

/// events.csv에 줄을 쓰는 곳
@MainActor
protocol KeyLabSink: AnyObject {
    func append(_ row: KeyLabRow) throws
}

/// key-lab 한 번의 실행 (R6 B)
///
/// - 탭을 시작하고, 밝기 키마다 `--swallow` 모드로 넘김·삼킴을 정한다.
/// - SystemBridge의 진단 알림을 events.csv 줄로 바꾼다. 밝기·키보드 조명 키 말고는 쓰지 않는다.
/// - 안전: 마지막 키·명령 뒤 120초 자동 종료, ⌃⌥⌘B, 신호, EOF, 탭이 스스로 내려감 → 모두 `terminate`로 와서 탭을 내리고 끝낸다.
@MainActor
final class KeyLabSession {
    nonisolated static let autoExit: Duration = .seconds(120)

    enum ExitReason: Equatable {
        case quit
        case eof
        case timeout
        case hotkey
        case signal(Int32)
        case logFailure(String)
        /// 탭이 `.running`이 되지 못했거나 스스로 내려갔다.
        case tap(BrightnessKeyTapStatus)

        var kind: KeyLabKind {
            switch self {
            case .quit, .eof: .quit
            case .timeout: .timeout
            case .hotkey: .hotkey
            case .signal: .signal
            case .logFailure, .tap: .error
            }
        }

        var detail: String {
            switch self {
            case .quit: "quit 명령"
            case .eof: "표준 입력 닫힘(EOF)"
            case .timeout: "마지막 키·명령 뒤 \(KeyLabSession.autoExit.components.seconds)초"
            case .hotkey: "⌃⌥⌘B"
            case .signal(let number): number == SIGINT ? "SIGINT" : number == SIGTERM ? "SIGTERM" : "신호 \(number)"
            case .logFailure(let message): "기록 실패(\(message))"
            case .tap(let status): "탭: \(KeyLabSession.statusText(status))"
            }
        }

        var code: Int32 {
            switch self {
            case .quit, .eof: LabExitCode.normal
            case .timeout: LabExitCode.timeout
            case .hotkey: LabExitCode.hotkey
            case .signal(let number): LabExitCode.signal(number)
            case .logFailure, .tap: LabExitCode.failure
            }
        }
    }

    private let tap: any KeyTapControlling
    private let swallow: SwallowMode
    private let sink: any KeyLabSink
    private let readSlider: @MainActor () -> Float?
    private let schedule: @MainActor (Duration, @escaping @MainActor () -> Void) -> (@MainActor () -> Void)
    private let wallClock: @MainActor () -> Date
    private let say: @MainActor (String) -> Void
    private let sayError: @MainActor (String) -> Void
    private let onExit: @MainActor (Int32) -> Void

    private var cancelAutoExit: (@MainActor () -> Void)?
    private(set) var isFinished = false

    init(
        tap: any KeyTapControlling, swallow: SwallowMode, sink: any KeyLabSink,
        readSlider: @escaping @MainActor () -> Float?,
        schedule: @escaping @MainActor (Duration, @escaping @MainActor () -> Void) -> (@MainActor () -> Void),
        wallClock: @escaping @MainActor () -> Date = { Date() },
        say: @escaping @MainActor (String) -> Void, sayError: @escaping @MainActor (String) -> Void,
        onExit: @escaping @MainActor (Int32) -> Void
    ) {
        self.tap = tap
        self.swallow = swallow
        self.sink = sink
        self.readSlider = readSlider
        self.schedule = schedule
        self.wallClock = wallClock
        self.say = say
        self.sayError = sayError
        self.onExit = onExit
    }

    /// 탭을 시작한다. `.running`이 아니면 기록하고 종료한 뒤 false
    @discardableResult
    func start(pid: Int32, outputPath: String) -> Bool {
        record(KeyLabRow(time: wallClock(), kind: .start, detail: "pid=\(pid) swallow=\(swallow.rawValue) out=\(outputPath)"))
        guard !isFinished else { return false }
        tap.onDiagnostic = { [weak self] in self?.handle(diagnostic: $0) }
        tap.onStatusChange = { [weak self] in self?.handle(status: $0) }
        let status = tap.start { [weak self] event in
            self?.decide(event) ?? .pass
        }
        guard status == .running else {
            if status == .permissionDenied {
                sayError("손쉬운 사용 권한이 없다. 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 이 터미널 앱을 켠 뒤 다시 실행한다.")
            }
            terminate(.tap(status))
            return false
        }
        say("""
            key-lab 시작. 기록: \(outputPath)
            삼킴: \(swallow.rawValue)
            명령: note <글> (관찰 메모), quit. Enter는 자동 종료를 늦춘다.
            안전: 마지막 키·명령 뒤 \(Self.autoExit.components.seconds)초에 자동 종료, ⌃⌥⌘B, Ctrl+C
            """)
        restartAutoExit()
        return true
    }

    /// 표준 입력 한 줄
    func handle(line: String) {
        guard !isFinished else { return }
        let text = line.trimmingCharacters(in: .whitespaces)
        restartAutoExit()
        if text.isEmpty { return }
        if text == "quit" {
            terminate(.quit)
        } else if text == "note" || text.hasPrefix("note ") {
            let note = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            record(KeyLabRow(time: wallClock(), kind: .note, detail: note))
        } else {
            sayError("모르는 명령: \(text) (note <글>, quit)")
        }
    }

    /// 모든 종료 경로가 여기로 온다. 여러 번 불러도 된다.
    func terminate(_ reason: ExitReason) {
        guard !isFinished else { return }
        isFinished = true
        cancelAutoExit?()
        cancelAutoExit = nil
        tap.onStatusChange = nil
        tap.onDiagnostic = nil
        tap.stop()
        let message = "\(reason.detail) → 탭을 내리고 종료(코드 \(reason.code))"
        writeFinal(KeyLabRow(time: wallClock(), kind: reason.kind, detail: message))
        if reason.code == LabExitCode.normal {
            say(message)
        } else {
            sayError("key-lab: \(message)")
        }
        onExit(reason.code)
    }

    // MARK: - 탭 알림

    private func decide(_ event: BrightnessKeyEvent) -> KeyDisposition {
        guard !isFinished else { return .pass }
        restartAutoExit()
        return swallow.swallows(event.direction) ? .swallow : .pass
    }

    private func handle(diagnostic: BrightnessKeyDiagnostic) {
        guard !isFinished else { return }
        switch diagnostic {
        case .raw(let rawRecord):
            guard KeyLabRow.isRecordable(rawRecord) else { return }
            record(KeyLabRow(time: wallClock(), kind: .key, record: rawRecord, slider: readSlider()))
            let state = rawRecord.isDown ? (rawRecord.isRepeat ? "반복" : "누름") : "뗌"
            say("\(KeyLabRow.sourceName(rawRecord.source)) \(rawRecord.keyType) \(state) "
                + "\(KeyLabRow.modifierText(rawRecord.modifiers)) → \(rawRecord.disposition == .pass ? "넘김" : "삼킴")")
        case .tapTurnedOff(let cause):
            record(KeyLabRow(time: wallClock(), kind: .tapDisabled, detail: Self.causeText(cause)))
        case .tapReenabled(let cause):
            record(KeyLabRow(time: wallClock(), kind: .tapReenabled, detail: Self.causeText(cause)))
        case .slowHandler(let duration):
            record(KeyLabRow(time: wallClock(), kind: .slowHandler, handlerDuration: duration))
        }
    }

    private func handle(status: BrightnessKeyTapStatus) {
        guard !isFinished else { return }
        record(KeyLabRow(time: wallClock(), kind: .status, detail: Self.statusText(status)))
        if case .disabled = status { terminate(.tap(status)) }
    }

    // MARK: - 기록과 타이머

    /// 한 줄을 바로 쓴다. 실패하면 종료한다(기록 없는 시험을 막는다).
    private func record(_ row: KeyLabRow) {
        guard !isFinished else { return }
        do {
            try sink.append(row)
        } catch {
            terminate(.logFailure("\(error)"))
        }
    }

    /// 종료 줄. 실패해도 다시 종료하지 않는다.
    private func writeFinal(_ row: KeyLabRow) {
        try? sink.append(row)
    }

    private func restartAutoExit() {
        cancelAutoExit?()
        cancelAutoExit = schedule(Self.autoExit) { [weak self] in self?.terminate(.timeout) }
    }

    nonisolated static func causeText(_ cause: BrightnessKeyTapOffCause) -> String {
        switch cause {
        case .timeout: "timeout"
        case .userInput: "user_input"
        }
    }

    nonisolated static func statusText(_ status: BrightnessKeyTapStatus) -> String {
        switch status {
        case .stopped: "stopped"
        case .running: "running"
        case .permissionDenied: "permission_denied"
        case .tapCreationFailed: "tap_creation_failed"
        case .disabled(.tooManyTimeouts): "disabled(too_many_timeouts)"
        case .disabled(.tooManyUserInputDisables): "disabled(too_many_user_input)"
        case .disabled(.permissionRevoked): "disabled(permission_revoked)"
        }
    }
}
