// 출처: MonitorTool/MonitorTool/Appearance/ItemColor.swift (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 여덟 색의 이름과 어두운 배경용 값만 옮겼다. 밝은 배경용 값과 SwiftUI 색 변환은 옮기지 않았다(이 패키지는 SwiftUI를 모른다).

import Foundation

/// 설정 창의 덧입힘 색 드롭다운에 있는 이름 있는 색 여덟 가지. (#63 C4)
///
/// 값은 MonitorTool `Appearance/ItemColor.swift`(커밋 38440ec)의 어두운 배경용 값이다.
/// OSD는 늘 어두운 바탕이라 밝은 값을 쓴다. 알파는 모두 FF(덧입힘은 불투명)다.
public enum OSDColorChoice: CaseIterable, Identifiable, Hashable, Sendable {
    case red, orange, yellow, green, teal, blue, indigo, purple

    public var id: Self { self }

    public var name: String {
        switch self {
        case .red: "빨강"
        case .orange: "주황"
        case .yellow: "노랑"
        case .green: "초록"
        case .teal: "청록"
        case .blue: "파랑"
        case .indigo: "남색"
        case .purple: "보라"
        }
    }

    /// 0xRRGGBB
    private var rgb: UInt32 {
        switch self {
        case .red: 0xFF6B5E
        case .orange: 0xFF9F0A
        case .yellow: 0xFFD60A
        case .green: 0x32D74B
        case .teal: 0x40CDD6
        case .blue: 0x4D8DFF
        case .indigo: 0x7D7AFF
        case .purple: 0xBF5AF2
        }
    }

    public var rgba: OSDRGBA {
        func channel(_ shift: UInt32) -> Double { Double((rgb >> shift) & 0xff) / 255 }
        return OSDRGBA(red: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }

    /// `#RRGGBBAA` 대문자. 설정 파일에 저장되는 모양이다.
    public var hex: String { rgba.hex }

    /// 저장된 `#RRGGBBAA`에 해당하는 이름 있는 색. 목록에 없으면 nil(= "사용자 지정").
    ///
    /// 읽는 규칙은 `OSDRGBA(hex:)`와 같다: 소문자는 받는다(`#ff9f0aff` → 주황).
    /// 알파 없는 `#RRGGBB`는 형식이 틀린 값이라 nil이다(설정 파일을 읽을 때도 틀린 값으로 보고 기본색으로 돌아가므로 맞춘다).
    /// 알파가 FF가 아니면 다른 색이라 nil이다.
    public init?(hex: String) {
        guard let parsed = OSDRGBA(hex: hex), let match = Self.allCases.first(where: { $0.hex == parsed.hex }) else { return nil }
        self = match
    }
}
