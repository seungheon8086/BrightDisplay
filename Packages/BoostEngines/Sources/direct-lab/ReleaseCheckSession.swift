import BoostEngines
import Foundation
import LabSupport
import SystemBridge

/// release-check가 밖에 맡기는 일: 메뉴바 앱 끄고 켜기, 화면 잠자기 막기. 실제 구현은 `LiveReleaseHost`, 테스트는 가짜다.
@MainActor
protocol ReleaseCheckHost: AnyObject {
    func isAppRunning() -> Bool
    /// 끄기를 요청한다. 꺼졌는지는 `isAppRunning()`으로 본다.
    func quitApp()
    /// 다시 켠다. 끝나면 메인에서 `completion`을 부른다(실패면 이유).
    func relaunchApp(completion: @escaping @MainActor (String?) -> Void)
    /// 화면 잠자기를 막는다. 실패면 이유
    func acquireWakeLock() -> String?
    /// 놓는다. 여러 번 불러도 안전하다.
    func releaseWakeLock()
}

/// samples.csv와 summary.txt. 실제 구현은 `ReleaseFiles`, 테스트는 가짜다.
@MainActor
protocol ReleaseCheckOutput: AnyObject {
    func write(sample: ReleaseSampleRow) throws
    func write(summary: String) throws
}

/// 시작 절차에서 읽은 값. 기준 값 B는 이 값이 아니라 슬라이더 1.0에서 따로 잰다.
struct ReleaseStartup: Equatable {
    var level: Double
    var cap: Double
    var slider: Float
    var displayBrightnessCap: Double
}

/// `direct-lab release-check`의 진행과 안전 장치 (지시서 §2–§6, Refs #88)
///
/// 사용자는 실행만 하고, 이 객체가 앱 끄기 → 슬라이더 1.0 → 기준 값 → N바퀴 → 끝내기를 순서대로 한다.
/// 하드웨어와 시계, 기록은 모두 밖에서 받는다. 기다림은 모두 `tick()`이 하므로 메인 스레드를 막는 `sleep`이 없다.
/// 실제 실행에서는 4ms 간격 타이머가 `tick()`을 부른다.
///
/// 쓰기는 direct-lab 단계 ③ 경로와 같다: (cap이면 `DisplayBrightnessCap` 다시 읽기) → `DirectWriteRules` 검사 →
/// 0.5초 안정 → 쓰기 → 다시 읽기. 규칙에 걸리거나, 쓰기가 거부되거나, 다시 읽기가 안 맞으면 실패로 끝낸다.
///
/// 안전 장치(P5): `boost`에서 쓰기 호출까지 간 뒤로 `test_up`이 끝날 때까지는 "쓴 적 있음"이고,
/// 이 동안 끝나는 모든 비정상 경로(⌃⌥⌘B, 신호, 오류, 기록 실패, 제한 시간)가 restore(흔들기)를 한 번 하고 끝낸다.
/// 되돌리지 않고 끝나는 길은 없다.
@MainActor
final class ReleaseCheckSession {
    typealias Plan = ReleaseCheckPlan

    /// 끝나는 이유
    enum ExitReason: Equatable {
        case completed
        case failure(String)
        case timeout
        case hotkey
        case signal(Int32)
        case logFailure(String)

        var event: DirectEvent {
            switch self {
            case .completed: .quit
            case .failure, .logFailure: .error
            case .timeout: .timeout
            case .hotkey: .hotkey
            case .signal: .signal
            }
        }

        var detail: String {
            switch self {
            case .completed: "끝까지 마침"
            case .failure(let message): "실패: \(message)"
            case .timeout: "제한 시간을 넘김"
            case .hotkey: "⌃⌥⌘B"
            case .signal(let number): number == SIGINT ? "SIGINT" : number == SIGTERM ? "SIGTERM" : "신호 \(number)"
            case .logFailure(let message): "기록 실패(\(message))"
            }
        }

        var code: Int32 {
            switch self {
            case .completed: LabExitCode.normal
            case .failure, .logFailure: LabExitCode.failure
            case .timeout: LabExitCode.timeout
            case .hotkey: LabExitCode.hotkey
            case .signal(let number): LabExitCode.signal(number)
            }
        }

        /// 사용자가 멈추라고 한 경우. 되돌리기만 하고 바로 끝낸다(슬라이더 되돌리기·앱 다시 켜기를 하지 않는다).
        var isStopRequest: Bool {
            switch self {
            case .hotkey, .signal: true
            default: false
            }
        }
    }

    // MARK: - 할 일

    private enum WriteTarget: Equatable {
        /// B × 1.2(규칙에 걸리면 낮춘 값)
        case boost
        /// B
        case baseline
    }

    private enum RestoreCondition: Equatable {
        /// 쓴 적이 있으면
        case wrote
        /// 지금 값이 B와 1nit 넘게 다르면
        case differsFromBaseline
    }

