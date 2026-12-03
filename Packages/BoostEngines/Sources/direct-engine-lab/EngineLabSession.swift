import BoostEngines
import Foundation
import LabSupport
import SystemBridge

/// events.csv에 한 줄을 더하는 곳. 실제 구현은 `EventLogFile`이고, 테스트는 가짜로 바꾼다.
@MainActor
protocol EngineLabSink: AnyObject {
    func append(_ row: EngineLabRow) throws
}

/// direct-engine-lab의 명령 처리, 기록, 안전 장치 (#46)
///
/// 쓰기는 모두 엔진(`apply`, `reset`)을 거친다. 도구는 프레임버퍼·슬라이더를 읽기만 한다.
///
/// ## 기록
/// - 엔진이 켜져 있으면(스냅숏 소스가 돌면) 엔진이 받는 스냅숏을 그대로 쓴다. `sample`은 1초에 한 번이다.
/// - 꺼져 있으면 1초마다 레벨·cap·슬라이더·NSScreen headroom만 직접 읽어 `sample`을 쓴다(CoreBrightness는 읽지 않는다).
///
/// ## 종료 (모든 경로가 `terminate` 하나로 온다)
/// `reset()` → 프리셋 되돌리기와 흔들기가 끝날 때까지(엔진 예약이 0이 될 때까지, 최대 12초) 런 루프를 돌리며 기다림 → 이유 사건 한 줄 → 종료 코드.
/// 기다리는 동안 신호나 긴급 키가 한 번 더 오면 바로 끝낸다. 다른 명령과 종료 이유는 받지 않는다.
@MainActor
final class EngineLabSession {
    nonisolated static let autoExit: Duration = .seconds(120)
    nonisolated static let sampleInterval: Duration = .seconds(1)
    /// 켜져 있는 동안 스냅숏(0.25초마다)에서 sample을 고를 때, 앞 sample에서 이만큼 지났으면 쓴다(타이머 흔들림 반 틱 여유).
    nonisolated static let sampleMinimumGap: Duration = .milliseconds(875)
    /// 종료 때 프리셋 되돌리기와 흔들기를 기다리는 최대 시간. 되돌리기는 3초 × 2 + 안정 대기 2.5초, 흔들기는 약 1초라 최대 약 9.5초다(#104).
    nonisolated static let maxExitWait: Duration = .seconds(12)

    /// 종료 이유
    enum ExitReason: Equatable {
        case quit
        case eof
        case timeout
        case hotkey
        case signal(Int32)
        case logFailure(String)
        /// probe()가 available이 아니다. 케이스 이름을 담는다
        case unavailable(String)

        var event: EngineLabEvent {
            switch self {
            case .quit, .eof: .quit
            case .timeout: .timeout
            case .hotkey: .hotkey
            case .signal: .signal
            case .logFailure, .unavailable: .error
            }
        }

        var detail: String {
            switch self {
            case .quit: "quit 명령"
            case .eof: "표준 입력 닫힘(EOF)"
            case .timeout: "마지막 명령 뒤 \(EngineLabSession.autoExit.components.seconds)초"
            case .hotkey: "⌃⌥⌘B"
            case .signal(let number): number == SIGINT ? "SIGINT" : number == SIGTERM ? "SIGTERM" : "신호 \(number)"
            case .logFailure(let message): "기록 실패(\(message))"
            case .unavailable(let reason): "probe: 사용 불가 \(reason)"
            }
        }

        var code: Int32 {
            switch self {
            case .quit, .eof: LabExitCode.normal
            case .timeout: LabExitCode.timeout
            case .hotkey: LabExitCode.hotkey
            case .signal(let number): LabExitCode.signal(number)
            case .logFailure, .unavailable: LabExitCode.failure
            }
        }

        /// 기다리는 중에 오면 기다림을 끊는 이유(사용자가 한 번 더 누름)
        var cutsWait: Bool {
            switch self {
            case .hotkey, .signal: true
            default: false
            }
        }
    }

    // MARK: - 의존

