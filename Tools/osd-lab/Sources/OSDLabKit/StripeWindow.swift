import AppKit

/// `record stripes`가 영역 뒤에 까는 흑백 줄무늬 창. 유리 뒤에 줄무늬가 비치므로 캡슐 안 줄무늬 대비로 흐림 정도를 잰다.
/// 테두리 없음, 레벨 `.floating`(일반 창 위, OSD 레이어 101 아래), 클릭 통과, 그림자 없음, 활성화하지 않음. 공개 API만 쓴다.
enum StripePattern {
    /// 줄무늬 한 주기(pt): 검정 8 + 흰색 8
    static let period = 16.0
    static let blackWidth = 8.0

    /// 영역 왼쪽 가장자리를 0으로 본 x에서 그 줄이 검정인지.
    static func isBlack(x: Double) -> Bool {
        let phase = x.truncatingRemainder(dividingBy: period)
        return (phase < 0 ? phase + period : phase) < blackWidth
    }
}

@MainActor
final class StripeWindow {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        /// 기본 구현은 창을 메뉴바 아래로 밀어 낸다. 영역이 메뉴바에 걸쳐도 자리를 그대로 지킨다.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private final class StripeView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1).setFill()
            bounds.fill()
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1).setFill()
            var x = 0.0
            while x < bounds.width {
                NSRect(x: x, y: 0, width: min(StripePattern.blackWidth, bounds.width - x), height: bounds.height).fill()
                x += StripePattern.period
            }
        }
    }

    private let panel: Panel
    /// 정하려던 틀(AppKit 좌표)
    let wantedFrame: NSRect

    init(regionInWindowList region: CGRect) {
        wantedFrame = Geometry.appKitFrame(fromWindowListFrame: region, primaryScreenHeight: ScreenTools.primaryScreenHeight())
        panel = Panel(contentRect: wantedFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = true
        panel.backgroundColor = .white
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = StripeView(frame: NSRect(origin: .zero, size: wantedFrame.size))
    }

    var windowNumber: Int { panel.windowNumber }
    /// 지금 틀. 정하려던 틀과 다르면 창 서버가 옮긴 것이다.
    var actualFrame: NSRect { panel.frame }

    func show() {
        panel.setFrame(wantedFrame, display: true)
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}
