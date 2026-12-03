import Carbon.HIToolbox
import Foundation
import SystemBridge
import Testing
@testable import AppIntegration

/// 가짜 등록 부품. "이 조합은 실패" 목록을 받고, 부른 기록을 남긴다. 실제 `EmergencyHotKey`처럼 등록 전에 옛 키를 푼다.
@MainActor
final class FakeHotKeyRegistrar: HotKeyRegistering {
    enum Call: Equatable {
        case register(HotKeyCombo)
        case unregister
    }

    /// 등록하면 실패하는 조합 (다른 앱이 쓰고 있는 것처럼)
    var failing: Set<HotKeyCombo>
    private(set) var calls: [Call] = []
    /// 지금 등록돼 있는 조합
    private(set) var registered: HotKeyCombo?
    /// 가장 최근에 성공한 등록이 받은 "눌렀을 때 할 일"
    private(set) var onPress: (@MainActor () -> Void)?

    static let eventHotKeyExists = OSStatus(eventHotKeyExistsErr)

    init(failing: Set<HotKeyCombo> = []) {
        self.failing = failing
    }

    func register(_ combo: HotKeyCombo, onPress: @escaping @MainActor () -> Void) -> OSStatus {
        calls.append(.register(combo))
        registered = nil
        self.onPress = nil
        if failing.contains(combo) { return Self.eventHotKeyExists }
        registered = combo
        self.onPress = onPress
        return noErr
    }

    func unregister() {
        calls.append(.unregister)
        registered = nil
        onPress = nil
    }

    var registeredCombos: [HotKeyCombo] {
        calls.compactMap { if case .register(let combo) = $0 { combo } else { nil } }
    }
}

/// 저장 함수와 눌렀을 때 할 일의 호출을 모은다.
@MainActor
final class HotKeyEffects {
    private(set) var saves: [HotKeyCombo] = []
    private(set) var presses = 0

    func save(_ combo: HotKeyCombo) { saves.append(combo) }
    func press() { presses += 1 }
}

/// 긴급 해제 단축키 설정 (FR-8, #90): 질문지 Q6의 4–13
@Suite("긴급 해제 단축키")
@MainActor
struct EmergencyHotKeyTests {
    private let control = UInt32(controlKey)
    private let option = UInt32(optionKey)
    private let shift = UInt32(shiftKey)
    private let command = UInt32(cmdKey)

