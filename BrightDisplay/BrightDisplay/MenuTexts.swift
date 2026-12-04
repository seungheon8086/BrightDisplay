import AppIntegration
import Foundation

/// 메뉴에 보일 문장. 문장은 엔진·상태 머신이 아니라 화면이 만든다. (S2: 엔진 enum에 문장을 두지 않는다)
enum MenuTexts {
    static func engineStatus(_ status: EngineStatus) -> String {
        switch status {
        case .checking: "엔진: 확인 중"
        case .ready: "엔진: 준비됨"
        case .boosting: "엔진: 부스트 중"
        case .yieldedToHDR: "엔진: HDR 때문에 물러남"
        case .unavailable(let reason): "엔진: 사용 불가 · \(unavailableReason(reason))"
        }
    }

    static func unavailableReason(_ reason: UnavailableReason) -> String {
        switch reason {
        case .noBuiltInDisplay: "내장 디스플레이를 찾지 못함"
        case .unsupportedModel(let model): "지원하지 않는 기종(\(model))"
        case .missingSymbol(let name): "시스템 기능을 불러오지 못함(\(name))"
        case .brightnessNotChangeable: "macOS가 밝기 변경을 허용하지 않음"
        case .registryKeyMissing(let name): "패널 값을 읽지 못함(\(name))"
        case .capUnreadable: "밝기 상한을 읽지 못함"
        case .notProbed: "아직 확인하지 않음"
        case .invalidNativeMaxNits: "N100 설정이 올바르지 않음"
        case .autoBrightnessOn: "macOS 자동 밝기가 켜져 있음"
        case .sliderNotAtTop: "macOS 밝기가 최대가 아님"
        case .unsupportedPreset: "지금 프리셋에서는 부스트하지 않음"
        case .noBoostRange: "이 디스플레이는 macOS 최대 밝기가 이미 1000nit 이상입니다"
        }
    }

    static func notice(_ notice: MenuNotice) -> String {
        switch notice {
        case .brightness(.autoBrightnessOn): "macOS 자동 밝기가 켜져 있어 부스트하지 않았습니다"
        case .brightness(.engineUnavailable): "엔진을 쓸 수 없어 부스트하지 않았습니다"
        case .brightness(.engineFailed): "엔진 오류로 원래 밝기로 돌아갔습니다"
        case .brightness(.emergencyReleased): "긴급 해제로 원래 밝기로 돌아갔습니다"
        case .brightness(.presetSwitchFailed): "프리셋을 바꾸지 못해 부스트를 켜지 않았습니다."
        case .brightness(.presetChangedOutside): "시스템 설정에서 프리셋이 바뀌어 부스트를 껐습니다."
        case .brightness(.unsupportedPreset): "지금 프리셋에서는 부스트하지 않습니다."
        case .crashRecovered(let presetRestored):
            // 기존 글에는 마침표가 없다. 프리셋도 되돌렸으면 그 문장을 한 번 더 붙인다(#104).
            presetRestored ? "지난번 비정상 종료 뒤 밝기를 되돌렸습니다. 프리셋도 되돌렸습니다." : "지난번 비정상 종료 뒤 밝기를 되돌렸습니다"
        case .presetSwitchUnconfirmed(let target):
            "프리셋을 \(presetName(target))로 바꾸지 못했습니다. 시스템 설정 > 디스플레이에서 직접 고르세요."
        }
    }

    /// 알림 글 안의 프리셋 이름. `.other`는 나오지 않지만(엔진이 되돌리는 곳은 늘 XDR 아니면 P3-500) switch를 닫으려고 둔다.
    static func presetName(_ kind: DisplayPresetKind) -> String {
        switch kind {
        case .xdr: "XDR"
        case .sdr: "Apple Display"
        case .other: "원래 프리셋"
        }
    }

    /// 밝기 키 연장의 상태 줄. 켜져 있거나 시작 전이면 nil(줄을 보이지 않는다).
    static func keyProblem(_ status: BrightnessKeyTapStatus) -> String? {
        switch status {
        case .stopped, .running: nil
        case .permissionDenied: "밝기 키 연장 꺼짐 · 손쉬운 사용 권한 필요"
        case .tapCreationFailed: "밝기 키 연장 꺼짐 · 키 입력을 가로채지 못함"
        case .disabled(.tooManyTimeouts): "밝기 키 연장 꺼짐 · 키 처리가 느려 macOS가 여러 번 껐음"
        case .disabled(.tooManyUserInputDisables): "밝기 키 연장 꺼짐 · macOS가 키 입력을 여러 번 껐음"
        case .disabled(.permissionRevoked): "밝기 키 연장 꺼짐 · 손쉬운 사용 권한이 빠졌음"
        }
    }

