import BoostEngines
import BrightnessCore
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

// #104 4단계: 프리셋 저장소, 메뉴 XDR 토글, 시작·종료·잠자기·설정 바꿈. 가짜 엔진·시계·저장소만 쓰고 하드웨어는 건드리지 않는다.

/// 이 Mac의 XDR 프리셋 ID(`probe preset list`로 확인). 앱 코드에는 ID 상수가 없고 엔진이 목록의 키로 찾는다.
private let xdrID = DisplayPresetID(hex: "58627742a50b43f0bfbab725628fcbc7")!

/// 테스트마다 따로 쓰는 UserDefaults. 끝나면 지운다.
@MainActor
private final class TempDefaults {
    let defaults: UserDefaults
    private let name = "AlwaysBrightDisplayTests.\(UUID().uuidString)"

    init() {
        // `UserDefaults(suiteName:)`: 이름 붙인 별도 저장 공간. 앱의 진짜 설정(.standard)을 건드리지 않는다.
        defaults = UserDefaults(suiteName: name)!
    }

    func clear() { defaults.removePersistentDomain(forName: name) }
}

// MARK: - 설정

@Suite("프리셋: 설정 switchesPresetWhileBoosting")
@MainActor
struct PresetSettingTests {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    @Test("기본값은 true이고, 키가 없거나 형식이 틀리면 true다. 다른 키는 그대로 읽힌다")
    func defaultsToTrue() throws {
        #expect(AppSettings().switchesPresetWhileBoosting)
        #expect(try decode("{}").switchesPresetWhileBoosting)
        #expect(try decode(#"{"switchesPresetWhileBoosting":"yes","nativeMaxNits":620}"#).switchesPresetWhileBoosting)
        #expect(try decode(#"{"switchesPresetWhileBoosting":null}"#).switchesPresetWhileBoosting)
        #expect(try decode(#"{"switchesPresetWhileBoosting":"yes","nativeMaxNits":620}"#).nativeMaxNitsOverride == 620)
    }

    @Test("저장하고 읽으면 그대로다")
    func roundTrip() throws {
        for value in [true, false] {
            var settings = AppSettings()
            settings.switchesPresetWhileBoosting = value
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(AppSettings.self, from: data).switchesPresetWhileBoosting == value)
        }
        #expect(try decode(#"{"switchesPresetWhileBoosting":false}"#).switchesPresetWhileBoosting == false)
    }

    @Test("바꾸면 저장하고 엔진을 새로 만든다. 같은 값이면 아무것도 하지 않는다")
    func rebuildsOnChange() async {
        let h = Harness(slider: 0.5)
        await h.start()
        let old = h.engine
        h.controller.setSwitchesPresetWhileBoosting(true)  // 이미 true
        #expect(h.bin.engines.count == 1)
        h.controller.setSwitchesPresetWhileBoosting(false)
        #expect(h.controller.settings.switchesPresetWhileBoosting == false)
        #expect(h.store.saved.last?.switchesPresetWhileBoosting == false)
        #expect(h.bin.engines.count == 2)
        #expect(old.count(.reset) == 1)
    }
}

// MARK: - 저장소

@Suite("프리셋: UserDefaults 저장소")
@MainActor
struct PresetStoreTests {
    @Test("UserDefaultsPresetRestoreStore: 저장하고 읽고 지운다")
    func presetRoundTrip() {
        let temp = TempDefaults()
        defer { temp.clear() }
        let store = UserDefaultsPresetRestoreStore(defaults: temp.defaults)
        #expect(store.savedPresetID == nil)
        store.save(xdrID)
        #expect(store.savedPresetID == xdrID)
        #expect(temp.defaults.string(forKey: "presetBeforeBoost") == "58627742a50b43f0bfbab725628fcbc7")
        store.save(nil)
        #expect(store.savedPresetID == nil)
        #expect(temp.defaults.object(forKey: "presetBeforeBoost") == nil)
    }

    @Test("UserDefaultsPresetRestoreStore: 소문자 16진수 32글자가 아니면 nil이고, 지우지는 않는다", arguments: [
        "", "xyz", "58627742A50B43F0BFBAB725628FCBC7", "58627742a50b43f0bfbab725628fcbc", "58627742a50b43f0bfbab725628fcbc77",
        "58627742a50b43f0bfbab725628fcbcg",
    ])
    func presetBadFormat(text: String) {
        let temp = TempDefaults()
        defer { temp.clear() }
        temp.defaults.set(text, forKey: "presetBeforeBoost")
        let store = UserDefaultsPresetRestoreStore(defaults: temp.defaults)
        #expect(store.savedPresetID == nil)
        #expect(temp.defaults.string(forKey: "presetBeforeBoost") == text)
    }

