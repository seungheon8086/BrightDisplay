import Foundation

/// 다시 그리기 일정. 계산만 하고 화면은 건드리지 않는다. (#26)
enum RedrawSchedule {
    /// `burst`에서 값을 바꾼 뒤 화면 갱신마다 그리는 시간(초)
    static let burstSeconds: TimeInterval = 0.5
    /// `burst`가 쉴 때의 다시 그리기 주파수(Hz)
    static let restHertz: Double = 4

    /// 값을 바꾼 뒤 `elapsed`초가 지났을 때, 직전에 그린 시각부터 다음 그리기까지 기다릴 간격(초).
    /// - 0: 화면 갱신마다 그린다.
    /// - nil: 다시 그리지 않는다(`once`).
    /// 정확히 0.5초는 쉬는 구간에 든다(0.5초 "동안"은 0.5초 미만). 음수 경과 시간은 0으로 본다.
    static func interval(redraw: OverlayConfiguration.Redraw, elapsed: TimeInterval) -> TimeInterval? {
        switch redraw {
        case .once:
            return nil
        case .continuous:
            return 0
        case .burst:
            return elapsed < burstSeconds ? 0 : 1 / restHertz
        }
    }
}
