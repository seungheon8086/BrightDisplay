import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge

/// 미리 데우기와 엔진 사용 가능 여부 (R6 C1 Q6, Q10, Q13)
///
/// 처음 부스트할 때 엔진이 `DisplayBrightnessCap`을 새로 읽느라 약 0.3초 늦는다(d-engine-lab §7.3-1).
/// 엔진은 `probe()`가 읽은 값을 3초 동안 쓰므로, 부스트할 것 같은 때 `probe()`를 미리 부른다.
/// 대기 중에는 주기 타이머를 두지 않는다(NFR-6).
enum WarmUpReason: String, Sendable {
    case start
    case keyReachedTop
    case menuReachedTop
    case menuOpened
    case wake
    case settingsChanged
}

extension BrightnessController {
    /// 엔진 `probe()`와 자동 밝기 읽기를 시작한다. 이미 돌고 있거나 짧은 간격 안이면 부르지 않는다.
    /// - Parameter force: 간격 거르기를 건너뛴다(시작, 설정을 바꾼 뒤).
    func warmUp(_ reason: WarmUpReason, force: Bool = false) {
        guard sliderIsUsable, !isShuttingDown else { return }
        // 부스트 중에는 엔진이 이미 돌고 있어 데울 것이 없다. probe가 한 번 실패하면 부스트가 끝나는 위험도 피한다.
        if case .boosting = machine.state { return }
        guard probeTask == nil else {
            AppLog.prewarm.info("\(reason.rawValue, privacy: .public): probe가 이미 돌고 있음")
            return
        }
        let now = scheduler.now()
        if !force, let last = lastWarmUpAt, now - last < Self.warmUpMinInterval {
            AppLog.prewarm.info("\(reason.rawValue, privacy: .public): 방금 데웠음")
            return
        }
        lastWarmUpAt = now
        AppLog.prewarm.info("미리 데우기: \(reason.rawValue, privacy: .public)")
        readAutoBrightness()
        _ = startProbe(reason)
    }

    /// 엔진 `probe()`를 시작한다. 이미 돌고 있으면 그 작업을 돌려준다.
    @discardableResult
    func startProbe(_ reason: WarmUpReason) -> Task<Void, Never> {
        if let probeTask { return probeTask }
        let driver = engine
        let task = Task { [weak self] in
            // 설정을 바꿔 엔진을 새로 만든 뒤라면, 옛 엔진의 프리셋 되돌리기가 끝나기를 먼저 기다린다(F8). 아니면 바로 돌아온다.
            await self?.waitForRetiredEnginesIfNeeded()
            guard let self, driver === engine, !isShuttingDown else { return }
            let availability = await driver.probe()
            probeFinished(availability, from: driver, reason: reason)
        }
        probeTask = task
        return task
    }

    private func probeFinished(_ availability: EngineAvailability, from driver: any BoostEngineDriver, reason: WarmUpReason) {
        // 설정을 바꿔 엔진을 새로 만들었다면 옛 엔진의 결과는 버린다.
        guard driver === engine else {
            AppLog.prewarm.info("옛 엔진의 probe 결과를 버림")
            return
        }
        probeTask = nil
        isCheckingEngine = false
        modelSupport = driver.modelSupport
        // 엔진이 쓸 수 있다고 해도, N100이 이미 1000nit 이상(덮어쓰기 없음)이면 넓힐 구간이 없어 상태 머신에는 사용 불가로 알린다 (PR 2, Q3-2).
        // 엔진 자체가 쓸 수 없는 이유(기종, 심볼 등)가 있으면 그 이유가 먼저다.
        let engineIsAvailable = availability == .available
        let effective = effectiveAvailability(availability)
        let isAvailable = effective == .available
        engineUnavailableReason = EventTranslation.unavailableReason(of: effective)
        AppLog.prewarm.notice("probe(\(reason.rawValue, privacy: .public)) → \(String(describing: effective), privacy: .public)")
        if machine.engineAvailable != isAvailable {
            send(EventTranslation.event(for: effective))
        }
        // 크래시 복구는 엔진 자체가 쓸 수 있으면 한다. 넓힐 구간이 없어 부스트를 막는 경우에도 지난번에 남은 밝기와 프리셋은 되돌려야 한다(P5).
        if engineIsAvailable {
            recoverFromCrashIfNeeded()
        }
        if isAvailable {
            applyStoredXDRChoiceOnce()
        }
        refreshXDRToggle()
        // 크래시 복구 다음. 복구가 먼저 밝기를 되돌리고, 그다음에 "직전 밝기로" 복원을 본다 (#84).
        startBrightnessProbeFinished(isAvailable: isAvailable)
    }

    /// 엔진의 probe 결과에 "넓힐 구간 없음"을 덧씌운다. 엔진이 사용 가능일 때만 바꾼다.
    private func effectiveAvailability(_ availability: EngineAvailability) -> EngineAvailability {
        guard availability == .available, let nits = n100.noBoostRangeNits else { return availability }
        return .unavailable(.noBoostRange(nits))
    }

    /// 엔진 probe 결과에는 자동 밝기가 보이지 않는다. `CoreBrightnessStatusReader`로 따로 읽어 바뀌었으면 사건으로 넣는다. (질문지 0-9)
    func readAutoBrightness() {
        statusReader.read { [weak self] result in
            guard let self, !isShuttingDown else { return }
            // 성공·실패·값 없음 모두 "끝났다"로 센다. 시작 때 "직전 밝기로" 복원이 이것을 기다린다 (#84).
            defer { startBrightnessAutoBrightnessReadFinished() }
            switch result {
            case .success(let status):
                guard let isOn = status.autoBrightnessEnabled else {
                    AppLog.prewarm.notice("자동 밝기 값이 없음")
                    return
                }
                if isOn != machine.autoBrightnessOn { send(.autoBrightnessChanged(isOn: isOn)) }
            case .failure(let error):
                AppLog.prewarm.error("자동 밝기를 읽지 못함: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - 크래시 복구 (Q13)

    /// 지난 실행이 부스트 중에 죽었거나(표식), 프리셋 되돌리기를 끝내지 못했다면(저장소의 원래 프리셋 ID, F2)
    /// probe가 available일 때 macOS 값을 되살린다. probe가 사용 불가면 그대로 두고, 다음에 available이 될 때 한다.
    ///
    /// 표식이 있었으면 알린다(프리셋 ID가 있었는지도 함께). 표식 없이 ID만 있었으면(종료 대기 3초 안에 못 끝낸 경우) 알리지 않고 로그만 남긴다(H2).
    private func recoverFromCrashIfNeeded() {
        guard crashRecoveryPending else { return }
        if case .boosting = machine.state { return }
        crashRecoveryPending = false
        let hadPresetID = presetRestoreStore?.savedPresetID != nil
        AppLog.controller.notice("지난 실행의 되돌릴 것을 되돌림: 크래시 표식 \(self.launchCrashMarkerWasSet, privacy: .public), 저장된 프리셋 \(hadPresetID, privacy: .public)")
        engine.restoreSystemValues()
        crashMarker.set(false)
        if launchCrashMarkerWasSet { showNotice(.crashRecovered(presetRestored: hadPresetID)) }
    }
}