    /// 차례로 하는 일. 바로 끝나는 일도 있고, `activity`를 남기고 다음 tick까지 기다리는 일도 있다.
    private enum Action: Equatable {
        case quitApp
        case rewriteCheck
        case sliderToTop
        case wakeLock
        case baseline
        case startRound(Int)
        case ramp(ReleasePhase, Float)
        case checkControlReturn
        case write(ReleasePhase, FramebufferKey, WriteTarget)
        case wait(ReleasePhase, TimeInterval)
        case endRound
        case complete
        case restoreIf(RestoreCondition)
        case returnSlider
        case relaunchApp
        case finish(ExitReason)
    }

    private struct Values: Equatable {
        var level: Double
        var cap: Double
    }

    private struct Snapshot: Equatable {
        var level: Double
        var cap: Double
        var slider: Float
    }

    private struct PendingWrite {
        var phase: ReleasePhase
        var key: FramebufferKey
        var nits: Double
        var snapshot: Values
        var since: TimeInterval
        var deadline: TimeInterval
    }

    private struct Restore {
        enum Step { case lowered, returned }
        var slider: Float
        var step: Step
        var since: TimeInterval
    }

    private enum TimedEnd {
        case nothing
        case ramp
        case hold
    }

    /// 지금 기다리는 일
    private enum Activity {
        case waitingAppQuit(deadline: TimeInterval)
        case timed(until: TimeInterval, then: TimedEnd)
        case baseline(Snapshot, since: TimeInterval, deadline: TimeInterval)
        case readingCap(ticket: Int)
        case stabilizing(PendingWrite)
        case restoring(Restore)
        case relaunching(ticket: Int, deadline: TimeInterval)
    }

    private struct ActiveTrace {
        var phase: ReleasePhase
        var callTime: TimeInterval
        var trace: RampTrace
    }

    private struct RoundDraft {
        var round: Int
        var traces: [ReleasePhase: RampTrace] = [:]
        var hold: [TracePoint] = []

        func finish(end: EndState) -> RoundRecord? {
            guard let controlDown = traces[.controlDown], let controlUp = traces[.controlUp],
                  let testDown = traces[.testDown], let testUp = traces[.testUp]
            else { return nil }
            return RoundRecord(
                round: round, controlDown: controlDown, controlUp: controlUp, hold: hold,
                testDown: testDown, testUp: testUp, end: end
            )
        }
    }

    // MARK: - 의존

    private let options: ReleaseCheckOptions
    private let startup: ReleaseStartup
    private let framebuffer: any FramebufferAccess
    private let slider: any SliderAccess
    private let scale: () -> Double?
    private let capReader: any DisplayBrightnessCapReading
    private let host: any ReleaseCheckHost
    private let events: any DirectEventSink
    private let output: any ReleaseCheckOutput
    private let now: () -> TimeInterval
    private let date: () -> Date
    private let say: (String) -> Void
    private let sayError: (String) -> Void
    private let onExit: (Int32) -> Void

    // MARK: - 상태

    private var queue: [Action] = []
    private var activity: Activity?
    private(set) var phase: ReleasePhase = .prepare
    private(set) var round: Int?
    private(set) var baseline: ReleaseBaseline?
    private(set) var targets: BoostTargets?
    private var displayBrightnessCap: Double
    /// 마지막 restore(또는 `test_up` 끝) 뒤로 쓰기 호출까지 간 쓰기가 있었는가. 거부로 끝나도 쓴 것으로 친다.
    private(set) var wrote = false
    private var appWasRunning = false
    /// `setSmoothly`로 슬라이더를 옮긴 적이 있는가. 있으면 끝날 때 시작 값으로 되돌린다.
    private var sliderTouched = false
    /// 끝날 때 되돌릴 슬라이더 값. 앱을 끈 뒤 같은 값 다시 쓰기 확인 때 다시 읽는다.
    private var startSlider: Float
    private var draft: RoundDraft?
    private(set) var records: [RoundRecord] = []
    private var notes: [String] = []
    private var restoreNotes: [String] = []
    private var activeTrace: ActiveTrace?
    private var holdStart: TimeInterval?
    private var lastSampleAt: TimeInterval = -.infinity
    private var capTicket = 0
    private var relaunchTicket = 0
    private var logBroken = false
    private var watchdogDeadline: TimeInterval = .infinity
    private var isAdvancing = false
    /// 끝내는 중이면 그 이유
    private(set) var closing: ExitReason?
    private(set) var isFinished = false

    init(
        options: ReleaseCheckOptions, startup: ReleaseStartup,
        framebuffer: any FramebufferAccess, slider: any SliderAccess, scale: @escaping () -> Double?,
        capReader: any DisplayBrightnessCapReading, host: any ReleaseCheckHost,
        events: any DirectEventSink, output: any ReleaseCheckOutput,
        now: @escaping () -> TimeInterval, date: @escaping () -> Date = Date.init,
        say: @escaping (String) -> Void, sayError: @escaping (String) -> Void,
        onExit: @escaping (Int32) -> Void
    ) {
        self.options = options
        self.startup = startup
        self.framebuffer = framebuffer
        self.slider = slider
        self.scale = scale
        self.capReader = capReader
        self.host = host
        self.events = events
        self.output = output
        self.now = now
        self.date = date
        self.say = say
        self.sayError = sayError
        self.onExit = onExit
        displayBrightnessCap = startup.displayBrightnessCap
        startSlider = startup.slider
    }

