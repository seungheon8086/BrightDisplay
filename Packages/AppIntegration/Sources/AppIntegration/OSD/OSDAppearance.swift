import CoreGraphics
import Foundation

/// 한 가지 색. 0–1. 순서는 빨강, 초록, 파랑, 투명도. AppKit 없이 계산하려고 따로 둔다.
public struct OSDRGBA: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `#RRGGBBAA`(16진수 8자리, 대소문자 무관)만 받는다. 틀리면 nil.
    public init?(hex text: String) {
        guard text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 8, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        func channel(_ shift: UInt32) -> Double { Double((value >> shift) & 0xff) / 255 }
        self.init(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
    }

    /// `#RRGGBBAA` 대문자
    public var hex: String {
        func byte(_ x: Double) -> String { String(format: "%02X", Int((min(max(x, 0), 1) * 255).rounded())) }
        return "#" + byte(red) + byte(green) + byte(blue) + byte(alpha)
    }
}

/// OSD 재질·색·접근성·표시 위치 설정. 설정 창이 `BrightnessController.setOSDAppearance(_:)`로 바꾸고, 컨트롤러가 OSD에 넘긴다. (#63 Q7–Q9)
///
/// 저장은 JSON이다. 없는 키는 기본값, 읽을 수 없는 값은 그 키만 기본값이다. 범위 밖 숫자는 범위로 자르고 로그를 남긴다.
/// 캡슐 너비·높이(#75)는 설정이다. 모서리(높이의 절반)·위치·아이콘·16칸·보이는 시간은 설정이 아니다(FR-4, FR-10).
public struct OSDAppearance: Codable, Equatable, Sendable {
    public enum Glass: String, Codable, Sendable { case regular, clear }
    public enum Scheme: String, Codable, Sendable { case dark, light, system }
    public enum Screen: String, Codable, Sendable { case builtIn, menuBarScreen, mouseScreen }

    /// 직접 그리는 테두리. 위쪽(`angle` 0°)이 `top` 밝기, 반대쪽이 `bottom` 밝기인 흰색 선이다.
    public struct Rim: Codable, Equatable, Sendable {
        public var on: Bool
        /// 선 두께(pt)
        public var width: Double
        /// 가장 밝은 쪽의 흰색 알파
        public var top: Double
        /// 가장 어두운 쪽의 흰색 알파
        public var bottom: Double
        /// 0° = 위가 밝음, 시계 방향
        public var angle: Double

        public static let widthRange: ClosedRange<Double> = 0.25...3
        public static let alphaRange: ClosedRange<Double> = 0...1
        public static let angleRange: ClosedRange<Double> = 0...360

        public init(on: Bool = true, width: Double = 0.5, top: Double = 0.45, bottom: Double = 0.08, angle: Double = 0) {
            self.on = on
            self.width = width
            self.top = top
            self.bottom = bottom
            self.angle = angle
        }

        private enum CodingKeys: String, CodingKey { case on, width, top, bottom, angle }

        public init(from decoder: any Decoder) throws {
            let defaults = Rim()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            on = (try? container.decodeIfPresent(Bool.self, forKey: .on)) ?? defaults.on
            width = OSDAppearance.number(container, .width, default: defaults.width, range: Self.widthRange, name: "rim.width")
            top = OSDAppearance.number(container, .top, default: defaults.top, range: Self.alphaRange, name: "rim.top")
            bottom = OSDAppearance.number(container, .bottom, default: defaults.bottom, range: Self.alphaRange, name: "rim.bottom")
            angle = OSDAppearance.number(container, .angle, default: defaults.angle, range: Self.angleRange, name: "rim.angle")
        }
    }

    public var glass: Glass
    /// -1…1. 음수는 검정(알파 |t|×0.85), 양수는 흰색(알파 t×0.85), 0은 색조 없음
    public var tint: Double
    /// 0…1. 창 뒤 배경 흐림 세기. `blurRadius`로 반지름(0–40)이 된다.
    public var blur: Double
    public var appearance: Scheme
    public var rim: Rim
    public var followsReduceTransparency: Bool
    public var followsIncreaseContrast: Bool
    public var followsReduceMotion: Bool
    /// `#RRGGBBAA`. 부스트 덧입힘 색
    public var boostColor: String
    /// 메뉴 슬라이더에도 같은 색을 쓴다(`menuSliderBoostColor`)
    public var menuSliderUsesBoostColor: Bool
    public var screen: Screen
    public var showsOverFullScreen: Bool
    /// 캡슐 너비(pt). 막대 길이가 이 너비를 따라 늘고 준다. 범위 밖 저장값은 기본값으로 읽는다. (#75)
    public var capsuleWidth: Double
    /// 캡슐 높이(pt). 모서리 반지름은 늘 이 값의 절반이다. 범위 밖 저장값은 기본값으로 읽는다. (#75)
    public var capsuleHeight: Double