    private let engine: DirectEngine
    private let system: RecordingDirectSystem
    private let screen: any ScreenHeadroomReading
    private let sink: any EngineLabSink
    /// 엔진에 넣은 HDR 정책. 엔진 설정은 정책을 만드는 클로저뿐이라 어떤 것을 골랐는지 기록하려고 따로 받는다.
    private let hdrPolicy: HDRPolicyChoice
    /// 도구 자신의 타이머(자동 종료, 꺼진 동안 sample, 종료 대기 상한). 엔진 예약과 섞이지 않게 감싼 시스템이 아닌 쪽으로 받는다.
    private let schedule: @MainActor (Duration, @escaping @MainActor () -> Void) -> any ScheduledWork
    private let date: () -> Date
    private let say: (String) -> Void
    private let sayError: (String) -> Void
    private let onExit: (Int32) -> Void

    // MARK: - 상태

    /// 도구가 아는 엔진 상태. 성공한 `apply`로 켜지고 `off`·오류·`turnedOff`로 꺼진다.
    private(set) var target: Double?
    private(set) var backedOffForHDR = false
    private var latest: DisplaySnapshot?
    private var lastSampleAt: ContinuousClock.Instant?
    private var autoExitWork: (any ScheduledWork)?
    private var offSampleWork: (any ScheduledWork)?
    private var exitWaitWork: (any ScheduledWork)?
    private var exiting: (reason: ExitReason, since: ContinuousClock.Instant)?
    private var logBroken = false
    /// `engine.apply` 안에서 나온 줄과 터미널 글. apply가 돌아온 뒤 `command`·`reject` 줄 다음에 쓴다. apply 밖이면 nil
    private var applyBuffer: (rows: [EngineLabRow], output: [() -> Void])?
    private(set) var isFinished = false
    private(set) var isStarted = false

    init(
        engine: DirectEngine, system: RecordingDirectSystem, screen: any ScreenHeadroomReading, sink: any EngineLabSink,
        hdrPolicy: HDRPolicyChoice,
        schedule: @escaping @MainActor (Duration, @escaping @MainActor () -> Void) -> any ScheduledWork,
        date: @escaping () -> Date = Date.init,
        say: @escaping (String) -> Void, sayError: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void
    ) {
        self.engine = engine
        self.system = system
        self.screen = screen
        self.sink = sink
        self.hdrPolicy = hdrPolicy
        self.schedule = schedule
        self.date = date
        self.say = say
        self.sayError = sayError
        self.onExit = onExit

        engine.onEvent = { [weak self] in self?.engineEvent($0) }
        system.onSnapshot = { [weak self] in self?.snapshotArrived($0) }
        system.onSourceRunningChanged = { [weak self] in self?.sourceRunningChanged($0) }
    }

    private var nativeMax: Double { engine.configuration.nativeMaxNits }

    // MARK: - 시작

    /// probe() 뒤 시작 사건을 쓰고 명령을 받을 준비를 한다. 시작했으면 true(표준 입력을 읽기 시작해도 된다).
    /// available이 아니면 이유를 보여 주고 종료한다(코드 1). probe()는 읽기만 한다.
    func start(pid: Int32, outputPath: String) async -> Bool {
        let availability = await engine.probe()
        guard !isFinished, exiting == nil else { return false }  // probe 도중 신호·긴급 키
        if case .unavailable(let reason) = availability {
            sayError("probe: 사용 불가 — \(reason.korean)")
            terminate(.unavailable(reason.caseText))
            return false
        }
        let support = engine.modelSupport.map { $0 == .supported ? "supported" : "experimental" } ?? "?"
        let follows = engine.configuration.followsSystemAutoBrightness
        let checksHeadroom = engine.configuration.checksHeadroomAgreement
        let switchesPreset = engine.configuration.switchesPresetWhileBoosting
        let realModel = system.realModelIdentifier()
        let n100Decision = NativeMaxDecision.decide(pair: engine.presetPair)
        isStarted = true
        record(.start, detail: "pid=\(pid) probe=available support=\(support) native_max=\(EngineLabRow.number(nativeMax)) "
            + "follow_auto_brightness=\(follows ? 1 : 0) switch_preset=\(switchesPreset ? 1 : 0) preset=\(EngineLabRow.presetName(engine.presetKind())) "
            + "model=\(realModel ?? "-") pretend_model=\(system.pretendModel ?? "-") pair=\(engine.presetPair == nil ? "none" : "found") "
            + "n100_decision=\(n100Decision.caseText) "
            + "out=\(outputPath) headroom_check=\(checksHeadroom ? 1 : 0) hdr_policy=\(hdrPolicy.rawValue)")
        say("""
            direct-engine-lab 시작 (pid \(pid))
            기록: \(outputPath)
            probe: available, 기종 지원 \(support)\(support == "experimental" ? " (시험하지 않은 기종)" : "")
            기종: \(modelStartupText(real: realModel))
            프리셋 짝: \(pairStartupText())
            N100 판정(보여 주기만, lab은 --native-max를 씀): \(n100Decision.korean)
            설정: N100 \(EngineLabRow.number(nativeMax))nit, 자동 밝기 따름 \(follows ? "켬" : "끔")
            headroom 일치 확인: \(checksHeadroom ? "켬" : "끔(시험용, NSScreen 값만 씀)")
            HDR 정책(XDR 프리셋): \(hdrPolicy.startupText), SDR·그 밖의 프리셋은 늘 stay
            프리셋: \(presetStartupText(switchesPreset: switchesPreset))
            명령: nits <n> | off | release | suspend | status | xdr on|off | preset | note <글> | extend(빈 줄) | quit
            안전: 마지막 명령 뒤 \(Self.autoExit.components.seconds)초에 자동 종료, ⌃⌥⌘B, Ctrl+C
            """)
        restartAutoExit()
        if !system.sourceIsRunning { startOffSampling() }
        return true
    }

