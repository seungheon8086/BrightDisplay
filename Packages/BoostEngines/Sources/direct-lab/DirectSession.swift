import SystemBridge
import BoostEngines
import Foundation
import LabSupport

/// events.csv에 한 줄을 쓰는 곳. 실제 구현은 `EventLogFile`이고, 테스트는 가짜로 바꾼다.
@MainActor
protocol DirectEventSink: AnyObject {
    func write(_ row: DirectEventRow) throws
}

/// 시작 때 기록한 값. `DirectSession`의 "원래 값"의 처음 값이다.
struct DirectBaseline: Equatable {
    var level: Double
    var cap: Double
    /// 슬라이더 위치(0–1)
    var slider: Float
    var displayBrightnessCap: Double
}

/// direct-lab의 상태 기계와 안전 장치 (#34)
///
/// 하드웨어(IORegistry·DisplayServices·`corebrightnessdiag`)와 시계, 콘솔, 기록 파일은 모두 밖에서 받는다.
/// 시간은 `tick()`이 부를 때마다 `now()`로 읽는다. 기다림(0.5초 안정, 15초 확인, 120초 자동 종료)은 모두
/// 이 `tick()`이 하므로 메인 스레드를 막는 `sleep`이 없다. 실제 실행에서는 약 50ms 간격 타이머가 `tick()`을 부른다.
///
/// 안전 장치: 마지막 restore 뒤 한 번이라도 썼으면(덮어쓰기로 물러난 뒤 포함) 끝나는 모든 경로가 restore를 한 번 하고 끝낸다.
/// 안 썼으면 restore하지 않는다. `detach`만 예외로 되돌리지 않는다.
/// 종료 순서는 overlay-lab과 같다: restore(필요하면) → 이유 사건 한 줄 → 종료 코드.
@MainActor
final class DirectSession {
    nonisolated static let autoExitSeconds: TimeInterval = 120
    nonisolated static let confirmSeconds: TimeInterval = 15
    nonisolated static let stableSeconds: TimeInterval = 0.5
    nonisolated static let sampleSeconds: TimeInterval = 1
    /// 슬라이더 흔들기 폭 δ = 1/64 (Claude 제안 1)
    nonisolated static let sliderDelta: Float = 1.0 / 64
    /// 다시 읽은 값이 요청과 이만큼(nit)보다 더 다르면 `readback`에 `mismatch`, restore 결과가 원래 값과 이만큼보다 다르면 `restore_check` 불일치 (Claude 제안 5)
    nonisolated static let toleranceNits: Double = 1

    /// 종료 이유
    enum ExitReason: Equatable {
        case quit
        case eof
        case timeout
        case hotkey
        case signal(Int32)
        case logFailure(String)
        case detach

        var event: DirectEvent {
            switch self {
            case .quit, .eof: .quit
            case .timeout: .timeout
            case .hotkey: .hotkey
            case .signal: .signal
            case .logFailure: .error
            case .detach: .detach
            }
        }

        var detail: String {
            switch self {
            case .quit: "quit 명령"
            case .eof: "표준 입력 닫힘(EOF)"
            case .timeout: "마지막 명령 뒤 \(Int(DirectSession.autoExitSeconds))초"
            case .hotkey: "⌃⌥⌘B"
            case .signal(let number): number == SIGINT ? "SIGINT" : number == SIGTERM ? "SIGTERM" : "신호 \(number)"
            case .logFailure(let message): "기록 실패(\(message))"
            case .detach: "detach 명령: 쓴 값을 되돌리지 않고 종료"
            }
        }

        var code: Int32 {
            switch self {
            case .quit, .eof, .detach: LabExitCode.normal
            case .timeout: LabExitCode.timeout
            case .hotkey: LabExitCode.hotkey
            case .signal(let number): LabExitCode.signal(number)
            case .logFailure: LabExitCode.failure
            }
        }
    }

    // MARK: - 진행 중인 일

    private struct Pending {
        var key: FramebufferKey
        var nits: Double
        /// 쓰기 요청 때 읽은 두 값. 0.5초 동안 이대로여야 쓴다.
        var snapshot: Values
        var since: TimeInterval
    }

