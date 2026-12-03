import Foundation
import Testing
@testable import AppIntegration

// MARK: - 저장 형식

@Suite("OSD 설정 저장 형식")
struct OSDSettingsFormatTests {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    private let custom = OSDAppearance(
        glass: .regular, tint: 0.5, blur: 0.6, appearance: .system,
        rim: .init(on: false, width: 2, top: 0.9, bottom: 0.1, angle: 45),
        followsReduceTransparency: false, followsIncreaseContrast: false, followsReduceMotion: true,
        boostColor: "#32D74BFF", menuSliderUsesBoostColor: false, screen: .mouseScreen, showsOverFullScreen: false
    )

    @Test("osd가 없는 옛 settings.json은 기본값으로 읽힌다")
    func oldFileWithoutOSD() throws {
        let settings = try decode(#"{"nativeMaxNits": 450, "followsSystemAutoBrightness": true}"#)
        #expect(settings.osd == OSDAppearance())
        #expect(settings.nativeMaxNitsOverride == 450)
        #expect(settings.followsSystemAutoBrightness)
        #expect(try decode("{}") == AppSettings())
    }

    @Test("osd 왕복")
    func roundTrip() throws {
        let settings = AppSettings(nativeMaxNitsOverride: 600, followsSystemAutoBrightness: true, osd: custom)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
    }

    @Test("osd 안의 키 하나만 틀리면 그 키만 기본값이다")
    func oneBadKeyInsideOSD() throws {
        let settings = try decode(#"{"nativeMaxNits": 450, "osd": {"glass": "mirror", "tint": 0.5, "rim": {"width": "wide", "angle": 90}}}"#)
        #expect(settings.nativeMaxNitsOverride == 450)
        #expect(settings.osd.glass == .clear)  // 모르는 값
        #expect(settings.osd.tint == 0.5)
        #expect(settings.osd.rim.width == 0.5)  // 숫자가 아님
        #expect(settings.osd.rim.angle == 90)
    }

    @Test("osd가 객체가 아니면 osd 전체가 기본값이고 다른 설정은 그대로다")
    func osdNotAnObject() throws {
        let settings = try decode(#"{"nativeMaxNits": 450, "osd": 7}"#)
        #expect(settings.osd == OSDAppearance())
        #expect(settings.nativeMaxNitsOverride == 450)
    }
}

// MARK: - 컨트롤러

@Suite("OSD 설정 바꾸기")
@MainActor
struct SetOSDAppearanceTests {
    private var changed: OSDAppearance { OSDAppearance(glass: .regular, tint: 0.4) }

    @Test("저장된 osd 설정이 시작할 때 OSD에 한 번 넘어간다")
    func startupPassesStoredAppearance() async {
        let stored = AppSettings(osd: changed)
        let h = Harness(stored: stored)
        #expect(h.osd.applied == [changed])
        await h.start()
        #expect(h.osd.applied == [changed])
    }

    @Test("저장된 설정이 없으면 기본값이 한 번 넘어간다")
    func startupWithoutStoredSettings() async {
        let h = Harness()
        await h.start()
        #expect(h.osd.applied == [OSDAppearance()])
    }

    @Test("바꾸면 OSD에 반영하고 0.3초 뒤 저장소에 한 번 저장한다")
    func appliesAndSaves() async {
        let h = Harness()
        await h.start()
        h.controller.setOSDAppearance(changed)
        #expect(h.controller.settings.osd == changed)
        #expect(h.osd.applied.last == changed)
        #expect(h.store.saved.isEmpty)  // 아직 저장하지 않았다
        h.advance(.milliseconds(299))
        #expect(h.store.saved.isEmpty)
        h.advance(.milliseconds(1))
        #expect(h.store.saved == [AppSettings(osd: changed)])
        h.advance(.seconds(5))
        #expect(h.store.saved.count == 1)
    }

    @Test("계속 바꾸면 마지막 값만 한 번 저장하고, OSD에는 그때마다 넘긴다")
    func dragSavesOnce() async {
        let h = Harness()
        await h.start()
        let before = h.osd.applied.count
        for step in 1...20 {
            var value = OSDAppearance()
            value.tint = Double(step) / 20
            h.controller.setOSDAppearance(value)
            h.advance(.milliseconds(50))  // 저장 간격보다 짧게 계속 바뀐다
        }
        #expect(h.osd.applied.count == before + 20)
        #expect(h.store.saved.isEmpty)
        h.advance(.milliseconds(300))
        #expect(h.store.saved.count == 1)
        #expect(h.store.saved.last?.osd.tint == 1)
    }

    @Test("엔진을 끄거나 새로 만들지 않고 상태 머신도 그대로다")
    func doesNotTouchEngineOrMachine() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.boost(to: 1.5)
        let engine = h.engine
        let callsBefore = engine.calls
        let stateBefore = h.controller.state
        let machineN100 = h.controller.machine.n100
        let sliderWrites = h.slider.smoothSets

        h.controller.setOSDAppearance(changed)
        h.controller.previewOSD()
        h.advance(.seconds(1))

        #expect(h.bin.engines.count == 1)
        #expect(engine.calls == callsBefore)
        #expect(engine.count(.reset) == 0)
        #expect(engine.count(.probe) == 1)
        #expect(h.controller.state == stateBefore)
        #expect(h.controller.position == 1.5)
        #expect(h.controller.machine.n100 == machineN100)
        #expect(h.slider.smoothSets == sliderWrites)
        #expect(h.controller.engineStatus == .boosting)
    }

    @Test("같은 값이면 OSD에 넘기지도 저장하지도 않는다")
    func sameValueDoesNothing() async {
        let h = Harness()
        await h.start()
        let before = h.osd.applied.count
        h.controller.setOSDAppearance(OSDAppearance())
        h.advance(.seconds(1))
        #expect(h.osd.applied.count == before)
        #expect(h.store.saved.isEmpty)

        h.controller.setOSDAppearance(changed)
        h.advance(.seconds(1))
        h.controller.setOSDAppearance(changed)
        h.advance(.seconds(1))
        #expect(h.store.saved.count == 1)
        #expect(h.osd.applied.count == before + 1)
    }

    @Test("종료 중이면 무시한다")
    func ignoredWhileShuttingDown() async {
        let h = Harness()
        await h.start()
        h.controller.shutDown {}
        let before = h.osd.applied.count
        h.controller.setOSDAppearance(changed)
        h.advance(.seconds(1))
        #expect(h.controller.settings.osd == OSDAppearance())
        #expect(h.osd.applied.count == before)
        #expect(h.store.saved.isEmpty)
    }

    @Test("미뤄 둔 저장이 있는 채 종료하면 종료 때 바로 저장한다")
    func shutdownFlushesPendingSave() async {
        let h = Harness()
        await h.start()
        h.controller.setOSDAppearance(changed)
        #expect(h.store.saved.isEmpty)
        h.controller.shutDown {}
        #expect(h.store.saved == [AppSettings(osd: changed)])
        h.advance(.seconds(1))
        #expect(h.store.saved.count == 1)  // 예약이 남아 다시 저장하지 않는다
    }

    @Test("저장할 것이 없으면 종료 때 저장하지 않는다")
    func shutdownWithoutPendingSave() async {
        let h = Harness()
        await h.start()
        h.controller.shutDown {}
        #expect(h.store.saved.isEmpty)
    }

    @Test("저장에 실패해도 설정과 OSD 반영은 그대로다")
    func saveFailureKeepsValue() async {
        let h = Harness()
        await h.start()
        h.store.saveError = CocoaError(.fileWriteNoPermission)
        h.controller.setOSDAppearance(changed)
        h.advance(.seconds(1))
        #expect(h.controller.settings.osd == changed)
        #expect(h.osd.applied.last == changed)
    }

    @Test("N100을 바꾸면 미뤄 둔 OSD 설정도 함께 한 번 저장된다")
    func nativeMaxChangeSavesPendingOSD() async {
        let h = Harness()
        await h.start()
        h.controller.setOSDAppearance(changed)
        h.controller.setNativeMaxNits(700)
        #expect(h.store.saved == [AppSettings(nativeMaxNitsOverride: 700, osd: changed)])
        h.advance(.seconds(1))
        #expect(h.store.saved.count == 1)
    }

    @Test("OSD 설정을 바꾼 뒤 N100을 바꿔도 OSD 설정이 유지된다")
    func osdSurvivesRebuild() async {
        let h = Harness()
        await h.start()
        h.controller.setOSDAppearance(changed)
        h.advance(.seconds(1))
        h.controller.setNativeMaxNits(700)
        h.controller.setFollowsSystemAutoBrightness(true)
        #expect(h.controller.settings.osd == changed)
        #expect(h.store.saved.last?.osd == changed)
    }
}

@Suite("OSD 미리 보기")
@MainActor
struct PreviewOSDTests {
    @Test("위치 1.5의 막대(16칸 + 덧입힘 8칸)를 OSD에 보낸다")
    func showsPositionOnePointFive() async {
        let h = Harness(slider: 1.0)
        await h.start()
        h.controller.previewOSD()
        #expect(h.osd.shown == [OSDBar(position: 1.5)])
        #expect(h.osd.shown.first?.baseFill == 16)
        #expect(h.osd.shown.first?.boostFill == 8)
    }

    @Test("슬라이더·엔진·상태를 건드리지 않는다")
    func touchesNothing() async {
        let h = Harness(slider: 0.5)
        await h.start()
        let stateBefore = h.controller.state
        h.controller.previewOSD()
        h.controller.previewOSD()
        h.advance(.seconds(1))
        #expect(h.slider.smoothSets.isEmpty)
        #expect(h.engine.calls == [.probe])
        #expect(h.controller.state == stateBefore)
        #expect(h.controller.position == 0.5)
        #expect(h.store.saved.isEmpty)
    }

    @Test("종료 중이면 띄우지 않는다")
    func ignoredWhileShuttingDown() async {
        let h = Harness()
        await h.start()
        h.controller.shutDown {}
        h.controller.previewOSD()
        #expect(h.osd.shown.isEmpty)
    }
}

// MARK: - 순수 계산

@Suite("OSD 색 목록")
struct OSDColorChoiceTests {
    private static let table: [(OSDColorChoice, String, String)] = [
        (.red, "빨강", "#FF6B5EFF"),
        (.orange, "주황", "#FF9F0AFF"),
        (.yellow, "노랑", "#FFD60AFF"),
        (.green, "초록", "#32D74BFF"),
        (.teal, "청록", "#40CDD6FF"),
        (.blue, "파랑", "#4D8DFFFF"),
        (.indigo, "남색", "#7D7AFFFF"),
        (.purple, "보라", "#BF5AF2FF"),
    ]

    @Test("여덟 색의 이름과 #RRGGBBAA", arguments: table)
    func namesAndHex(choice: OSDColorChoice, name: String, hex: String) {
        #expect(choice.name == name)
        #expect(choice.hex == hex)
        #expect(OSDColorChoice(hex: hex) == choice)
    }

    @Test("목록은 정확히 여덟 개이고 순서는 빨강부터 보라까지다")
    func order() {
        #expect(OSDColorChoice.allCases.map(\.name) == ["빨강", "주황", "노랑", "초록", "청록", "파랑", "남색", "보라"])
    }

    @Test("기본 덧입힘 색은 주황이다")
    func defaultIsOrange() {
        #expect(OSDColorChoice(hex: OSDAppearance().boostColor) == .orange)
        #expect(OSDColorChoice.orange.rgba == OSDAppearance().boostRGBA)
    }

    @Test("목록에 없는 색은 사용자 지정(nil)")
    func customIsNil() {
        #expect(OSDColorChoice(hex: "#123456FF") == nil)
        #expect(OSDColorChoice(hex: "#FF9F0A80") == nil)  // 알파가 다르면 다른 색
    }

    @Test("소문자는 같은 색으로 받는다")
    func lowercase() {
        #expect(OSDColorChoice(hex: "#ff9f0aff") == .orange)
        #expect(OSDColorChoice(hex: "#bf5af2ff") == .purple)
    }

    @Test("알파 없는 #RRGGBB와 틀린 형식은 사용자 지정(nil)")
    func malformedIsNil() {
        for bad in ["#FF9F0A", "FF9F0AFF", "#GG9F0AFF", "#FF9F0AFF00", "orange", ""] {
            #expect(OSDColorChoice(hex: bad) == nil, "\(bad)")
        }
    }
}

@Suite("메뉴 슬라이더 색 규칙")
struct MenuSliderBoostColorTests {
    @Test("켜면 덧입힘 색")
    func on() {
        let a = OSDAppearance(boostColor: "#32D74BFF", menuSliderUsesBoostColor: true)
        #expect(a.menuSliderBoostColor == .custom(OSDColorChoice.green.rgba))
        #expect(OSDAppearance().menuSliderBoostColor == .custom(OSDColorChoice.orange.rgba))
    }

    @Test("끄면 시스템 주황")
    func off() {
        let a = OSDAppearance(boostColor: "#32D74BFF", menuSliderUsesBoostColor: false)
        #expect(a.menuSliderBoostColor == .systemOrange)
    }
}

@Suite("OSD 재질 기본으로")
struct OSDMaterialResetTests {
    @Test("기본값은 재질이 기본이다")
    func defaultIsDefault() {
        #expect(OSDAppearance().materialIsDefault)
    }

    @Test("재질 값 하나만 달라도 기본이 아니다")
    func anyMaterialChange() {
        var a = OSDAppearance(); a.glass = .regular; #expect(!a.materialIsDefault)
        a = OSDAppearance(); a.tint = 0; #expect(!a.materialIsDefault)
        a = OSDAppearance(); a.blur = 0.9; #expect(!a.materialIsDefault)
        a = OSDAppearance(); a.appearance = .system; #expect(!a.materialIsDefault)
        a = OSDAppearance(); a.rim.angle = 10; #expect(!a.materialIsDefault)
        a = OSDAppearance(); a.rim.on = false; #expect(!a.materialIsDefault)
    }

    @Test("재질 밖의 값은 기본 여부에 영향을 주지 않는다")
    func nonMaterialIgnored() {
        var a = OSDAppearance()
        a.followsReduceMotion = true
        a.boostColor = "#32D74BFF"
        a.menuSliderUsesBoostColor = false
        a.screen = .mouseScreen
        a.showsOverFullScreen = false
        #expect(a.materialIsDefault)
    }

    @Test("재질만 기본으로 돌리고 나머지는 그대로 둔다")
    func resetsOnlyMaterial() {
        var a = OSDAppearance(
            glass: .regular, tint: 0.7, blur: 0.3, appearance: .light,
            rim: .init(on: false, width: 3, top: 1, bottom: 0, angle: 200),
            followsReduceTransparency: false, followsIncreaseContrast: false, followsReduceMotion: true,
            boostColor: "#32D74BFF", menuSliderUsesBoostColor: false, screen: .menuBarScreen, showsOverFullScreen: false
        )
        a.resetMaterial()
        #expect(a.materialIsDefault)
        #expect(a.glass == .clear && a.tint == -0.3 && a.blur == 0 && a.appearance == .dark && a.rim == .init())
        #expect(!a.followsReduceTransparency && !a.followsIncreaseContrast && a.followsReduceMotion)
        #expect(a.boostColor == "#32D74BFF")
        #expect(!a.menuSliderUsesBoostColor)
        #expect(a.screen == .menuBarScreen)
        #expect(!a.showsOverFullScreen)
    }
}