    /// 진짜 OSD와 나란히 맞출 값. 기본은 osd-lab 캡처에서 잰 305 × 60이다.
    public static let defaultCapsuleWidth = 305.0
    public static let defaultCapsuleHeight = 60.0
    /// 240에서도 막대 16칸이 그려진다(막대 너비 약 147pt, 칸 약 8pt).
    public static let capsuleWidthRange: ClosedRange<Double> = 240...400
    public static let capsuleHeightRange: ClosedRange<Double> = 40...90

    public static let tintRange: ClosedRange<Double> = -1...1
    public static let blurRange: ClosedRange<Double> = 0...1
    /// 색조 알파의 최대값. 색조 ±1이 알파 0.85다(MonitorTool 패널 배경과 같다).
    public static let tintMaxAlpha = 0.85
    /// 흐림 반지름의 최대값(pt). 흐림 1이 이 값이다.
    public static let maxBlurRadius = 40
    /// 이 값보다 작은 흐림은 끈 것으로 본다.
    public static let blurOffThreshold = 0.02
    public static let defaultBoostColor = "#FF9F0AFF"

    public init(
        glass: Glass = .clear,
        tint: Double = -0.3,
        blur: Double = 0,
        appearance: Scheme = .dark,
        rim: Rim = Rim(),
        followsReduceTransparency: Bool = true,
        followsIncreaseContrast: Bool = true,
        followsReduceMotion: Bool = false,
        boostColor: String = OSDAppearance.defaultBoostColor,
        menuSliderUsesBoostColor: Bool = true,
        screen: Screen = .builtIn,
        showsOverFullScreen: Bool = true,
        capsuleWidth: Double = OSDAppearance.defaultCapsuleWidth,
        capsuleHeight: Double = OSDAppearance.defaultCapsuleHeight
    ) {
        self.glass = glass
        self.tint = tint
        self.blur = blur
        self.appearance = appearance
        self.rim = rim
        self.followsReduceTransparency = followsReduceTransparency
        self.followsIncreaseContrast = followsIncreaseContrast
        self.followsReduceMotion = followsReduceMotion
        self.boostColor = boostColor
        self.menuSliderUsesBoostColor = menuSliderUsesBoostColor
        self.screen = screen
        self.showsOverFullScreen = showsOverFullScreen
        self.capsuleWidth = capsuleWidth
        self.capsuleHeight = capsuleHeight
    }

    private enum CodingKeys: String, CodingKey {
        // 옛 버전이 저장한 `opacity`는 키로 두지 않는다(읽을 때 무시하고, 다시 저장할 때 사라진다).
        case glass, tint, blur, appearance, rim
        case followsReduceTransparency, followsIncreaseContrast, followsReduceMotion
        case boostColor, menuSliderUsesBoostColor, screen, showsOverFullScreen
        case capsuleWidth, capsuleHeight
    }

    public init(from decoder: any Decoder) throws {
        let defaults = OSDAppearance()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        glass = Self.value(container, .glass, default: defaults.glass)
        tint = Self.number(container, .tint, default: defaults.tint, range: Self.tintRange, name: "tint")
        blur = Self.number(container, .blur, default: defaults.blur, range: Self.blurRange, name: "blur")
        appearance = Self.value(container, .appearance, default: defaults.appearance)
        rim = Self.value(container, .rim, default: defaults.rim)
        followsReduceTransparency = Self.value(container, .followsReduceTransparency, default: defaults.followsReduceTransparency)
        followsIncreaseContrast = Self.value(container, .followsIncreaseContrast, default: defaults.followsIncreaseContrast)
        followsReduceMotion = Self.value(container, .followsReduceMotion, default: defaults.followsReduceMotion)
        menuSliderUsesBoostColor = Self.value(container, .menuSliderUsesBoostColor, default: defaults.menuSliderUsesBoostColor)
        screen = Self.value(container, .screen, default: defaults.screen)
        showsOverFullScreen = Self.value(container, .showsOverFullScreen, default: defaults.showsOverFullScreen)
        // 크기 키가 없는 옛 저장값은 기본값이다. 크기는 범위 밖이면 자르지 않고 기본값으로 돌린다(#75).
        capsuleWidth = Self.number(container, .capsuleWidth, default: defaults.capsuleWidth, range: Self.capsuleWidthRange, name: "capsuleWidth", outOfRange: .useDefault)
        capsuleHeight = Self.number(container, .capsuleHeight, default: defaults.capsuleHeight, range: Self.capsuleHeightRange, name: "capsuleHeight", outOfRange: .useDefault)

        let color = Self.value(container, .boostColor, default: defaults.boostColor)
        if let parsed = OSDRGBA(hex: color) {
            boostColor = parsed.hex
        } else {
            AppLog.osd.notice("boostColor \(color, privacy: .public)는 #RRGGBBAA 형식이 아니라 기본값을 씀")
            boostColor = defaults.boostColor
        }
    }