    // MARK: - 명령

    func handle(line: String) {
        guard !isFinished else { return }
        if exiting != nil {
            say("종료 준비 중(흔들기 기다림)이라 명령을 받지 않는다.")
            return
        }
        let command: EngineLabCommand
        switch EngineLabCommand.parse(line) {
        case .failure(let error):
            // 해석할 수 없는 줄은 무시한다. 엔진 상태와 타이머는 그대로다.
            sayError("명령 오류: \(error)")
            record(.error, detail: "명령 해석 실패: \(error) [입력: \(line)]")
            return
        case .success(let parsed):
            command = parsed
        }

        restartAutoExit()
        switch command {
        case .nits(let nits): apply(nits, input: line)
        case .off:
            engine.reset()
            target = nil
            backedOffForHDR = false
            record(.command, detail: "off")
            say("꺼짐(reset). 흔들기 약 1초")
        case .release:
            engine.release()
            target = nil
            backedOffForHDR = false
            record(.command, detail: "release")
            say("꺼짐(release). 램프로 내려온 뒤 확인되면 흔들지 않음")
        case .suspend:
            engine.resetKeepingPreset()
            target = nil
            backedOffForHDR = false
            record(.command, detail: "suspend")
            say("꺼짐(suspend). 레벨·cap만 흔들어 되돌리고 프리셋과 저장소의 원래 프리셋 ID는 둔다. 프리셋까지 되돌리려면 off")
        case .status:
            let text = statusText()
            record(.command, targetNits: target, detail: "status; \(text)")
            say(text)
        case .xdr(let enabled):
            let started = engine.setXDR(enabled: enabled)
            let word = enabled ? "on" : "off"
            record(.command, targetNits: target, detail: "xdr \(word); \(started ? "전환 시작" : "아무것도 하지 않음(프리셋을 모르거나 그 밖의 프리셋)")")
            say(started ? "xdr \(word): 전환을 시작했다(이미 그쪽이면 아무것도 하지 않음). 결과는 엔진 사건으로 나온다"
                : "xdr \(word): 아무것도 하지 않았다. 프리셋을 읽지 못하거나 그 밖의 프리셋이다")
        case .preset:
            let kind = engine.presetKind()
            record(.command, targetNits: target, detail: "preset; \(kind.map { EngineLabRow.presetName($0) } ?? "모름")")
            say("프리셋: \(kind.map { $0.korean } ?? "모름(읽지 못하거나 전환을 못 씀)")")
        case .note(let text):
            record(.note, targetNits: target, detail: text)
            say("기록: \(text)")
        case .extend:
            record(.command, targetNits: target, detail: "extend")
        case .quit:
            terminate(.quit)
        }
    }

