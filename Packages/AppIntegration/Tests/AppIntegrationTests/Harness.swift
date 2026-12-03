import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
@testable import AppIntegration

/// 컨트롤러와 가짜 부품을 한 번에 만든다.
@MainActor
final class Harness {
    let log: CallLog
    let slider: FakeSlider
    let keys = FakeKeyInput()
    let status = FakeStatusReader()
    let scheduler = FakeScheduler()
    let store = FakeSettingsStore()
    let marker: FakeCrashMarker
    let osd = FakeOSD()
    let bin: EngineBin
    let trusted = Flag(true)
    let controller: BrightnessController
    /// 블랙박스(#77). 늘 붙어 있어서, 기존 테스트가 블랙박스가 있어도 그대로 통과하는지 함께 본다.
    let blackBoxSource = FakeSnapshotSource()
    let blackBoxSink = FakeBlackBoxSink()
    let blackBox: BlackBoxRecorder

    var engine: FakeEngine { bin.engines.last! }

    /// - Parameters:
    ///   - slider: 시작할 때의 macOS 슬라이더 값
    ///   - hasSlider: false면 슬라이더 없이 시작한다(내장 디스플레이 없음)
    init(
        slider value: Float = 0.5,
        hasSlider: Bool = true,
        sliderGetFails: Bool = false,
        sliderSetFails: Bool = false,
        availability: EngineAvailability = .available,
        stored: AppSettings? = nil,
        markerSet: Bool = false,
        autoBrightness: Bool? = false,
        lastPosition: (any LastPositionStore)? = nil,
        screenHeadroom: (any ScreenHeadroomReading)? = nil,
        presetRestoreStore: (any PresetRestoreStore)? = nil,
        xdrChoice: (any XDRChoiceStore)? = nil,
        presetKind: DisplayPresetKind? = nil,
        presetBasis: N100PresetBasis = .notRead,
        modelSupport: ModelSupport? = nil,
        modelIdentifier: String? = nil
    ) {
        let log = CallLog()
        self.log = log
        let slider = FakeSlider(value, log: log)
        slider.getFails = sliderGetFails
        slider.setFails = sliderSetFails
        self.slider = slider
        let bin = EngineBin(log: log)
        bin.availability = availability
        bin.presetKind = presetKind
        bin.modelSupport = modelSupport
        bin.modelIdentifier = modelIdentifier
        self.bin = bin
        let marker = FakeCrashMarker(isSet: markerSet)
        self.marker = marker
        store.stored = stored
        status.setAutoBrightness(autoBrightness)
        let trusted = self.trusted
        let blackBoxSource = self.blackBoxSource
        blackBox = BlackBoxRecorder(scheduler: scheduler, sink: blackBoxSink, makeSource: { blackBoxSource })

        controller = BrightnessController(
            slider: hasSlider ? slider : nil,
            engineFactory: { _, resolution in bin.make(resolution: resolution) },
            keyInput: keys,
            statusReader: status,
            scheduler: scheduler,
            settingsStore: store,
            crashMarker: marker,
            osd: osd,
            isAccessibilityTrusted: { trusted.value },
            blackBox: blackBox,
            lastPosition: lastPosition,
            screenHeadroom: screenHeadroom,
            presetRestoreStore: presetRestoreStore,
            xdrChoice: xdrChoice,
            presetBasis: presetBasis
        )
    }

    /// `start()`와 첫 `probe()`가 끝나기를 기다린다.
    func start() async {
        controller.start()
        await settle()
    }

    /// 돌고 있는 probe가 끝나기를 기다린다.
    func settle() async {
        let running = controller.probeTask
        await running?.value
    }

    /// "다음 메인 루프 차례"를 흘려보낸다(삼킨 키, 미룬 알림, 미룬 미리 데우기).
    func flush() {
        scheduler.advance(.zero)
    }

    func advance(_ duration: Duration) {
        scheduler.advance(duration)
    }

    /// 메뉴 슬라이더로 부스트 위치까지 가서 미뤄 둔 apply까지 끝낸다. 슬라이더는 쓰자마자 값이 된다고 본다.
    func boost(to position: Double = 1.5) {
        controller.menuSliderMoved(to: position)
        scheduler.advance(.milliseconds(300))
    }

    func press(
        _ direction: SystemBridge.BrightnessKeyDirection,
        modifiers: BrightnessKeyModifiers = []
    ) -> KeyDisposition {
        keys.press(direction, modifiers: modifiers)
    }

    /// 위치의 목표 nit. 상태 머신과 같은 식이다.
    func nits(at position: Double, n100: Double = 500) -> Double {
        let value = try! NativeMaxNits(n100)
        return min(boostFactor(at: position, n100: value) * value.value, 1000)
    }
}

extension Harness {
    /// 지금 시각으로 스냅숏을 하나 만든다.
    func snapshot(level: Double = 1200) -> DisplaySnapshot {
        DisplaySnapshot(takenAt: scheduler.now(), level: level, nitsCap: 1200, screenHeadroom: 1.2, sliderPosition: 1.0, hdrVisible: false)
    }

    /// 0.25초씩 `count`번 시계를 움직이며 스냅숏을 흘려 넣는다.
    func feed(_ count: Int, level: Double = 1200) {
        for _ in 0..<count {
            advance(.milliseconds(250))
            blackBoxSource.emit(snapshot(level: level))
        }
    }

    /// 엔진이 사건을 낸 것처럼 컨트롤러에 넣는다.
    func engineEvent(_ event: DirectEngineEvent) {
        engine.onEvent?(event)
    }
}
