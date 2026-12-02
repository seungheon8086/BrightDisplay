import AppKit
import Foundation
import Testing
@testable import SystemBridge

// NFR-5 S1 진단 (#101). 위쪽은 가짜 probes로 판정을, 아래쪽(실제 Mac)은 이 Mac에 이름이 정말 있는지를 본다.

/// 표의 22개. 순서도 `text`와 화면이 같다.
private let expectedItems: [(kind: DiagnosticKind, name: String, impact: DiagnosticImpact)] = [
    (.symbol, "DisplayServicesGetBrightness", .boost),
    (.symbol, "DisplayServicesSetBrightness", .boost),
    (.symbol, "DisplayServicesCanChangeBrightness", .boost),
    (.framebufferKey, "IOMFBBrightnessLevel", .boost),
    (.framebufferKey, "BLNitsCap", .boost),
    (.coreBrightnessKey, "Display.DisplayBrightnessCap", .boost),
    (.symbol, "DisplayServicesSetBrightnessSmooth", .smoothnessHDRAuto),
    (.coreBrightnessKey, "Display.EDRState.Headroom", .smoothnessHDRAuto),
    (.coreBrightnessKey, "Display.EDRState.RequestedHeadroom", .smoothnessHDRAuto),
    (.coreBrightnessKey, "AutoBrightness.CBAutoBrightnessEnabled", .smoothnessHDRAuto),
    (.method, "_hasActiveAppearance", .osdLook),
    (.method, "_hasActiveAppearanceIgnoringKeyFocus", .osdLook),
    (.method, "_hasKeyAppearance", .osdLook),
    (.method, "_hasMainAppearance", .osdLook),
    (.method, "_cornerMask", .osdLook),
    (.symbol, "CGSMainConnectionID", .osdLook),
    (.symbol, "CGSSetWindowBackgroundBlurRadius", .osdLook),
    (.symbol, "CoreDisplay_Display_GetPresetCount", .presetSwitch),
    (.symbol, "CoreDisplay_Display_GetActivePresetIndex", .presetSwitch),
    (.symbol, "CoreDisplay_Display_CopyPreset", .presetSwitch),
    (.symbol, "CoreDisplay_Display_SetActivePresetIndex", .presetSwitch),
    (.coreBrightnessKey, "Display.EDRState.AvailableHeadroom", .presetSwitch),
]

/// 항목 번호(1부터). 지시서의 표와 같은 번호다.
private func result(_ report: DiagnosticsReport, _ number: Int) -> DiagnosticResult {
    report.items[number - 1].result
}

private let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

/// 모두 있는 가짜. 테스트가 필요한 곳만 바꿔 쓴다.
@MainActor
private func fakeProbes(date: Date = fixedDate) -> DiagnosticsProbes {
    DiagnosticsProbes(
        osVersion: { "27.2.1" },
        osBuild: { "26B131" },
        model: { "MacBookPro18,1" },
        now: { date },
        displayServicesLoaded: { true },
        displayServicesHasSymbol: { _ in true },
        hasBuiltInDisplay: { true },
        callGetBrightness: { (0, 0.8125) },
        callCanChangeBrightness: { true },
        coreDisplayLoaded: { true },
        coreDisplayHasSymbol: { _ in true },
        callGetPresetCount: { 51 },
        callGetActivePresetIndex: { 1 },
        panelMethodEncoding: { $0 == "_cornerMask" ? "@16@0:8" : "B16@0:8" },
        hasGlobalSymbol: { _ in true },
        openFramebuffer: { .success(FakeFramebuffer(level: 600, cap: 1600)) },
        readCoreBrightness: {
            .success(CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false, availableHeadroom: 7.09))
        }
    )
}

@Suite("진단: 가짜 probes")
@MainActor
struct PrivateAPIDiagnosticsFakeTests {
    // 1
    @Test("모두 있음: 결론 allPresent, 22개 모두 ok, 순서는 표와 같다")
    func allPresent() async {
        let report = await PrivateAPIDiagnostics.run(probes: fakeProbes())
        #expect(report.conclusion == .allPresent)
        #expect(report.items.count == 22)
        #expect(report.items.allSatisfy { $0.result.isOK })
        #expect(report.items.map(\.name) == expectedItems.map(\.name))
        #expect(report.items.map(\.kind) == expectedItems.map(\.kind))
        #expect(report.items.map(\.impact) == expectedItems.map(\.impact))
        #expect(report.osVersion == "27.2.1 (26B131)")
        #expect(report.osBuild == "26B131")
        #expect(report.model == "MacBookPro18,1")
        #expect(report.date == fixedDate)
    }