    /// `engine.apply`는 던지지 않고도 그 안에서 엔진을 끌 수 있다(램프 첫 단계·cap 쓰기의 다시 읽기, 소스 첫 틱).
    /// 그래서 목표는 부르기 **전에** 정하고 `turnedOff`가 지우게 한다. apply 안에서 나온 줄(엔진 사건, sample)은
    /// 모아 두었다가 `command`(또는 `reject`) 줄 다음에 쓴다. 원인 줄이 결과 줄보다 먼저 오게 하기 위해서다.
    private func apply(_ nits: Double, input: String) {
        let commandTime = date()
        if nits > nativeMax {
            target = nits
        } else {
            // N100이면 엔진은 끈다(reset과 같다). NaN도 여기로 오고, 엔진이 거부한다.
            target = nil
            backedOffForHDR = false
        }
        applyBuffer = ([], [])
        var failure: BoostEngineError?
        do throws(BoostEngineError) {
            try engine.apply(targetNits: nits)
        } catch {
            failure = error
        }
        let buffered = applyBuffer ?? ([], [])
        applyBuffer = nil

        if let failure {
            target = nil  // 엔진은 어떤 오류 뒤에도 꺼져 있다.
            backedOffForHDR = false
            let message = "\(failure.caseText): \(failure.korean(nativeMax: nativeMax)); 엔진 꺼짐 [입력: \(input)]"
            record(.reject, at: commandTime, targetNits: nits, detail: message)
            sayError("거부: \(message)")
        } else if nits > nativeMax {
            record(.command, at: commandTime, targetNits: nits, detail: "nits")
            say("apply \(EngineLabRow.number(nits))nit 받음. 값이 모이면 쓴다(보통 바로, 늦어도 약 1초)")
        } else {
            record(.command, at: commandTime, targetNits: nits, detail: "nits; N100과 같아 끔(reset)")
            say("N100과 같아 꺼짐(reset)")
        }
        for row in buffered.rows { append(row) }
        buffered.output.forEach { $0() }
    }

    // MARK: - 엔진에서 오는 것

    private func engineEvent(_ event: DirectEngineEvent) {
        switch event {
        case .turnedOff:
            target = nil
            backedOffForHDR = false
        case .backedOffForHDR: backedOffForHDR = true
        case .resumedAfterHDR: backedOffForHDR = false
        default: break
        }
        record(.engine(event), targetNits: target, detail: event.valuesText)
        let line = "엔진 사건 \(event.caseName)\(event.valuesText.isEmpty ? "" : " (\(event.valuesText))"): \(event.korean)"
        switch event {
        case .turnedOff, .resetUnverified, .overwritten: output { [sayError] in sayError(line) }
        default: output { [say] in say(line) }
        }
    }

    /// 터미널 글. `engine.apply` 안이면 apply 결과 글 뒤로 미룬다.
    private func output(_ show: @escaping () -> Void) {
        if applyBuffer != nil {
            applyBuffer?.output.append(show)
        } else {
            show()
        }
    }

    /// 엔진이 받는 스냅숏. 엔진보다 먼저 온다.
    private func snapshotArrived(_ snapshot: DisplaySnapshot) {
        latest = snapshot
        guard isStarted, !isFinished else { return }
        if let last = lastSampleAt, snapshot.takenAt - last < Self.sampleMinimumGap { return }
        lastSampleAt = snapshot.takenAt
        record(.sample, targetNits: target, snapshot: snapshot, detail: "source=engine")
    }

    private func sourceRunningChanged(_ running: Bool) {
        if running {
            offSampleWork?.cancel()
            offSampleWork = nil
            lastSampleAt = nil
        } else {
            latest = nil
            if isStarted, !isFinished { startOffSampling() }
        }
    }

    // MARK: - 꺼진 동안 직접 읽기

    private func startOffSampling() {
        offSampleWork?.cancel()
        offSampleWork = schedule(Self.sampleInterval) { [weak self] in self?.offSampleTick() }
    }

    private func offSampleTick() {
        offSampleWork = nil
        guard !isFinished, !system.sourceIsRunning else { return }
        record(.sample, targetNits: target, detail: "source=direct")
        startOffSampling()
    }

    /// 엔진이 꺼진 동안 그 순간 읽은 값. CoreBrightness 값과 HDR 판단, 자동 밝기는 비어 있다.
    private func directReading() -> DisplaySnapshot {
        DisplaySnapshot(
            takenAt: system.now(),
            level: try? system.framebuffer?.read(.level),
            nitsCap: try? system.framebuffer?.read(.cap),
            screenHeadroom: screen.currentHeadroom(),
            sliderPosition: try? system.slider?.get()
        )
    }

