import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// Issue 테스트 1. 시작: 슬라이더 값으로 시작하고, probe가 사용 불가면 엔진 상태가 "사용 불가"이고 부스트하지 않는다.
@Suite("시작")
@MainActor
struct StartupTests {
    @Test("슬라이더 값으로 시작하고, probe가 끝나면 준비됨이 된다")
    func startsAtSliderPosition() async {
        let h = Harness(slider: 0.5)
        #expect(h.controller.position == 0.5)
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.controller.engineStatus == .checking)
        #expect(h.engine.calls.isEmpty)

        await h.start()
        #expect(h.engine.calls == [.probe])
        #expect(h.controller.engineStatus == .ready)
        #expect(h.controller.engineAvailable)
        #expect(h.keys.startCount == 1)
        #expect(h.status.readCount == 1)
    }

    @Test("probe가 사용 불가면 \"사용 불가\"이고 부스트하지 않는다")
    func unavailableEngineDoesNotBoost() async {
        let h = Harness(slider: 0.5, availability: .unavailable(.unsupportedModel("MacBookAir10,1")))
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.unsupportedModel("MacBookAir10,1")))
        #expect(!h.controller.engineAvailable)

        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))
        #expect(h.controller.isNoticeFlashing)  // 아직 3초가 안 됐다
        h.advance(.seconds(2))
        #expect(!h.controller.isNoticeFlashing)
    }

    @Test("알림은 메뉴바 아이콘을 3초 동안만 바꾼다")
    func noticeFlashesForThreeSeconds() async {
        let h = Harness(slider: 0.5, availability: .unavailable(.noBuiltInDisplay))
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.controller.isNoticeFlashing)
        h.advance(.milliseconds(2900))
        #expect(h.controller.isNoticeFlashing)
        h.advance(.milliseconds(200))
        #expect(!h.controller.isNoticeFlashing)
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))  // 한 줄은 남는다
    }

    @Test("내장 디스플레이 슬라이더가 없으면 1.0으로 보고 엔진 사용 불가다. probe하지 않는다")
    func noSlider() async {
        let h = Harness(hasSlider: false)
        #expect(h.controller.position == 1.0)
        #expect(h.controller.engineStatus == .unavailable(.noBuiltInDisplay))
        await h.start()
        #expect(h.engine.calls.isEmpty)
        #expect(h.status.readCount == 0)
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.engine.applied.isEmpty)
    }

    @Test("시작 때 슬라이더를 읽지 못해도 1.0으로 보고 엔진 사용 불가다")
    func sliderUnreadable() async {
        let h = Harness(sliderGetFails: true)
        #expect(h.controller.position == 1.0)
        #expect(h.controller.engineStatus == .unavailable(.missingSymbol(DisplayServicesSlider.getSymbol)))
        await h.start()
        #expect(h.engine.calls.isEmpty)
    }

    @Test("자동 밝기가 켜져 있으면 부스트하지 않고 알린다 (FR-7)")
    func autoBrightnessBlocks() async {
        let h = Harness(slider: 1.0, autoBrightness: true)
        await h.start()
        #expect(h.controller.autoBrightnessOn)
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))
    }

    @Test("저장된 설정으로 상태 머신과 엔진을 만든다")
    func usesStoredSettings() {
        let stored = AppSettings(nativeMaxNitsOverride: 700, followsSystemAutoBrightness: true)
        let h = Harness(stored: stored)
        #expect(h.controller.settings == stored)
        #expect(h.controller.machine.n100.value == 700)
        #expect(h.controller.machine.followsSystemAutoBrightness)
    }

    @Test("저장된 N100 덮어쓰기가 범위 밖이면 자동(기본값)으로 둔다")
    func invalidStoredN100() {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 2000))
        #expect(h.controller.settings.nativeMaxNitsOverride == nil)  // 범위 밖 덮어쓰기는 지우고 자동으로 둔다
        #expect(h.controller.machine.n100.value == 500)
        #expect(h.controller.n100.source == .defaultValue(.unreadable("읽지 않음")))
    }

    @Test("설정 파일을 읽지 못하면 기본값을 쓴다")
    func unreadableSettings() {
        struct Broken: Error {}
        let log = CallLog()
        let store = FakeSettingsStore()
        store.loadError = Broken()
        let bin = EngineBin(log: log)
        let controller = BrightnessController(
            slider: FakeSlider(0.5),
            engineFactory: { _, _ in bin.make() },
            keyInput: FakeKeyInput(),
            statusReader: FakeStatusReader(),
            scheduler: FakeScheduler(),
            settingsStore: store,
            crashMarker: FakeCrashMarker(),
            osd: FakeOSD(),
            isAccessibilityTrusted: { true }
        )
        #expect(controller.settings == AppSettings())
        #expect(controller.machine.n100.value == 500)
    }
}
