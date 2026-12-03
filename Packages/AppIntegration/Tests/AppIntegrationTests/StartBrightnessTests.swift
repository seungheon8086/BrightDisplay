import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// 가짜 직전 위치 저장소. 저장 호출을 모으고, 호출 순서 기록(`CallLog`)에도 남긴다.
@MainActor
final class FakeLastPositionStore: LastPositionStore {
    var stored: Double?
    private(set) var saves: [Double] = []
    /// 엔진 reset과의 앞뒤를 볼 때 `Harness.log`를 넣는다. Harness를 만든 뒤에 정해서 var다.
    var log: CallLog?

    init(_ stored: Double? = nil) {
        self.stored = stored
    }

    func load() -> Double? { stored }

    func save(_ position: Double) {
        saves.append(position)
        stored = position
        log?.add("lastPosition.save(\(position))")
    }
}

/// 시작할 때 밝기 (FR-8, #84): 질문지 Q5의 6–17
@Suite("시작할 때 밝기")
@MainActor
struct StartBrightnessTests {
    private func harness(
        _ choice: StartBrightness,
        last: Double? = nil,
        slider: Float = 0.5,
        hasSlider: Bool = true,
        availability: EngineAvailability = .available,
        markerSet: Bool = false,
        autoBrightness: Bool? = false
    ) -> (Harness, FakeLastPositionStore) {
        let store = FakeLastPositionStore(last)
        let h = Harness(
            slider: slider,
            hasSlider: hasSlider,
            availability: availability,
            stored: AppSettings(startBrightness: choice),
            markerSet: markerSet,
            autoBrightness: autoBrightness,
            lastPosition: store
        )
        store.log = h.log
        return (h, store)
    }

    // MARK: current

