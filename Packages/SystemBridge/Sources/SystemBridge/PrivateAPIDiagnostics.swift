import Foundation

// ─────────────────────────────────────────────────────────────────────────────────────────────
// PrivateAPIDiagnostics: 앱이 쓰는 비공개 이름이 이 macOS에 아직 있는지 확인한다 (NFR-5 S1, #101)
//
// 확인하는 것 22개(순서는 `text`와 화면이 같다): 심볼 10, `NSPanel` 메서드 5, 프레임버퍼 키 2, CoreBrightness 키 5.
// 읽기만 한다. 화면 밝기와 프리셋을 바꾸지 않는다: `SetBrightness`·`SetBrightnessSmooth`·CGS 흐림 함수·`SetActivePresetIndex`는 이름만 찾고 부르지 않는다.
// 이름은 앱 코드가 쓰는 상수를 그대로 가져온다. 그래서 앱이 쓰는 이름과 진단이 보는 이름이 어긋나지 않는다.
// 항목마다 따로 끝까지 확인하고, 하나가 실패해도 던지지 않는다(D7).
// ─────────────────────────────────────────────────────────────────────────────────────────────

/// 확인하는 이름의 종류
public enum DiagnosticKind: String, Sendable {
    case symbol
    case method
    case framebufferKey
    case coreBrightnessKey
}

/// 이 이름이 없을 때 무엇이 안 되는가
public enum DiagnosticImpact: String, Sendable, CaseIterable {
    /// 부스트 자체(엔진 D)가 안 된다.
    case boost
    /// 부스트는 되지만 부드러운 전환, HDR 판단, 자동 밝기 확인이 줄어든다.
    case smoothnessHDRAuto
    /// 부스트는 되지만 앱 OSD 모양(Liquid Glass)이 달라진다.
    case osdLook
    /// 부스트는 되지만 프리셋 자동 전환과 XDR 토글이 안 된다. (#104)
    case presetSwitch
}

/// 항목 하나의 확인 결과
public enum DiagnosticResult: Equatable, Sendable {
    /// 있고 쓸 수 있다. `detail`은 읽은 값 같은 덧붙임
    case ok(detail: String?)
    /// 이름이 없다(또는 키는 있는데 값이 없다).
    case missing
    /// 있지만 기대와 다르다(메서드 타입 인코딩, `CanChange`의 반환값).
    case mismatch(expected: String, actual: String)
    /// 확인하려 했지만 못 했다(프레임워크 없음, 호출 실패, 도구 실행 실패).
    case failed(String)

    public var isOK: Bool {
        if case .ok = self { true } else { false }
    }
}

public struct DiagnosticItem: Equatable, Sendable {
    public let kind: DiagnosticKind
    public let name: String
    public let impact: DiagnosticImpact
    public let result: DiagnosticResult
}

/// 한 줄 결론
public enum DiagnosticConclusion: Equatable, Sendable {
    case allPresent
    /// 부스트 영향 항목 중 하나라도 `.ok`가 아니다.
    case boostMissing
    /// 부스트 항목은 모두 `.ok`인데 다른 영향에 `.ok`가 아닌 것이 있다. 영향 선언 순서대로, 중복 없음.
    case boostOKButMissing([DiagnosticImpact])
}

public struct DiagnosticsReport: Equatable, Sendable {
    /// 예: "27.2.1 (26B131)"
    public let osVersion: String
    /// 예: "26B131". 파일 저장 폴더 이름에 쓴다.
    public let osBuild: String
    /// 기종 식별자(`hardwareModelIdentifier()`). 못 읽으면 nil
    public let model: String?
    public let date: Date
    public let items: [DiagnosticItem]

    public var conclusion: DiagnosticConclusion {
        if items.contains(where: { $0.impact == .boost && !$0.result.isOK }) { return .boostMissing }
        let affected = DiagnosticImpact.allCases.filter { impact in
            impact != .boost && items.contains { $0.impact == impact && !$0.result.isOK }
        }
        return affected.isEmpty ? .allPresent : .boostOKButMissing(affected)
    }

