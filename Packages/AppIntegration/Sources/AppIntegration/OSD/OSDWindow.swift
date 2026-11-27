import AppKit
import QuartzCore
import SystemBridge

/// OSD 창. 테두리 없는 `NSPanel` 하나를 만들어 다시 쓴다. EDR 내용은 그리지 않는다.
/// 비공개 API는 직접 부르지 않는다(P3). 늘 활성 모습·둥근 모양 그림·창 뒤 흐림은 SystemBridge의 `LiquidGlassPanel`이 한다.
///
/// 뷰 구조: 창의 바닥 뷰(`contentView`)가 유리(`NSGlassEffectView`) 또는 불투명 캡슐이고,
/// 아이콘·막대·테두리는 그 안의 `content`에 있다(테두리가 맨 위). 유리가 창의 바닥 뷰여야 가장자리 굴절이 그려진다.
/// 유리 모드에서는 `glassView.contentView = content`, 불투명 모드에서는 `solidView.addSubview(content)`다.
/// 모드가 바뀔 때만 `content`를 옮긴다.
/// 유리의 `alphaValue`는 바꾸지 않는다(투명도를 직접 바꾸면 유리 효과가 약해진다).
///
/// 나타남·사라짐(#78): `OSDAnimator`가 화면 새로 고침마다 세 값을 정해 이 창에 준다.
/// 투명도는 창 `alphaValue`, 크기는 바닥 뷰 layer의 변환(캡슐 가운데 기준 축소만),
/// 위치는 창 틀의 y(기준 틀에서 위로)다. layer를 위로 옮기면 창이 캡슐 크기라 위가 잘리므로 위치는 창 틀로 한다.
@MainActor
final class OSDWindow: LiquidGlassPanel {
    let glassView = NSGlassEffectView()
    let solidView = NSView()
    /// 아이콘·막대·테두리를 품는 평범한 뷰. `wantsLayer`를 켜지 않는다(osd-lab과 같다).
    /// 유리가 자기 `contentView`를 직접 호스팅하고, 테두리는 스스로 layer를 만든다.
    let content = NSView()
    private let iconView = NSImageView()
    private let barView = OSDBarView()
    private let rimView = OSDRimView()
    /// 지금 정한 창 뒤 흐림 반지름. 창이 화면에 올라올 때마다 다시 건다.
    private var backgroundBlurRadius = 0
    /// 지금 캡슐 크기(#75). `setCapsuleSize(_:)`로 바꾼다.
    private(set) var capsuleSize = OSDGeometry.defaultCapsuleSize
    /// 마지막으로 그린 테두리. 크기가 바뀌면 같은 값을 새 크기로 다시 그린다.
    private var rimLook: OSDResolvedLook.Rim = .off
    /// 기준 틀: 위로 올라가기 전의 창 틀. `place(frame:)`이 정하고, 애니메이션은 여기에 y만 더한다.
    private(set) var baseFrame: NSRect
    /// 지금 창 틀에 더해 둔 위쪽 오프셋(pt)
    private var appliedLift: CGFloat = 0
    /// 세 값을 정하는 애니메이터. 테스트가 `tick()`을 직접 부를 수 있다.
    private(set) var animator: OSDAnimator!

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// - Parameters:
    ///   - clock: 애니메이션 시계. 테스트가 가짜로 바꾼다.
    ///   - frameSource: 새로 고침마다 부르는 쪽. 비우면 창의 바닥 뷰에 거는 display link를 쓴다.
    init(
        clock: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        frameSource: (any OSDFrameSource)? = nil
    ) {
        let size = OSDGeometry.defaultCapsuleSize
        baseFrame = NSRect(origin: .zero, size: size)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        // 그림자를 켜면 가장자리에 검은 외곽선이 생긴다(시험으로 확인).
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // 진짜 OSD가 레이어 101이다(`.popUpMenu`).
        level = .popUpMenu
        animationBehavior = .none
        collectionBehavior = Self.collectionBehavior(showsOverFullScreen: true)

        solidView.wantsLayer = true
        solidView.layer?.cornerCurve = .continuous

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: OSDGeometry.iconPointSize, weight: .bold))
        for view in [iconView, barView, rimView] { content.addSubview(view) }

        layoutViews(for: size)
        installBase(glass: true)

        animator = OSDAnimator(
            clock: clock,
            frames: frameSource ?? OSDDisplayLinkSource(view: { [weak self] in self?.contentView }),
            apply: { [weak self] values in self?.render(values) }
        )
    }

    // MARK: - 크기 (#75)

    /// 캡슐 크기를 바꾼다. 보이는 중에 불러도 바로 반영된다. 같은 크기면 아무것도 하지 않는다.
    /// 창 틀은 가운데를 그대로 두고 크기만 바꾼다. 가운데를 어디에 둘지는 `BrightnessOSD`가 `place(frame:)`로 다시 정한다.
    func setCapsuleSize(_ size: CGSize) {
        guard size != capsuleSize else { return }
        capsuleSize = size
        // 가운데는 위로 올라가기 전 자리에서 잡는다. 올라가 있는 중이면 기준 틀이 정확하고(창 틀은 화소에 맞춰 반올림돼 있다),
        // 아니면 지금 창 틀이 기준이다. 기준 틀도 같은 가운데에서 새 크기로 다시 잡는다.
        let center = appliedLift != 0 ? CGPoint(x: baseFrame.midX, y: baseFrame.midY) : CGPoint(x: frame.midX, y: frame.midY)
        baseFrame = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        setFrame(framed(baseFrame, lift: appliedLift), display: false)
        // 창이 크기를 화소에 맞춰 반올림하면(예: 화면이 없는 1배 환경) 안쪽도 창이 실제로 가진 크기를 따른다.
        layoutViews(for: frame.size)
    }

    /// 창 안의 틀과 모서리 반지름을 `size`에 맞게 다시 정한다. 바닥 뷰는 지금 쓰지 않는 쪽도 함께 맞춘다.
    private func layoutViews(for size: CGSize) {
        let bounds = NSRect(origin: .zero, size: size)
        let radius = OSDGeometry.cornerRadius(capsuleSize: size)

        solidView.frame = bounds
        solidView.layer?.cornerRadius = radius
        glassView.frame = bounds
        glassView.cornerRadius = radius
        // 창 서버가 흐림·그림자를 캡슐 모양으로 만들게 한다(없으면 사각형 전체가 흐려진다).
        setCornerRadius(radius)

        content.frame = bounds
        iconView.frame = OSDGeometry.iconFrame(capsuleSize: size)
        barView.frame = OSDGeometry.barFrame(capsuleSize: size)
        // 칸 배치가 막대 너비에 달려 있어 다시 그린다.
        barView.needsDisplay = true
        rimView.frame = bounds
        rimView.configure(rimLook)
    }

    /// 창의 바닥 뷰를 모드에 맞게 두고 `content`를 그 안에 넣는다. 이미 그 모드면 아무것도 하지 않는다.
    private func installBase(glass: Bool) {
        let base: NSView = glass ? glassView : solidView
        guard contentView !== base else { return }
        // 이전 주인에게서 먼저 떼어 낸다(한 뷰가 두 곳에 있지 않게).
        glassView.contentView = nil
        content.removeFromSuperview()
        if glass {
            glassView.contentView = content
        } else {
            solidView.addSubview(content)
        }
        contentView = base
        // 쓰지 않게 된 바닥 뷰에 변환이 남지 않게 하고, 새 바닥 뷰에 지금 값을 다시 입힌다(애니메이션 도중에 바뀌어도 맞는다).
        glassView.layer?.transform = CATransform3DIdentity
        solidView.layer?.transform = CATransform3DIdentity
        if let current = animator?.current { render(current) }
        // 돌고 있는 display link는 옛 바닥 뷰에 걸려 있다. 새 바닥 뷰에 다시 건다.
        animator?.reattachFrames()
    }

    static func collectionBehavior(showsOverFullScreen: Bool) -> NSWindow.CollectionBehavior {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if showsOverFullScreen { behavior.insert(.fullScreenAuxiliary) }
        return behavior
    }

    // MARK: - 모양

    /// 설정과 접근성 설정을 그림에 옮긴다(크기 포함). 보이는 중에 불러도 된다.
    func apply(_ appearance: OSDAppearance, look: OSDResolvedLook) {
        // 테두리는 크기로 그리므로 크기를 먼저 맞춘다.
        setCapsuleSize(appearance.capsuleSize)
        collectionBehavior = Self.collectionBehavior(showsOverFullScreen: appearance.showsOverFullScreen)
        switch appearance.appearance {
        case .dark: self.appearance = NSAppearance(named: .darkAqua)
        case .light: self.appearance = NSAppearance(named: .aqua)
        case .system: self.appearance = nil
        }

        installBase(glass: look.showsGlass)
        if look.showsGlass {
            glassView.style = appearance.glass == .clear ? .clear : .regular
            glassView.tintColor = appearance.tintComponents.map { NSColor(white: $0.white, alpha: $0.alpha) }
        } else {
            // 불투명 캡슐. 어두움은 어두운 회색, 밝음은 밝은 회색. 시스템은 현재 모드를 따른다.
            let color = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.93, alpha: 1)
            }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                solidView.layer?.backgroundColor = color.cgColor
            }
        }

        // 아이콘·막대 색: 어두움이면 흰색, 아니면 그 모드의 라벨 색
        let foreground: NSColor = appearance.appearance == .dark ? .white : .labelColor
        iconView.contentTintColor = foreground
        barView.configure(content: foreground, boost: appearance.boostRGBA)
        rimLook = look.rim
        rimView.configure(look.rim)

        // 불투명 캡슐은 뒤가 비치지 않으니 흐림이 필요 없다.
        backgroundBlurRadius = look.showsGlass ? appearance.blurRadius : 0
        applyBackgroundBlur()
    }

    /// 창 번호가 생긴 뒤(한 번이라도 화면에 올린 뒤)에만 된다. 못 걸면 흐림 없이 그대로 둔다.
    private func applyBackgroundBlur() {
        guard windowNumber > 0 else { return }
        if !setBackgroundBlur(radius: backgroundBlurRadius), backgroundBlurRadius > 0 {
            AppLog.osd.notice("창 뒤 흐림 \(self.backgroundBlurRadius, privacy: .public)을 걸지 못함(흐림 없이 계속)")
        }
    }

    func setBar(_ bar: OSDBar) {
        barView.bar = bar
    }

    // MARK: - 나타남·사라짐

    /// 기준 틀을 정한다. 올라가 있는 중이면 그만큼 얹어 둔다.
    func place(frame: NSRect) {
        baseFrame = frame
        setFrame(framed(frame, lift: appliedLift), display: false)
    }

    /// 앞으로 가져와 나타난다. `animated`가 거짓이면 곧바로 다 보인다.
    /// `fromCurrent`가 참이면 사라지는 중이던 지금 값에서 이어 나타난다. 아니면 투명·0.92배·위 3.25pt에서 시작한다.
    func appear(animated: Bool, fromCurrent: Bool) {
        if !animated {
            animator.set(.shown)
            orderFrontRegardless()
        } else if fromCurrent {
            animator.startReappear()
        } else {
            // 앞으로 가져오기 전에 시작 모습을 먼저 정한다(처음 한 프레임이 깜빡이지 않게).
            animator.set(.appearStart)
            orderFrontRegardless()
            animator.startAppear()
        }
        // 화면에 올라온 뒤라야 창 번호가 있다. 보일 때마다 다시 건다.
        applyBackgroundBlur()
    }

    /// 사라지는 애니메이션을 시작한다. `animated`가 거짓이면 모습은 그대로 둔다(내리는 것은 `hideNow()`).
    func disappear(animated: Bool) {
        if animated {
            animator.startDisappear()
        } else {
            animator.set(.shown)
        }
    }

    /// 곧바로 내린다. 애니메이션을 멈추고 다음에 쓸 수 있게 변환·틀·투명도를 제자리로 돌려 둔다.
    func hideNow() {
        orderOut(nil)
        animator.set(.shown)
    }

    /// 애니메이터가 정한 값을 창에 옮긴다. 암묵 애니메이션은 끈다.
    private func render(_ values: OSDAnimationValues) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        alphaValue = values.opacity
        contentView?.layer?.transform = Self.centeredScale(values.scale, layer: contentView?.layer)
        appliedLift = values.lift
        setFrameOrigin(framed(baseFrame, lift: values.lift).origin)
    }

    private func framed(_ base: NSRect, lift: CGFloat) -> NSRect {
        var frame = base
        frame.origin.y += lift
        return frame
    }

    /// 캡슐 가운데 기준 축소 변환. layer의 anchorPoint가 어디든 가운데에서 줄어든다.
    private static func centeredScale(_ scale: Double, layer: CALayer?) -> CATransform3D {
        guard let layer, scale != 1 else { return CATransform3DIdentity }
        let s = CGFloat(scale)
        let size = layer.bounds.size
        // 변환은 anchorPoint를 기준으로 걸린다. 가운데 c를 기준으로 줄이려면 anchor a에서 (1 − s)(c − a)만큼 옮긴다.
        let dx = (1 - s) * (size.width / 2 - layer.anchorPoint.x * size.width)
        let dy = (1 - s) * (size.height / 2 - layer.anchorPoint.y * size.height)
        return CATransform3DMakeAffineTransform(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: dx, ty: dy))
    }
}

