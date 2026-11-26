import Foundation

/// 색 값. 글로는 `auto`, `none`, `#RRGGBB`, `#RRGGBBAA` 넷 중 하나다.
/// `auto`는 시스템 라벨 색 계열(밝음·어두움 모드를 따라간다), `none`은 색을 쓰지 않음(색조 전용).
enum ColorSpec: Equatable, Sendable, Codable, CustomStringConvertible {
    case automatic
    case none
    /// 0–1. 순서는 빨강, 초록, 파랑, 투명도
    case rgba(Double, Double, Double, Double)

    /// 글을 색으로. 틀리면 nil.
    static func parse(_ text: String, allowNone: Bool) -> ColorSpec? {
        let lowered = text.lowercased()
        if lowered == "auto" { return .automatic }
        if lowered == "none" { return allowNone ? ColorSpec.none : nil }
        guard lowered.hasPrefix("#") else { return nil }
        let digits = lowered.dropFirst()
        guard digits.count == 6 || digits.count == 8,
              digits.allSatisfy({ $0.isHexDigit }),
              let value = UInt32(digits, radix: 16)
        else { return nil }
        let hasAlpha = digits.count == 8
        let shift: UInt32 = hasAlpha ? 8 : 0
        func channel(_ position: UInt32) -> Double { Double((value >> (shift + position)) & 0xff) / 255 }
        return .rgba(channel(16), channel(8), channel(0), hasAlpha ? Double(value & 0xff) / 255 : 1)
    }

    var description: String {
        switch self {
        case .automatic: return "auto"
        case .none: return "none"
        case .rgba(let r, let g, let b, let a):
            func byte(_ x: Double) -> String { String(format: "%02X", Int((x * 255).rounded())) }
            return "#" + byte(r) + byte(g) + byte(b) + (a < 1 ? byte(a) : "")
        }
    }

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        // 허용 여부는 필드마다 다르므로 여기서는 모두 받고, 필드 검사는 OSDStyle.problems()가 한다.
        guard let parsed = ColorSpec.parse(text, allowNone: true) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "색 형식이 아님: \(text)"))
        }
        self = parsed
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// `set <이름> <값>`으로 바꿀 수 있는 모양 값의 이름. 이름 목록은 Claude가 정했다(notes).
enum StyleField: String, CaseIterable, Sendable {
    // 크기·위치
    case width, height, corner, offsetX, offsetY
    // 유리
    case glass, tint, shadow
    // 안쪽
    case padding, gap
    // 아이콘
    case symbol, symbolSize, symbolWeight, symbolColor
    // 막대
    case bar, barGap, barThickness, barCorner, trackColor, fillColor, boostColor
    // 창과 움직임
    case layer, visible, fadeIn, fadeOut
    // Liquid Glass 느낌 (2차, #63). 비공개 API를 쓰는 것은 PrivateWindowTricks.swift 한 파일뿐이다.
    case activeLook, cornerMask, blur, appearance, effectInteractive

    /// 숫자 값의 허용 범위. 숫자가 아닌 필드는 nil.
    var range: ClosedRange<Double>? {
        switch self {
        case .width: 40...800
        case .height: 20...400
        case .corner: 0...200
        case .offsetX, .offsetY: -500...500
        case .padding: 0...100
        case .gap: 0...100
        case .symbolSize: 6...100
        case .barGap: 0...10
        case .barThickness: 1...60
        case .barCorner: 0...60
        case .layer: 0...3000
        case .visible: 0.3...30
        case .fadeIn, .fadeOut: 0...2000
        case .blur: 0...40
        case .glass, .tint, .shadow, .symbol, .symbolWeight, .symbolColor, .trackColor, .fillColor, .boostColor,
             .bar, .activeLook, .cornerMask, .appearance, .effectInteractive: nil
        }
    }