    @Test("UserDefaultsPresetRestoreStore: 문자열이 아닌 값도 nil이다")
    func presetNotAString() {
        let temp = TempDefaults()
        defer { temp.clear() }
        temp.defaults.set(7, forKey: "presetBeforeBoost")
        #expect(UserDefaultsPresetRestoreStore(defaults: temp.defaults).savedPresetID == nil)
    }

    @Test("UserDefaultsXDRChoiceStore: nil, true, false를 왕복하고 save(nil)은 키를 지운다")
    func xdrChoiceRoundTrip() {
        let temp = TempDefaults()
        defer { temp.clear() }
        let store = UserDefaultsXDRChoiceStore(defaults: temp.defaults)
        #expect(store.choice == nil)  // 키가 없으면 nil이다(false가 아니다)
        store.save(true)
        #expect(store.choice == true)
        store.save(false)
        #expect(store.choice == false)
        #expect(temp.defaults.object(forKey: "xdrMenuChoice") != nil)
        store.save(nil)
        #expect(store.choice == nil)
        #expect(temp.defaults.object(forKey: "xdrMenuChoice") == nil)
    }

    @Test("UserDefaultsXDRChoiceStore: Bool이 아닌 값은 nil이다")
    func xdrChoiceNotABool() {
        let temp = TempDefaults()
        defer { temp.clear() }
        temp.defaults.set("maybe", forKey: "xdrMenuChoice")
        #expect(UserDefaultsXDRChoiceStore(defaults: temp.defaults).choice == nil)
    }
}

// MARK: - 시작

@Suite("프리셋: 시작 때 되돌리기와 메뉴 선택 다시 적용")
@MainActor
struct PresetStartupTests {
    private func savedStore(_ saved: Bool) -> InMemoryPresetRestoreStore {
        let store = InMemoryPresetRestoreStore()
        if saved { store.save(xdrID) }
        return store
    }

    @Test("표식만 → restoreSystemValues와 .crashRecovered(presetRestored: false)")
    func markerOnly() async {
        let h = Harness(markerSet: true, presetRestoreStore: savedStore(false))
        await h.start()
        #expect(h.engine.count(.restore) == 1)
        #expect(h.controller.latestNotice == .crashRecovered(presetRestored: false))
    }

    @Test("표식 + 프리셋 ID → presetRestored: true")
    func markerAndPreset() async {
        let h = Harness(markerSet: true, presetRestoreStore: savedStore(true))
        await h.start()
        #expect(h.engine.count(.restore) == 1)
        #expect(h.controller.latestNotice == .crashRecovered(presetRestored: true))
    }

    @Test("프리셋 ID만 → restoreSystemValues는 하되 알리지 않는다(H2)")
    func presetOnly() async {
        let h = Harness(markerSet: false, presetRestoreStore: savedStore(true))
        await h.start()
        #expect(h.engine.count(.restore) == 1)
        #expect(h.controller.latestNotice == nil)
        #expect(!h.controller.isNoticeFlashing)
    }

    @Test("둘 다 없으면 부르지 않는다")
    func neither() async {
        let h = Harness(markerSet: false, presetRestoreStore: savedStore(false))
        await h.start()
        #expect(h.engine.count(.restore) == 0)
        #expect(h.controller.latestNotice == nil)
    }

