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

    /// 캡슐 너비·높이를 기본값(305 × 60)으로 되돌린다. 재질(`resetMaterial`)과는 따로다: 크기는 재질이 아니다. (#75)
    public mutating func resetCapsuleSize() {
        capsuleWidth = Self.defaultCapsuleWidth
        capsuleHeight = Self.defaultCapsuleHeight
    }

    /// 캡슐 너비·높이가 모두 기본값인가. "기본 크기로" 버튼을 끌지 정한다.
    public var capsuleSizeIsDefault: Bool {
        capsuleWidth == Self.defaultCapsuleWidth && capsuleHeight == Self.defaultCapsuleHeight
    }

    /// 재질 상자에 있는 값(유리·색조·배경 흐림·밝음어두움·테두리)만 기본값으로 되돌린다.
    /// 접근성·막대 색·표시 설정은 그대로 둔다.
    public mutating func resetMaterial() {
        let defaults = OSDAppearance()
        glass = defaults.glass
        tint = defaults.tint
        blur = defaults.blur
        appearance = defaults.appearance
        rim = defaults.rim
    }

    /// 재질 상자의 값이 모두 기본값인가. "기본으로" 버튼을 끌지 정한다.
    public var materialIsDefault: Bool {
        var reset = self
        reset.resetMaterial()
        return reset == self
    }

    // MARK: 설정 창 탭별 되돌리기 (#75)

    /// 설정 창 "OSD 모양" 탭의 값(재질과 캡슐 크기)을 기본값으로 되돌린다. "OSD 표시" 탭의 값은 그대로 둔다.
    public mutating func resetLook() {
        resetMaterial()
        resetCapsuleSize()
    }

    /// "OSD 모양" 탭의 값이 모두 기본값인가. 그 탭의 "이 탭 기본으로" 버튼을 끌지 정한다.
    public var lookIsDefault: Bool {
        materialIsDefault && capsuleSizeIsDefault
    }

    /// 설정 창 "OSD 표시" 탭의 값(접근성 따르기 셋, 덧입힘 색·메뉴 슬라이더 색, 표시 화면·전체 화면 위 표시)을
    /// 기본값으로 되돌린다. "OSD 모양" 탭의 값은 그대로 둔다.
    public mutating func resetDisplay() {
        let defaults = OSDAppearance()
        followsReduceTransparency = defaults.followsReduceTransparency
        followsIncreaseContrast = defaults.followsIncreaseContrast
        followsReduceMotion = defaults.followsReduceMotion
        boostColor = defaults.boostColor
        menuSliderUsesBoostColor = defaults.menuSliderUsesBoostColor
        screen = defaults.screen
        showsOverFullScreen = defaults.showsOverFullScreen
    }

    /// "OSD 표시" 탭의 값이 모두 기본값인가.
    public var displayIsDefault: Bool {
        var reset = self
        reset.resetDisplay()
        return reset == self
    }
}
