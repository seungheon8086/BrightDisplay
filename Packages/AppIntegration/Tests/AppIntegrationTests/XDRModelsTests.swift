import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

// 다른 XDR 맥 허용 PR 2 (1/2): 프리셋에서 N100 읽기, 덮어쓰기, 엔진 설정.
// 프리셋 판정은 SystemBridge의 타입(`PresetOverview`)을 만들 수 없어서(공개 init 없음) 앱이 쓰는 `N100PresetBasis`를 직접 넣는다.
// `PresetReading` → `N100PresetBasis` 변환은 `.unreadable`만 여기서 시험하고, 나머지는 실기기 확인 절차가 본다.

private func decode(_ json: String) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
}

private func encodedKeys(_ settings: AppSettings) throws -> Set<String> {
    let data = try JSONEncoder().encode(settings)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    return Set(object.keys)
}

// MARK: - 1. 설정 읽기

@Suite("N100 덮어쓰기: 설정 읽기")
@MainActor
struct OverrideDecodingTests {
    @Test("옛 nativeMaxNits가 500이면 자동이다(옛 앱은 바꾸지 않아도 500을 저장했다)")
    func legacy500IsAuto() throws {
        #expect(try decode(#"{"nativeMaxNits": 500}"#).nativeMaxNitsOverride == nil)
        #expect(try decode(#"{"nativeMaxNits": 500.0}"#).nativeMaxNitsOverride == nil)
    }

    @Test("옛 nativeMaxNits가 500이 아니면 덮어쓰기로 옮긴다")
    func legacyOtherIsOverride() throws {
        #expect(try decode(#"{"nativeMaxNits": 600}"#).nativeMaxNitsOverride == 600)
        #expect(try decode(#"{"nativeMaxNits": 499.5}"#).nativeMaxNitsOverride == 499.5)
    }

    @Test("옛 키도 새 키도 없으면 자동이다")
    func noKeysIsAuto() throws {
        #expect(try decode("{}").nativeMaxNitsOverride == nil)
        #expect(AppSettings().nativeMaxNitsOverride == nil)
    }

    @Test("옛 키가 범위 밖이거나 숫자가 아니면 자동이다. 다른 키는 그대로 읽힌다", arguments: [
        #"{"nativeMaxNits": 1200, "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": 1000, "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": 0, "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": -5, "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": "abc", "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": null, "hdrIndicator": "always"}"#,
        #"{"nativeMaxNits": [1], "hdrIndicator": "always"}"#,
    ])
    func invalidLegacyIsAuto(json: String) throws {
        let settings = try decode(json)
        #expect(settings.nativeMaxNitsOverride == nil, "\(json)")
        #expect(settings.hdrIndicator == .always, "\(json)")
    }

    @Test("새 키가 있으면 새 키를 쓴다. 옛 키는 보지 않는다")
    func newKeyWins() throws {
        #expect(try decode(#"{"nativeMaxNitsOverride": 550}"#).nativeMaxNitsOverride == 550)
        #expect(try decode(#"{"nativeMaxNitsOverride": 550, "nativeMaxNits": 700}"#).nativeMaxNitsOverride == 550)
        // 새 키가 null이면 사용자가 자동으로 돌려 둔 것이다. 옛 키가 남아 있어도 되살리지 않는다.
        #expect(try decode(#"{"nativeMaxNitsOverride": null, "nativeMaxNits": 700}"#).nativeMaxNitsOverride == nil)
    }

    @Test("새 키가 범위 밖이거나 숫자가 아니면 자동이다(옛 키로 물러나지 않는다)", arguments: [
        #"{"nativeMaxNitsOverride": 1200, "nativeMaxNits": 700}"#,
        #"{"nativeMaxNitsOverride": 0, "nativeMaxNits": 700}"#,
        #"{"nativeMaxNitsOverride": "550", "nativeMaxNits": 700}"#,
    ])
    func invalidNewKeyIsAuto(json: String) throws {
        #expect(try decode(json).nativeMaxNitsOverride == nil, "\(json)")
    }
}

// MARK: - 2. 설정 쓰기