    // MARK: - 시작

    /// 시작 사건과 안내를 쓰고 진행을 시작한다. 시작 조건(디스플레이, 심볼, CoreBrightness, 긴급 키)은 이미 통과했다.
    func start(pid: Int32, folderPath: String) {
        let estimate = Plan.estimatedSeconds(rounds: options.rounds, appRunning: host.isAppRunning())
        watchdogDeadline = now() + Double(estimate) + Plan.watchdogMarginSeconds
        record(.start, detail: "release-check pid=\(pid) rounds=\(options.rounds) out=\(folderPath)")
        say("""
            direct-lab release-check 시작 (pid \(pid), \(options.rounds)바퀴)
            기록: \(folderPath)
            약 \(estimate)초 걸립니다. 화면이 잠깐 밝아졌다 돌아옵니다. 멈추려면 ⌃⌥⌘B
            """)
        queue = Self.actions(rounds: options.rounds)
        advance(at: now())
    }

    /// 할 일 전체(지시서 §2–§3)
    private static func actions(rounds: Int) -> [Action] {
        var actions: [Action] = [.quitApp, .rewriteCheck, .sliderToTop, .wakeLock, .baseline]
        for number in 1...rounds {
            actions += [
                .startRound(number),
                .ramp(.controlDown, Plan.downSlider),
                .ramp(.controlUp, Plan.topSlider),
                .checkControlReturn,
                .write(.boost, .cap, .boost),
                .write(.boost, .level, .boost),
                .wait(.boost, Plan.boostSeconds),
                .write(.writeBack, .level, .baseline),  // 레벨 먼저: 레벨 ≤ cap 유지
                .write(.writeBack, .cap, .baseline),
                .wait(.hold, Plan.holdSeconds),
                .ramp(.testDown, Plan.downSlider),
                .ramp(.testUp, Plan.topSlider),
                .endRound,
            ]
            if number < rounds { actions.append(.wait(.between, Plan.betweenSeconds)) }
        }
        actions.append(.complete)
        return actions
    }

    // MARK: - 진행

    /// 4ms마다 부른다. 제한 시간 확인 → 진행 → 읽기(램프 단계는 매번, 나머지는 50ms마다) 순서다.
    func tick() {
        guard !isFinished else { return }
        if closing == nil, now() >= watchdogDeadline {
            terminate(.timeout)
        }
        advance(at: now())
        guard !isFinished else { return }
        let time = now()
        if phase.isRamp || time - lastSampleAt >= Plan.slowSampleSeconds {
            lastSampleAt = time
            sample(at: time)
        }
    }

    /// 기다리는 일이 없으면 다음 일을 꺼내 한다. 바로 끝나는 일은 이어서 하고, 기다려야 하는 일에서 멈춘다.
    private func advance(at time: TimeInterval) {
        guard !isAdvancing else { return }
        isAdvancing = true
        defer { isAdvancing = false }
        // 바로 끝나는 일이 한 tick에 이어지는 수는 할 일 목록보다 적다. 혹시 모를 무한 반복을 막는 한도다.
        for _ in 0..<64 {
            guard !isFinished else { return }
            if let activity {
                guard progress(activity, at: time) else { return }
                continue
            }
            guard !queue.isEmpty else { return }
            perform(queue.removeFirst(), at: time)
        }
    }

