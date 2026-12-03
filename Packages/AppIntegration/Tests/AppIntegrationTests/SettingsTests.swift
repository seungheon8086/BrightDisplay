import BrightnessCore
import Foundation
import Testing
@testable import AppIntegration

/// Issue 테스트 9. 설정: 범위 밖 N100 거부, 바꾸면 reset 뒤 다시 만든다.
@Suite("설정")
@MainActor
struct SettingsTests {
    @Test("범위 밖 N100은 저장하지 않고 이유를 보인다. 엔진도 다시 만들지 않는다", arguments: [
        (0.0, NativeMaxNitsError.notPositive(0)),
        (-5.0, .notPositive(-5)),
        (1000.0, .notBelowCap(1000)),
        (1200.0, .notBelowCap(1200)),
        (Double.infinity, .notBelowCap(.infinity)),
    ])
    func rejectsOutOfRange(value: Double, error: NativeMaxNitsError) async {
        let h = Harness()
        await h.start()
        #expect(h.controller.setNativeMaxNits(value) == false)
        #expect(h.controller.nativeMaxNitsError == error)
        #expect(h.store.saved.isEmpty)
        #expect(h.bin.engines.count == 1)
        #expect(h.controller.settings.nativeMaxNitsOverride == nil)
        #expect(h.controller.n100.nits == 500)
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("NaN도 거부한다")
    func rejectsNaN() async {
        let h = Harness()
        await h.start()
        #expect(h.controller.setNativeMaxNits(.nan) == false)
        #expect(h.controller.nativeMaxNitsError == .notANumber)
        #expect(h.store.saved.isEmpty)
    }

    @Test("받아들이면 이유가 지워진다")
    func acceptingClearsError() async {
        let h = Harness()
        await h.start()
        h.controller.setNativeMaxNits(0)
        #expect(h.controller.nativeMaxNitsError != nil)
        #expect(h.controller.setNativeMaxNits(700))
        #expect(h.controller.nativeMaxNitsError == nil)
    }

    @Test("N100을 바꾸면 저장하고, 옛 엔진을 reset하고, 새 엔진·상태 머신으로 다시 만들고, probe한다")
    func rebuildsOnChange() async {
        let h = Harness(slider: 0.5)
        await h.start()
        let old = h.engine

        #expect(h.controller.setNativeMaxNits(700))
        #expect(h.store.saved == [AppSettings(nativeMaxNitsOverride: 700)])
        #expect(old.count(.reset) == 1)
        #expect(h.bin.engines.count == 2)
        #expect(h.controller.machine.n100.value == 700)
        #expect(h.controller.position == 0.5)  // 위치는 지금 슬라이더 값
        #expect(h.controller.engineStatus == .checking)  // 새 엔진은 probe 전이다

        await h.settle()
        #expect(h.engine !== old)
        #expect(h.engine.calls == [.probe])
        #expect(h.controller.engineStatus == .ready)
    }

    @Test("새 N100으로 계산한 nit를 새 엔진에 넘긴다")
    func newEngineGetsNewN100() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.setNativeMaxNits(700)
        await h.settle()
        h.boost(to: 1.5)
        #expect(h.engine.applied == [h.nits(at: 1.5, n100: 700)])
        #expect(h.bin.engines[0].applied.isEmpty)
    }

