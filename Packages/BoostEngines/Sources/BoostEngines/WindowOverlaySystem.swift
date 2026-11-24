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
    /// 뷰의 레이어. `filterOn == .root`이면 `contentLayer`와 같은 레이어다.
    private var rootLayer: CALayer?
    /// 그리는 레이어(곱하기 필터가 걸리는 레이어)
    private var contentLayer: CALayer?
    /// 창을 새로 만들 때마다 1 늘린다. 지난 창의 "첫 화면" 신호가 새 창을 보이게 하지 않도록 확인하는 데 쓴다.
    private var windowGeneration = 0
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

        let windowFrame = Self.windowFrame(screenFrame: screen.frame, area: configuration.area, inset: configuration.inset)
        let isNewWindow = self.panel == nil
        let panel = self.panel ?? makePanel(deferringReveal: configuration.reveal == .deferred)
        self.panel = panel
        panel.setFrame(windowFrame, display: false)

        // 새 창을 deferred로 띄울 때만, 첫 화면이 나가면 alphaValue를 1로 바꾸는 신호를 만든다.
        var onFirstFrame: (@Sendable () -> Void)?
        if isNewWindow, configuration.reveal == .deferred {
            windowGeneration += 1
            let generation = windowGeneration
            onFirstFrame = { [weak self] in
                Task { @MainActor in self?.reveal(generation: generation) }
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let layer = contentLayer ?? makeLayer(path: configuration.path, compositing: configuration.compositing)
        if contentLayer == nil {
            contentLayer = layer
            let root: CALayer
            switch configuration.filterOn {
            case .root:
                root = layer
            case .sublayer:
                root = CALayer()  // 필터가 없는 투명한 일반 레이어
                root.isOpaque = false
                root.addSublayer(layer)
            }
            rootLayer = root
            let view = NSView(frame: NSRect(origin: .zero, size: windowFrame.size))
            view.layer = root  // layer-hosting 뷰: 뷰의 레이어를 직접 정한다.
            view.wantsLayer = true
            panel.contentView = view
        }
        let bounds = CGRect(origin: .zero, size: windowFrame.size)
        rootLayer?.frame = bounds
        layer.frame = bounds
        layer.contentsScale = screen.backingScaleFactor
        layer.contentsHeadroom = CGFloat(frame.contentsHeadroom ?? 0)

        if let metalLayer = layer as? CAMetalLayer {
            try drawMetal(frame, in: metalLayer, scale: screen.backingScaleFactor, onPresented: onFirstFrame)
        } else {
            try drawColor(frame, in: layer)
            if let onFirstFrame {
                CATransaction.setCompletionBlock(onFirstFrame)
            }
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        guard let panel else {
            rootLayer = nil
            contentLayer = nil
            return
        }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
        rootLayer = nil
        contentLayer = nil
        CATransaction.flush()  // 창 제거를 바로 WindowServer에 보낸다.
    }

    // MARK: - 창

    /// 첫 화면이 나간 뒤 창을 보이게 한다. 그 사이에 창이 닫혔거나 새로 만들어졌으면 아무것도 하지 않는다.
    private func reveal(generation: Int) {
        guard generation == windowGeneration, let panel else { return }
        panel.alphaValue = 1
    }

    private func makePanel(deferringReveal: Bool) -> NSPanel {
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
        panel.alphaValue = deferringReveal ? 0 : 1  // deferred: 첫 화면이 나간 뒤 reveal이 1로 바꾼다.
        panel.isReleasedWhenClosed = false
        // sharingType은 기본값 그대로 둔다(캡처 시험 T4는 범위 밖).
        return panel
    }

    /// 시험 옵션 `--inset 1`이 줄이는 크기(pt). 가장자리마다 이만큼 줄인다.
    nonisolated static let insetPoints: CGFloat = 1

    /// 창 크기. 먼저 덮는 범위(전체, 왼쪽 절반은 너비÷2를 내림)를 구하고, `inset`이면 가장자리마다 1pt씩 줄인다.
    nonisolated static func windowFrame(screenFrame: CGRect, area: OverlayConfiguration.Area, inset: Bool) -> CGRect {
        var frame = screenFrame
        switch area {
        case .full:
            break
        case .left:
            frame.size.width = (screenFrame.width / 2).rounded(.down)
        }
        return inset ? frame.insetBy(dx: insetPoints, dy: insetPoints) : frame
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
    ///
    /// - Parameter onPresented: 이 drawable이 화면에 나간 뒤 불린다. 어느 스레드에서 불릴지 모른다.
    private func drawMetal(
        _ frame: OverlayFrame, in layer: CAMetalLayer, scale: CGFloat, onPresented: (@Sendable () -> Void)?
    ) throws(BoostEngineError) {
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
        if let onPresented {
            drawable.addPresentedHandler { _ in onPresented() }
        }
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