    /// 기다리는 일을 한 번 본다. 끝났으면(또는 실패로 끝내기를 시작했으면) true
    private func progress(_ current: Activity, at time: TimeInterval) -> Bool {
        switch current {
        case .waitingAppQuit(let deadline):
            if !host.isAppRunning() {
                say("메뉴바 앱이 꺼졌다. 앱의 되돌리기를 \(Int(Plan.appSettleSeconds))초 기다린다…")
                record(.note, detail: "메뉴바 앱 꺼짐")
                guard closing == nil else { return true }  // 기록 실패로 끝내기를 시작했다.
                activity = .timed(until: time + Plan.appSettleSeconds, then: .nothing)
                return true
            }
            if time >= deadline {
                activity = nil
                fail("메뉴바 앱이 \(Int(Plan.appQuitTimeout))초 안에 꺼지지 않았다")
                return true
            }
            return false

        case .timed(let until, let then):
            guard time >= until else { return false }
            activity = nil
            switch then {
            case .nothing: break
            case .ramp: finishRamp()
            case .hold: holdStart = nil
            }
            return true

        case .baseline(let snapshot, let since, let deadline):
            guard let current = readSnapshot() else {
                activity = nil
                fail("기준 값을 읽지 못했다")
                return true
            }
            if current != snapshot {
                activity = .baseline(current, since: time, deadline: deadline)
            } else if time - since >= Plan.stableSeconds {
                activity = nil
                establishBaseline(current)
                return true
            }
            if time >= deadline {
                activity = nil
                fail("\(Int(Plan.stableTimeout))초 동안 레벨·cap·슬라이더가 안정되지 않아 기준 값을 재지 못했다")
                return true
            }
            return false

        case .readingCap:
            return false  // 결과는 `capRead`가 받는다.

        case .stabilizing(var pending):
            guard let values = try? readBoth() else {
                activity = nil
                fail("안정 확인 중 프레임버퍼를 읽지 못했다")
                return true
            }
            if values != pending.snapshot {
                record(.unstableSkip, key: pending.key, requested: pending.nits,
                       detail: "값이 바뀜: \(Self.describe(from: pending.snapshot, to: values)) → 다시 \(Plan.stableSeconds)초 기다림")
                guard closing == nil else { return true }  // 기록 실패로 끝내기를 시작했다.
                pending.snapshot = values
                pending.since = time
            }
            if time >= pending.deadline {
                activity = nil
                fail("\(Int(Plan.stableTimeout))초 동안 값이 안정되지 않아 \(DirectEventRow.keyName(pending.key))을 쓰지 않았다")
                return true
            }
            if time - pending.since >= Plan.stableSeconds {
                activity = nil
                performWrite(pending)
                return true
            }
            activity = .stabilizing(pending)
            return false

        case .restoring(let restore):
            return advanceRestore(restore, at: time)

        case .relaunching(_, let deadline):
            guard time >= deadline else { return false }
            activity = nil
            let text = "메뉴바 앱을 다시 켰는지 \(Int(Plan.relaunchTimeout))초 안에 알 수 없었다. 켜져 있는지 확인해 주세요."
            notes.append(text)
            sayError(text)
            return true
        }
    }

