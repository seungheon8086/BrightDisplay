import Foundation

/// 밝기 키 방향.
public enum BrightnessKeyDirection: Sendable {
    case up
    case down
}

/// 현재 위치에서 밝기 키를 한 번 눌렀을 때의 다음 위치. (FR-2, #4)
///
/// - 한 칸은 1/16, 세밀 조절(Option+Shift)은 1/64. 결과는 0.0–2.0으로 맞춘다.
/// - 범위 밖 입력은 가장 가까운 끝값으로 맞춘 뒤 움직인다.
/// - 단계 경계가 아닌 위치에서도 정확히 한 칸만큼 더한다 (잠정, 0단계 후 다시 정함).
/// - NaN이면 nil. `boostFactor`와 달리 값을 바꿔 주지 않고 거부해, 버그를 개발 중에 드러낸다 (#4).
public func nextPosition(
    from position: Double,
    direction: BrightnessKeyDirection,
    fine: Bool
) -> Double? {
    guard !position.isNaN else { return nil }

    let step = fine ? 1.0 / 64.0 : 1.0 / 16.0
    let clamped = min(max(position, 0.0), maxPosition)
    let moved = switch direction {
    case .up: clamped + step
    case .down: clamped - step
    }
    return min(max(moved, 0.0), maxPosition)
}
