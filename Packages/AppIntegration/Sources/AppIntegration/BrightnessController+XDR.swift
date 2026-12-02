import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge

/// 메뉴 "XDR" 토글, 메뉴 선택의 기억, 옛 엔진 기다리기 (#104 4단계)
///
/// 비공개 API는 부르지 않는다(P3). 엔진 드라이버의 공개 함수(`presetKind()`, `setXDR(enabled:)`, `isSwitchingPreset`)만 쓴다.
extension BrightnessController {
    // MARK: - 토글 상태

    /// 엔진에서 프리셋 종류와 전환 중 여부를 읽어 `xdrToggle`과 `isOnUnsupportedPreset`을 맞춘다.
    ///
    /// 읽는 때: probe가 끝났을 때, 메뉴를 열 때, 엔진의 프리셋 사건, `setXDR` 직후, 부스트에 들어가고 나올 때.
    /// 전환 중(`.switching`)에는 250ms마다 다시 읽고, 끝나면 멈춘다. 그 밖에는 주기 타이머가 없다(NFR-6).
    func refreshXDRToggle() {
        var toggle: XDRToggleState = .hidden
        var unsupported = false
        if engineAvailable, let kind = engine.presetKind() {
            switch kind {
            case .other:
                unsupported = true
            case .xdr, .sdr:
                if engine.isSwitchingPreset {
                    toggle = .switching(to: switchTarget())
                } else {
                    toggle = kind == .xdr ? .on : .off
                }
            }
        }
        // 전환이 끝났으면 부탁해 둔 목표를 버린다. 다음 전환은 새 부탁이나 부스트 시작·끝으로 정해진다.
        if !engine.isSwitchingPreset { requestedXDR = nil }
        if xdrToggle != toggle { xdrToggle = toggle }
        if isOnUnsupportedPreset != unsupported { isOnUnsupportedPreset = unsupported }
        updateXDRPolling()
    }

    /// 전환 중 여부가 토글이 보이는 것과 다를 때만 읽는다. `process`가 사건마다 부르므로 프리셋을 읽는 호출을 아낀다.
    func refreshXDRToggleIfSwitchingChanged() {
        let shownAsSwitching: Bool = if case .switching = xdrToggle { true } else { false }
        if engine.isSwitchingPreset != shownAsSwitching { refreshXDRToggle() }
    }

    /// 전환 목표(true면 XDR). 메뉴로 부탁한 값이 있으면 그것, 없으면 부스트 중이면 false(켤 때 전환), 아니면 true(되돌리기)다.
    /// 엔진은 목표를 알려 주지 않아 컨트롤러가 짐작한다. (Claude가 정한 것)
    private func switchTarget() -> Bool {
        if let requestedXDR { return requestedXDR }
        if case .boosting = machine.state { return false }
        return true
    }

    private func updateXDRPolling() {
        guard case .switching = xdrToggle, !isShuttingDown else {
            xdrPollWork?.cancel()
            xdrPollWork = nil
            return
        }
        guard xdrPollWork == nil else { return }
        xdrPollWork = scheduler.schedule(after: Self.xdrPollInterval) { [weak self] in
            guard let self else { return }
            xdrPollWork = nil
            refreshXDRToggle()
        }
    }

    // MARK: - 메뉴 토글

    /// 메뉴 "XDR" 토글을 눌렀다. `true`면 XDR, `false`면 Apple Display(P3-500).
    ///
    /// 종료 중이거나 토글이 `.hidden`·`.switching`이면 무시한다. 선택을 저장하고(F1) 엔진에 넘긴다.
    /// 부스트 중이어도 그대로 한다. 부스트는 유지되고 엔진이 처리한다(C). 엔진이 false를 주면(전환 못 함) 로그만 남긴다.
    public func setXDR(_ enabled: Bool) {
        guard !isShuttingDown else { return }
        switch xdrToggle {
        case .on, .off:
            break
        case .hidden, .switching:
            AppLog.controller.notice("XDR 토글을 무시함: \(String(describing: self.xdrToggle), privacy: .public)")
            return
        }
        xdrChoice?.save(enabled)
        requestedXDR = enabled
        AppLog.controller.notice("XDR 토글: \(enabled ? "켬" : "끔", privacy: .public)")
        executing {
            if !engine.setXDR(enabled: enabled) {
                AppLog.controller.notice("엔진이 XDR 전환을 시작하지 않음(프리셋을 모르거나 그 밖의 프리셋)")
            }
        }
        refreshXDRToggle()
    }

    // MARK: - 시작과 종료의 메뉴 선택 (결정 A)