    @Test("저장된 선택이 false면 시작 때 setXDR(false)를 한 번 부른다. 두 번째 probe에서는 부르지 않는다")
    func choiceFalseAppliedOnce() async {
        let choice = FakeXDRChoiceStore(choice: false)
        let h = Harness(xdrChoice: choice, presetKind: .xdr)
        await h.start()
        #expect(h.engine.count(.setXDR(false)) == 1)
        #expect(choice.saves.isEmpty)  // 다시 적용은 선택을 다시 저장하지 않는다

        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.probe) == 2)
        #expect(h.engine.count(.setXDR(false)) == 1)
    }

    @Test("저장된 선택(끔)을 다시 적용하는 동안 토글은 P3-500 쪽(switching(to: false))으로 보인다")
    func choiceFalseShowsSwitchingToFalse() async {
        let h = Harness(xdrChoice: FakeXDRChoiceStore(choice: false), presetKind: .xdr)
        h.engine.onSetXDR = { [unowned h] _ in h.engine.isSwitchingPreset = true }
        await h.start()
        #expect(h.controller.xdrToggle == .switching(to: false))
        h.engine.presetKindValue = .sdr
        h.engine.isSwitchingPreset = false
        h.advance(.milliseconds(250))
        #expect(h.controller.xdrToggle == .off)
    }

    @Test("선택이 true이거나 nil이면 부르지 않는다", arguments: [true, nil] as [Bool?])
    func choiceTrueOrNilNotApplied(choice: Bool?) async {
        let h = Harness(xdrChoice: FakeXDRChoiceStore(choice: choice), presetKind: .xdr)
        await h.start()
        #expect(h.engine.calls.allSatisfy { if case .setXDR = $0 { false } else { true } })
    }

    @Test("되돌리기와 선택 다시 적용은 이 순서다: restoreSystemValues 다음 setXDR(false)")
    func restoreThenChoice() async {
        let h = Harness(markerSet: true, presetRestoreStore: savedStore(true), xdrChoice: FakeXDRChoiceStore(choice: false), presetKind: .sdr)
        await h.start()
        let restore = h.log.index(of: "engine.restore")
        let setXDR = h.log.index(of: "engine.setXDR(false)")
        #expect(restore != nil && setXDR != nil && restore! < setXDR!)
    }

    @Test("probe가 사용 불가면 되돌리지도 선택을 적용하지도 않는다. 다음에 available이 될 때 한다")
    func unavailableThenAvailable() async {
        let h = Harness(availability: .unavailable(.capUnreadable), markerSet: true, xdrChoice: FakeXDRChoiceStore(choice: false), presetKind: .xdr)
        await h.start()
        #expect(h.engine.count(.restore) == 0)
        #expect(h.engine.count(.setXDR(false)) == 0)
        h.engine.availability = .available
        h.advance(.seconds(2))
        h.controller.menuOpened()
        await h.settle()
        #expect(h.engine.count(.restore) == 1)
        #expect(h.engine.count(.setXDR(false)) == 1)
    }
}

// MARK: - 종료

@Suite("프리셋: 종료 때 메뉴로 끈 XDR 되돌리기")
@MainActor
struct PresetShutdownTests {
    @Test("선택 false + ID 없음 + .sdr → setXDR(true)가 reset()보다 먼저. 선택 값은 그대로다")
    func restoresXDRBeforeReset() async {
        let choice = FakeXDRChoiceStore(choice: false)
        let h = Harness(presetRestoreStore: InMemoryPresetRestoreStore(), xdrChoice: choice, presetKind: .sdr)
        await h.start()
        var completed = 0
        h.controller.shutDown { completed += 1 }
        let setXDR = h.log.index(of: "engine.setXDR(true)")
        let reset = h.log.index(of: "engine.reset")
        #expect(setXDR != nil && reset != nil && setXDR! < reset!)
        #expect(choice.choice == false)
        #expect(choice.saves.isEmpty)
        #expect(completed == 1)
    }

    @Test("부르지 않는 경우: 선택 true·nil, 프리셋 ID 있음, 지금 XDR, 그 밖의 프리셋", arguments: [
        "선택 true", "선택 nil", "ID 있음", "지금 XDR", "그 밖의 프리셋",
    ])
    func doesNotRestore(case name: String) async {
        let store = InMemoryPresetRestoreStore()
        var choice: Bool? = false
        var kind: DisplayPresetKind = .sdr
        switch name {
        case "선택 true": choice = true
        case "선택 nil": choice = nil
        case "ID 있음": store.save(xdrID)
        case "지금 XDR": kind = .xdr
        default: kind = .other
        }
        let h = Harness(presetRestoreStore: store, xdrChoice: FakeXDRChoiceStore(choice: choice), presetKind: kind)
        await h.start()
        h.controller.shutDown {}
        #expect(h.engine.count(.setXDR(true)) == 0)
        #expect(h.engine.count(.reset) == 1)  // 종료는 늘 reset이다(P5)
    }