    /// 설정 창 "로그인 시 자동 실행" 토글 아래 한 줄 (#84)
    static func loginItemProblem(_ problem: LoginItemProblem) -> String {
        switch problem {
        case .needsApproval: "시스템 설정에서 허락해야 로그인 때 열립니다"
        case .notFound: "앱 위치를 찾지 못했습니다. 앱을 응용 프로그램 폴더로 옮긴 뒤 다시 켜 주세요"
        case .changeFailed(let reason): "로그인 항목을 바꾸지 못했습니다: \(reason)"
        }
    }

    static let openLoginItems = "로그인 항목 열기…"

    // MARK: 긴급 해제 단축키 (FR-8, #90)

    /// 설정 창 "긴급 해제 단축키" 칸 아래 한 줄.
    /// MonitorTool의 문구를 그대로 가져왔다. 이 앱의 다른 문구는 "~습니다"체인데 이 줄들만 "~요"체다. 말투는 화면을 보고 정한다.
    static func emergencyHotKeyProblem(_ problem: EmergencyHotKeyProblem) -> String {
        switch problem {
        case .missingModifier: "⌘·⌃·⌥ 중 하나 이상을 다른 키와 함께 눌러 주세요."
        case .changeFailed(let combo): "\(combo.displayText)는 다른 앱이 쓰고 있어서 바꾸지 못했어요. 다른 조합을 눌러 주세요."
        case .usingDefaultInstead(let saved): "\(saved.displayText)는 다른 앱이 쓰고 있어서 \(HotKeyCombo.emergencyDefault.displayText)를 쓰고 있어요."
        case .notRegistered: "단축키를 등록하지 못했어요. 메뉴의 긴급 해제 버튼은 쓸 수 있어요."
        }
    }

    static let emergencyHotKeyTitle = "긴급 해제 단축키"
    static let emergencyHotKeyRecording = "새 단축키를 누르세요"
    static let emergencyHotKeyCancelHint = "Esc : 취소"
    static var emergencyHotKeyReset: String { "기본값(\(HotKeyCombo.emergencyDefault.displayText))으로" }
    static let emergencyHotKeyNote = "다른 앱을 쓰는 중에도 이 조합을 누르면 원래 밝기로 돌아갑니다."
    static let emergencyHotKeyAccessibilityLabel = "긴급 해제 단축키"
    static let emergencyHotKeyAccessibilityHint = "눌러서 새 단축키를 입력합니다"

    /// 메뉴 "긴급 해제" 단추 오른쪽에 흐리게 보이는 조합. 등록된 키가 없으면 "단축키 없음"
    static func emergencyHotKeyShortcut(_ active: HotKeyCombo?) -> String {
        active?.displayText ?? "단축키 없음"
    }

    /// 메뉴 "긴급 해제" 단추의 도움말
    static func emergencyReleaseHelp(_ active: HotKeyCombo?) -> String {
        "원래 밝기로 바로 돌아갑니다 (\(active?.displayText ?? "단축키 없음"))"
    }

    /// 설정 창 "시작할 때 밝기" 드롭다운의 항목 이름 (FR-8, #84)
    static func startBrightness(_ choice: StartBrightness) -> String {
        switch choice {
        case .current: "지금 밝기 그대로"
        case .full: "100%로"
        case .last: "직전 밝기로"
        }
    }

    /// 메뉴의 HDR 줄 (FR-6). 물러난 줄은 부스트 중, 보입니다 줄은 부스트 밖(설정 "HDR 표시: 항상")
    static let hdrYielded = "HDR 화면이 보여 밝기를 잠시 낮췄습니다"
    static let hdrVisible = "HDR 화면이 보입니다"
    /// 부스트 중 HDR이 보이지만 밝기를 유지하는 때(#104). 프리셋을 P3-500으로 바꿨거나 SDR 프리셋이라 물러나지 않는다.
    static let hdrVisibleWhileBoosting = "HDR 표시 중 (부스트 유지)"

    // MARK: 프리셋 (#104)

    /// 메뉴의 XDR 토글 줄
    static let xdrToggleTitle = "XDR"
    static let xdrToggleNote = "끄면 Apple Display(P3-500)"
    /// 그 밖의 프리셋(Adobe RGB 등)일 때 메뉴에 늘 보이는 한 줄(F6)
    static let unsupportedPreset = "지금 프리셋에서는 부스트하지 않습니다. XDR이나 Apple Display(P3-500)에서 부스트합니다."

    /// 설정 창 일반 탭의 토글
    static let switchesPresetTitle = "부스트할 때 XDR 끄기"
    static let switchesPresetNote = "부스트하는 동안 Apple Display(P3-500)로 바꿔 HDR이 보여도 밝기를 유지합니다. 켜고 끌 때 화면이 한 번 깜빡입니다."

    /// 설정 창 "HDR 표시" 세그먼트의 이름 (FR-6, #84)
    static func hdrIndicator(_ scope: HDRIndicatorScope) -> String {
        switch scope {
        case .whileBoosting: "부스트 중일 때만"
        case .always: "항상"
        }
    }

