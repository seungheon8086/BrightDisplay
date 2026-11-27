import CoreGraphics
import Testing
@testable import AppIntegration

// 설정 창 OSD 탭 나누기와 스크롤 (#75)

// MARK: - 탭별 되돌리기

@Suite("설정 창 탭별 기본으로")
struct OSDSettingsTabResetTests {
    /// 모양·표시 두 탭의 값을 모두 기본이 아닌 값으로 바꾼 설정
    private var customized: OSDAppearance {
        OSDAppearance(
            glass: .regular, tint: 0.7, blur: 0.3, appearance: .light,
            rim: .init(on: false, width: 3, top: 1, bottom: 0, angle: 200),
            followsReduceTransparency: false, followsIncreaseContrast: false, followsReduceMotion: true,
            boostColor: "#32D74BFF", menuSliderUsesBoostColor: false, screen: .menuBarScreen, showsOverFullScreen: false,
            capsuleWidth: 380, capsuleHeight: 45
        )
    }

    @Test("기본값은 두 탭 모두 기본이다")
    func defaultIsDefault() {
        #expect(OSDAppearance().lookIsDefault)
        #expect(OSDAppearance().displayIsDefault)
    }

    @Test("모양 탭 값 하나만 달라도 모양 탭은 기본이 아니고, 표시 탭은 그대로 기본이다")
    func lookChangeIsLookOnly() {
        var a = OSDAppearance(); a.glass = .regular; #expect(!a.lookIsDefault && a.displayIsDefault)
        a = OSDAppearance(); a.rim.angle = 10; #expect(!a.lookIsDefault && a.displayIsDefault)
        a = OSDAppearance(); a.capsuleWidth = 306; #expect(!a.lookIsDefault && a.displayIsDefault)
        a = OSDAppearance(); a.capsuleHeight = 59.5; #expect(!a.lookIsDefault && a.displayIsDefault)
    }

    @Test("표시 탭 값 하나만 달라도 표시 탭은 기본이 아니고, 모양 탭은 그대로 기본이다")
    func displayChangeIsDisplayOnly() {
        var a = OSDAppearance(); a.followsReduceTransparency = false; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.followsIncreaseContrast = false; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.followsReduceMotion = true; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.boostColor = "#32D74BFF"; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.menuSliderUsesBoostColor = false; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.screen = .mouseScreen; #expect(!a.displayIsDefault && a.lookIsDefault)
        a = OSDAppearance(); a.showsOverFullScreen = false; #expect(!a.displayIsDefault && a.lookIsDefault)
    }

    @Test("모양 탭 기본으로: 재질과 크기만 돌리고 표시 탭 값은 그대로 둔다")
    func resetLookKeepsDisplay() {
        var a = customized
        a.resetLook()
        #expect(a.lookIsDefault)
        #expect(a.glass == .clear && a.tint == -0.3 && a.blur == 0 && a.appearance == .dark && a.rim == .init())
        #expect(a.capsuleSize == CGSize(width: 305, height: 60))
        // 표시 탭 값은 그대로
        let before = customized
        #expect(a.followsReduceTransparency == before.followsReduceTransparency)
        #expect(a.followsIncreaseContrast == before.followsIncreaseContrast)
        #expect(a.followsReduceMotion == before.followsReduceMotion)
        #expect(a.boostColor == before.boostColor)
        #expect(a.menuSliderUsesBoostColor == before.menuSliderUsesBoostColor)
        #expect(a.screen == before.screen)
        #expect(a.showsOverFullScreen == before.showsOverFullScreen)
        #expect(!a.displayIsDefault)
    }

    @Test("표시 탭 기본으로: 접근성·막대·표시만 돌리고 모양 탭 값은 그대로 둔다")
    func resetDisplayKeepsLook() {
        var a = customized
        a.resetDisplay()
        #expect(a.displayIsDefault)
        #expect(a.followsReduceTransparency && a.followsIncreaseContrast && !a.followsReduceMotion)
        #expect(a.boostColor == "#FF9F0AFF" && a.menuSliderUsesBoostColor)
        #expect(a.screen == .builtIn && a.showsOverFullScreen)
        // 모양 탭 값은 그대로
        let before = customized
        #expect(a.glass == before.glass && a.tint == before.tint && a.blur == before.blur)
        #expect(a.appearance == before.appearance && a.rim == before.rim)
        #expect(a.capsuleSize == before.capsuleSize)
        #expect(!a.lookIsDefault)
    }

    @Test("두 탭을 모두 돌리면 설정 전체가 기본값이다(빠진 항목이 없다)")
    func bothTabsCoverEverything() {
        var a = customized
        a.resetLook()
        a.resetDisplay()
        #expect(a == OSDAppearance())
    }

    @Test("이미 기본이면 되돌려도 그대로다")
    func resetOnDefaultIsNoop() {
        var a = OSDAppearance()
        a.resetLook()
        a.resetDisplay()
        #expect(a == OSDAppearance())
    }
}

// MARK: - 창 높이 계산

@Suite("설정 창 높이 계산")
struct SettingsWindowSizingTests {
    /// 메뉴바를 뺀 MacBook Pro 16" 기본 해상도 화면(1728 × 1117)에서 메뉴바 약 33pt, Dock 없음이라고 본 값
    private let visible = CGRect(x: 0, y: 0, width: 1728, height: 1084)