    struct Values: Equatable {
        var level: Double
        var cap: Double
    }

    private struct Restore {
        enum Phase { case lowered, returned }
        /// 흔들기를 시작할 때의 슬라이더 위치. 끝 위치는 늘 이 값이다.
        var slider: Float
        var phase: Phase
        var since: TimeInterval
    }

    private enum Operation {
        /// 단계 ③ `cap` 명령: `DisplayBrightnessCap`을 다시 읽는 중(다른 큐). `ticket`이 달라지면 결과를 버린다.
        case readingCap(ticket: Int, nits: Double)
        case stabilizing(Pending)
        case restoring(Restore)

        var label: String {
            switch self {
            case .readingCap: "reading_cap"
            case .stabilizing: "stabilizing"
            case .restoring: "restoring"
            }
        }
    }

    // MARK: - 의존

    private let stage: LabStage
    private let framebuffer: any FramebufferAccess
    private let slider: any SliderAccess
    private let capReader: any DisplayBrightnessCapReading
    private let sink: any DirectEventSink
    private let now: () -> TimeInterval
    private let date: () -> Date
    private let say: (String) -> Void
    private let sayError: (String) -> Void
    private let onExit: (Int32) -> Void

    // MARK: - 상태

    private(set) var state: DirectState = .idle
    /// 원래 값. macOS가 새로 보낸 값으로 바뀐다(덮어쓰기 감지).
    private(set) var original: Values
    private var originalSlider: Float
    private var displayBrightnessCap: Double
    /// 마지막으로 읽은 두 값. 덮어쓰기 감지의 기준이다.
    private var lastKnown: Values
    private var operation: Operation?
    private var confirmDeadline: TimeInterval?
    private var lastCommandAt: TimeInterval
    private var lastSampleAt: TimeInterval
    private var capTicket = 0
    private var logBroken = false
    /// 마지막 restore 뒤로 `IORegistryEntrySetCFProperty`까지 간 쓰기가 있었는가(결과는 상관없다).
    /// 덮어쓰기로 `idle`에 물러나도 참으로 남는다. kext·DCP가 고친 값도 덮어쓰기로 보이기 때문이다(P5).
    private var wroteSinceRestore = false
    /// restore를 하고 끝나는 종료 경로가 restore를 마치면 낼 종료
    private var pendingExit: ExitReason?
    private(set) var isFinished = false

    init(
        stage: LabStage, baseline: DirectBaseline,
        framebuffer: any FramebufferAccess, slider: any SliderAccess, capReader: any DisplayBrightnessCapReading,
        sink: any DirectEventSink,
        now: @escaping () -> TimeInterval, date: @escaping () -> Date = Date.init,
        say: @escaping (String) -> Void, sayError: @escaping (String) -> Void,
        onExit: @escaping (Int32) -> Void
    ) {
        self.stage = stage
        self.framebuffer = framebuffer
        self.slider = slider
        self.capReader = capReader
        self.sink = sink
        self.now = now
        self.date = date
        self.say = say
        self.sayError = sayError
        self.onExit = onExit
        original = Values(level: baseline.level, cap: baseline.cap)
        originalSlider = baseline.slider
        displayBrightnessCap = baseline.displayBrightnessCap
        lastKnown = Values(level: baseline.level, cap: baseline.cap)
        lastCommandAt = now()
        lastSampleAt = now()
    }

    // MARK: - 시작

    /// 시작 사건을 쓰고 안내를 보여 준다. 시작 조건은 이미 통과했고 아직 아무것도 쓰지 않았다.
    func start(pid: Int32, outputPath: String) {
        record(.start, detail: "pid=\(pid) out=\(outputPath)")
        say("""
            direct-lab 시작 (pid \(pid), 단계 \(stage.rawValue))
            기록: \(outputPath)
            원래 값: level \(original.level)nit, cap \(original.cap)nit, 슬라이더 \(originalSlider), DisplayBrightnessCap \(displayBrightnessCap)nit
            명령: level <nit> | cap <nit>(단계 3) | 빈 줄·ok(확인) | restore | detach | status | note <글> | quit
            안전: 새 값은 \(Int(Self.confirmSeconds))초 안에 Enter로 확인(아니면 자동 restore), 마지막 명령 뒤 \(Int(Self.autoExitSeconds))초에 자동 종료, ⌃⌥⌘B, Ctrl+C
            """)
    }