    private func perform(_ action: Action, at time: TimeInterval) {
        switch action {
        case .quitApp:
            guard host.isAppRunning() else {
                say("메뉴바 앱은 꺼져 있다.")
                return
            }
            appWasRunning = true
            record(.note, detail: "메뉴바 앱 끄기 요청(\(Plan.appBundleID))")
            guard closing == nil else { return }
            say("메뉴바 앱을 끈다(끝나면 다시 켠다)…")
            host.quitApp()
            activity = .waitingAppQuit(deadline: time + Plan.appQuitTimeout)

        case .rewriteCheck:
            // 슬라이더 쓰기 선언이 가설이라, 같은 값을 다시 써서 Get으로 확인한 뒤에만 쓴다(direct-lab 시작 절차).
            do {
                let position = try slider.get()
                try slider.set(position)
                let readBack = try slider.get()
                guard readBack == position else {
                    fail("같은 값 다시 쓰기 확인 실패: 쓴 값 \(position), 읽은 값 \(readBack)")
                    return
                }
                startSlider = position
            } catch {
                fail("같은 값 다시 쓰기 확인 실패: \(error)")
            }

        case .sliderToTop:
            let position: Float
            do {
                position = try slider.get()
            } catch {
                fail("슬라이더를 읽을 수 없다: \(error)")
                return
            }
            guard position != Plan.topSlider else { return }
            say("슬라이더를 \(position) → 1.0으로 올린다…")
            guard smooth(to: Plan.topSlider) else { return }
            activity = .timed(until: time + Plan.sliderSettleSeconds, then: .nothing)

        case .wakeLock:
            if let message = host.acquireWakeLock() {
                fail("화면 잠자기를 막지 못했다: \(message)")
            }

        case .baseline:
            guard enter(.baseline) else { return }
            guard let snapshot = readSnapshot() else {
                fail("기준 값을 읽지 못했다")
                return
            }
            activity = .baseline(snapshot, since: time, deadline: time + Plan.stableTimeout)

        case .startRound(let number):
            round = number
            draft = RoundDraft(round: number)
            say("바퀴 \(number)/\(options.rounds)")

        case .ramp(let rampPhase, let target):
            guard enter(rampPhase) else { return }
            guard let start = try? readBoth() else {
                fail("프레임버퍼를 읽을 수 없다")
                return
            }
            let callTime = now()
            guard smooth(to: target) else { return }
            activeTrace = ActiveTrace(
                phase: rampPhase, callTime: callTime,
                trace: RampTrace(start: LevelCap(level: start.level, cap: start.cap), points: [])
            )
            activity = .timed(until: callTime + Plan.rampSeconds, then: .ramp)

        case .checkControlReturn:
            guard let baseline, let values = try? readBoth() else {
                fail("control_up 뒤 값을 읽지 못했다")
                return
            }
            if abs(values.level - baseline.level) > Plan.toleranceNits || abs(values.cap - baseline.cap) > Plan.toleranceNits {
                let text = "바퀴 \(round ?? 0): control_up 뒤 level \(twoDecimals(values.level))·cap \(twoDecimals(values.cap))nit가 "
                    + "B(level \(twoDecimals(baseline.level))·cap \(twoDecimals(baseline.cap)))와 1nit 넘게 다름"
                notes.append(text)
                record(.note, detail: text)
                sayError(text)
            }

        case .write(let writePhase, let key, let target):
            guard enter(writePhase) else { return }
            guard let baseline, let targets else {
                fail("기준 값이 없다")
                return
            }
            let nits: Double = switch (target, key) {
            case (.boost, .cap): targets.cap
            case (.boost, .level): targets.level
            case (.baseline, .cap): baseline.cap
            case (.baseline, .level): baseline.level
            }
            if key == .cap {
                // 상한은 `DisplayBrightnessCap`을 다시 읽어 검사한다(단계 ③ 경로). 읽기는 다른 큐, 결과는 메인.
                capTicket += 1
                let ticket = capTicket
                activity = .readingCap(ticket: ticket)
                capReader.read { [self] result in capRead(result, ticket: ticket, phase: writePhase, nits: nits) }
            } else {
                validateAndStabilize(phase: writePhase, key: key, nits: nits)
            }

        case .wait(let waitPhase, let seconds):
            guard enter(waitPhase) else { return }
            if waitPhase == .hold {
                holdStart = time
                draft?.hold = []
            }
            activity = .timed(until: time + seconds, then: waitPhase == .hold ? .hold : .nothing)

        case .endRound:
            guard let draft, let values = try? readBoth(),
                  let record = draft.finish(end: EndState(level: values.level, cap: values.cap, scale: scale()))
            else {
                fail("바퀴 기록이 모자란다")
                return
            }
            records.append(record)
            self.draft = nil
            round = nil
            if let baseline {
                let verdict = ReleaseVerdict.judge(record, baseline: baseline)
                let differences = verdict.differences.map(\.label)
                say("바퀴 \(record.round) 끝: " + (differences.isEmpty ? "②–⑥ 모두 같음" : "다름 \(differences.joined(separator: ", "))"))
            }

        case .complete:
            close(.completed)

        case .restoreIf(let condition):
            let needed: Bool
            switch condition {
            case .wrote:
                needed = wrote
            case .differsFromBaseline:
                guard let baseline else {
                    needed = wrote
                    break
                }
                if let values = try? readBoth() {
                    needed = abs(values.level - baseline.level) > Plan.toleranceNits || abs(values.cap - baseline.cap) > Plan.toleranceNits
                    if needed {
                        restoreNotes.append("마지막 값(level \(twoDecimals(values.level))·cap \(twoDecimals(values.cap)))이 B와 1nit 넘게 달라 restore를 했다")
                    }
                } else {
                    needed = true
                    restoreNotes.append("마지막 값을 읽지 못해 restore를 했다")
                }
            }
            if needed { startRestore(trigger: closing?.detail ?? "끝내기") }

        case .returnSlider:
            guard sliderTouched else { return }
            setPhase(.finish)
            if let position = try? slider.get(), position == startSlider { return }
            do {
                try slider.setSmoothly(startSlider)
            } catch {
                let text = "슬라이더를 시작 값 \(startSlider)으로 돌리지 못했다: \(error)"
                notes.append(text)
                sayError(text)
                return
            }
            activity = .timed(until: time + Plan.finishSettleSeconds, then: .nothing)

        case .relaunchApp:
            guard appWasRunning, !host.isAppRunning() else { return }
            relaunchTicket += 1
            let ticket = relaunchTicket
            activity = .relaunching(ticket: ticket, deadline: time + Plan.relaunchTimeout)
            say("메뉴바 앱을 다시 켠다…")
            host.relaunchApp { [self] message in relaunched(message, ticket: ticket) }

        case .finish(let reason):
            finish(reason)
        }
    }

    // MARK: - 단계 도우미

    private func setPhase(_ newPhase: ReleasePhase) {
        guard newPhase != phase else { return }
        phase = newPhase
        record(.note, detail: "phase=\(newPhase.rawValue)" + (round.map { " round=\($0)" } ?? ""))
    }

    /// 진행 중인 단계로 들어간다. 단계 줄 기록이 실패해 끝내기를 시작했으면 false(그 뒤로 아무것도 하지 않는다).
    private func enter(_ newPhase: ReleasePhase) -> Bool {
        setPhase(newPhase)
        return closing == nil
    }

    /// `setSmoothly`. 실패하면 끝내기를 시작하고 false
    private func smooth(to target: Float) -> Bool {
        do {
            let mode = try slider.setSmoothly(target)
            sliderTouched = true
            if case .instant(let reason) = mode {
                let text = "setSmoothly(\(target))가 램프 없이 바로 썼다(\(reason))"
                notes.append(text)
                sayError(text)
            }
            return true
        } catch {
            fail("슬라이더를 \(target)로 바꾸지 못했다: \(error)")
            return false
        }
    }

    private func finishRamp() {
        guard var active = activeTrace else { return }
        // 1초 뒤 값을 한 번 더 읽어 끝 값으로 둔다.
        if let values = try? readBoth() {
            active.trace.points.append(TracePoint(t: now() - active.callTime, level: values.level, cap: values.cap))
        }
        draft?.traces[active.phase] = active.trace
        activeTrace = nil
        if active.phase == .testUp, wrote {
            // macOS가 슬라이더 변화로 자기 값을 다시 쓴 상태다.
            wrote = false
            record(.note, detail: "test_up 끝: macOS가 자기 값을 다시 써서 '쓴 적 없음'으로 돌림")
        }
    }

