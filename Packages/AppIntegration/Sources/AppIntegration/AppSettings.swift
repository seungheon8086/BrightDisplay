import Foundation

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

    public static let defaultNativeMaxNits: Double = 500

    public init(
        nativeMaxNits: Double = AppSettings.defaultNativeMaxNits,
        followsSystemAutoBrightness: Bool = false,
        osd: OSDAppearance = OSDAppearance()
    ) {
        self.nativeMaxNits = nativeMaxNits
        self.followsSystemAutoBrightness = followsSystemAutoBrightness
        self.osd = osd
    }

    private enum CodingKeys: String, CodingKey {
        case nativeMaxNits
        case followsSystemAutoBrightness
        case osd
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nativeMaxNits = try container.decodeIfPresent(Double.self, forKey: .nativeMaxNits) ?? Self.defaultNativeMaxNits
        followsSystemAutoBrightness = try container.decodeIfPresent(Bool.self, forKey: .followsSystemAutoBrightness) ?? false
        // `osd`가 없거나 객체가 아니면 기본값. 안의 키 하나가 틀린 경우는 `OSDAppearance`가 그 키만 기본값으로 읽는다.
        osd = (try? container.decodeIfPresent(OSDAppearance.self, forKey: .osd)) ?? OSDAppearance()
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
