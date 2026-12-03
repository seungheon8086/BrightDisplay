import BoostEngines
import Foundation
import Testing
@testable import AppIntegration
@testable import SystemBridge

// 다른 XDR 맥 허용 PR 2 (2/2): 실험적 기종 표시, 문제 알리기 주소, 진단 글의 앱 상태 4줄.
// `DiagnosticsReport`를 만들려고 SystemBridge를 `@testable`로 가져온다.

// MARK: - 기종 지원 표시

@Suite("기종 지원과 문제 알리기")
@MainActor
struct ModelSupportTests {
    @Test("probe가 끝나기 전에는 modelSupport가 nil이고, 사용 가능이라고 한 뒤에 엔진 값이 들어온다")
    func modelSupportAfterProbe() async {
        let h = Harness(modelSupport: .experimental, modelIdentifier: "Mac17,6")
        #expect(h.controller.modelSupport == nil)
        #expect(h.controller.modelIdentifier == "Mac17,6")  // 식별자는 probe 전에도 읽는다
        await h.start()
        #expect(h.controller.modelSupport == .experimental)
    }

    @Test("확인된 기종이면 .supported다(메뉴는 실험적일 때만 줄을 보인다)")
    func supportedModel() async {
        let h = Harness(modelSupport: .supported, modelIdentifier: "MacBookPro18,1")
        await h.start()
        #expect(h.controller.modelSupport == .supported)
    }

    @Test("엔진을 새로 만들면 새 probe가 끝날 때까지 nil이다")
    func resetOnRebuild() async {
        let h = Harness(modelSupport: .experimental, modelIdentifier: "Mac17,6")
        await h.start()
        h.controller.setFollowsSystemAutoBrightness(true)
        #expect(h.controller.modelSupport == nil)
        await h.settle()
        #expect(h.controller.modelSupport == .experimental)
    }

    @Test("엔진이 쓸 수 없으면 modelSupport는 nil이다")
    func unavailableEngineHasNoSupport() async {
        let h = Harness(availability: .unavailable(.unsupportedModel("Mac99,1")), modelIdentifier: "Mac99,1")
        await h.start()
        #expect(h.controller.modelSupport == nil)
        #expect(h.controller.modelIdentifier == "Mac99,1")
    }

    // 8. 메뉴 URL

    @Test("문제 알리기 주소: 저장소 주소, 양식 이름, 세 필드가 퍼센트 인코딩되어 들어간다")
    func problemReportURL() throws {
        let url = try #require(ProblemReport.url(model: "Mac17,6", macOS: "27.2.1 (26B131)", n100: "500 (프리셋)"))
        #expect(url.absoluteString == "https://github.com/seungheon8086/AlwaysBrightDisplay/issues/new?template=model-report.yml&model=Mac17%2C6&macos=27.2.1%20%2826B131%29&n100=500%20%28%ED%94%84%EB%A6%AC%EC%85%8B%29")
        // 되돌려 읽으면 처음 글이다
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "model" }?.value == "Mac17,6")
        #expect(items.first { $0.name == "macos" }?.value == "27.2.1 (26B131)")
        #expect(items.first { $0.name == "n100" }?.value == "500 (프리셋)")
        #expect(items.first { $0.name == "template" }?.value == "model-report.yml")
    }

    @Test("식별자가 nil이면 model은 빈 값이다")
    func problemReportURLWithoutModel() throws {
        let url = try #require(ProblemReport.url(model: nil, macOS: "27.2.1", n100: "500"))
        #expect(url.absoluteString.contains("&model=&macos=27.2.1&n100=500"))
    }

    @Test("값 안의 & = + # ? 는 주소의 구분자와 섞이지 않는다")
    func problemReportURLEscapesDelimiters() throws {
        let url = try #require(ProblemReport.url(model: "a&b=c+d#e?f", macOS: "x", n100: "y"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["template", "model", "macos", "n100"])
        #expect(items.first { $0.name == "model" }?.value == "a&b=c+d#e?f")
    }

    @Test("컨트롤러의 문제 알리기 주소는 지금 기종과 N100(값과 출처)을 담는다")
    func controllerProblemReportURL() throws {
        let h = Harness(presetBasis: .preset(500), modelIdentifier: "Mac17,6")
        let url = try #require(h.controller.problemReportURL())
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "model" }?.value == "Mac17,6")
        #expect(items.first { $0.name == "n100" }?.value == "500 (프리셋)")
        #expect(items.first { $0.name == "macos" }?.value == MacOSVersionText.current())
    }

    @Test("macOS 버전 글은 `27.2.1 (26B131)` 모양이다")
    func macOSVersionTextShape() {
        let text = MacOSVersionText.current()
        #expect(text.range(of: #"^\d+\.\d+\.\d+( \([0-9A-Za-z]+\))?$"#, options: .regularExpression) != nil, "\(text)")
    }
}

// MARK: - 7. 진단 글

