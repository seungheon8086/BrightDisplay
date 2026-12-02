import Foundation
import SystemBridge

/// 앱을 열 때의 밝기 (FR-8, #84). 설정 창 "시작할 때 밝기".
///
/// 원시값(`rawValue`)이 `settings.json`에 들어가는 문자열이다. 이름을 바꾸면 옛 파일의 값을 읽지 못하니 바꾸지 않는다.
public enum StartBrightness: String, Codable, Sendable, CaseIterable {
    /// 지금 밝기 그대로. 앱이 슬라이더를 바꾸지 않는다 (기본)
    case current
    /// 100%로. macOS 최대 밝기, 부스트 없음
    case full
    /// 직전 밝기로. 지난번 정상 종료 때의 위치이고, 100%를 넘으면 엔진을 확인한 뒤 부스트한다
    case last
}

/// HDR 화면 표시를 언제 하는가 (FR-6, #84). 설정 창 "HDR 표시".
///
/// 원시값이 `settings.json`에 들어가는 문자열이다. 이름을 바꾸면 옛 파일의 값을 읽지 못하니 바꾸지 않는다.
public enum HDRIndicatorScope: String, Codable, Sendable, CaseIterable {
    /// 부스트 중일 때만 표시한다 (기본). D 엔진이 HDR 때문에 물러났을 때만 보인다.
    case whileBoosting
    /// 부스트하지 않을 때도 표시한다. 화면 밝기 여유값을 0.5초마다 읽는다(NFR-6의 예외).
    case always
}

/// 사용자 설정. JSON 파일 하나에 저장한다. (R6 C1 Q14)
///
/// 파일에 없는 키는 기본값을 쓴다. 나중에 키가 늘어도 옛 파일을 읽을 수 있다.
public struct AppSettings: Codable, Equatable, Sendable {
    /// N100(macOS 최대 밝기에서의 SDR 흰색, nit). 기본 500은 R5 화면 확인에서 레벨 600 ÷ headroom 1.2로 얻은 값이고 측정값이 아니다.
    public var nativeMaxNits: Double
    /// "macOS 자동 밝기를 따름" (FR-7). false면 자동 밝기가 켜진 동안 부스트하지 않는다.
    public var followsSystemAutoBrightness: Bool
    /// OSD 재질·색·접근성·표시 위치 (#63 C2). 설정 창의 "OSD 모양"·"OSD 표시" 탭이 바꾼다.
    public var osd: OSDAppearance
    /// 앱을 열 때의 밝기 (FR-8, #84). 로그인 때와 손으로 열 때를 나누지 않는다.
    public var startBrightness: StartBrightness
    /// HDR 화면 표시 범위 (FR-6, #84)
    public var hdrIndicator: HDRIndicatorScope
    /// 긴급 해제 단축키 (FR-8, #90). 기본 ⌃⌥⌘B. 끌 수는 없고 조합만 바꾼다. ⌃·⌥·⌘ 중 하나 이상이 들어 있어야 한다.
    public var emergencyHotKey: HotKeyCombo
    /// "부스트할 때 XDR 끄기" (#104 B). true(기본)면 부스트하는 동안 Apple Display(P3-500)로 바꿔 HDR이 보여도 밝기를 유지한다.
    /// 키가 없거나 형식이 틀리면 true다. 바꾸면 엔진을 새로 만든다(E3).
    public var switchesPresetWhileBoosting: Bool

    public static let defaultNativeMaxNits: Double = 500

    public init(
        nativeMaxNits: Double = AppSettings.defaultNativeMaxNits,
        followsSystemAutoBrightness: Bool = false,
        osd: OSDAppearance = OSDAppearance(),
        startBrightness: StartBrightness = .current,
        hdrIndicator: HDRIndicatorScope = .whileBoosting,
        emergencyHotKey: HotKeyCombo = .emergencyDefault,
        switchesPresetWhileBoosting: Bool = true
    ) {
        self.nativeMaxNits = nativeMaxNits
        self.followsSystemAutoBrightness = followsSystemAutoBrightness
        self.osd = osd
        self.startBrightness = startBrightness
        self.hdrIndicator = hdrIndicator
        self.emergencyHotKey = emergencyHotKey
        self.switchesPresetWhileBoosting = switchesPresetWhileBoosting
    }

    private enum CodingKeys: String, CodingKey {
        case nativeMaxNits
        case followsSystemAutoBrightness
        case osd
        case startBrightness
        case hdrIndicator
        case emergencyHotKey
        case switchesPresetWhileBoosting
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nativeMaxNits = try container.decodeIfPresent(Double.self, forKey: .nativeMaxNits) ?? Self.defaultNativeMaxNits
        followsSystemAutoBrightness = try container.decodeIfPresent(Bool.self, forKey: .followsSystemAutoBrightness) ?? false
        // `osd`가 없거나 객체가 아니면 기본값. 안의 키 하나가 틀린 경우는 `OSDAppearance`가 그 키만 기본값으로 읽는다.
        osd = (try? container.decodeIfPresent(OSDAppearance.self, forKey: .osd)) ?? OSDAppearance()
        // 키가 없거나, 모르는 문자열이거나, 문자열이 아니면 이 키만 기본값. 다른 키는 그대로 읽힌다.
        // `try?`는 던지는 대신 nil을 돌려주고, `decodeIfPresent`의 nil과 합쳐 `?? .current`로 간다.
        startBrightness = (try? container.decodeIfPresent(StartBrightness.self, forKey: .startBrightness)) ?? .current
        // 같은 규칙. 키가 없거나 모르는 값이거나 형식이 틀리면 이 키만 기본값(부스트 중일 때만).
        hdrIndicator = (try? container.decodeIfPresent(HDRIndicatorScope.self, forKey: .hdrIndicator)) ?? .whileBoosting
        // 키가 없거나, 형식이 틀리거나, 수정키 규칙(⌃·⌥·⌘ 중 하나 이상)을 어기면 이 키만 기본값(⌃⌥⌘B). 다른 키는 그대로 읽힌다.
        // 파일을 손으로 고쳐 ⇧만 붙은 조합이 들어와도 등록하지 않는다.
        if let saved = try? container.decodeIfPresent(HotKeyCombo.self, forKey: .emergencyHotKey), saved.hasRequiredModifier {
            emergencyHotKey = saved
        } else {
            emergencyHotKey = .emergencyDefault
        }
        // 키가 없거나 Bool이 아니면 이 키만 기본값(true). 다른 키는 그대로 읽힌다.
        switchesPresetWhileBoosting = (try? container.decodeIfPresent(Bool.self, forKey: .switchesPresetWhileBoosting)) ?? true
    }
}

/// 설정 저장소. 실제는 파일, 테스트는 가짜(또는 임시 폴더의 파일)로 바꾼다.
@MainActor
public protocol SettingsStore: AnyObject {
    /// 저장된 설정. 파일이 없으면 nil이다. 읽을 수 없으면 던진다.
    func load() throws -> AppSettings?
    func save(_ settings: AppSettings) throws
}

/// `~/Library/Application Support/AlwaysBrightDisplay/settings.json`
@MainActor
public final class FileSettingsStore: SettingsStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// 앱의 기본 위치
    public static func standard() -> FileSettingsStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileSettingsStore(url: support.appendingPathComponent("AlwaysBrightDisplay/settings.json"))
    }

    public func load() throws -> AppSettings? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AppSettings.self, from: data)
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