    /// 도움말에 보여 줄 단위와 설명
    var help: String {
        switch self {
        case .width: "창 너비(pt)"
        case .height: "창 높이(pt)"
        case .corner: "창 모서리 반지름(pt)"
        case .offsetX: "기억한 틀의 중심에서 오른쪽으로(pt)"
        case .offsetY: "기억한 틀의 중심에서 아래로(pt)"
        case .glass: "유리 종류 regular | clear"
        case .tint: "유리 색조 none | #RRGGBB[AA]"
        case .shadow: "창 그림자 on | off"
        case .padding: "안쪽 좌우 여백(pt)"
        case .gap: "아이콘과 막대 사이 간격(pt)"
        case .symbol: "SF Symbols 기호 이름"
        case .symbolSize: "아이콘 크기(pt)"
        case .symbolWeight: "아이콘 굵기 ultraLight thin light regular medium semibold bold heavy black"
        case .symbolColor: "아이콘 색 auto | #RRGGBB[AA]"
        case .bar: "막대 모양 segmented(16칸) | continuous"
        case .barGap: "16칸 막대의 칸 사이 간격(pt)"
        case .barThickness: "막대 두께(pt)"
        case .barCorner: "막대 모서리 반지름(pt)"
        case .trackColor: "막대 빈 부분 색 auto | #RRGGBB[AA]"
        case .fillColor: "막대 채움 색 auto | #RRGGBB[AA]"
        case .boostColor: "부스트 덧입힘 색 #RRGGBB[AA] (`color` 명령과 같음)"
        case .layer: "창 레벨(숫자)"
        case .visible: "보이는 시간 전체(초, 나타남·사라짐 포함)"
        case .fadeIn: "나타남 시간(밀리초)"
        case .fadeOut: "사라짐 시간(밀리초)"
        case .activeLook: "늘 활성 모습으로 그리기 on | off (비공개 AppKit 메서드 덮어쓰기)"
        case .cornerMask: "창 서버에 캡슐 모양 알리기 on | off (비공개 _cornerMask)"
        case .blur: "창 뒤 흐림 반지름 0–40 (비공개 CGS 함수, 0이면 끔)"
        case .appearance: "패널과 내용의 밝음·어두움 system | dark | light"
        case .effectInteractive: "유리 상호작용 효과 on | off (NSGlassEffectView.effectIsInteractive)"
        }
    }
}

/// 패널의 밝음·어두움. `system`은 패널에 모양을 지정하지 않고 시스템 모드를 따른다.
enum PanelAppearance: String, Codable, CaseIterable, Sendable { case system, dark, light }

/// 막대 모양. `segmented`는 진짜 OSD처럼 16칸으로 끊긴 막대.
enum BarKind: String, Codable, CaseIterable, Sendable { case segmented, continuous }

enum GlassKind: String, Codable, Sendable { case regular, clear }

enum SymbolWeight: String, Codable, CaseIterable, Sendable {
    case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black
}

/// 앱 OSD의 모양 값 전부. 프리셋 JSON으로 저장·불러오는 단위다.
/// 크기·모서리·위치는 1차 시험(2026-11-26)에서 사용자가 진짜 OSD에 맞춘 값이다. 막대·아이콘은 진짜 OSD 캡처(real-002-settled.png)를
/// 재서 정한 값이다(notes). 나머지는 추측이므로 `capture`와 `set`으로 맞춘다.
struct OSDStyle: Equatable, Codable, Sendable {
    var width: Double = 305
    var height: Double = 65
    var corner: Double = 100
    var offsetX: Double = 0
    var offsetY: Double = -35
    var glass: GlassKind = .regular
    var tint: ColorSpec = .none
    var shadow: Bool = true
    var padding: Double = 18
    var gap: Double = 10
    var symbol: String = "sun.max.fill"
    var symbolSize: Double = 26
    var symbolWeight: SymbolWeight = .bold
    var symbolColor: ColorSpec = .automatic
    var bar: BarKind = .segmented
    var barGap: Double = 1
    var barThickness: Double = 4.5
    var barCorner: Double = 2.25
    var trackColor: ColorSpec = .automatic
    var fillColor: ColorSpec = .automatic
    var boostColor: ColorSpec = .rgba(1, 159.0 / 255, 10.0 / 255, 1)  // #FF9F0A. JSON 왕복에서 같은 값이 되도록 바이트 값에서 만든다
    /// 기본값은 화면보호기 레벨(1000): 전체 화면 앱 위에도 뜬다. 진짜 OSD의 레이어를 재면 그 값으로 맞춘다.
    var layer: Double = 1000
    var visible: Double = 2.0
    var fadeIn: Double = 100
    var fadeOut: Double = 300
    var activeLook: Bool = true
    var cornerMask: Bool = true
    var blur: Double = 0
    var appearance: PanelAppearance = .dark
    var effectInteractive: Bool = false