    /// 메뉴 경고를 띄울 만큼 macOS가 바뀐 신호인가. 부스트 영향 항목 중 하나라도 아래에 해당하면 true다.
    /// - 이름이 없다(`.missing`) 또는 기대와 다르다(`.mismatch`)
    /// - DisplayServices 프레임워크가 통째로 없다(`.failed`이고 이유가 `DiagnosticsText.noFramework`)
    ///
    /// 그 밖의 `.failed`(내장 디스플레이 없음, `AppleCLCD2` 없음, `corebrightnessdiag` 실패, Get 반환값 오류)는 "확인을 못 했다"일 뿐
    /// OS 변화의 증거가 아니다(덮개를 닫고 외장 모니터로 켠 경우 등). 그래서 false이고, 탭에서만 보인다.
    /// `conclusion`과는 따로 계산한다. 결론은 `.failed`도 `.boostMissing`으로 센다.
    public var suggestsOSChange: Bool {
        items.contains { item in
            guard item.impact == .boost else { return false }
            switch item.result {
            case .ok: return false
            case .missing, .mismatch: return true
            // 공개 케이스를 늘리지 않으려고, 프레임워크가 없는 경우만 이 모듈 안에서 이유 글로 구분한다.
            case .failed(let reason): return reason == DiagnosticsText.noFramework
            }
        }
    }