    private func establishBaseline(_ snapshot: Snapshot) {
        let value = ReleaseBaseline(level: snapshot.level, cap: snapshot.cap, slider: snapshot.slider, scale: scale())
        baseline = value
        record(.note, detail: "baseline level=\(value.level) cap=\(value.cap) slider=\(value.slider) "
            + "brightness_scale=\(value.scale.map(ReleaseSampleRow.integerOrPlain) ?? "")")
        say("기준 값 B: level \(twoDecimals(value.level))nit, cap \(twoDecimals(value.cap))nit, 슬라이더 \(value.slider), "
            + "Brightness_Scale \(value.scale.map(ReleaseSampleRow.integerOrPlain) ?? "못 읽음")")
        switch Plan.boostTargets(level: value.level, cap: value.cap, displayBrightnessCap: displayBrightnessCap) {
        case .failure(let error):
            fail("\(error)")
        case .success(let boost):
            targets = boost
            say("부스트 목표: cap \(twoDecimals(boost.cap))nit, level \(twoDecimals(boost.level))nit")
            for note in boost.notes {
                record(.note, detail: note)
                say(note)
            }
        }
    }

    // MARK: - 쓰기 (direct-lab 단계 ③ 경로)

    private func capRead(_ result: Result<Double, DisplayBrightnessCapError>, ticket: Int, phase writePhase: ReleasePhase, nits: Double) {
        guard !isFinished, closing == nil, case .readingCap(let current)? = activity, current == ticket else { return }
        activity = nil
        switch result {
        case .failure(let error):
            fail("DisplayBrightnessCap을 읽지 못했다: \(error)")
        case .success(let value):
            displayBrightnessCap = value
            validateAndStabilize(phase: writePhase, key: .cap, nits: nits)
        }
    }

    private func validateAndStabilize(phase writePhase: ReleasePhase, key: FramebufferKey, nits: Double) {
        guard let baseline else {
            fail("기준 값이 없다")
            return
        }
        let values: Values
        do {
            values = try readBoth()
        } catch {
            record(.error, key: key, requested: nits, detail: "프레임버퍼 읽기 실패: \(error) → 쓰지 않음")
            fail("프레임버퍼를 읽지 못했다: \(error)")
            return
        }
        let context = WriteContext(
            stage: .three, originalLevel: baseline.level, originalCap: baseline.cap,
            currentCap: values.cap, displayBrightnessCap: displayBrightnessCap
        )
        do {
            try DirectWriteRules.validate(key: key, nits: nits, in: context)
        } catch {
            record(.reject, key: key, requested: nits, detail: error.description)
            fail("규칙이 \(DirectEventRow.keyName(key)) \(twoDecimals(nits))nit를 거부했다: \(error.description)")
            return
        }
        let time = now()
        activity = .stabilizing(PendingWrite(
            phase: writePhase, key: key, nits: nits, snapshot: values, since: time, deadline: time + Plan.stableTimeout
        ))
    }

    private func performWrite(_ pending: PendingWrite) {
        let keyName = DirectEventRow.keyName(pending.key)
        var accepted = false
        var writeDetail = "status=0"
        do {
            try framebuffer.write(pending.key, nits: pending.nits)
            accepted = true
        } catch {
            if case .writeRejected(_, let status) = error {
                writeDetail = "status=\(status) (쓰기 거부)"
            } else {
                // 호출하기 전에 막혔다. 아무것도 쓰지 않았다.
                record(.error, key: pending.key, requested: pending.nits, detail: "쓰지 못함: \(error)")
                fail("\(keyName)을 쓰지 못했다: \(error)")
                return
            }
        }
        // 쓰기 호출까지 갔다. 거부여도 값이 바뀌었을 수 있으므로 끝날 때 restore한다.
        wrote = true
        record(.write, key: pending.key, requested: pending.nits, detail: writeDetail)

        var readbackDetail = ""
        var matched = false
        if let values = try? readBoth() {
            let read = pending.key == .level ? values.level : values.cap
            if abs(read - pending.nits) > Plan.toleranceNits {
                readbackDetail = "mismatch requested=\(pending.nits) read=\(read)"
            } else {
                matched = true
            }
        } else {
            readbackDetail = "다시 읽기 실패"
        }
        record(.readback, key: pending.key, requested: pending.nits, detail: readbackDetail)

        guard accepted else {
            fail("\(pending.phase.rawValue): \(keyName) 쓰기가 거부됐다(\(writeDetail))")
            return
        }
        guard matched else {
            fail("\(pending.phase.rawValue): \(keyName) 다시 읽기가 맞지 않는다(\(readbackDetail))")
            return
        }
        say("\(pending.phase.rawValue): \(keyName) \(twoDecimals(pending.nits))nit 씀, 다시 읽기 일치")
    }