    enum SetError: Error, Equatable, CustomStringConvertible {
        case notANumber(StyleField, String)
        case outOfRange(StyleField, Double)
        case invalid(StyleField, String)

        var description: String {
            switch self {
            case .notANumber(let field, let text):
                return "\(field.rawValue)은 숫자여야 함: \(text)"
            case .outOfRange(let field, let value):
                let range = field.range!
                return "\(field.rawValue)은 \(range.lowerBound)–\(range.upperBound): \(value)"
            case .invalid(let field, let message):
                return "\(field.rawValue): \(message)"
            }
        }
    }

    /// 값 하나를 바꾼다. 틀리면 아무것도 바꾸지 않는다.
    mutating func set(_ field: StyleField, to text: String) throws(SetError) {
        if let range = field.range {
            guard let value = Double(text), value.isFinite else { throw .notANumber(field, text) }
            guard range.contains(value) else { throw .outOfRange(field, value) }
            switch field {
            case .width: width = value
            case .height: height = value
            case .corner: corner = value
            case .offsetX: offsetX = value
            case .offsetY: offsetY = value
            case .padding: padding = value
            case .gap: gap = value
            case .symbolSize: symbolSize = value
            case .barGap: barGap = value
            case .barThickness: barThickness = value
            case .barCorner: barCorner = value
            case .layer: layer = value.rounded()
            case .visible: visible = value
            case .fadeIn: fadeIn = value
            case .fadeOut: fadeOut = value
            case .blur: blur = value.rounded()
            default: break
            }
            return
        }
        switch field {
        case .glass:
            guard let kind = GlassKind(rawValue: text.lowercased()) else { throw .invalid(field, "regular 또는 clear: \(text)") }
            glass = kind
        case .shadow:
            switch text.lowercased() {
            case "on": shadow = true
            case "off": shadow = false
            default: throw .invalid(field, "on 또는 off: \(text)")
            }
        case .activeLook, .cornerMask, .effectInteractive:
            let flag: Bool
            switch text.lowercased() {
            case "on": flag = true
            case "off": flag = false
            default: throw .invalid(field, "on 또는 off: \(text)")
            }
            switch field {
            case .activeLook: activeLook = flag
            case .cornerMask: cornerMask = flag
            default: effectInteractive = flag
            }
        case .appearance:
            guard let value = PanelAppearance(rawValue: text.lowercased()) else { throw .invalid(field, "system, dark, light 중 하나: \(text)") }
            appearance = value
        case .bar:
            guard let value = BarKind(rawValue: text.lowercased()) else { throw .invalid(field, "segmented 또는 continuous: \(text)") }
            bar = value
        case .symbol:
            guard !text.isEmpty, text.count <= 64, !text.contains(where: \.isWhitespace) else {
                throw .invalid(field, "공백 없는 1–64자 기호 이름: \(text)")
            }
            symbol = text
        case .symbolWeight:
            guard let weight = SymbolWeight.allCases.first(where: { $0.rawValue.lowercased() == text.lowercased() }) else {
                throw .invalid(field, "\(SymbolWeight.allCases.map(\.rawValue).joined(separator: " ")) 중 하나: \(text)")
            }
            symbolWeight = weight
        case .tint:
            guard let color = ColorSpec.parse(text, allowNone: true), color != .automatic else {
                throw .invalid(field, "none 또는 #RRGGBB[AA]: \(text)")
            }
            tint = color
        case .symbolColor, .trackColor, .fillColor:
            guard let color = ColorSpec.parse(text, allowNone: false) else { throw .invalid(field, "auto 또는 #RRGGBB[AA]: \(text)") }
            switch field {
            case .symbolColor: symbolColor = color
            case .trackColor: trackColor = color
            default: fillColor = color
            }
        case .boostColor:
            guard case .rgba? = ColorSpec.parse(text, allowNone: false) else { throw .invalid(field, "#RRGGBB[AA]: \(text)") }
            boostColor = ColorSpec.parse(text, allowNone: false)!
        default:
            break
        }
    }