    @Test("6. current: 시작 뒤 슬라이더를 쓰지 않고 엔진도 부르지 않는다. 저장값이 1.5여도 같다")
    func currentWritesNothing() async {
        let (h, _) = harness(.current, last: 1.5, slider: 0.6)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: Double(Float(0.6))))
    }

    // MARK: full

    @Test("7. full: 슬라이더 0.4에서 시작 → start() 직후 set(1.0) 한 번, 엔진 apply 없음")
    func fullWritesTopAtOnce() async {
        let (h, _) = harness(.full, slider: 0.4)
        h.controller.start()
        // probe를 기다리지 않았다. 엔진은 아직 한 번도 불리지 않았다.
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.engine.calls.isEmpty)
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.osd.shown.isEmpty)
    }

    @Test("7-b. full: macOS가 슬라이더를 다시 바꿔도 덮어쓰지 않는다")
    func fullDoesNotOverwriteLater() async {
        let (h, _) = harness(.full, slider: 0.4)
        await h.start()
        h.slider.value = 0.5  // macOS(자동 밝기 등)가 바꿨다
        h.advance(.seconds(3))
        #expect(h.slider.smoothSets == [1.0])
    }

    @Test("8. full + 슬라이더 없음 → 쓰기 없음, 죽지 않는다")
    func fullWithoutSlider() async {
        let (h, _) = harness(.full, hasSlider: false)
        await h.start()
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.calls.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("8-b. last + 슬라이더 없음 → 저장값이 1.5여도 쓰기도 복원도 없다")
    func lastWithoutSlider() async {
        let (h, _) = harness(.last, last: 1.5, hasSlider: false)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.calls.isEmpty)
    }

    // MARK: last, 1.0 초과

    @Test("9. last 1.5 + probe 사용 가능 → probe 뒤 applyBoost 한 번(1.5 위치 값), OSD 막대 없음")
    func lastRestoresBoostAfterProbe() async {
        let (h, _) = harness(.last, last: 1.5)
        h.controller.start()
        // probe 전에는 아무것도 하지 않는다.
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.applied.isEmpty)
        await h.settle()
        h.advance(.seconds(1))

        #expect(h.engine.applied == [h.nits(at: 1.5)])
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.osd.shown.isEmpty)
        #expect(h.controller.latestNotice == nil)
    }

    @Test("9-b. last 1.5 + 슬라이더가 이미 맨 위 → 슬라이더 쓰기 없이 applyBoost")
    func lastRestoresFromTop() async {
        let (h, _) = harness(.last, last: 1.5, slider: 1.0)
        await h.start()
        h.advance(.seconds(1))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.applied == [h.nits(at: 1.5)])
    }

    @Test("9-c. last 1.5: 복원은 한 번만. 나중에 probe를 또 해도 다시 하지 않는다")
    func lastRestoresOnlyOnce() async {
        let (h, _) = harness(.last, last: 1.5)
        await h.start()
        h.advance(.seconds(1))
        h.controller.menuSliderMoved(to: 0.3)  // 부스트에서 내려옴
        h.advance(.seconds(1))
        h.controller.menuOpened()
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.engine.applied.count == 1)
        // 메뉴를 열면 슬라이더를 다시 읽는다. 슬라이더는 Float라 0.3이 그대로 돌아오지 않는다.
        #expect(h.controller.state == .normal(position: Double(Float(0.3))))
    }

    @Test("9-d. 자동 밝기 읽기가 probe보다 늦게 끝나면 읽기가 끝난 뒤에 복원한다")
    func restoreWaitsForAutoBrightnessRead() async {
        let log = CallLog()
        let slider = FakeSlider(0.5, log: log)
        let bin = EngineBin(log: log)
        let reader = DelayedStatusReader()
        let controller = BrightnessController(
            slider: slider,
            engineFactory: { _, _ in bin.make() },
            keyInput: FakeKeyInput(),
            statusReader: reader,
            scheduler: scheduler,
            settingsStore: store(.last),
            crashMarker: FakeCrashMarker(),
            osd: FakeOSD(),
            isAccessibilityTrusted: { true },
            lastPosition: FakeLastPositionStore(1.5)
        )
        controller.start()
        await controller.probeTask?.value
        scheduler.advance(.seconds(1))
        // probe는 끝났지만 자동 밝기 읽기가 아직이다.
        #expect(bin.engines.last?.applied.isEmpty == true)
        #expect(slider.smoothSets.isEmpty)

        reader.finish(.success(CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false)))
        scheduler.advance(.seconds(1))
        #expect(bin.engines.last?.applied.count == 1)
    }

    @Test("9-e. 자동 밝기 읽기가 실패해도 \"끝났다\"로 보고 복원한다")
    func restoreAfterFailedAutoBrightnessRead() async {
        let (h, _) = harness(.last, last: 1.5)
        h.status.result = .failure(.toolFailed("corebrightnessdiag"))
        await h.start()
        h.advance(.seconds(1))
        #expect(h.engine.applied == [h.nits(at: 1.5)])
    }

    @Test("10. last 1.5 + probe 사용 불가 → 부스트 없음. 나중에 사용 가능이 되어도 복원하지 않는다")
    func lastDoesNotRestoreWhenUnavailable() async {
        let (h, _) = harness(.last, last: 1.5, availability: .unavailable(.noBuiltInDisplay))
        await h.start()
        h.advance(.seconds(1))
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets.isEmpty)

        // 나중에 사용 가능이 된다.
        h.engine.availability = .available
        h.controller.menuOpened()
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.controller.engineAvailable)
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
    }

    @Test("11. last 1.5 + 크래시 표식 → 부스트로 복원하지 않고 크래시 복구 알림만")
    func lastSkipsAfterCrash() async {
        let (h, _) = harness(.last, last: 1.5, markerSet: true)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
        #expect(h.controller.latestNotice == .crashRecovered(presetRestored: false))
        #expect(h.engine.count(.restore) == 1)
    }

    @Test("12. last 1.5 + probe 전에 밝기 키 → 복원 취소")
    func keyBeforeProbeCancelsRestore() async {
        let (h, _) = harness(.last, last: 1.5)
        h.controller.start()
        #expect(h.press(.up) == .swallow)
        await h.settle()
        h.flush()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state.position < 1.0)
    }

    @Test("12-b. last 1.5 + probe 전에 메뉴 슬라이더 → 복원 취소")
    func menuSliderBeforeProbeCancelsRestore() async {
        let (h, _) = harness(.last, last: 1.5)
        h.controller.start()
        h.controller.menuSliderMoved(to: 0.3)
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 0.3))
    }

    @Test("12-c. last 1.5 + probe 전에 긴급 해제 → 복원 취소")
    func emergencyReleaseBeforeProbeCancelsRestore() async {
        let (h, _) = harness(.last, last: 1.5)
        h.controller.start()
        h.controller.emergencyRelease()
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 0.5))
    }

    @Test("12-d. last 1.5 + probe 전에 잠자기 이유가 걸림 → 복원 취소")
    func sleepBeforeProbeCancelsRestore() async {
        let (h, _) = harness(.last, last: 1.5)
        h.controller.start()
        h.controller.handle(.screenLocked)
        await h.settle()
        h.controller.handle(.screenUnlocked)
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets.isEmpty)
    }

    @Test("12-e. last 1.5 + probe 전에 종료가 시작됨 → 복원하지 않고, 저장값을 지우지 않는다")
    func shutdownBeforeProbeKeepsStoredPosition() async {
        let (h, store) = harness(.last, last: 1.5)
        h.controller.start()
        h.controller.shutDown {}
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        // 밝기는 아직 안 바뀐 채 끝났다. 지금 위치(0.5)로 지난번 저장값을 덮어쓰면 안 된다.
        #expect(store.saves.isEmpty)
        #expect(store.stored == 1.5)
    }

    @Test("13. last 1.5 + 자동 밝기 켬·따름 끔 → 부스트 없음, 슬라이더 1.0, 자동 밝기 알림")
    func lastBlockedByAutoBrightness() async {
        let (h, _) = harness(.last, last: 1.5, autoBrightness: true)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))
        #expect(h.osd.shown.isEmpty)
    }

    // MARK: last, 1.0 이하

    @Test("14. last 0.6 → start() 직후 set(0.6), 부스트 없음")
    func lastBelowTopWritesAtOnce() async {
        let (h, _) = harness(.last, last: 0.6, slider: 0.9)
        h.controller.start()
        #expect(h.slider.smoothSets == [Float(0.6)])
        #expect(h.engine.calls.isEmpty)
        await h.settle()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets == [Float(0.6)])
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 0.6))
        #expect(h.osd.shown.isEmpty)
    }

    @Test("14-b. last 1.0 → 슬라이더가 이미 1.0이면 쓰지 않고, 아니면 1.0을 쓴다. 부스트 없음")
    func lastExactlyTop() async {
        let (h, _) = harness(.last, last: 1.0, slider: 0.4)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets == [1.0])
        #expect(h.engine.applied.isEmpty)
    }

    @Test("15. 저장값이 없음·NaN·범위 밖 → current처럼(슬라이더 쓰기 없음, 부스트 없음)",
          arguments: [nil, Double.nan, 2.5, -0.1, Double.infinity] as [Double?])
    func badStoredValueActsLikeCurrent(stored: Double?) async {
        let (h, _) = harness(.last, last: stored, slider: 0.6)
        await h.start()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: Double(Float(0.6))))
    }

    @Test("15-b. 경계값 0.0과 2.0은 받아들인다")
    func edgeValuesAreAccepted() {
        #expect(BrightnessController.validLastPosition(0.0) == 0.0)
        #expect(BrightnessController.validLastPosition(2.0) == 2.0)
        #expect(BrightnessController.validLastPosition(2.0000001) == nil)
        #expect(BrightnessController.validLastPosition(nil) == nil)
    }

    @Test("저장소를 넘기지 않으면(nil) last는 current처럼 동작하고 종료도 죽지 않는다")
    func noStore() async {
        let h = Harness(slider: 0.6, stored: AppSettings(startBrightness: .last))
        await h.start()
        h.advance(.seconds(2))
        #expect(h.slider.smoothSets.isEmpty)
        h.controller.shutDown {}
    }

    // MARK: 종료 때 저장

    @Test("16. 부스트 1.5에서 shutDown → 저장값 1.5. 부스트를 풀기(엔진 reset) 전에 저장한다")
    func saveBoostPositionBeforeRelease() async {
        let (h, store) = harness(.current)
        await h.start()
        h.boost(to: 1.5)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))

        h.controller.shutDown {}
        #expect(store.saves == [1.5])
        let saved = h.log.index(of: "lastPosition.save(1.5)")
        let reset = h.log.index(of: "engine.reset")
        #expect(saved != nil && reset != nil)
        if let saved, let reset { #expect(saved < reset) }
    }

    @Test("16-b. 일반 0.7에서 shutDown → 저장값 0.7")
    func saveNormalPosition() async {
        let (h, store) = harness(.current, slider: 0.7)
        await h.start()
        h.controller.shutDown {}
        #expect(store.saves == [Double(Float(0.7))])
    }

    @Test("16-c. 일반 상태에서 슬라이더가 컨트롤러 모르게 바뀌었으면 지금 슬라이더 값을 저장한다")
    func saveLiveSliderInNormal() async {
        let (h, store) = harness(.current, slider: 0.7)
        await h.start()
        h.slider.value = 0.3  // Control Center에서 바꿈. 메뉴는 열지 않았다.
        h.controller.shutDown {}
        #expect(store.saves == [Double(Float(0.3))])
    }

    @Test("16-d. 부스트 중 잠자기로 일시 정지한 채 종료 → 돌아갈 위치 1.5를 저장")
    func savePausedResumePosition() async {
        let (h, store) = harness(.current)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        #expect(h.controller.state == .paused(resumePosition: 1.5))
        h.controller.shutDown {}
        #expect(store.saves == [1.5])
    }

    @Test("16-e. 슬라이더를 쓸 수 없으면 저장하지 않는다(지난번 값을 지우지 않음)")
    func noSaveWithoutSlider() async {
        let (h, store) = harness(.current, last: 1.5, hasSlider: false)
        await h.start()
        h.controller.shutDown {}
        #expect(store.saves.isEmpty)
        #expect(store.stored == 1.5)
    }

    @Test("16-f. 종료를 두 번 불러도 저장은 한 번")
    func saveOnce() async {
        let (h, store) = harness(.current)
        await h.start()
        h.boost(to: 1.5)
        h.controller.shutDown {}
        h.controller.shutDown {}
        #expect(store.saves == [1.5])
    }

    @Test("저장한 1.5로 다음 실행이 복원한다(종료 → 새 컨트롤러)")
    func roundTrip() async {
        let (first, store) = harness(.last)
        await first.start()
        first.boost(to: 1.5)
        first.controller.shutDown {}

        let second = Harness(slider: 0.5, stored: AppSettings(startBrightness: .last), lastPosition: store)
        await second.start()
        second.advance(.seconds(1))
        #expect(second.engine.applied == [second.nits(at: 1.5)])
    }

    // MARK: 설정 저장·읽기

    @Test("17. startBrightness 키가 없음·\"abc\"·숫자·null → current, 같은 파일의 N100은 그대로")
    func decodeFallsBackOnlyThatKey() throws {
        for json in [
            #"{"nativeMaxNits": 700}"#,
            #"{"nativeMaxNits": 700, "startBrightness": "abc"}"#,
            #"{"nativeMaxNits": 700, "startBrightness": 3}"#,
            #"{"nativeMaxNits": 700, "startBrightness": null}"#,
            #"{"nativeMaxNits": 700, "startBrightness": {"a": 1}}"#,
        ] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.startBrightness == .current, "\(json)")
            #expect(settings.nativeMaxNitsOverride == 700, "\(json)")
        }
    }

    @Test("17-b. 세 값은 그대로 읽히고, 다른 키도 그대로 읽힌다")
    func decodeKnownValues() throws {
        for (text, expected) in [("current", StartBrightness.current), ("full", .full), ("last", .last)] {
            let json = #"{"nativeMaxNits": 650, "followsSystemAutoBrightness": true, "startBrightness": "\#(text)"}"#
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.startBrightness == expected)
            #expect(settings.nativeMaxNitsOverride == 650)
            #expect(settings.followsSystemAutoBrightness)
        }
    }

    @Test("17-c. 저장하면 키 이름과 값이 문서와 같다")
    func encodeUsesRawValue() throws {
        let data = try JSONEncoder().encode(AppSettings(startBrightness: .last))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["startBrightness"] as? String == "last")
        #expect(AppSettings().startBrightness == .current)
        #expect(StartBrightness.allCases == [.current, .full, .last])
    }

    @Test("setStartBrightness: 한 번 저장하고, 엔진 reset·probe·새 엔진이 늘지 않는다. 같은 값이면 저장하지 않는다")
    func setStartBrightnessOnlySaves() async {
        let (h, _) = harness(.current)
        await h.start()
        h.boost(to: 1.5)
        let enginesBefore = h.bin.engines.count
        let probes = h.engine.count(.probe)
        let resets = h.engine.count(.reset)
        let savedBefore = h.store.saved.count

        h.controller.setStartBrightness(.last)
        #expect(h.controller.settings.startBrightness == .last)
        #expect(h.store.saved.count == savedBefore + 1)
        #expect(h.store.saved.last?.startBrightness == .last)
        #expect(h.bin.engines.count == enginesBefore)
        #expect(h.engine.count(.probe) == probes)
        #expect(h.engine.count(.reset) == resets)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))

        h.controller.setStartBrightness(.last)
        #expect(h.store.saved.count == savedBefore + 1)
    }

    @Test("setStartBrightness: 종료 중에는 무시한다. 바꾼 뒤 다른 설정(N100)을 바꿔도 값이 남는다")
    func setStartBrightnessIgnoredWhileShuttingDownAndKept() async {
        let (h, _) = harness(.current)
        await h.start()
        h.controller.setStartBrightness(.full)
        #expect(h.controller.setNativeMaxNits(600))
        #expect(h.controller.settings.startBrightness == .full)
        #expect(h.store.saved.last?.startBrightness == .full)

        h.controller.shutDown {}
        let saved = h.store.saved.count
        h.controller.setStartBrightness(.last)
        #expect(h.controller.settings.startBrightness == .full)
        #expect(h.store.saved.count == saved)
    }

    // MARK: UserDefaults 저장소

    @Test("UserDefaultsLastPositionStore: 없으면 nil, 저장하면 읽힌다(0.0도 값이다)")
    func userDefaultsStore() {
        let suite = "StartBrightnessTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsLastPositionStore(defaults: defaults)
        #expect(UserDefaultsLastPositionStore.key == "lastBrightnessPosition")
        #expect(store.load() == nil)
        store.save(1.5)
        #expect(store.load() == 1.5)
        store.save(0.0)
        #expect(store.load() == 0.0)
        defaults.set("이상한 값", forKey: UserDefaultsLastPositionStore.key)
        #expect(store.load() == nil)
    }

    // MARK: 이 파일 안의 도움

    private let scheduler = FakeScheduler()

    private func store(_ choice: StartBrightness) -> FakeSettingsStore {
        let store = FakeSettingsStore()
        store.stored = AppSettings(startBrightness: choice)
        return store
    }
}

/// 완료를 손으로 부르는 가짜 자동 밝기 읽기. 읽기가 probe보다 늦게 끝나는 경우를 만든다.
@MainActor
final class DelayedStatusReader: CoreBrightnessStatusReading {
    private var completion: (@MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void)?

    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        self.completion = completion
    }

    func finish(_ result: Result<CoreBrightnessStatus, DisplayBrightnessCapError>) {
        completion?(result)
        completion = nil
    }
}
