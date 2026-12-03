import BrightnessCore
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
    /// N100 덮어쓰기(nit). nil이면 자동이다: 디스플레이 프리셋 값을 쓰고, 읽지 못하면 기본값 500(`defaultNativeMaxNits`)을 쓴다. (PR 2, Q3-1)
    /// 값이 있으면 그 값이 프리셋보다 이긴다. 0 초과 1000 미만이어야 하고, 파일에서 범위 밖이면 nil로 읽는다.
    /// 옛 파일의 `nativeMaxNits` 키는 읽기만 한다(아래 `init(from:)`). 다시 쓰지 않는다.
    public var nativeMaxNitsOverride: Double?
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

    /// 프리셋을 읽지 못하는 등 N100을 알 길이 없을 때 쓰는 값. 기본 500은 R5 화면 확인에서 레벨 600 ÷ headroom 1.2로 얻은 값이고 측정값이 아니다.
    public static let defaultNativeMaxNits: Double = 500

    public init(
        nativeMaxNitsOverride: Double? = nil,
        followsSystemAutoBrightness: Bool = false,
        osd: OSDAppearance = OSDAppearance(),
        startBrightness: StartBrightness = .current,
        hdrIndicator: HDRIndicatorScope = .whileBoosting,
        emergencyHotKey: HotKeyCombo = .emergencyDefault,
        switchesPresetWhileBoosting: Bool = true
    ) {
        self.nativeMaxNitsOverride = nativeMaxNitsOverride
        self.followsSystemAutoBrightness = followsSystemAutoBrightness
        self.osd = osd
        self.startBrightness = startBrightness
        self.hdrIndicator = hdrIndicator
        self.emergencyHotKey = emergencyHotKey
        self.switchesPresetWhileBoosting = switchesPresetWhileBoosting
    }

    private enum CodingKeys: String, CodingKey {
        case nativeMaxNitsOverride
        case followsSystemAutoBrightness
        case osd
        case startBrightness
        case hdrIndicator
        case emergencyHotKey
        case switchesPresetWhileBoosting
    }

    /// 옛 파일의 키. 읽기만 한다. 이 키 때문에 `CodingKeys`에 케이스를 더하면 저장(encode)에도 들어가므로 따로 둔다.
    private enum LegacyCodingKeys: String, CodingKey {
        case nativeMaxNits
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nativeMaxNitsOverride = Self.decodeOverride(from: container, decoder: decoder)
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

    /// 덮어쓰기 값을 읽는다.
    /// - 새 키(`nativeMaxNitsOverride`)가 있으면 그것만 본다. null이거나 범위 밖이거나 숫자가 아니면 자동(nil)이다. 옛 키는 보지 않는다.
    /// - 새 키가 없으면 옛 키(`nativeMaxNits`)를 본다. 옛 앱은 바꾸지 않아도 늘 500을 저장했으므로, **500이면 자동**으로 둔다.
    ///   500이 아닌 값만 사용자가 정한 것으로 보고 덮어쓰기로 옮긴다. 없거나 숫자가 아니거나 범위 밖이면 자동이다.
    private static func decodeOverride(from container: KeyedDecodingContainer<CodingKeys>, decoder: any Decoder) -> Double? {
        if container.contains(.nativeMaxNitsOverride) {
            guard let value = try? container.decodeIfPresent(Double.self, forKey: .nativeMaxNitsOverride) else { return nil }
            return validOverride(value, key: "nativeMaxNitsOverride")
        }
        guard let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self),
              let value = try? legacy.decodeIfPresent(Double.self, forKey: .nativeMaxNits),
              value != defaultNativeMaxNits
        else { return nil }
        return validOverride(value, key: "nativeMaxNits(옛 키)")
    }

    /// 범위 안(0 초과 1000 미만, NaN 아님)이면 그 값, 아니면 nil이고 로그를 남긴다.
    private static func validOverride(_ value: Double, key: String) -> Double? {
        do {
            return try NativeMaxNits(value).value
        } catch {
            AppLog.settings.error("설정 \(key, privacy: .public)의 값 \(value, privacy: .public)이 범위 밖이라 자동으로 둠")
            return nil
        }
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
