import Foundation

/// OSD 막대 한 장면. 슬라이더 위치(0.0–2.0)를 16칸 막대의 칸 수로 바꾼 값이다. (#63)
///
/// - `baseFill`: 기본 색으로 찬 칸 수(0–16). 위치 1.0 이상이면 16이다.
/// - `boostFill`: 그 위에 부스트 색을 덧입힌 칸 수(0–16). 위치 1.0 아래면 0이다.
/// - 둘 다 1/4칸 단위다. 진짜 OSD도 Option+Shift에서 1/4칸씩 찬다.
/// - 위치는 슬라이더 위치이고 nit와 비례하지 않는다(FR-3). 화면에 숫자로 보이지 않는다(FR-1).
public struct OSDBar: Equatable, Sendable {
    public static let cellCount: Double = 16
    /// 칸을 나누는 단위. 1/4칸이면 4다.
    static let stepsPerCell: Double = 4

    public let baseFill: Double
    public let boostFill: Double

    /// - Parameter position: 0.0–2.0. NaN은 0, 범위 밖은 0–2로 자른다. (안전한 쪽: 빈 막대)
    public init(position: Double) {
        let clamped = position.isNaN ? 0 : min(max(position, 0), 2)
        baseFill = Self.quarterCells(of: min(clamped, 1))
        boostFill = Self.quarterCells(of: max(clamped - 1, 0))
    }

    /// 0–1 비율을 칸 수로 바꿔 가장 가까운 1/4칸으로. 딱 중간(0.125칸 = 1/8칸)은 올린다.
    private static func quarterCells(of fraction: Double) -> Double {
        (fraction * cellCount * stepsPerCell).rounded(.toNearestOrAwayFromZero) / stepsPerCell
    }
}

/// OSD를 보이고 숨기는 쪽. 실행기와 컨트롤러는 이 프로토콜만 안다. 실제는 `BrightnessOSD`(창), 테스트는 가짜.
@MainActor
public protocol OSDPresenting: AnyObject {
    /// 막대를 보인다. 이미 보이는 중이면 막대만 바꾸고 사라지는 시각을 다시 센다.
    func show(_ bar: OSDBar)
    /// 곧바로 숨긴다(페이드 없음).
    func hide()
    /// 재질·색·접근성·표시 위치 설정을 바꾼다. 보이는 중이면 바로 반영된다. 밝기와 상태 머신은 건드리지 않는다.
    func apply(_ appearance: OSDAppearance)
}
