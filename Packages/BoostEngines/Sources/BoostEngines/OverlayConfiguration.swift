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

    /// 곱하기 필터를 거는 레이어. 흰 화면 원인 후보 1 시험용 (#22)
    public enum FilterTarget: String, Sendable, Equatable, CaseIterable {
        /// layer-hosting 뷰의 레이어(그리는 레이어)에 직접 건다.
        case root
        /// 뷰의 레이어는 투명한 일반 `CALayer`(필터 없음)로 두고, 그리는 레이어를 하위 레이어로 넣어 거기에 건다.
        case sublayer
    }

    /// 새로 만든 창을 화면에 보이는 시점. 흰 화면 원인 후보 2 시험용 (#22)
    public enum Reveal: String, Sendable, Equatable, CaseIterable {
        /// 바로 띄운다.
        case immediate
        /// `alphaValue` 0으로 띄우고, 첫 화면이 화면에 나간 뒤 1로 바꾼다. 창을 새로 만들 때만 적용한다.
        case deferred
    }

    /// 켜져 있는 동안 같은 내용을 다시 그리는 방법. 다시 그리지 않으면 필터가 풀린다는 공개 보고를 시험한다. (#26)
    public enum Redraw: String, Sendable, Equatable, CaseIterable {
        /// 값을 바꿀 때만 그린다(0-5 동작 그대로).
        case once
        /// 켜진 동안 화면 갱신마다 다시 그린다.
        case continuous
        /// 값을 바꾼 뒤 0.5초는 화면 갱신마다, 그 뒤에는 4Hz로 다시 그린다.
        case burst
    }

    public var path: EDRPath
    public var headroom: HeadroomMode
    public var compositing: Compositing
    public var area: Area
    /// `apply(targetNits:)`가 쓰는 내용. `apply(targetNits:content:)`는 호출마다 고른다.
    public var content: Content
    /// 곱하기 필터를 거는 레이어. `compositing`이 `over`이면 필터가 없으므로 레이어 구성만 바뀐다.
    public var filterOn: FilterTarget
    public var reveal: Reveal
    /// true이면 창을 덮는 범위(`area`)보다 가장자리마다 1pt씩 작게 만든다. 흰 화면 원인 후보 3 시험용
    public var inset: Bool
    public var redraw: Redraw

    /// 기본값: Metal 레이어, `contentsHeadroom` = k, 곱하기, 화면 전체, 배율 k (#22 Claude 제안 1).
    /// `filterOn`, `reveal`, `inset`, `redraw`의 기본값은 시험 옵션을 넣기 전의 동작 그대로다.
    public init(
        path: EDRPath = .metal,
        headroom: HeadroomMode = .match,
        compositing: Compositing = .multiply,
        area: Area = .full,
        content: Content = .factor,
        filterOn: FilterTarget = .root,
        reveal: Reveal = .immediate,
        inset: Bool = false,
        redraw: Redraw = .once
    ) {
        self.path = path
        self.headroom = headroom
        self.compositing = compositing
        self.area = area
        self.content = content
        self.filterOn = filterOn
        self.reveal = reveal
        self.inset = inset
        self.redraw = redraw
    }
}