    // MARK: - restore (direct-lab과 같은 흔들기)

    /// 슬라이더를 s → s−δ → 0.5초 → s → 0.5초로 흔들어 macOS가 레벨·상한을 다시 보내게 한다. 기록한 값을 직접 쓰지 않는다.
    private func startRestore(trigger: String) {
        setPhase(.restore)
        let position: Float
        do {
            position = try slider.get()
        } catch {
            restoreFailed("슬라이더를 읽지 못함: \(error)")
            return
        }
        let delta = DirectSession.sliderDelta
        let first = position >= delta ? position - delta : position + delta
        record(.restore, detail: "\(trigger); slider=\(position) first=\(first)")
        do {
            try slider.set(first)
        } catch {
            restoreFailed("슬라이더를 쓰지 못함: \(error)")
            return
        }
        activity = .restoring(Restore(slider: position, step: .lowered, since: now()))
        say("restore: 슬라이더를 \(position) → \(first) → \(position)로 흔든다…")
    }

    private func advanceRestore(_ restore: Restore, at time: TimeInterval) -> Bool {
        guard time - restore.since >= Plan.stableSeconds else { return false }
        switch restore.step {
        case .lowered:
            do {
                try slider.set(restore.slider)
            } catch {
                activity = nil
                restoreFailed("슬라이더를 제자리로 쓰지 못함: \(error)")
                return true
            }
            activity = .restoring(Restore(slider: restore.slider, step: .returned, since: time))
            return false
        case .returned:
            activity = nil
            wrote = false
            checkRestored()
            return true
        }
    }

    private func restoreFailed(_ message: String) {
        wrote = false
        record(.error, detail: "restore: \(message)")
        restoreNotes.append("restore 실패: \(message). 밝기 키를 한 번 눌러 주세요.")
        sayError("restore 실패: \(message). 밝기 키를 한 번 눌러 주세요.")
    }

    /// 흔든 뒤 다시 읽어 B(재기 전이면 시작 값)와 비교한다.
    private func checkRestored() {
        let reference = baseline.map { Values(level: $0.level, cap: $0.cap) } ?? Values(level: startup.level, cap: startup.cap)
        guard let values = try? readBoth() else {
            record(.restoreCheck, detail: "다시 읽기 실패")
            restoreNotes.append("restore 결과를 읽지 못했다. 밝기 키를 한 번 눌러 주세요.")
            sayError("restore 결과를 읽지 못했다. 밝기 키를 한 번 눌러 주세요.")
            return
        }
        let same = abs(values.level - reference.level) <= Plan.toleranceNits && abs(values.cap - reference.cap) <= Plan.toleranceNits
        let detail = "level \(values.level) (기준 \(reference.level)), cap \(values.cap) (기준 \(reference.cap))"
        if same {
            record(.restoreCheck, detail: "match; \(detail)")
            restoreNotes.append("restore 확인: 기준과 같다. \(detail)")
            say("restore 확인: 기준과 같다. \(detail)")
        } else {
            record(.restoreCheck, detail: "mismatch; \(detail)")
            restoreNotes.append("restore 확인: 기준과 다르다. \(detail). 밝기 키를 한 번 눌러 주세요.")
            sayError("restore 확인: 기준과 다르다. \(detail)\n밝기 키를 한 번 눌러 주세요.")
        }
    }

    private func relaunched(_ message: String?, ticket: Int) {
        guard !isFinished, case .relaunching(let current, _)? = activity, current == ticket else { return }
        activity = nil
        if let message {
            let text = "메뉴바 앱을 다시 켜지 못했다(\(message)). 직접 켜 주세요."
            notes.append(text)
            sayError(text)
        } else {
            notes.append("메뉴바 앱을 다시 켰다")
            say("메뉴바 앱을 다시 켰다.")
        }
        if !isAdvancing { advance(at: now()) }
    }

    // MARK: - 끝내기

    /// 끝내기를 시작한다. 이미 끝내는 중이면, 멈춤 요청(⌃⌥⌘B·신호)일 때만 남은 일을 건너뛰고 바로 끝낸다.
    /// restore 도중이면 기다리지 않고 슬라이더를 원래 위치로 쓰고 끝낸다(direct-lab과 같다).
    func terminate(_ reason: ExitReason) {
        guard !isFinished else { return }
        if let current = closing {
            guard reason.isStopRequest else { return }
            var extra = "끝내는 중(\(current.detail))에 멈춤 요청"
            if case .restoring(let restore)? = activity {
                try? slider.set(restore.slider)
                wrote = false
                extra += "; restore 도중이라 슬라이더를 \(restore.slider)로 씀"
                restoreNotes.append("restore 도중 멈춤: 슬라이더를 \(restore.slider)로 썼다. 밝기가 이상하면 밝기 키를 한 번 눌러 주세요.")
            }
            activity = nil
            queue = []
            finish(reason, extra: extra)
            return
        }
        close(reason)
        if !isAdvancing { advance(at: now()) }
    }

    private func fail(_ message: String) {
        terminate(.failure(message))
    }

