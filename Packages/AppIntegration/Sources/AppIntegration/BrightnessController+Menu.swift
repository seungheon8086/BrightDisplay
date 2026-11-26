import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge

/// 메뉴 화면이 부르는 것: 슬라이더, 메뉴 열기, 키 권한, 설정 (R6 C1 Q10, Q14)
extension BrightnessController {
    /// 메뉴 2색 슬라이더를 움직였다. 0.0–2.0. 칸에 맞추지 않는다.
    public func menuSliderMoved(to value: Double) {
        // 100% 아래에서 위로 올라가는 순간 곧 부스트한다. 아직 일반 상태일 때 미리 데운다 (Q6).
        if case .normal(let position) = machine.state, position < 1.0, value >= 1.0 {
            warmUp(.menuReachedTop)
        }
        send(.menuSliderMoved(to: value))
    }

    /// 메뉴를 열었다. 슬라이더를 다시 읽고, 키 권한을 확인하고, 미리 데운다.
    public func menuOpened() {
        guard !isShuttingDown else { return }
        // 일시 정지 중에는 읽지 않는다(깨어날 때 본다).
        if !machine.state.isPaused, let value = runner.currentSliderValue() {
            send(.systemBrightnessChanged(to: value))
        }
        // 대화상자 없이 권한만 확인한다(`AXIsProcessTrusted`). 생겼으면 키 입력을 다시 시작한다 (Q10).
        if keyStatus == .permissionDenied || keyStatus == .stopped, isAccessibilityTrusted() {
            AppLog.keys.notice("메뉴를 열 때 권한이 생긴 것을 확인해 키 입력을 다시 시작")
            startKeyInput()
        }
        warmUp(.menuOpened)
    }

    /// 탭이 내려간 뒤(`disabled`, `tapCreationFailed`) 메뉴의 "다시 켜기" 버튼
    public func restartKeyInput() {
        guard !isShuttingDown else { return }
        startKeyInput()
    }

    // MARK: - 설정 (Q14)

    /// N100을 바꾼다. `NativeMaxNits`가 받는 값(0 초과 1000 미만, NaN 거부)만 저장한다.
    /// 밖이면 저장하지 않고 `nativeMaxNitsError`에 이유를 둔다.
    /// 바뀌었으면 부스트를 끄고 상태 머신·엔진을 새로 만든다.
    /// - Returns: 받아들였으면 true
    @discardableResult
    public func setNativeMaxNits(_ value: Double) -> Bool {
        let n100: NativeMaxNits
        do {
            n100 = try NativeMaxNits(value)
        } catch {
            nativeMaxNitsError = error
            AppLog.settings.error("N100 \(value, privacy: .public)을 받지 않음: \(String(describing: error), privacy: .public)")
            return false
        }
        nativeMaxNitsError = nil
        guard value != settings.nativeMaxNits else { return true }
        var updated = settings
        updated.nativeMaxNits = value
        applySettings(updated, n100: n100)
        return true
    }

    /// "macOS 자동 밝기를 따름"을 바꾼다. 바뀌었으면 부스트를 끄고 새로 만든다.
    public func setFollowsSystemAutoBrightness(_ follows: Bool) {
        guard follows != settings.followsSystemAutoBrightness else { return }
        var updated = settings
        updated.followsSystemAutoBrightness = follows
        applySettings(updated, n100: machine.n100)
    }

    /// 설정을 저장하고, 부스트를 끄고(reset), 상태 머신·엔진을 새로 만든다(위치 = 지금 슬라이더 값). 그다음 probe.
    /// 상태 머신과 엔진 설정은 만든 뒤 바꿀 수 없다(`let`).
    private func applySettings(_ updated: AppSettings, n100: NativeMaxNits) {
        guard !isShuttingDown else { return }
        settings = updated
        do {
            try settingsStore.save(updated)
        } catch {
            AppLog.settings.error("설정을 저장하지 못함: \(String(describing: error), privacy: .public)")
        }
        AppLog.settings.notice("설정을 바꿈: N100 \(updated.nativeMaxNits, privacy: .public), 따름 \(updated.followsSystemAutoBrightness, privacy: .public)")

        // 1. 부스트를 끈다. 옛 엔진은 되돌리기 흔들기가 끝날 때까지 붙잡아 둔다.
        runner.cancelPending()
        let old = engine
        old.reset()
        old.onEvent = { event in
            AppLog.engineEvents.notice("옛 엔진 사건(무시): \(String(describing: event), privacy: .public)")
        }
        retiredEngines.removeAll { $0.pendingWorkCount == 0 }
        retiredEngines.append(old)
        probeTask = nil
        eventQueue.removeAll()

        // 2. 새로 만든다. 위치는 지금 슬라이더 값, 엔진은 probe 전이라 사용 불가다.
        let position = runner.currentSliderValue() ?? 1.0
        machine = BrightnessStateMachine(
            n100: n100,
            followsSystemAutoBrightness: updated.followsSystemAutoBrightness,
            systemBrightness: position,
            autoBrightnessOn: machine.autoBrightnessOn,
            engineAvailable: false
        )
        engine = engineFactory(updated)
        runner.engine = engine
        attach(engine)
        isCheckingEngine = true
        engineUnavailableReason = nil
        syncFromMachine()

        // 3. probe
        warmUp(.settingsChanged, force: true)
    }
}

extension BrightnessState {
    var isPaused: Bool {
        if case .paused = self { true } else { false }
    }
}