private let xdr = PresetSummary(name: "Apple XDR Display (P3-1600 nits)", maxSDRNits: 500, maxHDRNits: 1600)
private let sdr = PresetSummary(name: "Apple Display (P3-500 nits)", maxSDRNits: 500, maxHDRNits: 500)
private let hdrVideo = PresetSummary(name: "HDR Video (P3-ST 2084)", maxSDRNits: 100, maxHDRNits: 1000)
private let fullSituation = PresetSituation.read(active: xdr, pairXDR: xdr, pairSDR: sdr, all: [xdr, sdr, hdrVideo])

private func makeReport(model: String? = "Mac17,6") -> DiagnosticsReport {
    DiagnosticsReport(
        osVersion: "27.2.1 (26B131)", osBuild: "26B131", model: model,
        date: Date(timeIntervalSince1970: 1_800_000_000),
        items: [DiagnosticItem(kind: .symbol, name: "Name0", impact: .boost, result: .ok(detail: nil))]
    )
}

@Suite("진단 글의 앱 상태 4줄")
@MainActor
struct AppStateReportTests {
    private func state(
        model: String? = "Mac17,6",
        engine: EngineStatus = .ready,
        presets: PresetSituation = fullSituation,
        n100: N100Resolution = N100Resolution(basis: .preset(500), overrideNits: nil)
    ) -> AppStateReport {
        AppStateReport(modelIdentifier: model, engineStatus: engine, presets: presets, n100: n100)
    }

    @Test("4줄이고 순서는 기종, 엔진, 프리셋, N100이다")
    func fourLinesInOrder() {
        let lines = state().lines
        #expect(lines.count == 4)
        #expect(lines[0].hasPrefix("기종: "))
        #expect(lines[1].hasPrefix("엔진: "))
        #expect(lines[2].hasPrefix("프리셋: "))
        #expect(lines[3].hasPrefix("N100: "))
    }

    @Test("기종 줄: 실험적 / 확인됨 / 목록 밖 / 기종 모름", arguments: [
        ("Mac17,6", "기종: Mac17,6 (실험적)"),
        ("MacBookPro18,3", "기종: MacBookPro18,3 (실험적)"),
        ("MacBookPro18,1", "기종: MacBookPro18,1 (확인됨)"),
        ("Mac14,7", "기종: Mac14,7 (목록 밖)"),
        ("Mac99,1", "기종: Mac99,1 (목록 밖)"),
    ])
    func modelLine(model: String, expected: String) {
        #expect(state(model: model).lines[0] == expected)
    }

    @Test("기종을 못 읽으면 `기종 모름`이다")
    func modelUnknown() {
        #expect(state(model: nil).lines[0] == "기종 모름")
    }

    @Test("엔진 줄: 사용 가능 / 확인 중 / 사용 불가(케이스와 값)")
    func engineLine() {
        #expect(state(engine: .ready).lines[1] == "엔진: 사용 가능")
        #expect(state(engine: .boosting).lines[1] == "엔진: 사용 가능")
        #expect(state(engine: .yieldedToHDR).lines[1] == "엔진: 사용 가능")
        #expect(state(engine: .checking).lines[1] == "엔진: 확인 중")
        #expect(state(engine: .unavailable(.noBoostRange(1000))).lines[1] == "엔진: 사용 불가 (noBoostRange(1000.0))")
        #expect(state(engine: .unavailable(.unsupportedModel("Mac99,1"))).lines[1] == "엔진: 사용 불가 (unsupportedModel(\"Mac99,1\"))")
        #expect(state(engine: .unavailable(.capUnreadable)).lines[1] == "엔진: 사용 불가 (capUnreadable)")
    }

    @Test("프리셋 줄: 고른 것, 짝, 유효 프리셋 전체")
    func presetLine() {
        #expect(state().lines[2] == "프리셋: 고른 것 Apple XDR Display (P3-1600 nits) (SDR 500/HDR 1600) · 짝 Apple XDR Display (P3-1600 nits) / Apple Display (P3-500 nits) · 유효 3개: Apple XDR Display (P3-1600 nits)(500/1600), Apple Display (P3-500 nits)(500/500), HDR Video (P3-ST 2084)(100/1000)")
    }

    @Test("프리셋 줄: 짝을 못 찾았으면 `짝 못 찾음`, 고른 것을 모르면 `모름`, 값이 없으면 `-`")
    func presetLineWithoutPair() {
        let noValue = PresetSummary(name: "Custom", maxSDRNits: nil, maxHDRNits: 300)
        let situation = PresetSituation.read(active: nil, pairXDR: nil, pairSDR: nil, all: [noValue])
        #expect(state(presets: situation).lines[2] == "프리셋: 고른 것 모름 · 짝 못 찾음 · 유효 1개: Custom(-/300)")
        let chosen = PresetSituation.read(active: noValue, pairXDR: nil, pairSDR: nil, all: [noValue])
        #expect(state(presets: chosen).lines[2] == "프리셋: 고른 것 Custom (SDR -/HDR 300) · 짝 못 찾음 · 유효 1개: Custom(-/300)")
    }

