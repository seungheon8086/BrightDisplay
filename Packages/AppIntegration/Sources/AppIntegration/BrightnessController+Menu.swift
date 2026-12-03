import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge

/// 메뉴 화면이 부르는 것: 슬라이더, 메뉴 열기, 키 권한, 설정 (R6 C1 Q10, Q14)
extension BrightnessController {
    /// 메뉴 2색 슬라이더를 움직였다. 0.0–2.0. 칸에 맞추지 않는다.
    public func menuSliderMoved(to value: Double) {
        cancelPendingRestore("메뉴 슬라이더를 움직임")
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
        refreshXDRToggle()  // 시스템 설정에서 프리셋이 바뀌었을 수 있다(#104)
    }

    /// 메뉴 "문제 알리기…"가 여는 GitHub Issue 양식 주소. 기종, macOS 버전, N100(값과 출처)이 미리 채워진다. (PR 2)
    /// 여는 일은 앱(`NSWorkspace`)이 한다. 진단 글은 주소에 넣지 않는다.
    public func problemReportURL() -> URL? {
        ProblemReport.url(model: modelIdentifier, macOS: MacOSVersionText.current(), n100: n100.reportText)
    }

    /// 탭이 내려간 뒤(`disabled`, `tapCreationFailed`) 메뉴의 "다시 켜기" 버튼
    public func restartKeyInput() {
        guard !isShuttingDown else { return }
        startKeyInput()
    }

    // MARK: - 설정 (Q14)

    /// N100 덮어쓰기를 바꾼다. (PR 2, Q3-1)
    /// - 숫자: `NativeMaxNits`가 받는 값(0 초과 1000 미만, NaN 거부)만 저장한다. 밖이면 저장하지 않고 `nativeMaxNitsError`에 이유를 둔다.
    /// - nil: 덮어쓰기를 지우고 자동(프리셋 값, 못 읽으면 기본값)으로 돌아간다.
    ///
    /// 덮어쓰기 값은 늘 저장한다. 그 결과 실제로 쓰는 N100이나 부스트 막힘이 바뀌면 부스트를 끄고 상태 머신·엔진을 새로 만든다.
    /// 실제 값이 그대로면(자동 500에서 500을 넣는 경우 등) 새로 만들지 않는다.
    /// - Returns: 받아들였으면 true
    @discardableResult
    public func setNativeMaxNits(_ value: Double?) -> Bool {
        if let value {
            do {
                _ = try NativeMaxNits(value)
            } catch {
                nativeMaxNitsError = error
                AppLog.settings.error("N100 \(value, privacy: .public)을 받지 않음: \(String(describing: error), privacy: .public)")
                return false
            }
        }
        nativeMaxNitsError = nil
        guard value != settings.nativeMaxNitsOverride else { return true }
        var updated = settings
        updated.nativeMaxNitsOverride = value
        applySettings(updated)
        return true
    }

    /// "macOS 자동 밝기를 따름"을 바꾼다. 바뀌었으면 부스트를 끄고 새로 만든다.
    public func setFollowsSystemAutoBrightness(_ follows: Bool) {
        guard follows != settings.followsSystemAutoBrightness else { return }
        var updated = settings
        updated.followsSystemAutoBrightness = follows
        applySettings(updated)
    }

    /// "부스트할 때 XDR 끄기"를 바꾼다(#104 B). 바뀌었으면 부스트를 끄고 엔진을 새로 만든다(E3).
    public func setSwitchesPresetWhileBoosting(_ switches: Bool) {
        guard switches != settings.switchesPresetWhileBoosting else { return }
        var updated = settings
        updated.switchesPresetWhileBoosting = switches
        applySettings(updated)
    }

    /// "시작할 때 밝기"를 바꾼다. 같은 값이면 아무것도 하지 않는다. 종료 중이면 무시한다.
    ///
    /// 설정만 저장한다. 부스트를 끄거나 엔진을 다시 확인하지 않고, 상태 머신도 건드리지 않는다. 다음에 앱을 열 때부터 적용된다. (#84)
    public func setStartBrightness(_ value: StartBrightness) {
        guard !isShuttingDown, value != settings.startBrightness else { return }
        settings.startBrightness = value
        persistSettings()
        AppLog.settings.notice("시작할 때 밝기를 바꿈: \(value.rawValue, privacy: .public)")
    }

    /// "HDR 표시" 범위를 바꾼다. 같은 값이면 아무것도 하지 않는다. 종료 중이면 무시한다.
    ///
    /// 저장하고 바로 적용한다(읽기를 시작하거나 멈춘다). 부스트를 끄거나 엔진을 다시 확인하지 않는다. (#84)
    public func setHDRIndicator(_ scope: HDRIndicatorScope) {
        guard !isShuttingDown, scope != settings.hdrIndicator else { return }
        settings.hdrIndicator = scope
        persistSettings()
        AppLog.settings.notice("HDR 표시를 바꿈: \(scope.rawValue, privacy: .public)")
        updateHDRWatch()
    }