    @Test("ok의 덧붙임: 슬라이더·nit·키 값")
    func okDetails() async {
        let report = await PrivateAPIDiagnostics.run(probes: fakeProbes())
        #expect(result(report, 1) == .ok(detail: "슬라이더 0.8125"))
        #expect(result(report, 4) == .ok(detail: "600.00nit"))
        #expect(result(report, 5) == .ok(detail: "1600.00nit"))
        #expect(result(report, 6) == .ok(detail: "1600"))
        #expect(result(report, 8) == .ok(detail: "1.2"))
        #expect(result(report, 9) == .ok(detail: "1.2"))
        #expect(result(report, 10) == .ok(detail: "끔"))
        #expect(result(report, 2) == .ok(detail: nil))
        #expect(result(report, 18) == .ok(detail: "51칸"))
        #expect(result(report, 19) == .ok(detail: "1번"))
        #expect(result(report, 20) == .ok(detail: nil))
        #expect(result(report, 22) == .ok(detail: "7.09"))
    }

    // 2
    @Test("SetBrightness 없음: 2번 missing, 결론 boostMissing")
    func setMissing() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.setSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 2) == .missing)
        #expect(report.items.filter { !$0.result.isOK }.count == 1)
        #expect(report.conclusion == .boostMissing)
    }

    // 3
    @Test("Smooth만 없음: 결론 boostOKButMissing([smoothnessHDRAuto])")
    func smoothMissing() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.smoothSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 7) == .missing)
        #expect(report.conclusion == .boostOKButMissing([.smoothnessHDRAuto]))
    }

    // 4
    @Test("_cornerMask 인코딩이 다름: mismatch, 결론 boostOKButMissing([osdLook])")
    func cornerMaskMismatch() async {
        var probes = fakeProbes()
        probes.panelMethodEncoding = { $0 == "_cornerMask" ? "v16@0:8" : "B16@0:8" }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 15) == .mismatch(expected: "@16@0:8", actual: "v16@0:8"))
        #expect(report.conclusion == .boostOKButMissing([.osdLook]))
    }

    @Test("메서드가 없으면 missing, 인코딩이 B16@0:8이 아니면 mismatch")
    func methodMissingOrMismatch() async {
        var probes = fakeProbes()
        probes.panelMethodEncoding = { name in
            switch name {
            case "_hasActiveAppearance": nil
            case "_hasKeyAppearance": "v16@0:8"
            case "_cornerMask": "@16@0:8"
            default: "B16@0:8"
            }
        }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 11) == .missing)
        #expect(result(report, 13) == .mismatch(expected: "B16@0:8", actual: "v16@0:8"))
        #expect(result(report, 12).isOK)
    }

    @Test("부스트가 아니면서 영향이 둘: 영향 선언 순서대로, 중복 없음")
    func conclusionOrderAndDuplicates() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.smoothSymbol }
        probes.hasGlobalSymbol = { _ in false }   // OSD 모양 항목 둘이 함께 빠진다
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.conclusion == .boostOKButMissing([.smoothnessHDRAuto, .osdLook]))
    }

    @Test("부스트와 다른 영향이 함께 없으면 boostMissing이 이긴다")
    func boostWinsOverOthers() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { _ in false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.conclusion == .boostMissing)
    }

    // #104: 프리셋 전환 영향
    @Test("SetActivePresetIndex만 없음: 21번 missing, 결론 boostOKButMissing([presetSwitch])")
    func presetSetterMissing() async {
        var probes = fakeProbes()
        probes.coreDisplayHasSymbol = { $0 != CoreDisplayPresetAccess.setSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 21) == .missing)
        #expect(report.items.filter { !$0.result.isOK }.count == 1)
        #expect(report.conclusion == .boostOKButMissing([.presetSwitch]))
        #expect(!report.suggestsOSChange)
    }

    @Test("AvailableHeadroom만 없음: 22번 missing, 영향은 presetSwitch, 결론 boostOKButMissing([presetSwitch]) (#104 N2)")
    func availableHeadroomMissing() async {
        var probes = fakeProbes()
        probes.readCoreBrightness = {
            .success(CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false))
        }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 22) == .missing)
        #expect(report.items[21].impact == .presetSwitch)
        #expect(report.items.filter { !$0.result.isOK }.count == 1)
        #expect(report.conclusion == .boostOKButMissing([.presetSwitch]))
        #expect(!report.suggestsOSChange)
    }

    @Test("프리셋 영향과 OSD 영향이 함께 없으면 영향 선언 순서(osdLook, presetSwitch)대로")
    func presetSwitchConclusionOrder() async {
        var probes = fakeProbes()
        probes.coreDisplayHasSymbol = { _ in false }
        probes.hasGlobalSymbol = { _ in false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect((18...21).allSatisfy { result(report, $0) == .missing })
        #expect(report.conclusion == .boostOKButMissing([.osdLook, .presetSwitch]))
        #expect(report.text.contains("결론: 부스트는 되지만 없음: OSD 모양, 프리셋 전환"))
    }

    @Test("부스트 항목과 프리셋 항목이 함께 없으면 boostMissing이 이긴다")
    func boostWinsOverPresetSwitch() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.setSymbol }
        probes.coreDisplayHasSymbol = { _ in false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.conclusion == .boostMissing)
    }

    @Test("CoreDisplay 프레임워크 없음: 18–21이 failed, 다른 항목(22 포함)은 그대로, 메뉴 경고(suggestsOSChange)는 false")
    func noCoreDisplay() async {
        var probes = fakeProbes()
        probes.coreDisplayLoaded = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        for number in 18...21 {
            #expect(result(report, number) == .failed("프레임워크 없음"))
        }
        for number in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 22] {
            #expect(result(report, number).isOK)
        }
        #expect(report.conclusion == .boostOKButMissing([.presetSwitch]))
        #expect(!report.suggestsOSChange)
    }

    @Test("내장 디스플레이 없음: 프리셋 읽기 둘은 failed, 이름만 보는 셋은 그대로")
    func presetNoBuiltInDisplay() async {
        var probes = fakeProbes()
        probes.hasBuiltInDisplay = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 18) == .failed("내장 디스플레이 없음"))
        #expect(result(report, 19) == .failed("내장 디스플레이 없음"))
        for number in 20...21 {
            #expect(result(report, number).isOK)
        }
    }

    @Test("이름이 없으면 내장 디스플레이가 없어도 missing이 먼저, 호출이 실패하면 failed")
    func presetMissingBeatsNoDisplayAndCallFailure() async {
        var probes = fakeProbes()
        probes.hasBuiltInDisplay = { false }
        probes.coreDisplayHasSymbol = { $0 != CoreDisplayPresetAccess.countSymbol }
        #expect(result(await PrivateAPIDiagnostics.run(probes: probes), 18) == .missing)

        var failing = fakeProbes()
        failing.callGetPresetCount = { nil }
        failing.callGetActivePresetIndex = { nil }
        let report = await PrivateAPIDiagnostics.run(probes: failing)
        #expect(result(report, 18) == .failed("호출하지 못함"))
        #expect(result(report, 19) == .failed("호출하지 못함"))
    }

    @Test("지금 프리셋 번호가 음수면 ok(없음)")
    func presetActiveNegative() async {
        var probes = fakeProbes()
        probes.callGetActivePresetIndex = { -1 }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 19) == .ok(detail: "없음"))
    }

    // 5
    @Test("프레임워크 없음: 1·2·3·7이 failed, 다른 항목은 그대로")
    func noFramework() async {
        var probes = fakeProbes()
        probes.displayServicesLoaded = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        for number in [1, 2, 3, 7] {
            #expect(result(report, number) == .failed("프레임워크 없음"))
        }
        for number in [4, 5, 6, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22] {
            #expect(result(report, number).isOK)
        }
        #expect(report.conclusion == .boostMissing)
    }

    // 6
    @Test("CoreBrightness 읽기 실패: 6·8·9·10·22가 failed, 다른 항목은 그대로")
    func coreBrightnessFails() async {
        var probes = fakeProbes()
        probes.readCoreBrightness = { .failure(.toolFailed("실행할 수 없음")) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        for number in [6, 8, 9, 10, 22] {
            #expect(result(report, number) == .failed("실행할 수 없음"))
        }
        for number in [1, 2, 3, 4, 5, 7, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21] {
            #expect(result(report, number).isOK)
        }
    }

    @Test("CoreBrightness 출력 형식 오류도 failed(이유)")
    func coreBrightnessUnexpectedFormat() async {
        var probes = fakeProbes()
        probes.readCoreBrightness = { .failure(.unexpectedFormat("plist가 아님")) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 6) == .failed("plist가 아님"))
    }

    // 7
    @Test("DisplayBrightnessCap만 nil: 6번만 missing")
    func capNil() async {
        var probes = fakeProbes()
        probes.readCoreBrightness = {
            .success(CoreBrightnessStatus(displayBrightnessCap: nil, headroom: 1.2, requestedHeadroom: 1.2, autoBrightnessEnabled: false, availableHeadroom: 7.09))
        }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 6) == .missing)
        #expect(report.items.filter { !$0.result.isOK }.count == 1)
        #expect(report.conclusion == .boostMissing)
    }

    // 추가: D7 나머지 실패 규칙
    @Test("내장 디스플레이 없음: Get·CanChange는 failed, 이름만 보는 항목은 그대로")
    func noBuiltInDisplay() async {
        var probes = fakeProbes()
        probes.hasBuiltInDisplay = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 1) == .failed("내장 디스플레이 없음"))
        #expect(result(report, 3) == .failed("내장 디스플레이 없음"))
        #expect(result(report, 2).isOK)
        #expect(result(report, 7).isOK)
    }

    @Test("이름이 없으면 내장 디스플레이가 없어도 missing이 먼저다")
    func missingBeatsNoDisplay() async {
        var probes = fakeProbes()
        probes.hasBuiltInDisplay = { false }
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.getSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 1) == .missing)
    }

    @Test("Get이 0이 아닌 값을 돌려주면 failed(반환값 N)")
    func getStatusNonZero() async {
        var probes = fakeProbes()
        probes.callGetBrightness = { (1000, 0) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 1) == .failed("반환값 1000"))
    }

    @Test("CanChange가 false면 mismatch(expected: true, actual: false)")
    func canChangeFalse() async {
        var probes = fakeProbes()
        probes.callCanChangeBrightness = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 3) == .mismatch(expected: "true", actual: "false"))
    }

    // R1: 메뉴 경고 규칙 (suggestsOSChange)
    @Test("suggestsOSChange: 모두 있으면 false")
    func suggestsOSChangeAllPresent() async {
        let report = await PrivateAPIDiagnostics.run(probes: fakeProbes())
        #expect(!report.suggestsOSChange)
    }

    @Test("suggestsOSChange: SetBrightness 없음(missing)이면 true")
    func suggestsOSChangeMissing() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.setSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.suggestsOSChange)
    }

    @Test("suggestsOSChange: CanChange가 false(mismatch)면 true")
    func suggestsOSChangeMismatch() async {
        var probes = fakeProbes()
        probes.callCanChangeBrightness = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.suggestsOSChange)
    }

    @Test("suggestsOSChange: 프레임워크 없음이면 true")
    func suggestsOSChangeNoFramework() async {
        var probes = fakeProbes()
        probes.displayServicesLoaded = { false }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.suggestsOSChange)
    }

    @Test("suggestsOSChange: 덮개를 닫은 상황(내장 디스플레이·AppleCLCD2·CoreBrightness 실패)은 결론이 boostMissing이어도 false")
    func suggestsOSChangeLidClosed() async {
        var probes = fakeProbes()
        probes.hasBuiltInDisplay = { false }
        probes.openFramebuffer = { .failure(.serviceNotFound) }
        probes.readCoreBrightness = { .failure(.toolFailed("내장 디스플레이 항목 없음")) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        for number in [1, 3, 4, 5, 6] {
            if case .failed = result(report, number) {} else { Issue.record("\(number)번이 failed가 아님") }
        }
        #expect(report.conclusion == .boostMissing)
        #expect(!report.suggestsOSChange)
    }

    @Test("suggestsOSChange: CoreBrightness만 실패하면 false")
    func suggestsOSChangeCoreBrightnessOnly() async {
        var probes = fakeProbes()
        probes.readCoreBrightness = { .failure(.toolFailed("실행할 수 없음")) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.conclusion == .boostMissing)
        #expect(!report.suggestsOSChange)
    }

    @Test("suggestsOSChange: Smooth만 없으면(부스트 아님) false")
    func suggestsOSChangeSmoothOnly() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.smoothSymbol }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(!report.suggestsOSChange)
    }

    @Test("AppleCLCD2 없음: 4·5가 failed")
    func noFramebufferService() async {
        var probes = fakeProbes()
        probes.openFramebuffer = { .failure(.serviceNotFound) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 4) == .failed("AppleCLCD2 없음"))
        #expect(result(report, 5) == .failed("AppleCLCD2 없음"))
        #expect(result(report, 6).isOK)
    }

    @Test("프레임버퍼 키 하나만 못 읽으면 그 키만 missing")
    func framebufferKeyUnreadable() async {
        var probes = fakeProbes()
        probes.openFramebuffer = { .success(FakeFramebuffer(level: 600, cap: nil)) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(result(report, 4).isOK)
        #expect(result(report, 5) == .missing)
    }

    @Test("기종·빌드를 못 읽어도 보고서는 나온다")
    func osAndModelUnknown() async {
        var probes = fakeProbes()
        probes.osBuild = { nil }
        probes.model = { nil }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        #expect(report.osVersion == "27.2.1")
        #expect(report.osBuild == "unknown")
        #expect(report.model == nil)
        #expect(report.text.split(separator: "\n")[1] == "macOS 27.2.1 · 기종 모름")
    }

    // 8
    @Test("text: 시각 줄, macOS·기종 줄, 결론 줄, 항목 22줄이 표 순서")
    func textShape() async {
        let report = await PrivateAPIDiagnostics.run(probes: fakeProbes())
        let lines = report.text.components(separatedBy: "\n")
        #expect(lines.count == 25)
        #expect(lines[0].hasPrefix("AlwaysBrightDisplay 진단 20"))
        #expect(lines[1] == "macOS 27.2.1 (26B131) · MacBookPro18,1")
        #expect(lines[2] == "결론: 모두 있음")
        #expect(lines[3] == "[부스트] 심볼 DisplayServicesGetBrightness: 있음 (슬라이더 0.8125)")
        #expect(lines[4] == "[부스트] 심볼 DisplayServicesSetBrightness: 있음")
        #expect(lines[8] == "[부스트] CoreBrightness 키 Display.DisplayBrightnessCap: 있음 (1600)")
        #expect(lines[12] == "[부드러움·HDR·자동 밝기] CoreBrightness 키 AutoBrightness.CBAutoBrightnessEnabled: 있음 (끔)")
        #expect(lines[13] == "[OSD 모양] 메서드 _hasActiveAppearance: 있음")
        #expect(lines[18] == "[OSD 모양] 심볼 CGSMainConnectionID: 있음")
        #expect(lines[19] == "[OSD 모양] 심볼 CGSSetWindowBackgroundBlurRadius: 있음")
        #expect(lines[20] == "[프리셋 전환] 심볼 CoreDisplay_Display_GetPresetCount: 있음 (51칸)")
        #expect(lines[21] == "[프리셋 전환] 심볼 CoreDisplay_Display_GetActivePresetIndex: 있음 (1번)")
        #expect(lines[23] == "[프리셋 전환] 심볼 CoreDisplay_Display_SetActivePresetIndex: 있음")
        #expect(lines[24] == "[프리셋 전환] CoreBrightness 키 Display.EDRState.AvailableHeadroom: 있음 (7.09)")
        // 항목 줄의 이름 순서가 표와 같다
        for (index, expected) in expectedItems.enumerated() {
            #expect(lines[3 + index].contains(" \(expected.name):"))
        }
    }

    @Test("text: 같은 입력이면 같은 글, 시각 줄만 다르다")
    func textIsStable() async {
        let first = await PrivateAPIDiagnostics.run(probes: fakeProbes(date: fixedDate))
        let second = await PrivateAPIDiagnostics.run(probes: fakeProbes(date: fixedDate.addingTimeInterval(3600)))
        let again = await PrivateAPIDiagnostics.run(probes: fakeProbes(date: fixedDate))
        #expect(first.text == again.text)
        #expect(first.text != second.text)
        #expect(first.text.components(separatedBy: "\n").dropFirst() == second.text.components(separatedBy: "\n").dropFirst())
    }

    @Test("text: 결과 문구 네 가지와 결론 문구 둘")
    func textPhrases() async {
        var probes = fakeProbes()
        probes.displayServicesHasSymbol = { $0 != DisplayServicesSlider.setSymbol }
        probes.callCanChangeBrightness = { false }
        probes.readCoreBrightness = { .failure(.toolFailed("실행할 수 없음")) }
        let report = await PrivateAPIDiagnostics.run(probes: probes)
        let text = report.text
        #expect(text.contains("결론: 부스트에 필요한 것이 없음"))
        #expect(text.contains("DisplayServicesSetBrightness: 없음"))
        #expect(text.contains("DisplayServicesCanChangeBrightness: 다름 (기대 true, 실제 false)"))
        #expect(text.contains("Display.DisplayBrightnessCap: 실패 (실행할 수 없음)"))

        var other = fakeProbes()
        other.displayServicesHasSymbol = { $0 != DisplayServicesSlider.smoothSymbol }
        other.hasGlobalSymbol = { _ in false }
        let otherText = await PrivateAPIDiagnostics.run(probes: other).text
        #expect(otherText.contains("결론: 부스트는 되지만 없음: 부드러움·HDR·자동 밝기, OSD 모양"))
    }

    // 9
    @Test("진단이 쓰는 이름이 앱 코드의 상수와 같다")
    func namesComeFromCode() async throws {
        let report = await PrivateAPIDiagnostics.run(probes: fakeProbes())
        let names = report.items.map(\.name)

        // DisplayServices: 앱이 `dlsym`에 넘기는 상수
        #expect(names[0] == DisplayServicesSlider.getSymbol)
        #expect(names[1] == DisplayServicesSlider.setSymbol)
        #expect(names[2] == DisplayServicesSlider.canChangeSymbol)
        #expect(names[6] == DisplayServicesSlider.smoothSymbol)
        // 프레임버퍼 키: 앱이 읽고 쓰는 열거형
        #expect(names[3] == FramebufferKey.level.rawValue)
        #expect(names[4] == FramebufferKey.cap.rawValue)
        // NSPanel 메서드: `LiquidGlassPanel`이 덮어쓰는 메서드의 `#selector` 이름
        #expect(names[10] == NSStringFromSelector(#selector(LiquidGlassPanel._hasActiveAppearance)))
        #expect(names[11] == NSStringFromSelector(#selector(LiquidGlassPanel._hasActiveAppearanceIgnoringKeyFocus)))
        #expect(names[12] == NSStringFromSelector(#selector(LiquidGlassPanel._hasKeyAppearance)))
        #expect(names[13] == NSStringFromSelector(#selector(LiquidGlassPanel._hasMainAppearance)))
        #expect(names[14] == NSStringFromSelector(#selector(LiquidGlassPanel._cornerMask)))
        // CGS: `WindowBlur`가 `dlsym`에 넘기는 상수
        #expect(names[15] == WindowBlur.mainConnectionName)
        #expect(names[16] == WindowBlur.setBlurRadiusName)
        // CoreDisplay 프리셋: `CoreDisplayPresetAccess`가 `dlsym`에 넘기는 상수
        #expect(names[17] == CoreDisplayPresetAccess.countSymbol)
        #expect(names[18] == CoreDisplayPresetAccess.activeIndexSymbol)
        #expect(names[19] == CoreDisplayPresetAccess.copySymbol)
        #expect(names[20] == CoreDisplayPresetAccess.setSymbol)
        // CoreBrightness 키(22번): `StatusInfo`가 읽는 경로 상수
        #expect(names[21] == StatusInfoKey.name(StatusInfoKey.availableHeadroom))
        // 상수 값 자체도 알려진 이름과 같다. 누가 상수를 바꾸면 여기서 알아챈다.
        #expect(names == expectedItems.map(\.name))
    }

    @Test("CoreBrightness 키 상수가 실제 해석(StatusInfo)이 읽는 경로와 같다")
    func statusInfoKeysDriveParsing() throws {
        // 상수 경로대로 중첩한 plist를 만들어 `StatusInfo.status`로 읽으면 다섯 값이 모두 나와야 한다.
        func nested(_ path: [String], _ value: Any) -> [String: Any] {
            path.reversed().reduce(into: [String: Any]()) { partial, key in
                partial = [key: partial.isEmpty ? value : partial]
            }
        }
        func merge(_ a: [String: Any], _ b: [String: Any]) -> [String: Any] {
            a.merging(b) { left, right in
                guard let l = left as? [String: Any], let r = right as? [String: Any] else { return right }
                return merge(l, r)
            }
        }
        let display = [
            nested(StatusInfoKey.displayBrightnessCap, 1600.0),
            nested(StatusInfoKey.headroom, 1.5),
            nested(StatusInfoKey.requestedHeadroom, 16.0),
            nested(StatusInfoKey.autoBrightnessEnabled, true),
            nested(StatusInfoKey.availableHeadroom, 7.09),
        ].reduce([:], merge)
        let root: [String: Any] = [
            "CBDisplayInfo": [["UUID": "BUILTIN", "builtIn": true]],
            "CBDisplays": ["BUILTIN": display],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        let status = try StatusInfo.status(from: data)
        #expect(status == CoreBrightnessStatus(displayBrightnessCap: 1600, headroom: 1.5, requestedHeadroom: 16, autoBrightnessEnabled: true, availableHeadroom: 7.09))

        #expect(StatusInfoKey.name(StatusInfoKey.displayBrightnessCap) == "Display.DisplayBrightnessCap")
        #expect(StatusInfoKey.name(StatusInfoKey.headroom) == "Display.EDRState.Headroom")
        #expect(StatusInfoKey.name(StatusInfoKey.requestedHeadroom) == "Display.EDRState.RequestedHeadroom")
        #expect(StatusInfoKey.name(StatusInfoKey.autoBrightnessEnabled) == "AutoBrightness.CBAutoBrightnessEnabled")
        #expect(StatusInfoKey.name(StatusInfoKey.availableHeadroom) == "Display.EDRState.AvailableHeadroom")
    }
}

// MARK: - 실제 Mac (D8)

/// 이 Mac에서 이름을 정말 찾는다. 읽기만 하고 화면을 바꾸지 않는다.
/// macOS 업데이트 뒤에 여기서 실패하면 앱 고장이 아니라 NFR-5 점검 신호다(docs/os-update-check.md).
@Suite("진단: 이 Mac")
@MainActor
struct PrivateAPIDiagnosticsLiveTests {
    private func notOK(_ report: DiagnosticsReport, numbers: [Int]) -> [String] {
        numbers.compactMap { number in
            let item = report.items[number - 1]
            return item.result.isOK ? nil : "\(item.name) → \(item.result)"
        }
    }

    // 10
    @Test("이름 15개(심볼 10, 메서드 5)가 모두 ok")
    func namesExist() async {
        let report = await PrivateAPIDiagnostics.run()
        // 심볼: Get(1) Set(2) CanChange(3) Smooth(7) CGS(16, 17) CoreDisplay 프리셋(18–21). 메서드: 11–15
        var numbers = [1, 2, 3, 7, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21]
        var allowedWithoutDisplay: [String] = []
        if builtInDisplayID() == nil {
            // 덮개를 닫아 내장 디스플레이가 꺼져 있으면 Get·CanChange는 이름이 있어도 호출하지 않는다.
            numbers.removeAll { $0 == 1 || $0 == 3 || $0 == 18 || $0 == 19 }
            allowedWithoutDisplay = [
                "DisplayServicesGetBrightness", "DisplayServicesCanChangeBrightness",
                CoreDisplayPresetAccess.countSymbol, CoreDisplayPresetAccess.activeIndexSymbol,
            ]
            #expect(result(report, 1) == .failed("내장 디스플레이 없음") || result(report, 1).isOK)
        }
        let bad = notOK(report, numbers: numbers)
        #expect(bad.isEmpty, "macOS \(report.osVersion)에서 ok가 아닌 이름: \(bad) (호출을 건너뛴 이름: \(allowedWithoutDisplay))")
    }

    // 11
    @Test("키 7개(프레임버퍼 2, CoreBrightness 5)가 모두 ok", .enabled(if: builtInDisplayID() != nil))
    func keysReadable() async {
        let report = await PrivateAPIDiagnostics.run()
        let bad = notOK(report, numbers: [4, 5, 6, 8, 9, 10, 22])
        #expect(bad.isEmpty, "macOS \(report.osVersion)에서 ok가 아닌 키: \(bad)")
    }

    @Test("22개를 표 순서대로 돌려주고, 이 Mac의 빌드와 기종이 들어 있다")
    func reportShape() async {
        let report = await PrivateAPIDiagnostics.run()
        #expect(report.items.map(\.name) == expectedItems.map(\.name))
        #expect(!report.osBuild.isEmpty && report.osBuild != "unknown")
        #expect(report.osVersion.hasSuffix("(\(report.osBuild))"))
        #expect(report.model == hardwareModelIdentifier())
    }
}