    /// 키가 없거나 읽을 수 없는 값이면 기본값
    private static func value<Key: CodingKey, Value: Decodable>(
        _ container: KeyedDecodingContainer<Key>, _ key: Key, default fallback: Value
    ) -> Value {
        (try? container.decodeIfPresent(Value.self, forKey: key)) ?? fallback
    }

    /// 범위 밖 숫자를 어떻게 읽을지
    fileprivate enum OutOfRange { case clamp, useDefault }

    /// 숫자를 읽는다. 키가 없거나 숫자가 아니거나 NaN·무한대면 기본값이다.
    /// 범위 밖이면 `outOfRange`에 따라 범위로 자르거나(`.clamp`, 기본) 기본값으로 돌리고, 로그를 남긴다.
    fileprivate static func number<Key: CodingKey>(
        _ container: KeyedDecodingContainer<Key>, _ key: Key, default fallback: Double, range: ClosedRange<Double>, name: String,
        outOfRange: OutOfRange = .clamp
    ) -> Double {
        guard let raw = try? container.decodeIfPresent(Double.self, forKey: key) else { return fallback }
        guard raw.isFinite else { return fallback }
        guard !range.contains(raw) else { return raw }
        switch outOfRange {
        case .clamp:
            let clamped = min(max(raw, range.lowerBound), range.upperBound)
            AppLog.osd.notice("\(name, privacy: .public) \(raw, privacy: .public)는 범위 밖이라 \(clamped, privacy: .public)로 자름")
            return clamped
        case .useDefault:
            AppLog.osd.notice("\(name, privacy: .public) \(raw, privacy: .public)는 범위 밖이라 기본값 \(fallback, privacy: .public)을 씀")
            return fallback
        }
    }

    // MARK: - 계산

    /// 유리에 입힐 색조. 없으면 nil. `white` 0이면 검정, 1이면 흰색이고, 알파는 |색조|×0.85다.
    public var tintComponents: (white: Double, alpha: Double)? {
        guard tint != 0 else { return nil }
        return (tint < 0 ? 0 : 1, abs(tint) * Self.tintMaxAlpha)
    }

    /// 창 뒤 흐림 반지름(0–40pt). 흐림이 0.02보다 작으면 0(끔)이다.
    public var blurRadius: Int {
        guard blur >= Self.blurOffThreshold else { return 0 }
        return Int((min(blur, Self.blurRange.upperBound) * Double(Self.maxBlurRadius)).rounded())
    }

    /// 캡슐 크기(pt)
    public var capsuleSize: CGSize {
        CGSize(width: capsuleWidth, height: capsuleHeight)
    }

    /// 부스트 덧입힘 색. 설정에 틀린 값이 들어와도 기본값으로 돌아간다.
    public var boostRGBA: OSDRGBA {
        OSDRGBA(hex: boostColor) ?? OSDRGBA(hex: Self.defaultBoostColor)!
    }
}

/// 시스템 접근성 표시 설정 세 가지
public struct OSDAccessibility: Equatable, Sendable {
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var reduceMotion: Bool

    public init(reduceTransparency: Bool = false, increaseContrast: Bool = false, reduceMotion: Bool = false) {
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
    }
}

/// 설정과 접근성 설정을 합친, 그릴 때 쓰는 결과
struct OSDResolvedLook: Equatable {
    enum Rim: Equatable {
        case off
        case gradient(width: Double, top: Double, bottom: Double, angle: Double)
        /// 대비 증가: 두께 1pt, 위·아래 모두 같은 알파의 단색 선
        case solid(width: Double, alpha: Double)
    }

    /// false면 유리를 숨기고 불투명 캡슐을 그린다
    var showsGlass: Bool
    var rim: Rim
    var animates: Bool
}

extension OSDAppearance {
    /// 대비 증가 테두리 알파·두께 (지시: 1pt, 알파 0.9)
    static let highContrastRimWidth = 1.0
    static let highContrastRimAlpha = 0.9

    func resolved(with accessibility: OSDAccessibility) -> OSDResolvedLook {
        let rimLook: OSDResolvedLook.Rim
        if accessibility.increaseContrast && followsIncreaseContrast {
            // 테두리 `on`과 상관없이 그린다.
            rimLook = .solid(width: Self.highContrastRimWidth, alpha: Self.highContrastRimAlpha)
        } else if rim.on {
            rimLook = .gradient(width: rim.width, top: rim.top, bottom: rim.bottom, angle: rim.angle)
        } else {
            rimLook = .off
        }
        return OSDResolvedLook(
            showsGlass: !(accessibility.reduceTransparency && followsReduceTransparency),
            rim: rimLook,
            animates: !(accessibility.reduceMotion && followsReduceMotion)
        )
    }
}