@Suite("N100 덮어쓰기: 설정 쓰기")
@MainActor
struct OverrideEncodingTests {
    @Test("덮어쓰기가 있으면 새 키만 쓰고 옛 키는 쓰지 않는다. 왕복이 같다")
    func writesNewKeyOnly() throws {
        let settings = AppSettings(nativeMaxNitsOverride: 640)
        let keys = try encodedKeys(settings)
        #expect(keys.contains("nativeMaxNitsOverride"))
        #expect(!keys.contains("nativeMaxNits"))
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }

    @Test("자동이면 두 키 모두 쓰지 않는다. 읽으면 자동이다")
    func autoWritesNoKey() throws {
        let keys = try encodedKeys(AppSettings())
        #expect(!keys.contains("nativeMaxNitsOverride"))
        #expect(!keys.contains("nativeMaxNits"))
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings())).nativeMaxNitsOverride == nil)
    }

    @Test("옛 파일을 읽어 저장하면 옛 키가 사라지고 같은 덮어쓰기로 읽힌다")
    func legacyFileIsMigratedOnSave() throws {
        let migrated = try decode(#"{"nativeMaxNits": 600}"#)
        let reread = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(migrated))
        #expect(!(try encodedKeys(migrated)).contains("nativeMaxNits"))
        #expect(reread.nativeMaxNitsOverride == 600)
    }
}

// MARK: - 3·4. N100 정하기

@Suite("N100 정하기")
@MainActor
struct N100ResolutionTests {
    @Test("덮어쓰기 없음 + 프리셋 600 → 600(프리셋). 상태 머신과 엔진 공장도 600을 받는다")
    func presetValue() async {
        let h = Harness(presetBasis: .preset(600))
        #expect(h.controller.n100.nits == 600)
        #expect(h.controller.n100.source == .preset)
        #expect(h.controller.machine.n100.value == 600)
        #expect(h.bin.factoryResolutions.map(\.nits) == [600])
        await h.start()
        #expect(h.controller.engineStatus == .ready)
    }

    @Test("프리셋 판정이 fallback이면 500(기본값)이고 이유가 남는다", arguments: [
        N100FallbackReason.keyMissing, .pairNotFound, .unreadable("symbolMissing"),
    ])
    func fallbackIsDefault(reason: N100FallbackReason) async {
        let h = Harness(presetBasis: .fallback(reason))
        #expect(h.controller.n100.nits == 500)
        #expect(h.controller.n100.source == .defaultValue(reason))
        #expect(h.controller.machine.n100.value == 500)
        await h.start()
        #expect(h.controller.engineStatus == .ready)
    }