    /// 사람이 읽는 글. 줄 순서가 늘 같아서 macOS 업데이트 전후를 `diff`로 비교할 수 있다. 클립보드·파일 저장에 쓴다.
    public var text: String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        var lines = [
            "AlwaysBrightDisplay 진단 \(formatter.string(from: date))",
            "macOS \(osVersion) · \(model ?? "기종 모름")",
            "결론: \(conclusion.reportText)",
        ]
        for item in items {
            lines.append("[\(item.impact.reportLabel)] \(item.kind.reportLabel) \(item.name): \(item.result.reportText)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 글 (text)

extension DiagnosticImpact {
    fileprivate var reportLabel: String {
        switch self {
        case .boost: "부스트"
        case .smoothnessHDRAuto: "부드러움·HDR·자동 밝기"
        case .osdLook: "OSD 모양"
        case .presetSwitch: "프리셋 전환"
        }
    }
}

extension DiagnosticKind {
    fileprivate var reportLabel: String {
        switch self {
        case .symbol: "심볼"
        case .method: "메서드"
        case .framebufferKey: "프레임버퍼 키"
        case .coreBrightnessKey: "CoreBrightness 키"
        }
    }
}

extension DiagnosticConclusion {
    fileprivate var reportText: String {
        switch self {
        case .allPresent: "모두 있음"
        case .boostMissing: "부스트에 필요한 것이 없음"
        case .boostOKButMissing(let impacts): "부스트는 되지만 없음: " + impacts.map(\.reportLabel).joined(separator: ", ")
        }
    }
}

extension DiagnosticResult {
    fileprivate var reportText: String {
        switch self {
        case .ok(let detail): detail.map { "있음 (\($0))" } ?? "있음"
        case .missing: "없음"
        case .mismatch(let expected, let actual): "다름 (기대 \(expected), 실제 \(actual))"
        case .failed(let reason): "실패 (\(reason))"
        }
    }
}

// MARK: - 실행

public enum PrivateAPIDiagnostics {
    /// 이 Mac에서 22개를 확인한다. 화면을 바꾸지 않는다. 던지지 않는다.
    /// CoreBrightness 읽기(`corebrightnessdiag` 실행 시간만큼, 이 Mac에서 약 0.1초)는 다른 큐에서 하고, 기다리는 동안 메인 스레드는 막히지 않는다.
    /// `NSPanel` 메서드 확인은 메인 스레드에서 한다.
    @MainActor
    public static func run() async -> DiagnosticsReport {
        await run(probes: .live())
    }

    /// 찾기·읽기를 `probes`로 바꿔 끼울 수 있는 본체. 테스트가 가짜를 넣는다.
    @MainActor
    static func run(probes: DiagnosticsProbes) async -> DiagnosticsReport {
        // 메서드·심볼·키 이름. 모두 앱 코드의 상수에서 가져온다.
        let getName = DisplayServicesSlider.getSymbol
        let setName = DisplayServicesSlider.setSymbol
        let canChangeName = DisplayServicesSlider.canChangeSymbol
        let smoothName = DisplayServicesSlider.smoothSymbol

        // DisplayServices (1, 2, 3, 7)
        let frameworkLoaded = probes.displayServicesLoaded()
        let noFramework = DiagnosticResult.failed(DiagnosticsText.noFramework)
        let noDisplay = DiagnosticResult.failed(DiagnosticsText.noBuiltInDisplay)

        /// 이름만 찾는다. 호출하지 않는다.
        func symbolOnly(_ name: String) -> DiagnosticResult {
            guard frameworkLoaded else { return noFramework }
            return probes.displayServicesHasSymbol(name) ? .ok(detail: nil) : .missing
        }
        /// 이름을 찾고, 내장 디스플레이가 있으면 읽기 함수를 부른다.
        func symbolAndCall(_ name: String, call: () -> DiagnosticResult) -> DiagnosticResult {
            guard frameworkLoaded else { return noFramework }
            guard probes.displayServicesHasSymbol(name) else { return .missing }
            guard probes.hasBuiltInDisplay() else { return noDisplay }
            return call()
        }

        let get = symbolAndCall(getName) {
            let (status, value) = probes.callGetBrightness()
            guard status == 0 else { return .failed("반환값 \(status)") }
            return .ok(detail: "슬라이더 " + String(format: "%.4f", Double(value)))
        }
        let set = symbolOnly(setName)
        let canChange = symbolAndCall(canChangeName) {
            probes.callCanChangeBrightness() ? .ok(detail: nil) : .mismatch(expected: "true", actual: "false")
        }
        let smooth = symbolOnly(smoothName)

        // CoreDisplay 프리셋 (18–21). DisplayServices와 같은 규칙: 이름을 찾고, 읽기 함수는 내장 디스플레이가 있으면 부른다.
        let presetFrameworkLoaded = probes.coreDisplayLoaded()
        func presetSymbolOnly(_ name: String) -> DiagnosticResult {
            guard presetFrameworkLoaded else { return noFramework }
            return probes.coreDisplayHasSymbol(name) ? .ok(detail: nil) : .missing
        }
        func presetSymbolAndCall(_ name: String, call: () -> DiagnosticResult) -> DiagnosticResult {
            guard presetFrameworkLoaded else { return noFramework }
            guard probes.coreDisplayHasSymbol(name) else { return .missing }
            guard probes.hasBuiltInDisplay() else { return noDisplay }
            return call()
        }
        let presetCount = presetSymbolAndCall(CoreDisplayPresetAccess.countSymbol) {
            guard let count = probes.callGetPresetCount() else { return .failed(DiagnosticsText.callFailed) }
            return .ok(detail: "\(count)칸")
        }
        let presetActive = presetSymbolAndCall(CoreDisplayPresetAccess.activeIndexSymbol) {
            guard let index = probes.callGetActivePresetIndex() else { return .failed(DiagnosticsText.callFailed) }
            return .ok(detail: index >= 0 ? "\(index)번" : "없음")
        }

        // 프레임버퍼 (4, 5)
        let framebuffer = probes.openFramebuffer()
        func framebufferResult(_ key: FramebufferKey) -> DiagnosticResult {
            switch framebuffer {
            case .failure(.serviceNotFound):
                return .failed(DiagnosticsText.noFramebuffer)
            case .failure(let error):
                return .failed(String(describing: error))
            case .success(let access):
                do {
                    return .ok(detail: String(format: "%.2fnit", try access.read(key)))
                } catch {
                    if case .unreadable = error { return .missing }
                    return .failed(String(describing: error))
                }
            }
        }

        // CoreBrightness (6, 8, 9, 10, 22). 도구를 한 번 실행한다. 다른 큐에서 읽고 여기서는 기다리기만 한다.
        let coreBrightness = await probes.readCoreBrightness()
        func coreBrightnessResult<Value>(_ value: KeyPath<CoreBrightnessStatus, Value?>, format: (Value) -> String) -> DiagnosticResult {
            switch coreBrightness {
            case .failure(let error):
                switch error {
                case .toolFailed(let reason), .unexpectedFormat(let reason): return .failed(reason)
                }
            case .success(let status):
                return status[keyPath: value].map { .ok(detail: format($0)) } ?? .missing
            }
        }
        func number(_ value: Double) -> String { String(format: "%g", value) }

        // NSPanel 메서드 (11–15)
        func methodResult(_ name: String, expected: String) -> DiagnosticResult {
            guard let actual = probes.panelMethodEncoding(name) else { return .missing }
            return actual == expected ? .ok(detail: nil) : .mismatch(expected: expected, actual: actual)
        }
        func globalSymbolResult(_ name: String) -> DiagnosticResult {
            probes.hasGlobalSymbol(name) ? .ok(detail: nil) : .missing
        }

        func item(_ kind: DiagnosticKind, _ name: String, _ impact: DiagnosticImpact, _ result: DiagnosticResult) -> DiagnosticItem {
            DiagnosticItem(kind: kind, name: name, impact: impact, result: result)
        }

        var items: [DiagnosticItem] = [
            item(.symbol, getName, .boost, get),
            item(.symbol, setName, .boost, set),
            item(.symbol, canChangeName, .boost, canChange),
            item(.framebufferKey, FramebufferKey.level.rawValue, .boost, framebufferResult(.level)),
            item(.framebufferKey, FramebufferKey.cap.rawValue, .boost, framebufferResult(.cap)),
            item(.coreBrightnessKey, StatusInfoKey.name(StatusInfoKey.displayBrightnessCap), .boost,
                 coreBrightnessResult(\.displayBrightnessCap, format: number)),
            item(.symbol, smoothName, .smoothnessHDRAuto, smooth),
            item(.coreBrightnessKey, StatusInfoKey.name(StatusInfoKey.headroom), .smoothnessHDRAuto,
                 coreBrightnessResult(\.headroom, format: number)),
            item(.coreBrightnessKey, StatusInfoKey.name(StatusInfoKey.requestedHeadroom), .smoothnessHDRAuto,
                 coreBrightnessResult(\.requestedHeadroom, format: number)),
            item(.coreBrightnessKey, StatusInfoKey.name(StatusInfoKey.autoBrightnessEnabled), .smoothnessHDRAuto,
                 coreBrightnessResult(\.autoBrightnessEnabled, format: { $0 ? "켬" : "끔" })),
        ]
        for name in LiquidGlassPanel.appearanceSelectorNames {
            items.append(item(.method, name, .osdLook, methodResult(name, expected: DiagnosticsText.boolGetterEncoding)))
        }
        items.append(item(.method, LiquidGlassPanel.cornerMaskSelectorName, .osdLook,
                          methodResult(LiquidGlassPanel.cornerMaskSelectorName, expected: DiagnosticsText.objectGetterEncoding)))
        items.append(item(.symbol, WindowBlur.mainConnectionName, .osdLook, globalSymbolResult(WindowBlur.mainConnectionName)))
        items.append(item(.symbol, WindowBlur.setBlurRadiusName, .osdLook, globalSymbolResult(WindowBlur.setBlurRadiusName)))
        items.append(item(.symbol, CoreDisplayPresetAccess.countSymbol, .presetSwitch, presetCount))
        items.append(item(.symbol, CoreDisplayPresetAccess.activeIndexSymbol, .presetSwitch, presetActive))
        items.append(item(.symbol, CoreDisplayPresetAccess.copySymbol, .presetSwitch, presetSymbolOnly(CoreDisplayPresetAccess.copySymbol)))
        items.append(item(.symbol, CoreDisplayPresetAccess.setSymbol, .presetSwitch, presetSymbolOnly(CoreDisplayPresetAccess.setSymbol)))
        // 22. P3-500 프리셋에서 D2 교차 확인이 맞으려면 이 키가 필요하다. 없으면 `headroom`(1.2)만 남아 부스트가 D2로 꺼진다(#104 N2).
        items.append(item(.coreBrightnessKey, StatusInfoKey.name(StatusInfoKey.availableHeadroom), .presetSwitch,
                          coreBrightnessResult(\.availableHeadroom, format: number)))

        let build = probes.osBuild()
        let version = probes.osVersion()
        return DiagnosticsReport(
            osVersion: build.map { "\(version) (\($0))" } ?? version,
            osBuild: build ?? "unknown",
            model: probes.model(),
            date: probes.now(),
            items: items
        )
    }
}

/// 진단 안에서 쓰는 고정 글자와 기대 값
enum DiagnosticsText {
    static let noFramework = "프레임워크 없음"
    static let noBuiltInDisplay = "내장 디스플레이 없음"
    static let noFramebuffer = "AppleCLCD2 없음"
    /// 이름은 찾았는데 읽기 함수를 부를 수 없었다.
    static let callFailed = "호출하지 못함"
    /// 인자 없이 BOOL을 돌려주는 메서드의 타입 인코딩. `_hasActiveAppearance` 등 넷
    static let boolGetterEncoding = "B16@0:8"
    /// 인자 없이 객체를 돌려주는 메서드의 타입 인코딩. `_cornerMask`
    static let objectGetterEncoding = "@16@0:8"
}