    /// 녹화 중 ⌃⌘E를 누르면 모델이 만드는 조합과 같은 값. 이름은 실제 영문 자판에서 읽는다(자판이 달라도 같은 값이 되게 같은 길로 만든다).
    private var controlCommandE: HotKeyCombo {
        HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), carbonModifiers: control | command)
    }

    private func makeModel(
        saved: HotKeyCombo = .emergencyDefault,
        failing: Set<HotKeyCombo> = []
    ) -> (EmergencyHotKeyModel, FakeHotKeyRegistrar, HotKeyEffects) {
        let registrar = FakeHotKeyRegistrar(failing: failing)
        let effects = HotKeyEffects()
        let model = EmergencyHotKeyModel(
            registrar: registrar,
            combo: saved,
            save: { effects.save($0) },
            onPress: { effects.press() }
        )
        return (model, registrar, effects)
    }

    /// 녹화 중 누른 키. 기본은 ⌃⌘E
    private func key(
        _ keyCode: Int = kVK_ANSI_E,
        modifiers: UInt32? = nil,
        isRepeat: Bool = false
    ) -> RecordedKey {
        RecordedKey(
            keyCode: UInt32(keyCode),
            carbonModifiers: modifiers ?? (control | command),
            isRepeat: isRepeat
        )
    }

    // MARK: 저장 (4–6)

    @Test("4. 키 없는 JSON은 ⌃⌥⌘B이고, 다른 설정은 그대로 읽힌다")
    func missingKeyIsDefault() throws {
        let json = #"{"nativeMaxNits": 600, "followsSystemAutoBrightness": true, "startBrightness": "full"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.emergencyHotKey == .emergencyDefault)
        #expect(settings.nativeMaxNitsOverride == 600)
        #expect(settings.followsSystemAutoBrightness)
        #expect(settings.startBrightness == .full)
    }

    @Test("5. 형식이 틀리거나 수정키 규칙을 어기면 ⌃⌥⌘B이고, 다른 설정은 그대로 읽힌다", arguments: [
        #""emergencyHotKey": "control-command-E""#,
        #""emergencyHotKey": {"keyCode": 14, "carbonModifiers": 4352}"#,
        #""emergencyHotKey": {"keyCode": 14, "carbonModifiers": 0, "keyName": "E"}"#,
        #""emergencyHotKey": {"keyCode": 14, "carbonModifiers": 512, "keyName": "E"}"#,
        #""emergencyHotKey": null"#,
        #""emergencyHotKey": 5"#,
    ])
    func malformedIsDefault(field: String) throws {
        let json = "{\"nativeMaxNits\": 700, \"hdrIndicator\": \"always\", \(field)}"
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.emergencyHotKey == .emergencyDefault)
        #expect(settings.nativeMaxNitsOverride == 700)
        #expect(settings.hdrIndicator == .always)
    }

    @Test("6. 저장 → 읽기 왕복이 같고, JSON에 키 이름이 들어간다")
    func roundTrip() throws {
        let combo = HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), carbonModifiers: control | command, keyName: "E")
        let settings = AppSettings(emergencyHotKey: combo)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""emergencyHotKey":{"carbonModifiers":4352,"keyCode":14,"keyName":"E"}"#))
    }

    // MARK: setEmergencyHotKey

    @Test("setEmergencyHotKey: 저장소에 그 조합이 들어가고, 같은 값이면 다시 저장하지 않는다")
    func controllerSavesOnlyChanges() async {
        let h = Harness(stored: AppSettings(nativeMaxNitsOverride: 600))
        await h.start()
        let before = h.store.saved.count
        h.controller.setEmergencyHotKey(controlCommandE)
        #expect(h.store.saved.count == before + 1)
        #expect(h.store.saved.last?.emergencyHotKey == controlCommandE)
        #expect(h.store.saved.last?.nativeMaxNitsOverride == 600)
        #expect(h.controller.settings.emergencyHotKey == controlCommandE)

        h.controller.setEmergencyHotKey(controlCommandE)
        #expect(h.store.saved.count == before + 1)
    }

    @Test("setEmergencyHotKey: 엔진을 다시 만들지 않고 부스트도 건드리지 않는다")
    func controllerLeavesEngineAlone() async {
        let h = Harness()
        await h.start()
        let engines = h.bin.engines.count
        h.controller.setEmergencyHotKey(controlCommandE)
        #expect(h.bin.engines.count == engines)
        #expect(h.engine.count(.reset) == 0)
    }

    // MARK: 모델: 시작 (7, 8)

    @Test("7. 시작: 저장값이 등록되면 activeCombo가 저장값이고 안내가 없다")
    func startRegistersSaved() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        #expect(registrar.registeredCombos == [controlCommandE])
        #expect(model.combo == controlCommandE)
        #expect(model.activeCombo == controlCommandE)
        #expect(model.problem == nil)
        #expect(effects.saves.isEmpty)
    }

    @Test("8. 시작: 저장값이 실패하면 ⌃⌥⌘B로 대신 등록하고, 저장은 건드리지 않는다")
    func startFallsBackToDefault() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE, failing: [controlCommandE])
        model.start()
        #expect(registrar.registeredCombos == [controlCommandE, .emergencyDefault])
        #expect(registrar.registered == .emergencyDefault)
        #expect(model.activeCombo == .emergencyDefault)
        #expect(model.combo == controlCommandE)
        #expect(model.problem == .usingDefaultInstead(saved: controlCommandE))
        #expect(effects.saves.isEmpty)
    }

    @Test("8. 시작: 둘 다 실패하면 등록 없이 notRegistered")
    func startBothFail() {
        let (model, registrar, _) = makeModel(saved: controlCommandE, failing: [controlCommandE, .emergencyDefault])
        model.start()
        #expect(registrar.registeredCombos == [controlCommandE, .emergencyDefault])
        #expect(registrar.registered == nil)
        #expect(model.activeCombo == nil)
        #expect(model.problem == .notRegistered)
    }

    @Test("8. 시작: 저장값이 기본값인데 실패하면 한 번만 시도하고 notRegistered")
    func startDefaultFailsOnce() {
        let (model, registrar, _) = makeModel(saved: .emergencyDefault, failing: [.emergencyDefault])
        model.start()
        #expect(registrar.registeredCombos == [.emergencyDefault])
        #expect(model.activeCombo == nil)
        #expect(model.problem == .notRegistered)
    }

    // MARK: 모델: 녹화 (9–13)

    @Test("9. 녹화를 시작하면 등록을 풀고 activeCombo가 nil이다. 두 번 불러도 한 번만 푼다")
    func recordingReleasesKey() {
        let (model, registrar, _) = makeModel()
        model.start()
        model.startRecording()
        model.startRecording()
        defer { model.cancelRecording() }
        #expect(model.isRecording)
        #expect(model.activeCombo == nil)
        #expect(registrar.registered == nil)
        #expect(registrar.calls == [.register(.emergencyDefault), .unregister])
    }

    @Test("9. Esc는 녹화를 취소하고 원래 조합을 다시 등록한다. 저장하지 않는다")
    func escapeCancels() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        model.startRecording()
        let swallowed = model.handle(key(kVK_Escape, modifiers: 0))
        #expect(swallowed)
        #expect(!model.isRecording)
        #expect(registrar.registered == controlCommandE)
        #expect(model.activeCombo == controlCommandE)
        #expect(model.problem == nil)
        #expect(effects.saves.isEmpty)
    }

    @Test("9. cancelRecording()도 같고, 녹화 중이 아니면 아무것도 하지 않는다")
    func cancelRecordingMethod() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        model.cancelRecording()
        #expect(registrar.calls == [.register(controlCommandE)])

        model.startRecording()
        model.cancelRecording()
        #expect(!model.isRecording)
        #expect(registrar.registered == controlCommandE)
        #expect(model.activeCombo == controlCommandE)
        #expect(effects.saves.isEmpty)
    }

    @Test("9. 취소할 때 저장값이 실패하면 시작 때와 같은 길로 ⌃⌥⌘B 대신 등록")
    func cancelUsesSameFallback() {
        let (model, registrar, _) = makeModel(saved: controlCommandE, failing: [controlCommandE])
        model.start()
        model.startRecording()
        model.cancelRecording()
        #expect(registrar.registered == .emergencyDefault)
        #expect(model.problem == .usingDefaultInstead(saved: controlCommandE))
    }

    @Test("10. ⇧B는 규칙 위반이다: 안내를 보이고 녹화를 계속하고 등록하지 않는다")
    func missingModifierKeepsRecording() {
        let (model, registrar, effects) = makeModel()
        model.start()
        model.startRecording()
        defer { model.cancelRecording() }
        let callsBefore = registrar.calls
        let swallowed = model.handle(key(kVK_ANSI_B, modifiers: shift))
        #expect(swallowed)
        #expect(model.problem == .missingModifier)
        #expect(model.isRecording)
        #expect(registrar.calls == callsBefore)
        #expect(effects.saves.isEmpty)

        // 규칙을 지킨 조합을 누르면 안내가 지워지고 녹화가 끝난다.
        _ = model.handle(key())
        #expect(model.problem == nil)
        #expect(!model.isRecording)
    }

    @Test("10. 반복 입력은 삼키고 아무 변화도 없다")
    func repeatIsIgnored() {
        let (model, registrar, effects) = makeModel()
        model.start()
        model.startRecording()
        defer { model.cancelRecording() }
        let callsBefore = registrar.calls
        #expect(model.handle(key(isRepeat: true)))
        #expect(model.handle(key(kVK_Escape, modifiers: 0, isRepeat: true)))
        #expect(model.isRecording)
        #expect(model.problem == nil)
        #expect(registrar.calls == callsBefore)
        #expect(effects.saves.isEmpty)
    }

    @Test("녹화 중이 아닐 때 받은 키는 삼키지 않는다")
    func notRecordingPassesKeys() {
        let (model, _, _) = makeModel()
        model.start()
        #expect(!model.handle(key()))
    }

    @Test("11. 녹화 중 ⌃⌘E를 누르면 등록하고 저장하고 녹화가 끝난다")
    func recordingChangesCombo() {
        let (model, registrar, effects) = makeModel()
        model.start()
        model.startRecording()
        let swallowed = model.handle(key())
        #expect(swallowed)
        #expect(registrar.registered == controlCommandE)
        #expect(effects.saves == [controlCommandE])
        #expect(model.combo == controlCommandE)
        #expect(model.activeCombo == controlCommandE)
        #expect(model.problem == nil)
        #expect(!model.isRecording)
        #expect(model.combo.displayText.hasPrefix("⌃⌘"))
        #expect(model.combo.keyCode == UInt32(kVK_ANSI_E))
    }

    @Test("11. 녹화 중 지금 조합을 다시 누르면 그대로이고 저장은 다시 하지 않는다")
    func recordingSameCombo() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        model.startRecording()
        _ = model.handle(key())
        #expect(registrar.registered == controlCommandE)
        #expect(model.combo == controlCommandE)
        #expect(model.activeCombo == controlCommandE)
        #expect(effects.saves.isEmpty)
        #expect(!model.isRecording)
    }

    @Test("12. 녹화한 조합이 실패하면 원래 조합을 다시 등록하고 저장하지 않고 changeFailed, 녹화는 끝난다")
    func recordedComboFails() {
        let (model, registrar, effects) = makeModel(failing: [controlCommandE])
        model.start()
        model.startRecording()
        _ = model.handle(key())
        #expect(registrar.registeredCombos == [.emergencyDefault, controlCommandE, .emergencyDefault])
        #expect(registrar.registered == .emergencyDefault)
        #expect(model.combo == .emergencyDefault)
        #expect(model.activeCombo == .emergencyDefault)
        #expect(model.problem == .changeFailed(controlCommandE))
        #expect(effects.saves.isEmpty)
        #expect(!model.isRecording)
    }

    @Test("13. resetToStandard(): ⌃⌥⌘B를 등록하고 저장한다")
    func resetRegistersAndSaves() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        model.resetToStandard()
        #expect(registrar.registered == .emergencyDefault)
        #expect(model.combo == .emergencyDefault)
        #expect(model.activeCombo == .emergencyDefault)
        #expect(effects.saves == [.emergencyDefault])
        #expect(model.problem == nil)
    }

    @Test("13. 녹화 중에 resetToStandard()를 불러도 녹화가 끝난다")
    func resetEndsRecording() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE)
        model.start()
        model.startRecording()
        model.resetToStandard()
        #expect(!model.isRecording)
        #expect(registrar.registered == .emergencyDefault)
        #expect(effects.saves == [.emergencyDefault])
        // 감시가 떨어졌으므로 이제 키는 지나간다.
        #expect(!model.handle(key()))
    }

    @Test("resetToStandard()가 실패하면 원래 조합이 남고 changeFailed")
    func resetFails() {
        let (model, registrar, effects) = makeModel(saved: controlCommandE, failing: [.emergencyDefault])
        model.start()
        model.resetToStandard()
        #expect(registrar.registered == controlCommandE)
        #expect(model.combo == controlCommandE)
        #expect(model.problem == .changeFailed(.emergencyDefault))
        #expect(effects.saves.isEmpty)
    }

    // MARK: 눌렀을 때, 종료

    @Test("눌렀을 때 할 일: 가짜가 받은 onPress를 부르면 넘긴 동작이 한 번 불린다")
    func pressRunsAction() {
        let (model, registrar, effects) = makeModel()
        model.start()
        registrar.onPress?()
        #expect(effects.presses == 1)

        // 녹화를 거쳐 다시 등록돼도 같은 동작이 붙는다.
        model.startRecording()
        model.cancelRecording()
        registrar.onPress?()
        #expect(effects.presses == 2)
    }

    @Test("shutDown(): 등록을 풀고 녹화도 끝낸다. 여러 번 불러도 안전하다")
    func shutDownReleases() {
        let (model, registrar, _) = makeModel()
        model.start()
        model.startRecording()
        model.shutDown()
        model.shutDown()
        #expect(!model.isRecording)
        #expect(registrar.registered == nil)
        #expect(model.activeCombo == nil)
        #expect(!model.handle(key()))
    }
}