    // MARK: - 종료

    /// 모든 종료 경로가 여기로 온다. 여러 번 불러도 된다.
    func terminate(_ reason: ExitReason) {
        guard !isFinished else { return }
        if let first = exiting {
            guard reason.cutsWait else { return }
            finish(reason, extra: "\(first.reason.detail) 뒤 되돌리기·흔들기를 기다리는 중 다시 받음 → 기다리지 않음")
            return
        }
        exiting = (reason, system.now())
        autoExitWork?.cancel()
        autoExitWork = nil
        let restoring = engine.configuration.presetRestoreStore?.savedPresetID != nil
        engine.reset()
        target = nil
        backedOffForHDR = false
        if system.engineWorkIsIdle {
            finish(reason, extra: "reset, 기다릴 되돌리기·흔들기 없음")
            return
        }
        let waiting = restoring ? "프리셋을 원래대로 되돌리고 흔들기가 끝날 때까지" : "흔들기가 끝날 때까지"
        say("reset: \(waiting) 기다린다(최대 \(Self.maxExitWait.components.seconds)초). 바로 끝내려면 한 번 더 Ctrl+C 또는 ⌃⌥⌘B")
        system.onEngineWorkIdle = { [weak self] in
            guard let self, let exiting = self.exiting else { return }
            self.finish(exiting.reason, extra: "reset, 되돌리기·흔들기 끝남(\(self.elapsedText(since: exiting.since)))")
        }
        exitWaitWork = schedule(Self.maxExitWait) { [weak self] in
            guard let self, let exiting = self.exiting else { return }
            self.finish(exiting.reason, extra: "reset, 되돌리기·흔들기가 \(Self.maxExitWait.components.seconds)초 안에 끝나지 않음")
        }
    }

    private func finish(_ reason: ExitReason, extra: String) {
        guard !isFinished else { return }
        isFinished = true
        system.onEngineWorkIdle = nil
        exitWaitWork?.cancel()
        offSampleWork?.cancel()
        autoExitWork?.cancel()
        let message = "\(reason.detail); \(extra) → 종료(코드 \(reason.code))"
        record(reason.event, detail: message)
        if reason.code == LabExitCode.normal {
            say(message)
        } else {
            sayError("direct-engine-lab: \(message)")
        }
        onExit(reason.code)
    }

    private func restartAutoExit() {
        autoExitWork?.cancel()
        autoExitWork = schedule(Self.autoExit) { [weak self] in self?.terminate(.timeout) }
    }

    // MARK: - 기록

    /// 한 줄을 바로 쓴다. 값 열은 `snapshot`, 없으면 엔진이 켜져 있을 때 마지막 스냅숏, 꺼져 있으면 그 순간 직접 읽은 값이다.
    /// 쓰기가 실패하면 reset 후 종료한다(기록 없는 측정을 막는다).
    /// 값(목표, 스냅숏, 시각)은 부른 순간 정한다. `engine.apply` 안이면 줄을 모아 두기만 한다.
    private func record(
        _ event: EngineLabEvent, at time: Date? = nil, targetNits: Double? = nil, snapshot: DisplaySnapshot? = nil, detail: String = ""
    ) {
        guard !logBroken else { return }
        let values = snapshot ?? (system.sourceIsRunning ? latest : nil) ?? directReading()
        let row = EngineLabRow(
            time: time ?? date(), event: event, targetNits: targetNits, snapshot: values, detail: detail, preset: engine.presetKind())
        if applyBuffer != nil {
            applyBuffer?.rows.append(row)
            return
        }
        append(row)
    }

    private func append(_ row: EngineLabRow) {
        guard !logBroken else { return }
        do {
            try sink.append(row)
        } catch {
            logBroken = true
            sayError("direct-engine-lab: 기록 실패(\(error.localizedDescription))")
            terminate(.logFailure(error.localizedDescription))
        }
    }

    // MARK: - 글