    // MARK: - 명령

    func handle(line: String) {
        guard !isFinished else { return }
        let command: DirectCommand
        switch DirectCommand.parse(line) {
        case .failure(let error):
            // 해석할 수 없는 줄은 무시한다. 상태와 타이머는 그대로다.
            sayError("명령 오류: \(error)")
            record(.error, detail: "명령 해석 실패: \(error) [입력: \(line)]")
            return
        case .success(let parsed):
            command = parsed
        }
        if pendingExit != nil {
            say("종료 준비 중(restore)이라 명령을 받지 않는다.")
            return
        }

        lastCommandAt = now()
        switch command {
        case .level(let nits): begin(.level, nits)
        case .cap(let nits): begin(.cap, nits)
        case .confirm: confirm()
        case .restore: startRestore(trigger: "restore 명령", then: nil)
        case .detach: detach()
        case .status: status()
        case .note(let text):
            record(.note, detail: text)
            say("기록: \(text)")
        case .quit: terminate(.quit)
        }
    }

    private func confirm() {
        if state == .written {
            state = .confirmed
            confirmDeadline = nil
            record(.confirm)
            say("확인함. 값을 그대로 둔다.")
        } else {
            record(.extend)
        }
    }

    private func status() {
        let values = try? readBoth()
        let text = "상태 \(state.rawValue), 작업 \(operation?.label ?? "없음"), "
            + "level \(values.map { "\($0.level)" } ?? "읽기 실패")nit, cap \(values.map { "\($0.cap)" } ?? "읽기 실패")nit, "
            + "원래 level \(original.level)·cap \(original.cap), DisplayBrightnessCap \(displayBrightnessCap)nit"
        say(text)
        record(.status, detail: "작업=\(operation?.label ?? "없음")")
    }

    // MARK: - 쓰기

    private func begin(_ key: FramebufferKey, _ nits: Double) {
        guard operation == nil else {
            reject(key, nits, "다른 작업 중(\(operation?.label ?? ""))")
            return
        }
        if key == .cap && stage == .three {
            // 상한은 `DisplayBrightnessCap`을 다시 읽어 검사한다. 읽기는 다른 큐에서 하고 결과만 메인으로 온다.
            capTicket += 1
            let ticket = capTicket
            operation = .readingCap(ticket: ticket, nits: nits)
            capReader.read { [self] result in capRead(result, ticket: ticket, nits: nits) }
            return
        }
        validateAndStabilize(key, nits)
    }

    private func capRead(_ result: Result<Double, DisplayBrightnessCapError>, ticket: Int, nits: Double) {
        guard !isFinished, case .readingCap(let current, _)? = operation, current == ticket else { return }
        operation = nil
        switch result {
        case .failure(let error):
            reject(.cap, nits, "DisplayBrightnessCap을 읽지 못함: \(error)")
        case .success(let value):
            displayBrightnessCap = value
            validateAndStabilize(.cap, nits)
        }
    }

    private func validateAndStabilize(_ key: FramebufferKey, _ nits: Double) {
        let values: Values
        do {
            values = try readBoth()
        } catch {
            record(.error, key: key, requested: nits, detail: "프레임버퍼 읽기 실패: \(error) → 쓰지 않음")
            sayError("거부: 프레임버퍼를 읽지 못했다(\(error))")
            return
        }
        let context = WriteContext(
            stage: stage, originalLevel: original.level, originalCap: original.cap,
            currentCap: values.cap, displayBrightnessCap: displayBrightnessCap
        )
        do {
            try DirectWriteRules.validate(key: key, nits: nits, in: context)
        } catch {
            reject(key, nits, error.description)
            return
        }
        operation = .stabilizing(Pending(key: key, nits: nits, snapshot: values, since: now()))
        say("\(DirectEventRow.keyName(key)) \(nits)nit: \(Self.stableSeconds)초 동안 두 값이 그대로인지 본다…")
    }