/// 16칸 막대. 빈 칸은 흰색 알파 0.25, 찬 칸은 흰색(또는 라벨 색), 부스트 덧입힘은 설정 색이다. 칸 안 부분 채움은 왼쪽부터다.
@MainActor
private final class OSDBarView: NSView {
    var bar = OSDBar(position: 0) { didSet { if bar != oldValue { needsDisplay = true } } }
    private var content = NSColor.white
    private var boost = OSDRGBA(hex: OSDAppearance.defaultBoostColor)!

    override var isFlipped: Bool { false }

    func configure(content: NSColor, boost: OSDRGBA) {
        self.content = content
        self.boost = boost
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            MainActor.assumeIsolated {
                let track = content.withAlphaComponent(0.25)
                let boostColor = NSColor(srgbRed: boost.red, green: boost.green, blue: boost.blue, alpha: boost.alpha)
                let cells = OSDGeometry.cells(barWidth: bounds.width, bar: bar)

                // 막대 모양으로 잘라서 그린다(왼쪽부터 칠해도 끝이 둥글게 보이도록).
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: bounds, xRadius: OSDGeometry.barCornerRadius, yRadius: OSDGeometry.barCornerRadius).addClip()
                // 칸 경계는 화소에 맞춘다(안 그러면 가장자리가 번진다).
                let height = bounds.height
                let aligned = { (x: CGFloat, width: CGFloat) -> NSRect in
                    self.backingAlignedRect(NSRect(x: x, y: 0, width: width, height: height), options: .alignAllEdgesNearest)
                }
                track.setFill()
                for cell in cells { aligned(cell.x, cell.width).fill() }
                content.setFill()
                for cell in cells where cell.baseFraction > 0 { aligned(cell.x, cell.width * cell.baseFraction).fill() }
                boostColor.setFill()
                for cell in cells where cell.boostFraction > 0 { aligned(cell.x, cell.width * cell.boostFraction).fill() }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
}

/// 테두리. 흰색 그라데이션을 캡슐 모양 선으로 오려 낸다. 바꿀 때 암묵 애니메이션을 끈다.
@MainActor
private final class OSDRimView: NSView {
    private let gradient = CAGradientLayer()
    private let mask = CAShapeLayer()

