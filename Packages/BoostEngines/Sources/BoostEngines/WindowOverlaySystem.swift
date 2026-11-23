import AppKit
import CoreImage
import Metal
import QuartzCore

/// 실제 오버레이 창. 창 구성은 Apple DTS가 macOS 26에서 시험한 조합(b-engine-public B3-1)을 그대로 쓴다. (#22)
///
/// - 공개 API만 쓴다. 감마 테이블·ColorSync를 바꾸는 호출은 없다 (P4).
/// - 창은 켤 때 만들고 끌 때 닫는다. 꺼진 동안에는 EDR을 요청하는 레이어가 남지 않는다.
@MainActor
final class WindowOverlaySystem: OverlaySystem {
    private var panel: NSPanel?
    private var contentLayer: CALayer?
    private var metalDevice: (any MTLDevice)?
    private var commandQueue: (any MTLCommandQueue)?

    func builtInScreen() -> ScreenEDRValues? {
        Self.findBuiltInScreen().map(Self.edrValues)
    }

    func show(_ frame: OverlayFrame, configuration: OverlayConfiguration) throws(BoostEngineError) {
        guard let screen = Self.findBuiltInScreen() else {
            throw .unavailable(reason: "내장 디스플레이를 찾지 못했다")
        }
        if NSApplication.shared.activationPolicy() != .accessory {
            NSApplication.shared.setActivationPolicy(.accessory)
        }

        let windowFrame = Self.windowFrame(screenFrame: screen.frame, area: configuration.area)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(windowFrame, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let layer = contentLayer ?? makeLayer(path: configuration.path, compositing: configuration.compositing)
        if contentLayer == nil {
            contentLayer = layer
            let view = NSView(frame: NSRect(origin: .zero, size: windowFrame.size))
            view.layer = layer  // layer-hosting 뷰: 뷰의 레이어를 직접 정한다.
            view.wantsLayer = true
            panel.contentView = view
        }
        layer.frame = CGRect(origin: .zero, size: windowFrame.size)
        layer.contentsScale = screen.backingScaleFactor
        layer.contentsHeadroom = CGFloat(frame.contentsHeadroom ?? 0)

        if let metalLayer = layer as? CAMetalLayer {
            try drawMetal(frame, in: metalLayer, scale: screen.backingScaleFactor)
        } else {
            try drawColor(frame, in: layer)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        guard let panel else {
            contentLayer = nil
            return
        }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
        contentLayer = nil
        CATransaction.flush()  // 창 제거를 바로 WindowServer에 보낸다.
    }

    // MARK: - 창

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true  // 클릭 통과
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        // sharingType은 기본값 그대로 둔다(캡처 시험 T4는 범위 밖).
        return panel
    }

    static func windowFrame(screenFrame: CGRect, area: OverlayConfiguration.Area) -> CGRect {
        switch area {
        case .full:
            return screenFrame
        case .left:
            var frame = screenFrame
            frame.size.width = (screenFrame.width / 2).rounded(.down)
            return frame
        }
    }

    // MARK: - 레이어

    private func makeLayer(path: OverlayConfiguration.EDRPath, compositing: OverlayConfiguration.Compositing) -> CALayer {
        let layer: CALayer
        switch path {
        case .metal:
            let metalLayer = CAMetalLayer()
            metalLayer.pixelFormat = .rgba16Float
            metalLayer.wantsExtendedDynamicRangeContent = true
            metalLayer.colorspace = Self.extendedLinearSpace
            metalLayer.framebufferOnly = true
            layer = metalLayer
        case .layer:
            layer = CALayer()
            layer.preferredDynamicRange = .high
        }
        layer.isOpaque = false
        switch compositing {
        case .multiply: layer.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
        case .over: layer.compositingFilter = nil  // nil이면 source-over
        }
        return layer
    }

    /// (가) Metal: 화면 전체를 한 색으로 지우는 렌더 패스 하나로 그린다. 셰이더는 필요 없다.
    private func drawMetal(_ frame: OverlayFrame, in layer: CAMetalLayer, scale: CGFloat) throws(BoostEngineError) {
        if metalDevice == nil {
            metalDevice = MTLCreateSystemDefaultDevice()
            commandQueue = metalDevice?.makeCommandQueue()
        }
        guard let device = metalDevice, let queue = commandQueue else {
            throw .systemFailure(reason: "Metal 장치를 만들지 못했다")
        }
        layer.device = device
        layer.drawableSize = CGSize(width: layer.bounds.width * scale, height: layer.bounds.height * scale)

        guard let drawable = layer.nextDrawable() else {
            throw .systemFailure(reason: "CAMetalLayer drawable을 얻지 못했다")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        // Core Animation은 미리 곱한(premultiplied) 알파를 기대한다.
        let value = frame.pixelValue * frame.alpha
        pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: frame.alpha)

        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else {
            throw .systemFailure(reason: "Metal 명령 버퍼를 만들지 못했다")
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// (나) Core Animation: headroom 태그(= k)가 붙은 배경색으로 그린다.
    private func drawColor(_ frame: OverlayFrame, in layer: CALayer) throws(BoostEngineError) {
        let value = CGFloat(frame.pixelValue)
        guard let space = Self.extendedLinearSpace, let color = CGColor(
            headroom: Float(frame.factor),
            colorSpace: space,
            red: value, green: value, blue: value,
            alpha: CGFloat(frame.alpha)
        ) else {
            throw .systemFailure(reason: "headroom 태그 CGColor를 만들지 못했다")
        }
        layer.backgroundColor = color
    }

    // MARK: - 화면

    private static let extendedLinearSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)

    static func findBuiltInScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let displayID = screen.cgDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(displayID) != 0
        }
    }

    static func edrValues(of screen: NSScreen) -> ScreenEDRValues {
        ScreenEDRValues(
            edrCurrent: Double(screen.maximumExtendedDynamicRangeColorComponentValue),
            edrPotential: Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue),
            edrReference: Double(screen.maximumReferenceExtendedDynamicRangeColorComponentValue)
        )
    }
}