    /// 지금 값에서 틀린 곳. 불러온 프리셋이 옛 값·손으로 고친 값일 때를 거른다.
    func problems() -> [String] {
        var found: [String] = []
        let numbers: [(StyleField, Double)] = [
            (.width, width), (.height, height), (.corner, corner), (.offsetX, offsetX), (.offsetY, offsetY),
            (.padding, padding), (.gap, gap), (.symbolSize, symbolSize), (.barThickness, barThickness),
            (.barCorner, barCorner), (.layer, layer), (.visible, visible), (.fadeIn, fadeIn), (.fadeOut, fadeOut),
            (.barGap, barGap), (.blur, blur),
        ]
        for (field, value) in numbers {
            guard value.isFinite, let range = field.range, range.contains(value) else {
                found.append("\(field.rawValue)=\(value)은 범위 밖")
                continue
            }
        }
        if symbol.isEmpty || symbol.count > 64 || symbol.contains(where: \.isWhitespace) { found.append("symbol 이름이 틀림") }
        if tint == .automatic { found.append("tint는 auto를 쓸 수 없음") }
        for (name, color) in [("symbolColor", symbolColor), ("trackColor", trackColor), ("fillColor", fillColor)] where color == .none {
            found.append("\(name)은 none을 쓸 수 없음")
        }
        guard case .rgba = boostColor else { return found + ["boostColor는 #RRGGBB[AA]여야 함"] }
        return found
    }

    /// 한 줄 요약(events.csv의 모양 값 열).
    var summary: String {
        "w=\(width) h=\(height) corner=\(corner) off=(\(offsetX),\(offsetY)) glass=\(glass.rawValue) tint=\(tint) shadow=\(shadow ? "on" : "off") "
            + "pad=\(padding) gap=\(gap) symbol=\(symbol)/\(symbolSize)/\(symbolWeight.rawValue)/\(symbolColor) "
            + "bar=\(bar.rawValue)/gap=\(barGap)/\(barThickness)/\(barCorner)/track=\(trackColor)/fill=\(fillColor)/boost=\(boostColor) "
            + "layer=\(layer) visible=\(visible) fade=\(fadeIn)/\(fadeOut) "
            + "activeLook=\(activeLook ? "on" : "off") cornerMask=\(cornerMask ? "on" : "off") blur=\(blur) appearance=\(appearance.rawValue) "
            + "interactive=\(effectInteractive ? "on" : "off")"
    }

    /// `status`에서 한 필드씩 보여 줄 때 쓰는 값.
    func text(of field: StyleField) -> String {
        switch field {
        case .width: "\(width)"
        case .height: "\(height)"
        case .corner: "\(corner)"
        case .offsetX: "\(offsetX)"
        case .offsetY: "\(offsetY)"
        case .glass: glass.rawValue
        case .tint: "\(tint)"
        case .shadow: shadow ? "on" : "off"
        case .padding: "\(padding)"
        case .gap: "\(gap)"
        case .symbol: symbol
        case .symbolSize: "\(symbolSize)"
        case .symbolWeight: symbolWeight.rawValue
        case .symbolColor: "\(symbolColor)"
        case .bar: bar.rawValue
        case .barGap: "\(barGap)"
        case .barThickness: "\(barThickness)"
        case .barCorner: "\(barCorner)"
        case .trackColor: "\(trackColor)"
        case .fillColor: "\(fillColor)"
        case .boostColor: "\(boostColor)"
        case .layer: "\(Int(layer))"
        case .visible: "\(visible)"
        case .fadeIn: "\(fadeIn)"
        case .fadeOut: "\(fadeOut)"
        case .activeLook: activeLook ? "on" : "off"
        case .cornerMask: cornerMask ? "on" : "off"
        case .blur: "\(Int(blur))"
        case .appearance: appearance.rawValue
        case .effectInteractive: effectInteractive ? "on" : "off"
        }
    }
}
