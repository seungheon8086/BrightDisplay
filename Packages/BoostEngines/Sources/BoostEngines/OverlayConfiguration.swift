/// OverlayEngine의 시험용 설정. 0-5 결과로 기본값을 정하고, 쓰지 않는 변형은 1단계에서 지운다. (#22)
///
/// 원시값(rawValue)은 overlay-lab의 시작 인자와 events.csv에 그대로 쓴다.
public struct OverlayConfiguration: Sendable, Equatable {
    /// EDR을 요청하는 방법 (b-engine-public 4.1)
    public enum EDRPath: String, Sendable, Equatable, CaseIterable {
        /// (가) `CAMetalLayer` EDR + `rgba16Float` + extended linear 색 공간
        case metal
        /// (나) `CALayer.preferredDynamicRange` + headroom 태그 `CGColor`
        case layer
    }

    /// headroom 요청 (b-engine-public 4.3)
    public enum HeadroomMode: String, Sendable, Equatable, CaseIterable {
        /// `contentsHeadroom`을 설정하지 않는다(0 = 태그 없음).
        case unset
        /// `contentsHeadroom` = 배율
        case match
    }

    /// 다른 창과 합성하는 방법 (b-engine-public 4.2)
    public enum Compositing: String, Sendable, Equatable, CaseIterable {
        /// 곱하기(`compositingFilter`)
        case multiply
        /// 비교용 반투명 덧칠(source-over). 색 k, 불투명도 0.5
        case over
    }

    /// 덮는 범위
    public enum Area: String, Sendable, Equatable, CaseIterable {
        /// 내장 화면 전체
        case full
        /// 내장 화면 왼쪽 절반
        case left
    }

    /// 그리는 내용
    public enum Content: String, Sendable, Equatable, CaseIterable {
        /// 화소 값으로 배율 k를 그린다.
        case factor
        /// 화소 1.0을 그리고 headroom h(= targetNits ÷ 500)만 요청한다(overlay-lab `edr` 명령).
        case headroomOnly = "headroom-only"
    }

    public var path: EDRPath
    public var headroom: HeadroomMode
    public var compositing: Compositing
    public var area: Area
    /// `apply(targetNits:)`가 쓰는 내용. `apply(targetNits:content:)`는 호출마다 고른다.
    public var content: Content

    /// 기본값: Metal 레이어, `contentsHeadroom` = k, 곱하기, 화면 전체, 배율 k (#22 Claude 제안 1)
    public init(
        path: EDRPath = .metal,
        headroom: HeadroomMode = .match,
        compositing: Compositing = .multiply,
        area: Area = .full,
        content: Content = .factor
    ) {
        self.path = path
        self.headroom = headroom
        self.compositing = compositing
        self.area = area
        self.content = content
    }
}
