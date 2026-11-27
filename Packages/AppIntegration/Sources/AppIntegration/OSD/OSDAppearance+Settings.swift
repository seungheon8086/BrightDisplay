import Foundation

/// 메뉴 2색 슬라이더의 부스트 쪽 색 (#63 C2)
public enum MenuSliderBoostColor: Equatable, Sendable {
    /// 지금까지처럼 시스템 주황(`Color.orange`)
    case systemOrange
    /// OSD 덧입힘 색
    case custom(OSDRGBA)
}

/// 설정 창이 쓰는 계산. 화면 없이 테스트하려고 AppKit·SwiftUI 없이 둔다.
extension OSDAppearance {
    /// 메뉴 슬라이더 오른쪽 절반(100–200%)의 색. "메뉴 슬라이더에도 같은 색"이 켜져 있으면 덧입힘 색, 꺼져 있으면 시스템 주황이다.
    public var menuSliderBoostColor: MenuSliderBoostColor {
        menuSliderUsesBoostColor ? .custom(boostRGBA) : .systemOrange
    }

    /// 재질 상자에 있는 값(유리·색조·불투명도·밝음어두움·테두리)만 기본값으로 되돌린다.
    /// 접근성·막대 색·표시 설정은 그대로 둔다.
    public mutating func resetMaterial() {
        let defaults = OSDAppearance()
        glass = defaults.glass
        tint = defaults.tint
        opacity = defaults.opacity
        appearance = defaults.appearance
        rim = defaults.rim
    }

    /// 재질 상자의 값이 모두 기본값인가. "기본으로" 버튼을 끌지 정한다.
    public var materialIsDefault: Bool {
        var reset = self
        reset.resetMaterial()
        return reset == self
    }
}