    @Test("부스트 중 종료도 setXDR(true)가 reset()보다 먼저다")
    func whileBoosting() async {
        let h = Harness(slider: 1.0, presetRestoreStore: InMemoryPresetRestoreStore(), xdrChoice: FakeXDRChoiceStore(choice: false), presetKind: .sdr)
        await h.start()
        h.boost(to: 1.5)
        h.controller.shutDown {}
        let setXDR = h.log.index(of: "engine.setXDR(true)")
        let reset = h.log.index(of: "engine.reset")
        #expect(setXDR != nil && reset != nil && setXDR! < reset!)
    }
}

// MARK: - 종료 대기 상한 (R2)

@Suite("프리셋: 종료 대기 상한 (R2)")
@MainActor
struct PresetShutdownLimitTests {
    @Test("저장된 ID가 있고 예약이 5초 남으면 3초에 끝나지 않고, 예약이 0이 된 때 끝난다")
    func waitsPastThreeSecondsUntilIdle() {
        let store = InMemoryPresetRestoreStore()
        store.save(xdrID)
        let h = Harness(presetRestoreStore: store)
        h.controller.start()
        h.engine.pendingWorkCount = 1
        var completed = false
        h.controller.shutDown { completed = true }
        h.advance(.seconds(4))
        #expect(!completed)
        h.advance(.seconds(1))
        #expect(!completed)  // 아직 예약이 남아 있다
        h.engine.pendingWorkCount = 0
        h.advance(.milliseconds(100))
        #expect(completed)
    }

    @Test("저장된 ID도 전환도 없으면 예약이 남아 있어도 3초에 끝난다")
    func keepsThreeSecondsWithoutPresetRestore() {
        let h = Harness(presetRestoreStore: InMemoryPresetRestoreStore())
        h.controller.start()
        h.engine.pendingWorkCount = 1
        var completed = false
        h.controller.shutDown { completed = true }
        h.advance(.milliseconds(2900))
        #expect(!completed)
        h.advance(.milliseconds(200))
        #expect(completed)
    }

    @Test("저장된 ID가 있고 예약이 끝나지 않으면 10초에 끝난다")
    func endsAtTenSeconds() {
        let store = InMemoryPresetRestoreStore()
        store.save(xdrID)
        let h = Harness(presetRestoreStore: store)
        h.controller.start()
        h.engine.pendingWorkCount = 1
        var completed = false
        h.controller.shutDown { completed = true }
        h.advance(.milliseconds(9900))
        #expect(!completed)
        h.advance(.milliseconds(200))
        #expect(completed)
    }

    @Test("저장된 ID는 없지만 종료 처리 뒤 엔진이 전환 중이면 10초 상한을 쓴다")
    func usesTenSecondsWhenEngineSwitchesDuringShutdown() {
        let h = Harness(presetRestoreStore: InMemoryPresetRestoreStore())
        h.controller.start()
        h.engine.pendingWorkCount = 1
        h.engine.onReset = { [unowned h] in h.engine.isSwitchingPreset = true }
        var completed = false
        h.controller.shutDown { completed = true }
        h.advance(.seconds(4))
        #expect(!completed)
        h.advance(.seconds(6))
        #expect(completed)
    }

    @Test("메뉴로 XDR을 끈 상태(선택 false, .sdr, ID 없음)의 종료는 10초 상한을 쓴다")
    func usesTenSecondsWhenRestoringMenuXDR() {
        let h = Harness(presetRestoreStore: InMemoryPresetRestoreStore(), xdrChoice: FakeXDRChoiceStore(choice: false), presetKind: .sdr)
        h.controller.start()
        h.engine.onSetXDR = { [unowned h] _ in h.engine.pendingWorkCount = 1 }
        var completed = false
        h.controller.shutDown { completed = true }
        h.advance(.seconds(4))
        #expect(!completed)
        h.advance(.seconds(6))
        #expect(completed)
    }
}

// MARK: - 잠자기