    private func reject(_ key: FramebufferKey, _ nits: Double?, _ reason: String) {
        record(.reject, key: key, requested: nits, detail: reason)
        sayError("거부: \(reason)")
    }

    private func checkStable(_ pending: Pending, at time: TimeInterval) {
        let values: Values
        do {
            values = try readBoth()
        } catch {
            operation = nil
            record(.error, key: pending.key, requested: pending.nits, detail: "안정 확인 중 읽기 실패: \(error) → 쓰지 않음")
            return
        }
        guard values == pending.snapshot else {
            operation = nil
            record(.unstableSkip, key: pending.key, requested: pending.nits,
                   detail: "값이 바뀜: \(Self.describe(from: pending.snapshot, to: values)) → 쓰지 않음")
            sayError("값이 바뀌어서 쓰지 않았다. 안정되면 다시 입력한다.")
            return
        }
        if time - pending.since >= Self.stableSeconds {
            write(pending, at: time)
        }
    }

    private func write(_ pending: Pending, at time: TimeInterval) {
        operation = nil
        var accepted = false
        var writeDetail = "status=0"
        do {
            try framebuffer.write(pending.key, nits: pending.nits)
            accepted = true
        } catch {
            if case .writeRejected(_, let status) = error {
                writeDetail = "status=\(status) (쓰기 거부)"
            } else {
                // 호출하기 전에 막힌 경우(정수로 바꿀 수 없음 등). 아무것도 쓰지 않았다.
                record(.error, key: pending.key, requested: pending.nits, detail: "쓰지 못함: \(error)")
                sayError("쓰지 못했다: \(error)")
                return
            }
        }
        // 쓰기 호출까지 갔다. 거부(`writeRejected`)여도 값이 바뀌었을 수 있으므로 종료 때 restore한다.
        wroteSinceRestore = true
        record(.write, key: pending.key, requested: pending.nits, detail: writeDetail)

        // 성공을 돌려줘도 DCP가 받았다는 뜻은 아니므로 늘 다시 읽는다.
        var readbackDetail = ""
        if let values = try? readBoth() {
            lastKnown = values
            let read = pending.key == .level ? values.level : values.cap
            if abs(read - pending.nits) > Self.toleranceNits {
                readbackDetail = "mismatch requested=\(pending.nits) read=\(read)"
            }
        } else {
            readbackDetail = "다시 읽기 실패"
        }
        record(.readback, key: pending.key, requested: pending.nits, detail: readbackDetail)

        if accepted {
            state = .written
            confirmDeadline = time + Self.confirmSeconds
            say("썼다. 다시 읽은 값 level \(lastKnown.level)nit, cap \(lastKnown.cap)nit"
                + (readbackDetail.isEmpty ? "" : " (\(readbackDetail))")
                + ". \(Int(Self.confirmSeconds))초 안에 Enter(또는 ok)로 확인한다. 아니면 자동으로 되돌린다.")
        } else {
            sayError("쓰기가 거부됐다(\(writeDetail)).")
        }
    }

    // MARK: - restore

    /// 슬라이더를 살짝 움직였다가 제자리로 돌려 macOS가 레벨·상한을 다시 보내게 한다. 기록한 원래 값을 직접 쓰지 않는다.
    /// 이미 흔드는 중이면 겹치지 않게 하나로 합친다.
    private func startRestore(trigger: String, then exit: ExitReason?) {
        if case .restoring? = operation {
            if let exit, pendingExit == nil { pendingExit = exit }
            say("이미 restore 중이라 하나로 합친다.")
            return
        }
        operation = nil  // 읽던 중이거나 안정을 기다리던 쓰기는 버린다.
        confirmDeadline = nil
        if let exit { pendingExit = exit }

        let position: Float
        do {
            position = try slider.get()
        } catch {
            record(.error, detail: "restore: 슬라이더를 읽지 못함: \(error)")
            sayError("restore 실패: 슬라이더를 읽지 못했다. 밝기 키를 한 번 눌러 주세요.")
            state = .idle
            wroteSinceRestore = false
            finishPendingExit()
            return
        }
        let first = position >= Self.sliderDelta ? position - Self.sliderDelta : position + Self.sliderDelta
        record(.restore, detail: "\(trigger); slider=\(position) first=\(first)")
        do {
            try slider.set(first)
        } catch {
            record(.error, detail: "restore: 슬라이더를 쓰지 못함: \(error)")
            sayError("restore 실패: 슬라이더를 쓰지 못했다. 밝기 키를 한 번 눌러 주세요.")
            state = .idle
            wroteSinceRestore = false
            finishPendingExit()
            return
        }
        operation = .restoring(Restore(slider: position, phase: .lowered, since: now()))
        say("restore: 슬라이더를 \(position) → \(first) → \(position)로 흔든다…")
    }

