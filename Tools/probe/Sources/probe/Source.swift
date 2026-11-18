/// 무엇을 읽을지. snapshot은 둘 다, watch는 live만 읽는다. (#8)
enum ReadScope: Sendable {
    /// 바뀌는 값.
    case live
    /// 바뀌지 않는 값(공장 보정값, 곡선 계수 등). snapshot에만 보여 준다.
    case constants
}

/// 값을 읽는 곳 하나. NSScreen을 읽으므로 메인 액터에서 돈다. (#8)
@MainActor
protocol Source {
    /// 열 이름 앞에 붙는 접두어. 예: "cbd."
    var prefix: String { get }
    /// snapshot에 보여 줄 이름.
    var title: String { get }

    /// 실패해도 멈추지 않고, 읽지 못한 이유를 결과에 담는다.
    func read(_ scope: ReadScope) -> SourceReading
}