    /// 끝내는 순서: restore(필요하면) → (멈춤 요청이 아니면) 슬라이더를 시작 값으로, 앱 다시 켜기 → 요약 → 종료 사건 → 종료 코드
    private func close(_ reason: ExitReason) {
        if reason != .completed {
            notes.append("멈춘 곳: " + (round.map { "바퀴 \($0) " } ?? "") + phase.rawValue)
        }
        closing = reason
        activity = nil  // 기다리던 일(앱 끄기, 안정, cap 읽기, 램프)은 버린다.
        activeTrace = nil
        holdStart = nil
        record(.note, detail: "끝내기 시작: \(reason.detail)")

        var actions: [Action] = []
        if reason == .completed {
            actions.append(.restoreIf(.differsFromBaseline))
        } else if wrote {
            actions.append(.restoreIf(.wrote))
        }
        if reason.isStopRequest {
            if sliderTouched {
                notes.append("멈춤 요청이라 슬라이더를 시작 값(\(startSlider))으로 돌리지 않았다")
            }
            if appWasRunning, !host.isAppRunning() {
                notes.append("멈춤 요청이라 메뉴바 앱을 다시 켜지 않았다. 직접 켜 주세요.")
            }
        } else {
            actions += [.returnSlider, .relaunchApp]
        }
        actions.append(.finish(reason))
        queue = actions
    }

    private func finish(_ reason: ExitReason, extra: String? = nil) {
        guard !isFinished else { return }
        isFinished = true
        host.releaseWakeLock()
        let message = [reason.detail, extra].compactMap { $0 }.joined(separator: "; ") + " → 종료(코드 \(reason.code))"
        let report = ReleaseReport(
            requestedRounds: options.rounds, baseline: baseline, targets: targets, records: records,
            notes: notes, restoreNotes: restoreNotes, ending: message,
            stopped: reason == .completed ? nil : reason.detail
        )
        let text = report.render()
        do {
            try output.write(summary: text)
        } catch {
            sayError("summary.txt를 쓰지 못했다: \(error.localizedDescription)")
        }
        say(text)
        record(reason.event, detail: message)
        if reason.code == LabExitCode.normal {
            say(message)
        } else {
            sayError("direct-lab release-check: \(message)")
        }
        onExit(reason.code)
    }

    // MARK: - 읽기와 기록

    private func readBoth() throws(FramebufferError) -> Values {
        Values(level: try framebuffer.read(.level), cap: try framebuffer.read(.cap))
    }

    private func readSnapshot() -> Snapshot? {
        guard let values = try? readBoth(), let position = try? slider.get() else { return nil }
        return Snapshot(level: values.level, cap: values.cap, slider: position)
    }

    /// samples.csv에 한 줄을 쓰고, 램프·hold 중이면 곡선에도 넣는다.
    private func sample(at time: TimeInterval) {
        let level = try? framebuffer.read(.level)
        let cap = try? framebuffer.read(.cap)
        let row = ReleaseSampleRow(
            tMs: time * 1000, wall: date(), round: round, phase: phase,
            level: level, cap: cap, slider: try? slider.get(), brightnessScale: scale()
        )
        if !logBroken {
            do {
                try output.write(sample: row)
            } catch {
                logBroken = true
                sayError("direct-lab release-check: samples.csv 기록 실패(\(error.localizedDescription))")
                terminate(.logFailure(error.localizedDescription))
                return
            }
        }
        guard let level, let cap else { return }
        if var active = activeTrace {
            active.trace.points.append(TracePoint(t: time - active.callTime, level: level, cap: cap))
            activeTrace = active
        }
        if phase == .hold, let holdStart {
            draft?.hold.append(TracePoint(t: time - holdStart, level: level, cap: cap))
        }
    }

    /// events.csv에 한 줄을 바로 쓴다. 열은 direct-lab과 같다(단계는 3, 원래 값은 B).
    /// 쓰기가 실패하면 끝내기를 시작한다(쓴 적이 있으면 restore). 그 뒤로는 줄을 쓰지 않는다.
    private func record(_ event: DirectEvent, key: FramebufferKey? = nil, requested: Double? = nil, detail: String = "") {
        guard !logBroken else { return }
        let row = DirectEventRow(
            time: date(), event: event, stage: .three, key: key, requestedNits: requested,
            levelNits: try? framebuffer.read(.level), capNits: try? framebuffer.read(.cap),
            originalLevelNits: baseline?.level ?? startup.level, originalCapNits: baseline?.cap ?? startup.cap,
            displayBrightnessCap: displayBrightnessCap, slider: try? slider.get(),
            state: wrote ? .written : .idle, detail: detail
        )
        do {
            try events.write(row)
        } catch {
            logBroken = true
            sayError("direct-lab release-check: events.csv 기록 실패(\(error.localizedDescription))")
            terminate(.logFailure(error.localizedDescription))
        }
    }

    private static func describe(from old: Values, to new: Values) -> String {
        "level \(old.level)→\(new.level), cap \(old.cap)→\(new.cap)"
    }
}
