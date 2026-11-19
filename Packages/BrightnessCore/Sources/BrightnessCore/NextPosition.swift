import Foundation

/// 밝기 키 방향.
public enum BrightnessKeyDirection: Sendable {
    case up
    case down
}

/// 위치 1.0당 칸 수. 일반 키 한 칸은 1/16, 세밀 키 한 칸은 1/64이다 (FR-2).
let stepsPerPosition: Double = 16
let fineStepsPerPosition: Double = 64

/// 일반 키가 칸에 맞출 때 쓰는 ε (칸 단위). 위치로는 1/128이다 (#14).
/// 0-4 관찰 범위(0.07 ≤ ε < 0.25칸, #13) 안의 값이고, macOS의 정확한 값은 모른다.
let keySnapEpsilon: Double = 0.125

/// 읽은 위치를 1/64 칸 값으로 볼 허용 오차 (위치 단위). Float 1 ulp(약 6e-8)보다 넉넉히 크다 (#11).
let fineGridSnapTolerance: Double = 1e-6

/// 현재 위치에서 밝기 키를 한 번 눌렀을 때의 다음 위치. (FR-2, #4, #11, #14)
///
/// - 한 칸은 1/16, 세밀 조절(Option+Shift)은 1/64. 결과는 0.0–2.0으로 맞춘다.
/// - 범위 밖 입력은 가장 가까운 끝값으로 맞춘 뒤 움직인다.
/// - 입력이 1/64 칸에서 1e-6 안이면 그 칸 값으로 보고 계산한다. macOS가 저장한 Float의 1 ulp 어긋남을 없앤다 (#11).
/// - 일반 키는 macOS처럼 칸에 맞춘 뒤 한 칸 움직인다: floor(칸 + ε) ± 1. 결과는 늘 k/16이다 (#11).
///   ε = 0.125칸은 0-4 관찰 범위(0.07 ≤ ε < 0.25칸) 안에서 고른 값이다 (#14).
/// - 세밀 키는 칸에 맞추지 않고 정확히 1/64를 더하거나 뺀다 (#11).
/// - NaN이면 nil. `boostFactor`와 달리 값을 바꿔 주지 않고 거부해, 버그를 개발 중에 드러낸다 (#4).
public func nextPosition(
    from position: Double,
    direction: BrightnessKeyDirection,
    fine: Bool
) -> Double? {
    guard !position.isNaN else { return nil }

    let clamped = min(max(position, 0.0), maxPosition)
    let start = snappedToFineGrid(clamped)
    let offset: Double = switch direction {
    case .up: 1
    case .down: -1
    }
    let moved = if fine {
        start + offset / fineStepsPerPosition
    } else {
        (snappedStep(of: start) + offset) / stepsPerPosition
    }
    return min(max(moved, 0.0), maxPosition)
}

/// 일반 키가 맞출 칸 번호: floor(칸 + ε). 칸 = 위치 × 16 (#11).
private func snappedStep(of position: Double) -> Double {
    (position * stepsPerPosition + keySnapEpsilon).rounded(.down)
}

/// 가장 가까운 1/64 칸과의 차이가 허용 오차보다 작으면 그 칸 값을, 아니면 입력을 그대로 돌려준다 (#11).
/// 일반 키에도 쓴다. macOS가 돌려준 Float 1 ulp 어긋남(예: 14/16 = 0.87499994)을 칸 값으로 되돌려,
/// 일반 키도 칸 위치에서 정확히 계산하게 한다 (#14).
private func snappedToFineGrid(_ position: Double) -> Double {
    let nearest = (position * fineStepsPerPosition).rounded() / fineStepsPerPosition
    return abs(position - nearest) < fineGridSnapTolerance ? nearest : position
}