@Suite("프리셋: 잠자기와 깨어남")
@MainActor
struct PresetSleepTests {
    @Test("부스트 중 잠들면 resetKeepingPreset()을 부르고 reset()은 부르지 않는다")
    func sleepSuspends() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        #expect(h.engine.count(.suspend) == 1)
        #expect(h.engine.count(.reset) == 0)
        #expect(h.controller.state == .paused(resumePosition: 1.5))
    }

    @Test("일반 상태에서 잠들면 엔진을 부르지 않는다")
    func sleepWhileNormal() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.controller.handle(.willSleep)
        #expect(h.engine.count(.suspend) == 0)
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("깨어났는데 슬라이더가 내려가 있으면 reset()으로 프리셋을 되돌린다")
    func wakeWithLoweredSliderResets() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        h.slider.value = 0.6
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.state == .normal(position: Double(Float(0.6))))
    }

    @Test("깨어나 부스트를 다시 켜면 reset()은 없다(프리셋은 그대로)")
    func wakeResumesBoost() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.engine.count(.reset) == 0)
        #expect(h.engine.applied.count == 2)
    }

    @Test("깨어났는데 막는 이유(자동 밝기 켬)가 있으면 reset()과 알림")
    func wakeWithBlocker() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        h.controller.handle(.willSleep)
        h.status.setAutoBrightness(true)
        h.controller.handle(.didWake)
        await h.controller.wakeTask?.value
        #expect(h.engine.count(.reset) == 1)
        #expect(h.controller.latestNotice == .brightness(.autoBrightnessOn))
    }
}

// MARK: - 엔진 사건

@Suite("프리셋: 엔진 사건")
@MainActor
struct PresetEventTests {
    private func boosting() async -> Harness {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        return h
    }

    @Test("turnedOff(.presetChangedOutside) → 일반 1.0과 알림 .presetChangedOutside")
    func changedOutside() async {
        let h = await boosting()
        h.engine.onEvent?(.turnedOff(.presetChangedOutside))
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.presetChangedOutside))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("turnedOff(.presetSwitchFailed) → 일반 1.0과 알림 .presetSwitchFailed")
    func switchFailed() async {
        let h = await boosting()
        h.engine.onEvent?(.turnedOff(.presetSwitchFailed))
        #expect(h.controller.state == .normal(position: 1.0))
        #expect(h.controller.latestNotice == .brightness(.presetSwitchFailed))
        #expect(h.engine.count(.reset) == 1)
    }

    @Test("새 알림 둘은 키 반복 거르기 없이 늘 띄운다")
    func alwaysShown() async {
        let h = await boosting()
        h.engine.onEvent?(.turnedOff(.presetChangedOutside))
        h.controller.menuSliderMoved(to: 1.5)
        h.advance(.milliseconds(300))
        h.engine.onEvent?(.turnedOff(.presetChangedOutside))  // 2초 안에 또
        #expect(h.controller.latestNotice == .brightness(.presetChangedOutside))
        #expect(h.controller.isNoticeFlashing)
        #expect(h.controller.state == .normal(position: 1.0))
    }

    @Test("presetSwitchUnconfirmed(.xdr) → MenuNotice.presetSwitchUnconfirmed(target: .xdr). 부스트 상태는 그대로다")
    func switchUnconfirmed() async {
        let h = await boosting()
        h.engine.onEvent?(.presetSwitchUnconfirmed(target: .xdr))
        #expect(h.controller.latestNotice == .presetSwitchUnconfirmed(target: .xdr))
        #expect(h.controller.isNoticeFlashing)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("presetSwitched는 상태를 바꾸지 않고 토글만 다시 읽는다")
    func switchedRereadsToggle() async {
        let h = Harness(slider: 1.0, presetKind: .xdr)
        await h.start()
        #expect(h.controller.xdrToggle == .on)
        h.engine.presetKindValue = .sdr
        h.engine.onEvent?(.presetSwitched(to: .sdr))
        #expect(h.controller.xdrToggle == .off)
        #expect(h.controller.latestNotice == nil)
    }

    @Test("부스트 중 hdrVisibilityChanged(true) → hdrVisibleDuringBoost. 부스트가 끝나면 false")
    func hdrDuringBoost() async {
        let h = await boosting()
        #expect(!h.controller.hdrVisibleDuringBoost)
        h.engine.onEvent?(.hdrVisibilityChanged(visible: true))
        #expect(h.controller.hdrVisibleDuringBoost)
        #expect(h.controller.engineStatus == .boosting)
        h.engine.onEvent?(.hdrVisibilityChanged(visible: false))
        #expect(!h.controller.hdrVisibleDuringBoost)

        h.engine.onEvent?(.hdrVisibilityChanged(visible: true))
        h.controller.menuSliderMoved(to: 0.5)  // 부스트 끝
        #expect(!h.controller.hdrVisibleDuringBoost)
    }

    @Test("부스트 밖에서 온 hdrVisibilityChanged는 무시한다")
    func hdrOutsideBoostIgnored() async {
        let h = Harness(slider: 0.5)
        await h.start()
        h.engine.onEvent?(.hdrVisibilityChanged(visible: true))
        #expect(!h.controller.hdrVisibleDuringBoost)
    }

    @Test("잠자기로 일시 정지가 되면 HDR 표시도 끝난다")
    func hdrClearedOnPause() async {
        let h = await boosting()
        h.engine.onEvent?(.hdrVisibilityChanged(visible: true))
        h.controller.handle(.willSleep)
        #expect(!h.controller.hdrVisibleDuringBoost)
    }
}