    @Test("프리셋 줄: 읽지 못하면 이유가 들어간다")
    func presetLineUnreadable() {
        #expect(state(presets: .unreadable("symbolMissing(\"CoreDisplay_Display_CopyPreset\")")).lines[2]
            == "프리셋: 읽지 못함 (symbolMissing(\"CoreDisplay_Display_CopyPreset\"))")
    }

    @Test("N100 줄: 프리셋 / 덮어쓰기 / 기본값(이유) / 사용 불가", arguments: [
        (N100PresetBasis.preset(500), Double?.none, "N100: 500 (프리셋)"),
        (.preset(500), 520, "N100: 520 (덮어쓰기, 프리셋 500)"),
        (.fallback(.keyMissing), nil, "N100: 500 (기본값, 프리셋 키 없음)"),
        (.fallback(.pairNotFound), nil, "N100: 500 (기본값, 프리셋 짝 없음)"),
        (.fallback(.unreadable("x")), nil, "N100: 500 (기본값, 프리셋 읽기 실패)"),
        (.fallback(.pairNotFound), 520, "N100: 520 (덮어쓰기, 프리셋 짝 없음)"),
        (.noBoostRange(1000), nil, "N100: 사용 불가 (프리셋 SDR 1000)"),
        (.noBoostRange(1000), 550, "N100: 550 (덮어쓰기, 프리셋 SDR 1000)"),
        (.preset(600.5), nil, "N100: 600.5 (프리셋)"),
    ])
    func n100Line(basis: N100PresetBasis, override: Double?, expected: String) {
        #expect(state(n100: N100Resolution(basis: basis, overrideNits: override)).lines[3] == expected)
    }

    // DiagnosticsModel

    private func refreshed(_ model: DiagnosticsModel) async {
        model.refresh()
        await model.runningTask?.value
    }

    @Test("복사·저장 글은 report.text 다음에 4줄이 이어진다. 결과가 없으면 nil이다")
    func textAppendsFourLines() async {
        let report = makeReport()
        let appState = state()
        let model = DiagnosticsModel(run: { report }, appState: { appState })
        #expect(model.text() == nil)
        await refreshed(model)
        let text = try? #require(model.text())
        #expect(text == ([report.text] + appState.lines).joined(separator: "\n"))
        #expect(text?.split(separator: "\n").suffix(4).map(String.init) == appState.lines)
    }

    @Test("앱 상태를 넘기지 않으면 글은 report.text 그대로다(기존 동작)")
    func textWithoutAppState() async {
        let report = makeReport()
        let model = DiagnosticsModel(run: { report })
        await refreshed(model)
        #expect(model.text() == report.text)
    }

    @Test("글을 만드는 때의 앱 상태를 쓴다: 확인한 뒤 N100이 바뀌어도 복사하면 새 값이다")
    func textUsesCurrentState() async {
        let report = makeReport()
        var n100 = N100Resolution(basis: .preset(500), overrideNits: nil)
        let model = DiagnosticsModel(run: { report }, appState: { AppStateReport(modelIdentifier: "Mac17,6", engineStatus: .ready, presets: fullSituation, n100: n100) })
        await refreshed(model)
        #expect(model.text()?.hasSuffix("N100: 500 (프리셋)") == true)
        n100 = N100Resolution(basis: .preset(500), overrideNits: 520)
        #expect(model.text()?.hasSuffix("N100: 520 (덮어쓰기, 프리셋 500)") == true)
    }

    @Test("파일 저장도 같은 글을 쓴다")
    func saveWritesSameText() async throws {
        let report = makeReport()
        let directory = FileManager.default.temporaryDirectory.appending(path: "XDRModelsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DiagnosticsModel(run: { report }, appState: { state() }, saveDirectory: directory)
        await refreshed(model)
        let url = try model.saveToFile().get()
        #expect(try String(contentsOf: url, encoding: .utf8) == model.text())
    }

    @Test("프리셋 읽기 실패와 noBoostRange도 글에 그대로 나온다")
    func textWithUnreadablePreset() async {
        let report = makeReport(model: "Mac99,1")
        let appState = state(
            model: "Mac99,1",
            engine: .unavailable(.unsupportedModel("Mac99,1")),
            presets: .unreadable("frameworkUnavailable(\"CoreDisplay\")"),
            n100: N100Resolution(basis: .fallback(.unreadable("x")), overrideNits: nil)
        )
        let model = DiagnosticsModel(run: { report }, appState: { appState })
        await refreshed(model)
        let lines = Array((model.text() ?? "").split(separator: "\n").suffix(4))
        #expect(lines == [
            "기종: Mac99,1 (목록 밖)",
            "엔진: 사용 불가 (unsupportedModel(\"Mac99,1\"))",
            "프리셋: 읽지 못함 (frameworkUnavailable(\"CoreDisplay\"))",
            "N100: 500 (기본값, 프리셋 읽기 실패)",
        ])
    }
}