    @Test("프리셋 판정이 noBoostRange 1000이고 덮어쓰기가 없으면 엔진 사용 불가다. 부스트 구간으로 가지 않는다")
    func noBoostRangeBlocks() async {
        let h = Harness(presetBasis: .noBoostRange(1000))
        #expect(h.controller.n100.source == .noBoostRange(1000))
        #expect(h.controller.n100.nits == 500)  // 상태 머신은 500으로 만들어 둔다
        #expect(h.controller.machine.n100.value == 500)
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.noBoostRange(1000)))
        #expect(h.controller.engineUnavailableReason == .noBoostRange(1000))
        #expect(!h.controller.machine.engineAvailable)

        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.seconds(2))
        #expect(h.engine.applied.isEmpty)
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.engineUnavailable))
    }

    @Test("엔진 자체가 쓸 수 없으면 그 이유가 noBoostRange보다 먼저다")
    func engineReasonComesFirst() async {
        let h = Harness(availability: .unavailable(.unsupportedModel("Mac99,1")), presetBasis: .noBoostRange(1000))
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.unsupportedModel("Mac99,1")))
    }

    @Test("noBoostRange여도 지난 실행이 남긴 크래시 표식은 되돌린다(P5)")
    func crashRecoveryStillRunsWhenBlocked() async {
        let h = Harness(markerSet: true, presetBasis: .noBoostRange(1000))
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.noBoostRange(1000)))
        #expect(h.engine.count(.restore) == 1)
        #expect(!h.marker.isSet)
    }

    @Test("덮어쓰기 550 + noBoostRange → 550으로 부스트한다(사용자가 정한 값이 이긴다)")
    func overrideBeatsNoBoostRange() async {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 550), presetBasis: .noBoostRange(1000))
        #expect(h.controller.n100.nits == 550)
        #expect(h.controller.n100.source == .override)
        #expect(h.controller.n100.noBoostRangeNits == nil)
        await h.start()
        #expect(h.controller.engineStatus == .ready)
        h.boost(to: 1.5)
        #expect(h.engine.applied == [h.nits(at: 1.5, n100: 550)])
    }

    @Test("덮어쓰기는 프리셋 값보다 이긴다. 진단·알림 글에 프리셋 값도 남는다")
    func overrideBeatsPreset() {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 520), presetBasis: .preset(500))
        #expect(h.controller.n100.nits == 520)
        #expect(h.controller.n100.reportText == "520 (덮어쓰기, 프리셋 500)")
    }

    @Test("프리셋 판정은 시작 때 한 번만 쓴다. 설정을 바꿔 엔진을 새로 만들어도 같은 판정이다")
    func basisIsKeptAcrossRebuild() async {
        let h = Harness(presetBasis: .preset(600))
        await h.start()
        h.controller.setFollowsSystemAutoBrightness(true)
        #expect(h.bin.engines.count == 2)
        #expect(h.bin.factoryResolutions.map(\.nits) == [600, 600])
        #expect(h.controller.n100.source == .preset)
    }

    @Test("PresetReading.unreadable → 기본값(읽기 실패)")
    func unreadableReading() {
        #expect(N100PresetBasis(reading: .unreadable("frameworkUnavailable")) == .fallback(.unreadable("frameworkUnavailable")))
    }
}

// MARK: - 5. setNativeMaxNits(nil)

@Suite("N100 덮어쓰기: 바꾸기와 지우기")
@MainActor
struct OverrideChangeTests {
    @Test("nil이면 덮어쓰기를 지우고 자동으로 돌아간다. 실제 값이 바뀌면 엔진·상태 머신을 새로 만든다")
    func clearingRebuildsWhenValueChanges() async {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 700), presetBasis: .preset(600))
        await h.start()
        let old = h.engine
        #expect(h.controller.n100.nits == 700)

        #expect(h.controller.setNativeMaxNits(nil))
        #expect(h.controller.settings.nativeMaxNitsOverride == nil)
        #expect(h.store.saved.last?.nativeMaxNitsOverride == nil)
        #expect(!(try! encodedKeys(h.store.saved.last!)).contains("nativeMaxNitsOverride"))
        #expect(h.controller.n100.nits == 600)
        #expect(h.controller.n100.source == .preset)
        #expect(old.count(.reset) == 1)
        #expect(h.bin.engines.count == 2)
        #expect(h.controller.machine.n100.value == 600)
        #expect(h.bin.factoryResolutions.map(\.nits) == [700, 600])
        await h.settle()
        #expect(h.controller.engineStatus == .ready)
    }

    @Test("실제 값이 같으면 새로 만들지 않는다: 자동 500(프리셋)에서 500을 넣고, 다시 비운다")
    func sameEffectiveValueDoesNotRebuild() async {
        let h = Harness(presetBasis: .preset(500))
        await h.start()
        let engines = h.bin.engines.count

        #expect(h.controller.setNativeMaxNits(500))
        #expect(h.controller.settings.nativeMaxNitsOverride == 500)  // 덮어쓰기 값은 저장한다
        #expect(h.controller.n100.source == .override)
        #expect(h.store.saved.last?.nativeMaxNitsOverride == 500)
        #expect(h.bin.engines.count == engines)
        #expect(h.engine.count(.reset) == 0)

        #expect(h.controller.setNativeMaxNits(nil))
        #expect(h.controller.n100.source == .preset)
        #expect(h.bin.engines.count == engines)
        #expect(h.store.saved.last?.nativeMaxNitsOverride == nil)
    }

    @Test("이미 자동일 때 nil은 아무것도 하지 않는다")
    func clearingWhenAutoDoesNothing() async {
        let h = Harness(presetBasis: .preset(500))
        await h.start()
        #expect(h.controller.setNativeMaxNits(nil))
        #expect(h.store.saved.isEmpty)
        #expect(h.bin.engines.count == 1)
    }

    @Test("noBoostRange에서 덮어쓰기를 넣으면 값이 같아도(500) 막힘이 풀리므로 새로 만든다. 지우면 다시 막힌다")
    func overrideLiftsAndRestoresTheBlock() async {
        let h = Harness(presetBasis: .noBoostRange(1000))
        await h.start()
        #expect(h.controller.engineStatus == .unavailable(.noBoostRange(1000)))

        #expect(h.controller.setNativeMaxNits(500))
        #expect(h.bin.engines.count == 2)
        await h.settle()
        #expect(h.controller.engineStatus == .ready)
        h.boost(to: 1.5)
        #expect(h.engine.applied == [h.nits(at: 1.5, n100: 500)])

        #expect(h.controller.setNativeMaxNits(nil))
        #expect(h.bin.engines.count == 3)
        #expect(h.controller.state == .normal(position: 1.0))
        await h.settle()
        #expect(h.controller.engineStatus == .unavailable(.noBoostRange(1000)))
    }

    @Test("범위 밖 숫자는 지금처럼 거부한다. 지운 상태(nil)와 섞이지 않는다")
    func outOfRangeStillRejected() async {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 700))
        await h.start()
        #expect(h.controller.setNativeMaxNits(1000) == false)
        #expect(h.controller.nativeMaxNitsError == .notBelowCap(1000))
        #expect(h.controller.settings.nativeMaxNitsOverride == 700)
        #expect(h.controller.setNativeMaxNits(nil))
        #expect(h.controller.nativeMaxNitsError == nil)
    }
}