    private func advanceRestore(_ restore: Restore, at time: TimeInterval) {
        guard time - restore.since >= Self.stableSeconds else { return }
        switch restore.phase {
        case .lowered:
            do {
                try slider.set(restore.slider)
            } catch {
                operation = nil
                state = .idle
                wroteSinceRestore = false
                record(.error, detail: "restore: 슬라이더를 제자리로 쓰지 못함: \(error)")
                sayError("restore 실패: 슬라이더를 제자리로 못 돌렸다. 밝기 키를 한 번 눌러 주세요.")
                finishPendingExit()
                return
            }
            operation = .restoring(Restore(slider: restore.slider, phase: .returned, since: time))
        case .returned:
            operation = nil
            state = .idle
            wroteSinceRestore = false
            checkRestored()
            finishPendingExit()
        }
    }

    /// 흔든 뒤 다시 읽어 원래 값과 비교한다.
    private func checkRestored() {
        guard let values = try? readBoth() else {
            record(.restoreCheck, detail: "다시 읽기 실패")
            sayError("restore 결과를 읽지 못했다. 밝기 키를 한 번 눌러 주세요.")
            return
        }
        lastKnown = values
        let same = abs(values.level - original.level) <= Self.toleranceNits && abs(values.cap - original.cap) <= Self.toleranceNits
        let detail = "level \(values.level) (원래 \(original.level)), cap \(values.cap) (원래 \(original.cap))"
        if same {
            record(.restoreCheck, detail: "match; \(detail)")
            say("restore 확인: 원래 값과 같다. \(detail)")
        } else {
            record(.restoreCheck, detail: "mismatch; \(detail)")
            sayError("restore 확인: 원래 값과 다르다. \(detail)\n밝기 키를 한 번 눌러 주세요.")
        }
    }

    // MARK: - 감시

    /// 약 50ms마다 부른다. 시간 기준 일(자동 종료, 15초 확인, 0.5초 안정, 흔들기, sample)과 덮어쓰기 감지를 한다.
    func tick() {
        guard !isFinished else { return }
        let time = now()

        if pendingExit == nil, time - lastCommandAt >= Self.autoExitSeconds {
            terminate(.timeout)
            return
        }

        if pendingExit == nil, state == .written, let deadline = confirmDeadline, time >= deadline {
            record(.unconfirmedRevert, detail: "\(Int(Self.confirmSeconds))초 안에 확인하지 않음")
            sayError("확인하지 않아서 자동으로 되돌린다.")
            startRestore(trigger: "15초 미확인", then: nil)
            return
        }

        if state != .idle, !isRestoring { detectOverwrite() }

        switch operation {
        case .stabilizing(let pending)?: checkStable(pending, at: time)
        case .restoring(let restore)?: advanceRestore(restore, at: time)
        default: break
        }

        if !isFinished, time - lastSampleAt >= Self.sampleSeconds {
            lastSampleAt = time
            record(.sample, detail: "작업=\(operation?.label ?? "없음")")
        }
    }

    private var isRestoring: Bool {
        if case .restoring? = operation { true } else { false }
    }