// MARK: - XDR 토글

@Suite("프리셋: 메뉴 XDR 토글")
@MainActor
struct XDRToggleTests {
    @Test("프리셋 종류가 nil이면 hidden이고 경고도 없다")
    func unknownKind() async {
        let h = Harness(presetKind: nil)
        await h.start()
        #expect(h.controller.xdrToggle == .hidden)
        #expect(!h.controller.isOnUnsupportedPreset)
    }

    @Test(".other면 hidden이고 isOnUnsupportedPreset이 true다")
    func otherKind() async {
        let h = Harness(presetKind: .other)
        await h.start()
        #expect(h.controller.xdrToggle == .hidden)
        #expect(h.controller.isOnUnsupportedPreset)
    }

    @Test(".xdr는 on, .sdr는 off")
    func onAndOff() async {
        let xdr = Harness(presetKind: .xdr)
        await xdr.start()
        #expect(xdr.controller.xdrToggle == .on)
        #expect(!xdr.controller.isOnUnsupportedPreset)
        let sdr = Harness(presetKind: .sdr)
        await sdr.start()
        #expect(sdr.controller.xdrToggle == .off)
    }

    @Test("엔진을 쓸 수 없으면 종류를 알아도 hidden이다")
    func unavailableEngine() async {
        let h = Harness(availability: .unavailable(.capUnreadable), presetKind: .xdr)
        await h.start()
        #expect(h.controller.xdrToggle == .hidden)
    }

    @Test("전환 중이면 switching. 목표는 부탁한 값, 없으면 부스트 중이면 false, 아니면 true")
    func switchingTarget() async {
        // 부탁한 값
        let asked = Harness(presetKind: .xdr)
        await asked.start()
        asked.engine.onSetXDR = { [unowned asked] _ in asked.engine.isSwitchingPreset = true }
        asked.controller.setXDR(false)
        #expect(asked.controller.xdrToggle == .switching(to: false))

        // 부탁 없음, 부스트 중: 켤 때 전환(SDR로)
        let boosting = Harness(slider: 1.0, presetKind: .xdr)
        await boosting.start()
        boosting.boost(to: 1.5)
        boosting.engine.isSwitchingPreset = true
        boosting.controller.menuOpened()
        #expect(boosting.controller.xdrToggle == .switching(to: false))

        // 부탁 없음, 부스트 아님: 되돌리기(XDR로)
        let restoring = Harness(slider: 0.5, presetKind: .sdr)
        await restoring.start()
        restoring.engine.isSwitchingPreset = true
        restoring.controller.menuOpened()
        #expect(restoring.controller.xdrToggle == .switching(to: true))
    }

    @Test("전환 중에는 250ms마다 다시 읽고, 끝나면 멈춘다. 전환 중이 아니면 예약이 없다")
    func pollsOnlyWhileSwitching() async {
        let h = Harness(presetKind: .xdr)
        await h.start()
        let idle = h.scheduler.pendingCount
        h.advance(.seconds(10))
        #expect(h.scheduler.pendingCount <= idle)  // 대기 중 주기 타이머가 없다

        h.engine.onSetXDR = { [unowned h] _ in h.engine.isSwitchingPreset = true }
        h.controller.setXDR(false)
        #expect(h.controller.xdrToggle == .switching(to: false))
        h.advance(.milliseconds(250))
        #expect(h.controller.xdrToggle == .switching(to: false))  // 아직 전환 중이라 계속 본다
        h.engine.presetKindValue = .sdr
        h.engine.isSwitchingPreset = false
        h.advance(.milliseconds(250))
        #expect(h.controller.xdrToggle == .off)
        let after = h.scheduler.pendingCount
        h.advance(.seconds(5))
        #expect(h.scheduler.pendingCount <= after)
        #expect(h.controller.xdrToggle == .off)
    }