    private func statusText() -> String {
        let state: String
        if let target {
            state = backedOffForHDR ? "켜짐(목표 \(EngineLabRow.number(target))nit, HDR로 물러남)" : "켜짐(목표 \(EngineLabRow.number(target))nit)"
        } else {
            state = system.engineWorkIsIdle ? "꺼짐" : "꺼짐(되돌리기·흔들기 중)"
        }
        let running = system.sourceIsRunning
        let values = (running ? latest : nil) ?? directReading()
        func n(_ value: Double?) -> String { value.map { "\($0)" } ?? "-" }
        func b(_ value: Bool?) -> String { value.map { $0 ? "1" : "0" } ?? "-" }
        var text = "엔진 \(state) | level \(n(values.level)) cap \(n(values.nitsCap)) headroom \(n(values.screenHeadroom))"
        text += " slider \(n(values.sliderPosition.map { Double($0) }))"
        // 프리셋 종류와 전환 대기 여부(#104). 전환 대기는 "아직 쓰지 않는 중"이라는 뜻이다.
        let presetText = engine.presetKind().map { $0.korean } ?? "모름"
        text += " | 프리셋 \(presetText)\(engine.isSwitchingPreset ? "(전환 대기 중)" : "")"
        // 잠자기 시험(suspend)에서 원래 프리셋 ID가 남는지 본다. 저장소가 없으면(자동 전환을 끈 설정) 항목을 보이지 않는다.
        if let store = engine.configuration.presetRestoreStore {
            let savedText: String
            switch store.savedPresetID {
            case nil: savedText = "없음"
            case engine.presetPair?.xdr.id: savedText = "XDR"
            default: savedText = "그 밖의 프리셋"
            }
            text += " | 저장된 원래 프리셋: \(savedText)"
        }
        if running {
            text += " | cbd headroom \(n(values.cbdHeadroom?.value)) requested \(n(values.cbdRequestedHeadroom?.value))"
            text += " effective \(n(values.cbdEffectiveHeadroom?.value))"
            text += " DisplayBrightnessCap \(n(values.brightnessCap?.value)) hdr \(b(values.hdrVisible)) auto \(b(values.autoBrightness?.value))"
            text += " | 스냅숏 \(elapsedText(since: values.takenAt)) 전"
        } else {
            text += " | 직접 읽음(CoreBrightness 없음)"
        }
        // 기본(켬)일 때는 줄 모양이 그대로이고, 시험용으로 끈 때만 보인다.
        if !engine.configuration.checksHeadroomAgreement { text += " | headroom 확인 끔" }
        // SDR 프리셋과 그 밖의 프리셋은 늘 stay다. `--hdr-policy`는 XDR 프리셋(과 프리셋을 모를 때)의 정책이다.
        let policyText: String
        switch engine.presetKind() {
        case .sdr, .other: policyText = "stay(SDR 프리셋)"
        case .xdr, nil: policyText = hdrPolicy.rawValue
        }
        text += " | HDR 정책 \(policyText)"
        return text
    }

    private func presetStartupText(switchesPreset: Bool) -> String {
        let kind = engine.presetKind().map { $0.korean } ?? "모름(읽지 못하거나 전환을 못 씀)"
        guard switchesPreset else { return "지금 \(kind), 자동 전환 끔(--switch-preset 없음)" }
        guard let pair = engine.presetPair else { return "지금 \(kind), 자동 전환 켬이지만 XDR·SDR 짝을 못 찾아 전환하지 않는다" }
        return """
            지금 \(kind), 자동 전환 켬
            ⚠️ 원래 프리셋 ID는 메모리에만 적어 둔다. lab이 죽으면 되돌리지 않는다. 그때는 직접 되돌린다:
               swift run probe preset set \(pair.xdr.id)
            """
    }

    private func modelStartupText(real: String?) -> String {
        let realText = real ?? "알 수 없음"
        guard let pretend = system.pretendModel else { return realText }
        return "진짜 \(realText), --pretend-model로 \(pretend)를 덮어씀(엔진은 \(pretend)로 판정)"
    }

    private func pairStartupText() -> String {
        guard let pair = engine.presetPair else { return "못 찾음(자동 전환 없음, 부스트는 막지 않음)" }
        return "찾음 — XDR \(pair.xdr.name) / SDR \(pair.sdr.name)"
    }

    private func elapsedText(since start: ContinuousClock.Instant) -> String {
        let (seconds, attoseconds) = (system.now() - start).components
        let value = Double(seconds) + Double(attoseconds) / 1e18
        return String(format: "%.2f초", value)
    }
}
