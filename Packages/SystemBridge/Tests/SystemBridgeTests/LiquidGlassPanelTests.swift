import AppKit
import Testing
@testable import SystemBridge

/// 창을 화면에 올리지 않고(`orderFront` 없이) 확인한다. 화면에 보이는 모습은 사용자가 본다.
@MainActor
@Suite("LiquidGlassPanel (늘 활성 모습·모양 그림·창 뒤 흐림)")
struct LiquidGlassPanelTests {
    func makePanel() -> LiquidGlassPanel {
        LiquidGlassPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 44),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    }

    // MARK: 늘 활성 모습

    @Test("활성 모습을 묻는 네 메서드가 모두 true이고, 런타임에도 이 클래스가 답한다")
    func alwaysActiveLook() {
        let panel = makePanel()
        #expect(panel._hasActiveAppearance())
        #expect(panel._hasActiveAppearanceIgnoringKeyFocus())
        #expect(panel._hasKeyAppearance())
        #expect(panel._hasMainAppearance())
        // AppKit이 이름으로 부르는 길(Objective-C 런타임)에도 보여야 한다.
        for name in ["_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasKeyAppearance", "_hasMainAppearance", "_cornerMask"] {
            #expect(panel.responds(to: Selector((name))), "\(name)을 런타임이 찾지 못함")
        }
    }

    @Test("키·메인 창이 되는 실제 상태는 바뀌지 않는다")
    func realStateUnchanged() {
        let panel = makePanel()
        #expect(!panel.isKeyWindow)
        #expect(!panel.isMainWindow)
    }

    // MARK: 모양 그림

    @Test("반지름을 정하기 전에는 모양 그림이 없다")
    func noMaskByDefault() {
        let panel = makePanel()
        #expect(panel._cornerMask() == nil)
        #expect(panel.cornerRadius == nil)
    }

    @Test("모양 그림은 nil이 아니고, 크기와 capInsets가 반지름에 맞는다", arguments: [12.0, 22.0, 24.5, 40.0])
    func maskShape(radius: Double) throws {
        let panel = makePanel()
        panel.setCornerRadius(radius)
        let image = try #require(panel._cornerMask())
        let inset = ceil(radius)
        #expect(image.size == NSSize(width: inset * 2 + 1, height: inset * 2 + 1))
        let caps = image.capInsets
        #expect(caps.top == inset && caps.left == inset && caps.bottom == inset && caps.right == inset)
        #expect(image.resizingMode == .stretch)
        #expect(panel.cornerRadius == radius)
    }

    @Test("모양 그림의 네 귀퉁이는 비고 가운데는 찬다(안쪽이 칠해진 둥근 모양)")
    func maskPixels() throws {
        let panel = makePanel()
        panel.setCornerRadius(22)
        let image = try #require(panel._cornerMask())
        let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let last = bitmap.pixelsWide - 1
        for (x, y) in [(0, 0), (last, 0), (0, last), (last, last)] {
            #expect(try #require(bitmap.colorAt(x: x, y: y)).alphaComponent == 0, "귀퉁이 (\(x), \(y))가 비어 있지 않음")
        }
        #expect(try #require(bitmap.colorAt(x: last / 2, y: last / 2)).alphaComponent == 1)
        // 변의 가운데는 찬다(캡슐의 곧은 변)
        #expect(try #require(bitmap.colorAt(x: last / 2, y: 0)).alphaComponent > 0.9)
        #expect(try #require(bitmap.colorAt(x: 0, y: last / 2)).alphaComponent > 0.9)
    }

    @Test("같은 반지름이면 그림을 다시 만들지 않고, 다르면 새로 만든다")
    func maskCaching() throws {
        let panel = makePanel()
        panel.setCornerRadius(22)
        let first = try #require(panel._cornerMask())
        panel.setCornerRadius(22)
        #expect(panel._cornerMask() === first)
        panel.setCornerRadius(18)
        #expect(panel._cornerMask() !== first)
    }

    @Test("0 이하나 숫자가 아닌 반지름은 모양 그림을 없앤다", arguments: [0.0, -5.0, Double.nan, .infinity])
    func invalidRadiusClears(radius: Double) {
        let panel = makePanel()
        panel.setCornerRadius(22)
        #expect(panel._cornerMask() != nil)
        panel.setCornerRadius(radius)
        #expect(panel._cornerMask() == nil)
        #expect(panel.cornerRadius == nil)
    }

    @Test("모양 그림은 다른 스레드에서 읽어도 안전하다")
    func maskReadFromOtherThread() async throws {
        let panel = makePanel()
        panel.setCornerRadius(22)
        // 창 서버가 다른 스레드에서 묻는 상황: 격리 없이 불러 본다.
        nonisolated(unsafe) let unsafePanel = panel
        let ok = await Task.detached { unsafePanel._cornerMask() != nil && unsafePanel._hasActiveAppearance() }.value
        #expect(ok)
    }

    // MARK: 창 뒤 흐림

    @Test("창 번호가 없으면(화면에 올리기 전) 흐림은 false를 돌려주고 죽지 않는다", arguments: [0, 10, 40, -3])
    func blurWithoutWindowNumber(radius: Int) {
        let panel = makePanel()
        #expect(panel.windowNumber <= 0)
        #expect(!panel.setBackgroundBlur(radius: radius))
    }

    @Test("흐림 함수는 창 번호가 틀려도 죽지 않는다")
    func blurApplyDoesNotCrash() {
        // 있는 함수에 없는 창 번호를 줘도 false(오류 코드)이거나 true일 뿐 죽지 않는다.
        _ = WindowBlur.apply(radius: 10, windowNumber: Int.max)
        #expect(!WindowBlur.apply(radius: 10, windowNumber: 0))
        #expect(!WindowBlur.apply(radius: 10, windowNumber: -1))
        #expect(LiquidGlassPanel.isBackgroundBlurAvailable == WindowBlur.isAvailable)
    }
}