    @Test("부스트 중에 바꾸면 부스트를 끄고 일반 1.0에서 새로 시작한다")
    func changeWhileBoosting() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        let old = h.engine
        h.controller.setNativeMaxNits(650)
        #expect(old.count(.reset) == 1)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.marker.writes == [true, false])
        #expect(!h.controller.runner.hasPendingApply)
    }

    @Test("기다리는 apply가 있을 때 바꾸면 취소한다")
    func changeWhileWaiting() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.menuSliderMoved(to: 1.5)
        let old = h.engine
        h.controller.setNativeMaxNits(650)
        h.advance(.seconds(2))
        #expect(old.applied.isEmpty)
        #expect(h.engine.applied.isEmpty)
    }

    @Test("같은 덮어쓰기 값을 또 넣으면 아무것도 하지 않는다. 설정이 그대로면 다시 만들지도 않는다")
    func sameValueDoesNothing() async {
        let h = Harness()
        await h.start()
        #expect(h.controller.setNativeMaxNits(600))
        let saves = h.store.saved.count
        let engines = h.bin.engines.count
        #expect(h.controller.setNativeMaxNits(600))
        #expect(h.bin.engines.count == engines)
        #expect(h.store.saved.count == saves)
        h.controller.setFollowsSystemAutoBrightness(false)
        #expect(h.bin.engines.count == engines)
    }

    @Test("자동 밝기 따름을 바꿔도 다시 만든다. 자동 밝기 값은 이어 간다")
    func followsChange() async {
        let h = Harness(slider: 1.0, autoBrightness: true)
        await h.start()
        #expect(h.controller.autoBrightnessOn)
        h.controller.setFollowsSystemAutoBrightness(true)
        #expect(h.store.saved == [AppSettings(followsSystemAutoBrightness: true)])
        #expect(h.bin.engines.count == 2)
        #expect(h.controller.machine.followsSystemAutoBrightness)
        #expect(h.controller.machine.autoBrightnessOn)
        await h.settle()
        // 따르므로 자동 밝기가 켜져 있어도 부스트한다
        h.controller.menuSliderMoved(to: 1.5)
        #expect(h.engine.applied.count == 1)
    }

    @Test("옛 엔진은 되돌리기 예약이 끝나기 전에는 붙잡아 둔다")
    func retiredEngineIsRetained() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.pendingWorkCount = 1
        h.controller.setNativeMaxNits(600)
        #expect(h.controller.retiredEngines.count == 1)
        old.pendingWorkCount = 0
        h.controller.setNativeMaxNits(650)  // 끝난 것은 이때 놓는다
        #expect(h.controller.retiredEngines.count == 1)
        #expect(h.controller.retiredEngines.first === h.bin.engines[1])
    }

    @Test("옛 엔진의 늦은 probe 결과는 버린다")
    func staleProbeIgnored() async {
        let h = Harness(slider: 1.0)
        let old = h.engine
        old.holdsProbe = true
        old.availability = .unavailable(.noBuiltInDisplay)
        h.controller.start()
        await Task.yield()
        #expect(h.controller.engineStatus == .checking)

        h.controller.setNativeMaxNits(700)
        await h.settle()
        #expect(h.controller.engineStatus == .ready)  // 새 엔진의 결과

        old.releaseProbe()
        await Task.yield()
        await Task.yield()
        #expect(h.controller.engineStatus == .ready)
        #expect(h.controller.engineAvailable)
    }

    // MARK: 파일 저장소

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AppIntegrationTests-\(UUID().uuidString)")
            .appendingPathComponent("AlwaysBrightDisplay/settings.json")
    }

    @Test("파일이 없으면 nil이다")
    func missingFile() throws {
        let store = FileSettingsStore(url: temporaryURL())
        #expect(try store.load() == nil)
    }

    @Test("저장하면 폴더를 만들고, 다시 읽으면 같다")
    func roundTrip() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        let store = FileSettingsStore(url: url)
        let settings = AppSettings(nativeMaxNitsOverride: 640, followsSystemAutoBrightness: true)
        try store.save(settings)
        #expect(try store.load() == settings)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("nativeMaxNitsOverride"))
        #expect(!text.contains("\"nativeMaxNits\""))  // 옛 키는 다시 쓰지 않는다
        #expect(text.contains("followsSystemAutoBrightness"))
    }

    @Test("없는 키는 기본값을 쓴다")
    func missingKeysUseDefaults() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"nativeMaxNits": 450}"#.utf8).write(to: url)
        #expect(try FileSettingsStore(url: url).load() == AppSettings(nativeMaxNitsOverride: 450, followsSystemAutoBrightness: false))
        try Data("{}".utf8).write(to: url)
        #expect(try FileSettingsStore(url: url).load() == AppSettings())
    }

    @Test("깨진 파일은 읽을 때 던진다. 컨트롤러는 기본값으로 시작한다")
    func corruptedFile() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("이건 JSON이 아니다".utf8).write(to: url)
        let store = FileSettingsStore(url: url)
        #expect(throws: (any Error).self) { try store.load() }

        let bin = EngineBin(log: CallLog())
        let controller = BrightnessController(
            slider: FakeSlider(0.5), engineFactory: { _, _ in bin.make() }, keyInput: FakeKeyInput(),
            statusReader: FakeStatusReader(), scheduler: FakeScheduler(), settingsStore: store,
            crashMarker: FakeCrashMarker(), osd: FakeOSD(), isAccessibilityTrusted: { true }
        )
        #expect(controller.settings == AppSettings())
    }
}