    /// 설정을 저장하고, 실제로 쓰는 N100이나 부스트 막힘이 바뀌었거나 다른 엔진 설정이 바뀌었으면 부스트를 끄고(reset)
    /// 상태 머신·엔진을 새로 만든다(위치 = 지금 슬라이더 값). 그다음 probe.
    /// 상태 머신과 엔진 설정은 만든 뒤 바꿀 수 없다(`let`).
    ///
    /// N100만 바뀌는 호출에서 덮어쓰기는 바뀌었어도 실제 값과 막힘이 같으면(`differsInEffect`) 저장만 하고 새로 만들지 않는다.
    /// 프리셋 판정(`presetBasis`)은 시작 때 읽은 값을 다시 쓴다. 다시 읽지 않는다(NFR-6).
    private func applySettings(_ updated: AppSettings) {
        guard !isShuttingDown else { return }
        let (resolution, n100) = Self.resolveN100(basis: presetBasis, overrideNits: updated.nativeMaxNitsOverride)
        let engineSettingsChanged = updated.followsSystemAutoBrightness != settings.followsSystemAutoBrightness
            || updated.switchesPresetWhileBoosting != settings.switchesPresetWhileBoosting
        let rebuild = engineSettingsChanged || resolution.differsInEffect(from: self.n100)
        settings = updated
        self.n100 = resolution
        // 미뤄 둔 OSD 설정 저장이 있어도 `updated`에 이미 들어 있어 함께 저장된다.
        osdSaveWork?.cancel()
        osdSaveWork = nil
        persistSettings()
        AppLog.settings.notice("설정을 바꿈: N100 \(resolution.reportText, privacy: .public), 따름 \(updated.followsSystemAutoBrightness, privacy: .public), XDR 끄기 \(updated.switchesPresetWhileBoosting, privacy: .public), 엔진 새로 만듦 \(rebuild, privacy: .public)")
        guard rebuild else { return }

        // 1. 부스트를 끈다. 옛 엔진은 되돌리기(프리셋, 흔들기)가 끝날 때까지 붙잡아 둔다.
        cancelRetiredWait()
        xdrPollWork?.cancel()
        xdrPollWork = nil
        requestedXDR = nil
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
        engine = engineFactory(updated, resolution)
        modelSupport = nil
        runner.engine = engine
        attach(engine)
        isCheckingEngine = true
        engineUnavailableReason = nil
        // 옛 엔진이 프리셋을 되돌리는 동안 새 엔진이 SDR로 바꾸려 하면 부딪힌다. 첫 probe는 옛 엔진의 예약이 0이 된 뒤에 한다(F8).
        mustWaitForRetired = true
        hdrVisibleDuringBoost = false
        syncFromMachine()
        refreshXDRToggle()  // 새 엔진은 probe 전이라 hidden이다

        // 3. probe
        warmUp(.settingsChanged, force: true)
    }
}

// MARK: - OSD 설정 (#63 C2)

extension BrightnessController {
    /// OSD 재질·색·접근성·표시 위치를 바꾼다. 같은 값이면 아무것도 하지 않는다.
    ///
    /// 바꾼 값은 곧바로 OSD에 넘기고, 파일 저장은 마지막 변경 뒤 0.3초로 미룬다(슬라이더를 끄는 동안 계속 불리므로).
    /// 엔진을 끄거나 상태 머신을 새로 만들지 않는다. N100·자동 밝기용 `applySettings`와 다른 길이다.
    /// 종료 중이면 무시한다.
    public func setOSDAppearance(_ appearance: OSDAppearance) {
        guard !isShuttingDown, appearance != settings.osd else { return }
        settings.osd = appearance
        osd.apply(appearance)
        osdSaveWork?.cancel()
        osdSaveWork = scheduler.schedule(after: Self.osdSaveDelay) { [weak self] in
            self?.osdSaveWork = nil
            self?.persistSettings()
        }
    }

    /// 설정을 바꾸는 중에 OSD가 어떻게 보이는지 진짜 자리에 띄운다. 위치 1.5의 막대(기본 16칸 + 덧입힘 8칸)다.
    /// 밝기·슬라이더·엔진은 건드리지 않는다. 이미 보이는 중이면 막대만 그대로 두고 사라지는 시각을 다시 센다.
    public func previewOSD() {
        guard !isShuttingDown else { return }
        osd.show(OSDBar(position: 1.5))
    }

    /// 미뤄 둔 OSD 설정 저장이 있으면 지금 저장한다. 종료 때 부른다.
    func flushPendingOSDSave() {
        guard let work = osdSaveWork else { return }
        work.cancel()
        osdSaveWork = nil
        persistSettings()
    }

    /// 지금 `settings`를 파일에 쓴다. 실패해도 로그만 남기고 계속한다.
    func persistSettings() {
        do {
            try settingsStore.save(settings)
        } catch {
            AppLog.settings.error("설정을 저장하지 못함: \(String(describing: error), privacy: .public)")
        }
    }
}

extension BrightnessState {
    var isPaused: Bool {
        if case .paused = self { true } else { false }
    }
}
