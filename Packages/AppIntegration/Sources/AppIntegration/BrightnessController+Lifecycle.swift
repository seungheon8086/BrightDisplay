import BrightnessCore
import Foundation
import SystemBridge

/// 잠자기·잠금, 긴급 해제, 종료 (R6 C1 Q11, Q12). 깨어날 때 슬라이더를 다시 읽어 넣는다 (#82).
extension BrightnessController {
    // MARK: - 긴급 해제 (FR-8, P5)

    /// 긴급 해제. 어떤 상태에서도 엔진을 `reset`한다.
    public func emergencyRelease() {
        AppLog.controller.notice("긴급 해제")
        cancelPendingRestore("긴급 해제")
        send(.emergencyRelease)
    }

    // MARK: - 잠자기·잠금 (Q12-1)

    /// 시스템 알림 하나를 받는다. 이유가 겹쳐도 `willSleep`/`didWake`는 한 번씩만 상태 머신에 넣는다.
    public func handle(_ event: SystemEvent) {
        switch event {
        case .willSleep: setSleepReason(.systemSleep, active: true)
        case .didWake: setSleepReason(.systemSleep, active: false)
        case .screensDidSleep: setSleepReason(.screenSleep, active: true)
        case .screensDidWake: setSleepReason(.screenSleep, active: false)
        case .screenLocked: setSleepReason(.screenLocked, active: true)
        case .screenUnlocked: setSleepReason(.screenLocked, active: false)
        }
    }

    func setSleepReason(_ reason: SleepReasons.Reason, active: Bool) {
        guard !isShuttingDown else { return }
        // 이유가 걸리는 순간 OSD를 곧바로 숨긴다. 이미 다른 이유가 걸려 있어도 마찬가지다.
        if active {
            osd.hide()
            cancelPendingRestore("잠자기·잠금 이유가 걸림")
        }
        let transition = sleepReasons.set(reason, active: active)
        AppLog.sleep.notice("\(String(describing: reason), privacy: .public) \(active ? "걸림" : "풀림", privacy: .public) → 걸린 이유 \(String(describing: self.sleepReasons.active), privacy: .public), 알림 \(transition.map { String(describing: $0) } ?? "없음", privacy: .public)")
        // 이유가 하나라도 걸려 있으면 HDR을 읽지 않고, 모두 풀리면 다시 읽는다(#84).
        updateHDRWatch()
        switch transition {
        case .becameAsleep:
            wakeTask?.cancel()
            wakeTask = nil
            send(.willSleep)
        case .becameAwake:
            wake()
        case nil:
            break
        }
    }