    @Test("setXDR(false): 선택을 저장하고 엔진을 부른다. 부스트 중이어도 부스트는 그대로다")
    func setXDRSavesAndCalls() async {
        let choice = FakeXDRChoiceStore()
        let h = Harness(slider: 1.0, xdrChoice: choice, presetKind: .xdr)
        await h.start()
        h.boost(to: 1.5)
        h.controller.setXDR(false)
        #expect(choice.saves == [false])
        #expect(h.engine.count(.setXDR(false)) == 1)
        #expect(h.controller.state == .boosting(position: 1.5, hdrYielding: false))
        #expect(h.engine.count(.reset) == 0)
    }

    @Test("엔진이 false를 줘도 크래시 없이 끝난다(로그만)")
    func engineRefuses() async {
        let h = Harness(presetKind: .xdr)
        await h.start()
        h.engine.setXDRResult = false
        h.controller.setXDR(false)
        #expect(h.engine.count(.setXDR(false)) == 1)
        #expect(h.controller.xdrToggle == .on)
    }

    @Test("hidden·switching·종료 중에는 무시한다")
    func ignoredWhenNotUsable() async {
        let choice = FakeXDRChoiceStore()
        let hidden = Harness(xdrChoice: choice, presetKind: nil)
        await hidden.start()
        hidden.controller.setXDR(false)
        #expect(hidden.engine.count(.setXDR(false)) == 0)
        #expect(choice.saves.isEmpty)

        let switchingChoice = FakeXDRChoiceStore()
        let switching = Harness(xdrChoice: switchingChoice, presetKind: .xdr)
        await switching.start()
        switching.engine.isSwitchingPreset = true
        switching.controller.menuOpened()
        #expect(switching.controller.xdrToggle == .switching(to: true))
        switching.controller.setXDR(false)
        #expect(switching.engine.calls.allSatisfy { if case .setXDR = $0 { false } else { true } })
        #expect(switchingChoice.saves.isEmpty)

        let shuttingChoice = FakeXDRChoiceStore()
        let shutting = Harness(xdrChoice: shuttingChoice, presetKind: .xdr)
        await shutting.start()
        shutting.controller.shutDown {}
        shutting.controller.setXDR(false)
        #expect(shutting.engine.calls.allSatisfy { if case .setXDR = $0 { false } else { true } })
        #expect(shuttingChoice.saves.isEmpty)
    }

    @Test("메뉴를 열면 시스템 설정에서 바뀐 프리셋을 다시 읽는다")
    func menuOpenedRereads() async {
        let h = Harness(presetKind: .xdr)
        await h.start()
        #expect(h.controller.xdrToggle == .on)
        h.engine.presetKindValue = .other
        h.controller.menuOpened()
        #expect(h.controller.xdrToggle == .hidden)
        #expect(h.controller.isOnUnsupportedPreset)
        h.engine.presetKindValue = .sdr
        h.controller.menuOpened()
        #expect(h.controller.xdrToggle == .off)
        #expect(!h.controller.isOnUnsupportedPreset)
    }

    @Test("부스트에 들어가고 나올 때 다시 읽는다")
    func rereadsOnBoostChange() async {
        let h = Harness(slider: 1.0, presetKind: .xdr)
        await h.start()
        h.engine.presetKindValue = .sdr  // 엔진이 부스트 때문에 프리셋을 바꾼 것을 흉내 낸다
        h.boost(to: 1.5)
        #expect(h.controller.xdrToggle == .off)
        h.engine.presetKindValue = .xdr
        h.controller.menuSliderMoved(to: 0.5)
        #expect(h.controller.xdrToggle == .on)
    }

    @Test("부스트를 켜면서 엔진이 전환을 시작하면 apply 직후 switching이 된다")
    func switchingStartsWithBoost() async {
        let h = Harness(slider: 1.0, presetKind: .xdr)
        await h.start()
        h.engine.onApply = { [unowned h] _ in h.engine.isSwitchingPreset = true }
        h.boost(to: 1.5)
        #expect(h.controller.xdrToggle == .switching(to: false))
    }
}

// MARK: - 설정을 바꿔 엔진을 새로 만들 때 (F8, H3)

@Suite("프리셋: 옛 엔진을 기다린 뒤 새 엔진 probe")
@MainActor
struct RetiredEngineWaitTests {
    /// 새 엔진의 probe 작업이 시작되어 기다림에 들어가게 한다. 작업은 테스트가 양보해야 돈다.
    private func letTasksRun() async {
        for _ in 0..<10 { await Task.yield() }
    }

