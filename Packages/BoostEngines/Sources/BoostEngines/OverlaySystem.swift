/// 창을 띄우고 EDR을 요청하는 부분. 실제 구현은 `WindowOverlaySystem`이고, 테스트는 가짜로 바꾼다.
/// 테스트가 화면을 바꾸지 않게 하려고 엔진의 계산과 떼어 둔다. (#22)
@MainActor
protocol OverlaySystem: AnyObject {
    /// 내장 디스플레이의 NSScreen EDR 값. 내장 디스플레이가 없으면 nil. 화면을 바꾸지 않는다.
    func builtInScreen() -> ScreenEDRValues?
    /// 오버레이를 띄우거나 내용을 바꾼다. 실패하면 던지고, 정리는 엔진이 `hide()`로 한다.
    func show(_ frame: OverlayFrame, configuration: OverlayConfiguration) throws(BoostEngineError)
    /// 화면 갱신마다 불리는 처리기. 엔진이 정한다. nil이면 화면 갱신 신호를 받지 않는다(`once`).
    /// 처리기를 정한 뒤 `show`가 성공하면 신호가 시작되고, `hide()`가 멈춘다.
    var onRefresh: (@MainActor () -> Void)? { get set }
    /// 마지막으로 띄운 내용을 같은 모양으로 다시 그린다. 그렸으면 true, 건너뛰었으면(drawable 없음 등) false.
    /// 던지지 않는다. 띄운 것이 없으면 false다.
    func redraw(_ frame: OverlayFrame) -> Bool
    /// 오버레이를 없앤다. 아무것도 띄우지 않았을 때도 안전해야 한다.
    func hide()
}

/// NSScreen의 EDR 값 세 개
struct ScreenEDRValues: Equatable, Sendable {
    var edrCurrent: Double
    var edrPotential: Double
    var edrReference: Double
}

/// 오버레이에 그릴 것. 값은 모두 선형이고 R = G = B다.
struct OverlayFrame: Equatable, Sendable {
    /// 배율 k (= targetNits ÷ 500)
    let factor: Double
    let content: OverlayConfiguration.Content
    /// 그릴 화소 값(곱하지 않은 값)
    let pixelValue: Double
    /// 불투명도. 곱하기는 1, 덧칠은 0.5
    let alpha: Double
    /// `contentsHeadroom`에 넣을 값. nil이면 설정하지 않는다(0).
    let contentsHeadroom: Double?

    init(factor: Double, content: OverlayConfiguration.Content, configuration: OverlayConfiguration) {
        self.factor = factor
        self.content = content
        switch content {
        case .factor: pixelValue = factor
        case .headroomOnly: pixelValue = 1.0
        }
        switch configuration.compositing {
        case .multiply: alpha = 1.0
        case .over: alpha = OverlayEngine.overAlpha
        }
        switch configuration.headroom {
        case .unset: contentsHeadroom = nil
        case .match: contentsHeadroom = factor
        }
    }
}