    /// 시작 때 저장된 메뉴 선택이 false(P3-500)면 다시 적용한다. 이 실행에서 한 번만 한다.
    /// 프리셋 되돌리기가 돌고 있어도 바로 불러도 된다. 엔진이 다른 쪽 전환을 새 전환으로 덮고 저장소를 지운다. 사용자 선택이 SDR이므로 맞는 결과다.
    func applyStoredXDRChoiceOnce() {
        guard !xdrChoiceApplied, !isShuttingDown else { return }
        xdrChoiceApplied = true
        guard xdrChoice?.choice == false else { return }
        let started = engine.setXDR(enabled: false)
        // 목표를 아는 곳에서는 적어 둔다. 안 적으면 바로 뒤 `refreshXDRToggle()`이 부스트 중이 아니라서 XDR(true)로 짐작한다.
        if started { requestedXDR = false }
        AppLog.controller.notice("저장된 XDR 선택(끔)을 다시 적용: \(started ? "전환 시작" : "아무것도 하지 않음", privacy: .public)")
    }

    /// 종료 때 메뉴로 P3-500에 둔 상태면 XDR로 되돌린다. 선택 값은 지우지 않는다(다음 실행 때 다시 적용).
    ///
    /// 저장소에 원래 프리셋 ID가 있으면(자동 전환으로 부스트 중) 따로 하지 않는다. `reset()`이 되돌린다.
    /// `willTerminate`를 넣기 **전**에 불러야 한다: 먼저 전환을 시작해 두어야 그 뒤의 `reset()`이 흔들기를 전환 뒤로 미룬다.
    /// 그래야 흔들기와 macOS의 XDR 램프가 겹치지 않는다. (Claude가 정한 것)
    ///
    /// 전환을 시작했으면 true. 종료가 기다리는 시간을 정하는 데 쓴다(R2).
    func restoreXDRForShutdown() -> Bool {
        guard xdrChoice?.choice == false, presetRestoreStore?.savedPresetID == nil, engine.presetKind() == .sdr else { return false }
        let started = engine.setXDR(enabled: true)
        if started { requestedXDR = true }  // 종료 중이라 화면에는 안 보이지만, 목표를 아는 곳은 늘 적어 둔다.
        AppLog.shutdown.notice("메뉴로 끈 XDR을 종료 때 되돌림: \(started ? "전환 시작" : "아무것도 하지 않음", privacy: .public)")
        return started
    }

    // MARK: - 옛 엔진 기다리기 (F8, H3)

    /// 옛 엔진들이 맡긴 예약 수
    var retiredPendingWork: Int {
        retiredEngines.reduce(0) { $0 + $1.pendingWorkCount }
    }

    /// 설정을 바꿔 새 엔진을 만든 뒤 첫 probe 전에 부른다. 옛 엔진의 예약이 0이 되거나 12초가 지날 때까지 기다린다.
    /// 옛 엔진이 XDR로 되돌리는 동안(최대 약 9.5초) 새 엔진이 SDR로 바꾸려 해서 둘이 부딪히지 않게 하려는 것이다.
    /// 기다릴 것이 없으면 바로 돌아온다. 50ms 간격으로 확인한다(`shutdownPollInterval`과 같은 방법).
    func waitForRetiredEnginesIfNeeded() async {
        guard mustWaitForRetired else { return }
        guard retiredPendingWork > 0 else {
            mustWaitForRetired = false
            return
        }
        let wait = RetiredEngineWait()
        retiredWait?.finish()
        retiredWait = wait
        AppLog.prewarm.notice("옛 엔진의 되돌리기가 끝나기를 기다림: 예약 \(self.retiredPendingWork, privacy: .public)개")
        let began = scheduler.now()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            wait.continuation = continuation
            pollRetiredEngines(wait, since: began)
        }
        // 기다리는 동안 설정을 또 바꾸거나 종료가 시작됐다면 그쪽이 이 기다림을 끝냈다. 그때는 아무것도 건드리지 않는다.
        if retiredWait === wait {
            retiredWait = nil
            mustWaitForRetired = false
        }
    }

    private func pollRetiredEngines(_ wait: RetiredEngineWait, since began: ContinuousClock.Instant) {
        let pending = retiredPendingWork
        let waited = scheduler.now() - began
        if pending == 0 || waited >= Self.retiredWaitLimit {
            if pending > 0 {
                AppLog.prewarm.error("옛 엔진의 예약이 12초 안에 끝나지 않음: 남은 예약 \(pending, privacy: .public)개. 기다리지 않고 probe")
            }
            wait.finish()
            return
        }
        wait.work = scheduler.schedule(after: Self.shutdownPollInterval) { [weak self, weak wait] in
            guard let self, let wait else { return }
            pollRetiredEngines(wait, since: began)
        }
    }

    /// 기다림을 버린다(설정을 또 바꿀 때, 종료가 시작될 때). 기다리던 probe 작업은 깨어나서 스스로 물러난다.
    func cancelRetiredWait() {
        retiredWait?.finish()
        retiredWait = nil
    }
}

/// 옛 엔진을 기다리는 probe 작업 하나. 이어 달리기(continuation)와 다음 확인 예약을 들고, 끝낼 때 한 번만 깨운다.
@MainActor
final class RetiredEngineWait {
    var continuation: CheckedContinuation<Void, Never>?
    var work: (any ScheduledWork)?

    func finish() {
        work?.cancel()
        work = nil
        let waiting = continuation
        continuation = nil
        waiting?.resume()
    }
}