    override var isFlipped: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(gradient)
        mask.fillColor = nil
        mask.strokeColor = NSColor.black.cgColor
        gradient.mask = mask
    }

    required init?(coder: NSCoder) { nil }

    /// 클릭을 통과시킨다.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ rim: OSDResolvedLook.Rim) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let width: Double, top: Double, bottom: Double, angle: Double
        switch rim {
        case .off:
            gradient.isHidden = true
            return
        case .gradient(let w, let t, let b, let a): (width, top, bottom, angle) = (w, t, b, a)
        case .solid(let w, let alpha): (width, top, bottom, angle) = (w, alpha, alpha, 0)
        }
        gradient.isHidden = false
        gradient.frame = bounds
        let points = OSDGeometry.rimGradientPoints(angleDegrees: angle)
        gradient.startPoint = points.start
        gradient.endPoint = points.end
        gradient.colors = [NSColor(white: 1, alpha: top).cgColor, NSColor(white: 1, alpha: bottom).cgColor]

        let shape = OSDGeometry.rimMask(size: bounds.size, width: width)
        mask.frame = bounds
        mask.lineWidth = width
        mask.path = CGPath(roundedRect: shape.rect, cornerWidth: shape.cornerRadius, cornerHeight: shape.cornerRadius, transform: nil)
    }
}
