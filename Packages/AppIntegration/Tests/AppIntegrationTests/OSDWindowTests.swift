import AppKit
import SystemBridge
import Testing
@testable import AppIntegration

/// OSD 창의 뷰 구조. 화면에 띄우지 않고 창만 만들어 확인한다(`orderFront`는 부르지 않는다).
/// 굴절이 실제로 그려지는지는 화면에서만 알 수 있어 사용자가 본다.
@Suite("OSD 창 구조")
@MainActor
struct OSDWindowTests {
    private let glassLook = OSDResolvedLook(showsGlass: true, rim: .off, animates: true)
    private let solidLook = OSDResolvedLook(showsGlass: false, rim: .off, animates: true)

    /// content 안: 아이콘·막대·테두리 순서(테두리가 맨 위)
    private func expectContentLayers(_ window: OSDWindow) {
        let names = window.content.subviews.map { String(describing: type(of: $0)) }
        #expect(names == ["NSImageView", "OSDBarView", "OSDRimView"])
    }

    @Test("처음에는 유리가 창의 바닥 뷰이고 content가 유리 안에 있다")
    func initialGlass() {
        let window = OSDWindow()
        #expect(window.contentView === window.glassView)
        #expect(window.glassView.contentView === window.content)
        #expect(window.solidView.superview == nil)
        expectContentLayers(window)
    }

    @Test("유리 모드로 apply해도 구조는 그대로다")
    func applyGlass() {
        let window = OSDWindow()
        window.apply(OSDAppearance(), look: glassLook)
        #expect(window.contentView === window.glassView)
        #expect(window.glassView.contentView === window.content)
        #expect(!window.glassView.isHidden)
        expectContentLayers(window)
    }

    @Test("불투명 모드로 바꾸면 solidView가 바닥 뷰이고 같은 content가 옮겨 간다")
    func switchToSolid() {
        let window = OSDWindow()
        let content = window.content
        window.apply(OSDAppearance(), look: solidLook)
        #expect(window.contentView === window.solidView)
        #expect(window.content === content)
        #expect(content.superview === window.solidView)
        #expect(window.glassView.contentView == nil)
        expectContentLayers(window)
    }

    @Test("다시 유리 모드로 돌아온다")
    func backToGlass() {
        let window = OSDWindow()
        window.apply(OSDAppearance(), look: solidLook)
        window.apply(OSDAppearance(), look: glassLook)
        #expect(window.contentView === window.glassView)
        #expect(window.glassView.contentView === window.content)
        #expect(window.content.superview !== window.solidView)
        #expect(window.solidView.subviews.isEmpty)
        expectContentLayers(window)
    }

    @Test("같은 모드로 여러 번 apply해도 content가 중복되지 않는다")
    func repeatedApply() {
        let window = OSDWindow()
        for look in [solidLook, solidLook, glassLook, glassLook, solidLook, glassLook] {
            window.apply(OSDAppearance(), look: look)
            expectContentLayers(window)
        }
    }

    @Test("유리와 창의 alpha는 바꾸지 않는다(색조·흐림을 바꿔도)")
    func alphaUntouched() {
        let window = OSDWindow()
        window.alphaValue = 1
        var appearance = OSDAppearance(tint: 0.5, blur: 0.5)
        for look in [glassLook, solidLook, glassLook] {
            window.apply(appearance, look: look)
            #expect(window.glassView.alphaValue == 1)
            #expect(window.solidView.alphaValue == 1)
            #expect(window.alphaValue == 1)
            appearance.tint = -appearance.tint
        }
    }

    @Test("색조는 유리의 tintColor가 된다(MonitorTool과 같게 ×0.85)")
    func tintColorOnGlass() throws {
        let window = OSDWindow()
        let cases: [(tint: Double, white: Double?, alpha: Double?)] = [
            (-1, 0, 0.85), (-0.25, 0, 0.2125), (0, nil, nil), (0.5, 1, 0.425), (1, 1, 0.85),
        ]
        for c in cases {
            window.apply(OSDAppearance(tint: c.tint), look: glassLook)
            guard let white = c.white, let alpha = c.alpha else {
                #expect(window.glassView.tintColor == nil, "tint \(c.tint)")
                continue
            }
            let color = try #require(window.glassView.tintColor?.usingColorSpace(.genericGray), "tint \(c.tint)")
            #expect(abs(color.whiteComponent - white) < 1e-6, "tint \(c.tint)")
            #expect(abs(color.alphaComponent - alpha) < 1e-6, "tint \(c.tint)")
        }
    }

    @Test("유리 종류: 투명은 .clear, 기본은 .regular")
    func glassStyle() {
        let window = OSDWindow()
        window.apply(OSDAppearance(glass: .clear), look: glassLook)
        #expect(window.glassView.style == .clear)
        window.apply(OSDAppearance(glass: .regular), look: glassLook)
        #expect(window.glassView.style == .regular)
    }

    @Test("창은 늘 활성 모습이고 캡슐 모양 그림을 가진다")
    func glassPanelFeatures() throws {
        let window = OSDWindow()
        // 늘 활성 모습·모양 그림은 SystemBridge의 LiquidGlassPanel이 한다(그 테스트가 확인). 여기서는 이 창이 그 클래스를 잇는지만 본다.
        #expect(window is LiquidGlassPanel)
        #expect(window.cornerRadius == Optional(Double(OSDGeometry.defaultCapsuleSize.height / 2)))
        #expect(window.cornerMaskImage != nil)
        // 보이는 상태와 키 창 여부는 그대로다(키 창이 되지 않는다)
        #expect(!window.canBecomeKey && !window.canBecomeMain)
    }

    @Test("화면에 올리기 전에는 흐림을 걸지 않고 apply가 죽지 않는다")
    func blurBeforeShown() {
        let window = OSDWindow()
        #expect(window.windowNumber <= 0)
        window.apply(OSDAppearance(blur: 1), look: glassLook)
        window.apply(OSDAppearance(blur: 0), look: solidLook)
    }

    @Test("content는 wantsLayer를 켜지 않는다")
    func contentIsPlain() {
        let window = OSDWindow()
        #expect(!window.content.wantsLayer)
    }
}