    static let hdrIndicatorTitle = "HDR 표시"
    static let hdrIndicatorNote = "항상을 고르면 부스트하지 않을 때도 0.5초마다 화면 밝기 여유값을 읽습니다."

    static let startBrightnessTitle = "시작할 때 밝기"
    static let startBrightnessNote = "직전 밝기가 100%를 넘으면 엔진을 확인한 뒤 부스트합니다. 지난번에 비정상 종료했으면 부스트하지 않습니다. 다음에 앱을 열 때부터 적용됩니다."

    // MARK: 진단 (NFR-5 S1, #101)

    static let diagnosticsTabTitle = "진단"

    /// 메뉴의 한 줄: 앱 시작 때 돌린 진단에서 부스트에 필요한 이름이 없을 때
    static let diagnosticsStartupProblem = "macOS가 바뀌어 부스트에 필요한 기능이 없습니다"
    static let openDiagnostics = "진단 보기"

    /// 진단 탭 맨 위 한 줄. `PrivateAPIDiagnostics`의 `text`가 쓰는 결론 문구와 같다.
    static func diagnosticsConclusion(_ conclusion: DiagnosticConclusion) -> String {
        switch conclusion {
        case .allPresent: "모두 있음"
        case .boostMissing: "부스트에 필요한 것이 없음"
        case .boostOKButMissing(let impacts): "부스트는 되지만 없음: " + impacts.map(diagnosticsImpactTitle).joined(separator: ", ")
        }
    }

    static func diagnosticsImpactTitle(_ impact: DiagnosticImpact) -> String {
        switch impact {
        case .boost: "부스트"
        case .smoothnessHDRAuto: "부드러움·HDR·자동 밝기"
        case .osdLook: "OSD 모양"
        case .presetSwitch: "프리셋 전환"
        }
    }

    /// 항목 줄의 결과 글. `.ok`는 덧붙임이 있을 때만 그 글을 보인다(체크 표시가 "있음"을 나타낸다).
    static func diagnosticsResult(_ result: DiagnosticResult) -> String {
        switch result {
        case .ok(let detail): detail ?? "있음"
        case .missing: "없음"
        case .mismatch(let expected, let actual): "다름 (기대 \(expected), 실제 \(actual))"
        case .failed(let reason): "실패 (\(reason))"
        }
    }

    /// 결과 줄 아래 "macOS 27.2.1 (26B131) · MacBookPro18,1 · 13:40 확인"
    static func diagnosticsSubtitle(_ report: DiagnosticsReport) -> String {
        let time = report.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return "macOS \(report.osVersion) · \(report.model ?? "기종 모름") · \(time) 확인"
    }

    static let diagnosticsChecking = "확인 중…"
    static let diagnosticsRefresh = "다시 확인"
    static let diagnosticsCopy = "복사"
    static let diagnosticsCopied = "복사했습니다"
    static let diagnosticsSave = "파일로 저장"
    static let diagnosticsRevealInFinder = "Finder에서 보기"
    static func diagnosticsSaveFailed(_ reason: String) -> String { "저장하지 못했습니다: \(reason)" }
    static let diagnosticsNote = "macOS를 업데이트한 뒤 이 탭에서 앱이 쓰는 비공개 기능이 남아 있는지 확인합니다. 화면 밝기는 바꾸지 않습니다."

    // MARK: - 기종 지원과 문제 알리기 (PR 2)

    /// 엔진 상태 줄 아래 회색 줄. 시험하지 않은 XDR MacBook Pro에서만 보인다.
    static func experimentalModel(_ identifier: String) -> String { "실험적 지원 기종 (\(identifier))" }
    static let reportProblem = "문제 알리기…"

    // MARK: - 설정 창 N100 칸 (PR 2)

    static let n100Caption = "macOS 최대 밝기에서의 SDR 흰색 밝기입니다. 비우면 디스플레이 프리셋 값을 씁니다."
    static let n100NoBoostRange = "이 디스플레이는 macOS 최대 밝기가 이미 1000nit 이상이라 부스트하지 않습니다."

    /// 덮어쓰기가 없을 때 칸에 흐리게 보이는 글. 지금 값과 출처다: `자동 (프리셋 500)` / `자동 (기본 500)`
    static func n100Placeholder(_ n100: N100Resolution) -> String {
        let nits = String(format: "%g", n100.nits)
        switch n100.source {
        case .override, .preset: return "자동 (프리셋 \(nits))"
        case .defaultValue: return "자동 (기본 \(nits))"
        // 값은 프리셋이 말한 값이다. 칸 아래 주황 글이 부스트하지 않는다고 알린다.
        case .noBoostRange(let value): return "자동 (프리셋 \(String(format: "%g", value)))"
        }
    }

    static func nativeMaxNitsError(_ error: NativeMaxNitsError) -> String {
        switch error {
        case .notANumber: "숫자가 아닙니다"
        case .notPositive: "0보다 커야 합니다"
        case .notBelowCap: "1000보다 작아야 합니다"
        }
    }
}