    /// 모든 이유가 풀렸다. 먼저 `probe()`를 한 번 하고, 부스트 중 잠들었다면 슬라이더를 다시 읽어 넣은 뒤 `didWake`를 넣는다 (#82).
    ///
    /// 일시 정지 중에는 슬라이더 값이 상태 머신에 들어가지 않는다. 그 사이 사용자가 밝기 키로 슬라이더를 내렸다면
    /// `didWake`가 부스트를 되살려 `apply`와 `reset`이 한 번씩 헛돌 수 있으니, 깨기 직전에 읽은 값을 먼저 넣는다.
    /// 상태 머신은 `paused`에서 값을 기억만 하고, 이어지는 `didWake`가 그 값을 본다.
    private func wake() {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            guard let self else { return }
            if let running = probeTask { await running.value }
            if sliderIsUsable {
                readAutoBrightness()
                await startProbe(.wake).value
            }
            // 기다리는 동안 다시 잠들었거나 종료가 시작됐다면 깨우지 않는다.
            guard !Task.isCancelled, !isShuttingDown, sleepReasons.isEmpty else { return }
            rereadSliderOnWake()
            send(.didWake)
        }
    }

    /// 일시 정지 상태로 깨어날 때만 macOS 슬라이더를 읽어 상태 머신에 넣는다 (#82).
    /// 엔진이 예약한 일이 남아 있거나(잠들 때 시작한 흔들기) 읽지 못하면 넣지 않는다.
    private func rereadSliderOnWake() {
        guard machine.state.isPaused else { return }
        let pending = pendingEngineWork
        if pending > 0 {
            AppLog.sleep.notice("깨어날 때 엔진이 슬라이더를 흔드는 중이라 읽지 않음 (예약 \(pending, privacy: .public)개)")
            return
        }
        guard let read = runner.currentSliderValue() else {
            AppLog.sleep.notice("깨어날 때 슬라이더를 읽지 못함")
            return
        }
        let value = EventTranslation.wakeSliderValue(read)
        AppLog.sleep.notice("깨어날 때 슬라이더 \(read, format: .fixed(precision: 6), privacy: .public) 읽음 → \(value, format: .fixed(precision: 6), privacy: .public)으로 넣음")
        send(.systemBrightnessChanged(to: value))
    }

    // MARK: - 종료 (Q12-2, P5)

    /// 종료 준비. 엔진을 reset하고, 키 탭과 긴급 키를 풀고, 엔진의 되돌리기 예약이 0이 될 때까지(최대 3초, 프리셋 되돌리기가 있으면 10초(R2)) 기다린 뒤 `completion`을 부른다.
    ///
    /// 순서: 메뉴로 끈 XDR을 되돌리기 시작(결정 A) → `willTerminate` 사건 처리(→ `resetBoost`) → 미뤄 둔 apply 취소 → 키 탭 `stop()` → `cleanup`(긴급 키 해제) → 예약 0 대기.
    /// 엔진의 reset 흔들기는 약 1초 걸리고 타이머로 돈다. 앱이 바로 끝나면 슬라이더를 되돌리는 단계가 사라진다.
    /// 이미 종료 중이면 `completion`만 더해 두고 같은 대기가 끝날 때 함께 부른다.
    public func shutDown(cleanup: @escaping @MainActor () -> Void = {}, completion: @escaping @MainActor () -> Void) {
        if isShuttingDown {
            shutdownCompletions.append(completion)
            return
        }
        isShuttingDown = true
        updateHDRWatch()
        shutdownCompletions = [completion]
        let began = scheduler.now()
        AppLog.shutdown.notice("종료 시작")
        osd.hide()
        flushPendingOSDSave()
        // 부스트를 풀기 전 위치를 저장한다. `willTerminate`가 위치를 1.0으로 바꾸기 전에 해야 한다 (#84, Q2-4).
        saveLastPositionForShutdown()
        cancelPendingRestore("종료 시작")

        probeTask?.cancel()
        wakeTask?.cancel()
        cancelRetiredWait()
        xdrPollWork?.cancel()
        xdrPollWork = nil
        // 프리셋 되돌리기가 있는 종료인지 정한다(R2). 엔진의 `reset()`이 저장된 ID로 되돌리므로 `willTerminate` 전에 저장소를 본다.
        var restoresPreset = presetRestoreStore?.savedPresetID != nil
        // 메뉴로 끈 XDR은 `willTerminate`보다 먼저 되돌리기 시작한다. 그 뒤의 `reset()`이 흔들기를 전환 뒤로 미룬다.
        if restoreXDRForShutdown() { restoresPreset = true }
        eventQueue.append(.willTerminate)
        // `send`는 종료 중에 다른 사건을 버리므로 같은 규칙으로 직접 처리한다.
        if !isProcessing { drainForShutdown() }
        // `reset()`이 전환을 시작했을 수 있으니 처리 뒤에 한 번 더 본다.
        if engine.isSwitchingPreset || retiredEngines.contains(where: { $0.isSwitchingPreset }) { restoresPreset = true }
        runner.cancelPending()
        keyInput.stop()
        cleanup()
        let limit = restoresPreset ? Self.shutdownPresetWaitLimit : Self.shutdownWaitLimit
        AppLog.shutdown.notice("종료 대기 상한 \(Int(limit.components.seconds), privacy: .public)초\(restoresPreset ? ": 프리셋 되돌리기 있음" : "", privacy: .public)")
        waitForEngineWork(since: began, limit: limit)
    }

    private func drainForShutdown() {
        isProcessing = true
        defer { isProcessing = false }
        while !eventQueue.isEmpty {
            let event = eventQueue.removeFirst()
            let actions = machine.handle(event)
            syncFromMachine()
            runner.run(actions)
        }
    }

    /// 지금 엔진들(새 엔진과 옛 엔진)이 맡긴 예약 수
    var pendingEngineWork: Int {
        engine.pendingWorkCount + retiredEngines.reduce(0) { $0 + $1.pendingWorkCount }
    }

    private func waitForEngineWork(since began: ContinuousClock.Instant, limit: Duration) {
        let waited = scheduler.now() - began
        let remaining = pendingEngineWork
        if remaining == 0 || waited >= limit {
            let seconds = Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18
            AppLog.shutdown.notice("종료 준비 끝: 남은 예약 \(remaining, privacy: .public)개, 기다린 시간 \(seconds, privacy: .public)초")
            shutdownWork = nil
            // 열린 블랙박스 덩어리가 있으면 끝 줄을 쓰고 읽기를 멈춘다. 이미 기다리는 중이라 종료가 더 늦어지지 않는다.
            blackBox?.appWillTerminate()
            let completions = shutdownCompletions
            shutdownCompletions = []
            for completion in completions { completion() }
            return
        }
        shutdownWork = scheduler.schedule(after: Self.shutdownPollInterval) { [weak self] in
            self?.waitForEngineWork(since: began, limit: limit)
        }
    }
}