    /// 우리가 쓴 뒤 값이 달라졌으면 macOS가 덮어쓴 것이다. 기록하고 "안 씀" 상태로 물러난다. 다시 쓰지 않는다.
    /// `wroteSinceRestore`는 그대로 두어 종료 때 restore한다.
    private func detectOverwrite() {
        guard let values = try? readBoth(), values != lastKnown else { return }
        record(.overwritten, detail: Self.describe(from: lastKnown, to: values) + "; 원래 값을 새 값으로 바꿈, 다시 쓰지 않음")
        sayError("macOS가 값을 덮어썼다(\(Self.describe(from: lastKnown, to: values))). 쓴 값은 풀렸고 다시 쓰지 않는다.")
        lastKnown = values
        original = values
        state = .idle
        confirmDeadline = nil
    }

    // MARK: - 종료

    /// 쓴 상태이거나 마지막 restore 뒤 쓴 적이 있으면 restore를 한 번 하고, 아니면 바로 이유 사건을 쓰고 끝낸다.
    /// `detach`는 되돌리지 않는다.
    func terminate(_ reason: ExitReason) {
        guard !isFinished else { return }
        if case .restoring(let restore)? = operation {
            // 흔드는 도중에 종료가 왔다. 기다리지 않고 슬라이더를 원래 위치로 쓰고 끝낸다.
            try? slider.set(restore.slider)
            operation = nil
            state = .idle
            wroteSinceRestore = false
            finish(reason, extra: "restore 도중 종료: 슬라이더를 \(restore.slider)로 씀")
            return
        }
        if reason != .detach, state != .idle || wroteSinceRestore {
            startRestore(trigger: reason.detail, then: reason)
            return
        }
        finish(reason)
    }

    private func finishPendingExit() {
        if let reason = pendingExit { finish(reason) }
    }

    private func finish(_ reason: ExitReason, extra: String? = nil) {
        guard !isFinished else { return }
        isFinished = true
        pendingExit = nil
        let message = [reason.detail, extra].compactMap { $0 }.joined(separator: "; ") + " → 종료(코드 \(reason.code))"
        record(reason.event, detail: message)
        if reason.code == LabExitCode.normal {
            say(message)
        } else {
            sayError("direct-lab: \(message)")
        }
        onExit(reason.code)
    }

    private func detach() {
        guard stage == .one else {
            reject(.level, nil, "detach는 단계 1에서만 쓴다")
            return
        }
        guard state != .idle, let values = try? readBoth(), values.level < original.level else {
            reject(.level, nil, "detach는 쓴 레벨이 원래 레벨보다 낮을 때만 쓴다")
            return
        }
        say("쓴 값(level \(values.level)nit)을 되돌리지 않고 종료한다. 복구는 밝기 키·로그아웃·재부팅으로 확인한다.")
        terminate(.detach)
    }

    // MARK: - 기록

    private func readBoth() throws(FramebufferError) -> Values {
        Values(level: try framebuffer.read(.level), cap: try framebuffer.read(.cap))
    }

    /// 한 줄을 바로 쓴다. 그 순간 두 값과 슬라이더를 다시 읽어 넣는다(읽지 못하면 빈 칸).
    /// 쓰기가 실패하면 쓴 적이 있을 때 restore를 하고 종료한다(기록 없는 측정을 막는다).
    private func record(
        _ event: DirectEvent, key: FramebufferKey? = nil, requested: Double? = nil, detail: String = ""
    ) {
        guard !logBroken else { return }
        let row = DirectEventRow(
            time: date(), event: event, stage: stage, key: key, requestedNits: requested,
            levelNits: try? framebuffer.read(.level), capNits: try? framebuffer.read(.cap),
            originalLevelNits: original.level, originalCapNits: original.cap,
            displayBrightnessCap: displayBrightnessCap, slider: try? slider.get(), state: state, detail: detail
        )
        do {
            try sink.write(row)
        } catch {
            logBroken = true
            sayError("direct-lab: 기록 실패(\(error.localizedDescription))")
            terminate(.logFailure(error.localizedDescription))
        }
    }

    private static func describe(from old: Values, to new: Values) -> String {
        "level \(old.level)→\(new.level), cap \(old.cap)→\(new.cap)"
    }
}