    @Test("옛 엔진 예약이 남아 있으면 새 엔진 probe를 부르지 않고, 0이 되면 부른다. 그동안 엔진 확인 중이다")
    func waitsUntilZero() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.onReset = { old.pendingWorkCount = 2 }  // reset()이 프리셋 되돌리기를 예약한 것을 흉내 낸다
        h.controller.setFollowsSystemAutoBrightness(true)
        let new = h.engine
        await letTasksRun()
        #expect(new !== old)
        h.advance(.milliseconds(100))
        #expect(new.count(.probe) == 0)
        #expect(h.controller.isCheckingEngine)

        h.advance(.seconds(5))
        #expect(new.count(.probe) == 0)
        #expect(h.controller.isCheckingEngine)

        old.pendingWorkCount = 0
        h.advance(.milliseconds(50))
        await h.settle()
        #expect(new.count(.probe) == 1)
        #expect(!h.controller.isCheckingEngine)
    }

    @Test("12초가 지나면 남아 있어도 probe한다")
    func timesOut() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.onReset = { old.pendingWorkCount = 1 }
        h.controller.setFollowsSystemAutoBrightness(true)
        let new = h.engine
        await letTasksRun()
        h.advance(.seconds(11))
        #expect(new.count(.probe) == 0)
        h.advance(.seconds(1) + .milliseconds(100))
        await h.settle()
        #expect(new.count(.probe) == 1)
        #expect(old.pendingWorkCount == 1)
    }

    @Test("기다리는 중 메뉴를 열어도 새 엔진 probe를 부르지 않는다. 끝나면 이어서 한 번만 한다")
    func menuOpenedDoesNotProbe() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.onReset = { old.pendingWorkCount = 1 }
        h.controller.setFollowsSystemAutoBrightness(true)
        let new = h.engine
        await letTasksRun()
        h.advance(.seconds(2))
        h.controller.menuOpened()
        h.advance(.seconds(2))
        h.controller.menuOpened()
        #expect(new.count(.probe) == 0)
        old.pendingWorkCount = 0
        h.advance(.milliseconds(50))
        await h.settle()
        #expect(new.count(.probe) == 1)
    }

    @Test("기다리는 중 설정을 또 바꾸면 기다림을 새로 시작한다: 옛 새 엔진은 probe하지 않는다")
    func changingAgainRestartsWait() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let first = h.engine
        first.onReset = { first.pendingWorkCount = 1 }
        h.controller.setFollowsSystemAutoBrightness(true)
        let second = h.engine
        second.onReset = { second.pendingWorkCount = 1 }
        await letTasksRun()
        h.advance(.seconds(8))
        h.controller.setNativeMaxNits(700)
        let third = h.engine
        await letTasksRun()
        #expect(third !== second)
        h.advance(.seconds(8))  // 처음 기다림이었다면 12초를 넘겼을 시간
        #expect(second.count(.probe) == 0)
        #expect(third.count(.probe) == 0)
        h.advance(.seconds(5))  // 새 기다림의 12초
        await h.settle()
        #expect(second.count(.probe) == 0)
        #expect(third.count(.probe) == 1)
    }

    @Test("종료가 시작되면 기다림을 버린다")
    func shutdownDropsWait() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.onReset = { old.pendingWorkCount = 1 }
        h.controller.setFollowsSystemAutoBrightness(true)
        let new = h.engine
        await letTasksRun()
        h.controller.shutDown {}
        old.pendingWorkCount = 0
        h.advance(.seconds(20))
        #expect(new.count(.probe) == 0)
    }

    @Test("기다릴 것이 없으면 지금처럼 바로 probe한다")
    func noWaitWhenIdle() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.setFollowsSystemAutoBrightness(true)
        await h.settle()
        #expect(h.engine.count(.probe) == 1)
        #expect(!h.controller.isCheckingEngine)
    }

    @Test("한 번 probe한 뒤에는 옛 엔진 예약이 남아 있어도 기다리지 않는다")
    func laterProbesDoNotWait() async {
        let h = Harness(slider: 1.0)
        await h.start()
        let old = h.engine
        old.onReset = { old.pendingWorkCount = 1 }
        h.controller.setFollowsSystemAutoBrightness(true)
        let new = h.engine
        await letTasksRun()
        h.advance(.seconds(13))
        await h.settle()
        #expect(new.count(.probe) == 1)
        h.controller.menuOpened()
        await h.settle()
        #expect(new.count(.probe) == 2)
    }
}