// MARK: - 6. 엔진 설정

@Suite("엔진 설정의 N100")
@MainActor
struct EngineConfigurationTests {
    private func configuration(_ resolution: N100Resolution, settings: AppSettings = AppSettings()) -> DirectEngineConfiguration {
        .forApp(settings: settings, n100: resolution, presetRestoreStore: nil)
    }

    @Test("엔진 설정의 nativeMaxNits는 실제로 쓰는 값이다", arguments: [
        (N100PresetBasis.preset(600), Double?.none, 600.0),
        (.preset(600), 550, 550),
        (.fallback(.pairNotFound), nil, 500),
        (.fallback(.keyMissing), 520, 520),
        (.noBoostRange(1000), nil, 500),
        (.noBoostRange(1000), 550, 550),
    ])
    func nativeMaxNitsMatchesResolution(basis: N100PresetBasis, override: Double?, expected: Double) {
        let resolution = N100Resolution(basis: basis, overrideNits: override)
        #expect(resolution.nits == expected)
        #expect(configuration(resolution).nativeMaxNits == expected)
    }

    @Test("그 밖의 엔진 설정은 AppSettings 값을 그대로 넘긴다")
    func otherSettingsPassThrough() {
        var settings = AppSettings()
        settings.followsSystemAutoBrightness = true
        settings.switchesPresetWhileBoosting = false
        let configuration = configuration(N100Resolution(basis: .preset(600), overrideNits: nil), settings: settings)
        #expect(configuration.followsSystemAutoBrightness)
        #expect(!configuration.switchesPresetWhileBoosting)
    }

    @Test("컨트롤러가 엔진 공장에 넘긴 값이 실제 값과 같다: 시작, 덮어쓰기, 지우기")
    func factoryReceivesActualValue() async {
        let h = Harness(presetBasis: .preset(600))
        #expect(h.bin.factoryResolutions.last?.nits == h.controller.n100.nits)
        h.controller.setNativeMaxNits(700)
        #expect(h.bin.factoryResolutions.last?.nits == 700)
        #expect(h.bin.factoryResolutions.last == h.controller.n100)
        h.controller.setNativeMaxNits(nil)
        #expect(h.bin.factoryResolutions.last?.nits == 600)
        #expect(h.bin.factoryResolutions.last == h.controller.n100)
    }
}
