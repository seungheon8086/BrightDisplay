import Foundation

/// 막대 채움. level 0–1은 흰(기본색) 막대, 1을 넘으면 막대는 꽉 차고 그 위에 왼쪽부터 (level − 1)만큼 덧입힘 색이 칠해진다.
/// level은 0–2 범위의 막대 위치다. 슬라이더 위치이고 nit와 비례하지 않는다.
struct BarFill: Equatable {
    /// 0–1: 기본 채움이 막대 너비에서 차지하는 비율
    let base: Double
    /// 0–1: 덧입힘이 막대 너비에서 차지하는 비율(왼쪽부터)
    let boost: Double

    /// 범위 밖은 0–2로 자르고, NaN은 0(빈 막대)으로 본다. 안전한 쪽이다. 명령 해석은 이런 값을 이미 거부한다.
    init(level: Double) {
        guard !level.isNaN else {
            base = 0
            boost = 0
            return
        }
        let clamped = min(max(level, 0), 2)
        base = min(clamped, 1)
        boost = max(clamped - 1, 0)
    }
}

/// 16칸 막대의 칸 채움. 진짜 OSD처럼 칸 단위로만 채운다(칸 일부만 채우지 않는다).
/// level 0–1은 흰(기본색) 칸, 1을 넘으면 16칸이 모두 기본색이고 왼쪽부터 (level − 1) × 16칸이 덧입힘 색이다.
struct SegmentedFill: Equatable {
    static let cellCount = 16

    /// 0–16: 기본색 칸 수
    let base: Int
    /// 0–16: 왼쪽부터 덧입힘 색 칸 수
    let boost: Int

    /// 칸 수는 가장 가까운 칸으로 반올림한다(0.03125 = 반 칸은 올림). 부동소수 오차(0.3 × 16 = 4.8 등)에 흔들리지 않게 하려는 선택이다.
    /// 범위 밖은 0–2로 자르고 NaN은 빈 막대, `BarFill`과 같다.
    init(level: Double) {
        let fill = BarFill(level: level)
        base = Int((fill.base * Double(Self.cellCount)).rounded())
        boost = Int((fill.boost * Double(Self.cellCount)).rounded())
    }
}

/// 16칸 막대의 칸 위치. 칸 너비는 모두 같고 칸 사이 간격도 같다.
enum SegmentLayout {
    struct Cell: Equatable {
        let x: Double
        let width: Double
    }

    /// 막대 너비 안에 칸 `count`개를 둔다. 간격이 너무 커서 칸 너비가 0 이하가 되면 빈 배열(그릴 것이 없다).
    static func cells(barWidth: Double, gap: Double, count: Int = SegmentedFill.cellCount) -> [Cell] {
        guard count > 0, barWidth.isFinite, gap.isFinite, gap >= 0 else { return [] }
        let cellWidth = (barWidth - gap * Double(count - 1)) / Double(count)
        guard cellWidth > 0 else { return [] }
        return (0..<count).map { Cell(x: Double($0) * (cellWidth + gap), width: cellWidth) }
    }
}