    @Test("창 최대 높이 = 화면 높이 − 40")
    func maxWindowHeight() {
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 1084) == 1044)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 700) == 660)
    }

    @Test("아주 작은 화면에서도 200pt 아래로 내려가지 않는다. 숫자가 아니어도 같다")
    func maxWindowHeightFloor() {
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 240) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 239.9) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 100) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 0) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: -50) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: .nan) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: .infinity) == 200)
    }

    @Test("경계: 화면 − 40이 딱 200이면 200, 그보다 1pt 크면 그대로")
    func maxWindowHeightBoundary() {
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 240) == 200)
        #expect(SettingsWindowSizing.maxWindowHeight(visibleHeight: 241) == 201)
    }

    @Test("내용 최대 높이 = 창 최대 높이 − 제목 막대·도구 막대")
    func maxContentHeight() {
        #expect(SettingsWindowSizing.maxContentHeight(visibleHeight: 1084, chromeHeight: 88) == 956)
        #expect(SettingsWindowSizing.maxContentHeight(visibleHeight: 700, chromeHeight: 88) == 572)
    }

    @Test("막대 높이가 이상해도 음수가 되지 않고, 음수 막대 높이는 0으로 본다")
    func maxContentHeightOddChrome() {
        #expect(SettingsWindowSizing.maxContentHeight(visibleHeight: 240, chromeHeight: 500) == 0)
        #expect(SettingsWindowSizing.maxContentHeight(visibleHeight: 700, chromeHeight: -10) == 660)
    }

    @Test("화면 안에 들어오는 창은 위쪽·왼쪽 끝을 그대로 두고 크기만 바뀐다")
    func fitsKeepsTopLeft() {
        let current = CGRect(x: 400, y: 600, width: 520, height: 368)  // 위쪽 끝 968
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 700), visible: visible)
        #expect(frame == CGRect(x: 400, y: 268, width: 520, height: 700))
        #expect(frame.maxY == current.maxY && frame.minX == current.minX)
    }

    @Test("내용이 화면보다 길면 화면 − 40으로 자른다")
    func tallIsClamped() {
        let current = CGRect(x: 400, y: 500, width: 520, height: 368)  // 위쪽 끝 868
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 2000), visible: visible)
        #expect(frame.height == 1044)
        #expect(frame.width == 520)
    }

    @Test("자른 창이 화면 아래로 빠져나가면 위로 올려 화면 안에 둔다")
    func movedUpWhenBelowScreen() {
        let current = CGRect(x: 400, y: 100, width: 520, height: 300)  // 위쪽 끝 400, 늘리면 아래가 화면 밖
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 800), visible: visible)
        #expect(frame.height == 800)
        #expect(frame.minY == visible.minY)
        #expect(frame.maxY == 800)
    }

    @Test("딱 화면 아래 끝에 닿는 창은 옮기지 않고, 1pt라도 나가면 올린다")
    func exactlyAtBottomIsNotMoved() {
        // 위쪽 끝 1044, 높이 1044 → 아래 끝이 0에 딱 닿는다
        let touching = SettingsWindowSizing.topAnchoredFrame(
            current: CGRect(x: 0, y: 744, width: 520, height: 300), size: CGSize(width: 520, height: 1044), visible: visible)
        #expect(touching.minY == 0 && touching.maxY == 1044)
        // 위쪽 끝 1043, 높이 1044 → 아래 끝이 −1이라 0으로 올린다
        let over = SettingsWindowSizing.topAnchoredFrame(
            current: CGRect(x: 0, y: 743, width: 520, height: 300), size: CGSize(width: 520, height: 1044), visible: visible)
        #expect(over.minY == 0 && over.maxY == 1044)
    }

    @Test("위쪽이 화면 위로 나가 있으면 내려서 화면 안에 둔다")
    func movedDownWhenAboveScreen() {
        let current = CGRect(x: 0, y: 900, width: 520, height: 300)  // 위쪽 끝 1200 > 1084
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 500), visible: visible)
        #expect(frame.maxY == visible.maxY)
        #expect(frame.height == 500)
    }

    @Test("원점이 (0, 0)이 아닌 화면에서도 그 화면 안에 둔다")
    func offsetScreen() {
        let second = CGRect(x: 1728, y: -200, width: 1920, height: 1050)  // 위쪽 끝 850
        let current = CGRect(x: 2000, y: -150, width: 520, height: 300)  // 위쪽 끝 150
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 900), visible: second)
        #expect(frame.height == 900)
        #expect(frame.minY == second.minY)
        #expect(frame.minX == 2000)
        let clamped = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 5000), visible: second)
        #expect(clamped.height == 1010)
        #expect(clamped.minY >= second.minY && clamped.maxY <= second.maxY)
    }

    @Test("화면을 모르면(nil) 자르지도 옮기지도 않는다")
    func unknownScreen() {
        let current = CGRect(x: 10, y: 20, width: 520, height: 300)
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: 5000), visible: nil)
        #expect(frame == CGRect(x: 10, y: 320 - 5000, width: 520, height: 5000))
    }

    @Test("자른 높이와 내용 최대 높이는 같은 기준이다(내용이 최대 높이면 창이 최대 높이다)")
    func contentAndWindowAgree() {
        let chrome: CGFloat = 88
        let maxContent = SettingsWindowSizing.maxContentHeight(visibleHeight: visible.height, chromeHeight: chrome)
        let current = CGRect(x: 0, y: 300, width: 520, height: 368)
        let frame = SettingsWindowSizing.topAnchoredFrame(current: current, size: CGSize(width: 520, height: maxContent + chrome), visible: visible)
        #expect(frame.height == SettingsWindowSizing.maxWindowHeight(visibleHeight: visible.height))
    }
}
