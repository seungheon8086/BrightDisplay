import AppKit

/// 앱 OSD 창. 테두리 없는 NSPanel: 활성화하지 않고, 키·메인이 되지 않고, 클릭을 통과시키고, 모든 Space와 전체 화면 위에 뜬다.
/// EDR 내용은 그리지 않는다(D 엔진의 HDR 감지를 흔들지 않게).
/// 비공개 메서드 덮어쓰기와 CGS 함수는 부모 `TrickPanel`(PrivateWindowTricks.swift)에 있다. 이 파일은 공개 API만 쓴다.
@MainActor
final class OSDPanel: TrickPanel {
    private let glass = NSGlassEffectView()
    private let iconView = NSImageView()
    private let barView = BarView()
    private(set) var style = OSDStyle()
    private var barLevel = 0.0
    private var hideTimer: Timer?
    /// 마지막 `present`에서 비공개 기능이 실패한 이유. Lab이 보여 준다.
    private(set) var trickProblems: [String] = []

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none

        let content = NSView()
        content.addSubview(iconView)
        content.addSubview(barView)
        glass.contentView = content
        contentView = glass
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = nil
    }

    /// 모양을 적용한다. 창 틀은 `frame`(AppKit 좌표)으로 따로 정한다.
    func apply(style: OSDStyle, level: Double) {
        self.style = style
        barLevel = level
        glass.style = style.glass == .clear ? .clear : .regular
        glass.cornerRadius = style.corner
        glass.tintColor = style.tint.nsColor
        glass.effectIsInteractive = style.effectInteractive  // macOS 27
        appearance = style.appearance.nsAppearance  // nil이면 시스템 모드를 따른다
        hasShadow = style.shadow
        self.level = NSWindow.Level(rawValue: Int(style.layer))  // 창 레벨(NSWindow.level)
        layoutContent()
    }

    /// 막대 위치만 바꾼다.
    func update(level: Double) {
        barLevel = level
        barView.level = level
        barView.needsDisplay = true
    }

    private func layoutContent() {
        let size = frame.size
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: style.symbolSize, weight: style.symbolWeight.nsWeight)
        let image = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(symbolConfig)
        iconView.image = image
        iconView.contentTintColor = style.symbolColor.nsColorOrNil  // auto면 시스템 기본(라벨 색)
        let iconSide = style.symbolSize * 1.3
        iconView.frame = NSRect(x: style.padding, y: (size.height - iconSide) / 2, width: iconSide, height: iconSide)

        let barX = style.padding + iconSide + style.gap
        let barWidth = max(size.width - barX - style.padding, 1)
        barView.frame = NSRect(x: barX, y: (size.height - style.barThickness) / 2, width: barWidth, height: style.barThickness)
        barView.configure(style: style)
        barView.level = barLevel
        barView.needsDisplay = true
    }

    /// 틀을 정하고(AppKit 좌표) 보인다. 나타남 → 머묾 → 사라짐은 style의 visible·fadeIn·fadeOut을 따른다.
    func present(frame: NSRect) {
        hideTimer?.invalidate()
        setFrame(frame, display: false)
        layoutContent()
        configureTricks(activeLook: style.activeLook, cornerMask: style.cornerMask, corner: style.corner)
        alphaValue = 0
        orderFrontRegardless()
        // 창 번호가 생긴 뒤에야 창 뒤 흐림을 정할 수 있다.
        trickProblems = applyBlur(radius: Int(style.blur)).map { [$0] } ?? []
        let fadeIn = style.fadeIn / 1000, fadeOut = style.fadeOut / 1000
        NSAnimationContext.runAnimationGroup { context in
            context.duration = fadeIn
            animator().alphaValue = 1
        }
        let hold = max(style.visible - fadeIn - fadeOut, 0)
        hideTimer = Timer.scheduledTimer(withTimeInterval: fadeIn + hold, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fadeOutAndClose(duration: fadeOut) }
        }
    }

    func dismiss() {
        hideTimer?.invalidate()
        orderOut(nil)
    }

    private func fadeOutAndClose(duration: Double) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // 그 사이 다시 보여졌으면(alpha가 올라갔으면) 닫지 않는다.
                if let self, self.alphaValue == 0 { self.orderOut(nil) }
            }
        })
    }
}

/// 막대. 빈 부분(트랙), 채움, 덧입힘을 직접 그린다. 색은 그릴 때 현재 밝음·어두움 모드로 푼다.
/// `continuous`는 연속 막대, `segmented`는 진짜 OSD처럼 16칸으로 끊긴 막대(칸 단위로 채운다).
@MainActor
private final class BarView: NSView {
    var level = 0.0
    private var style = OSDStyle()

    override var isFlipped: Bool { false }
    override var allowsVibrancy: Bool { true }

    func configure(style: OSDStyle) { self.style = style }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let radius = min(style.barCorner, bounds.height / 2)
            let track = style.trackColor.nsColorOrNil ?? NSColor.labelColor.withAlphaComponent(0.25)
            let base = style.fillColor.nsColorOrNil ?? NSColor.labelColor
            let boost = style.boostColor.nsColorOrNil ?? .systemOrange

            // 막대 모양으로 잘라서 그린다(왼쪽부터 칠해도 끝이 둥글게 보이도록).
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
            switch style.bar {
            case .continuous:
                let fill = BarFill(level: level)
                track.setFill()
                bounds.fill()
                base.setFill()
                NSRect(x: 0, y: 0, width: bounds.width * fill.base, height: bounds.height).fill()
                if fill.boost > 0 {
                    boost.setFill()
                    NSRect(x: 0, y: 0, width: bounds.width * fill.boost, height: bounds.height).fill()
                }
            case .segmented:
                let cells = SegmentLayout.cells(barWidth: Double(bounds.width), gap: style.barGap)
                let fill = SegmentedFill(level: level)
                // 칸 경계는 화소에 맞춘다(안 그러면 칸 가장자리가 번진다).
                let rect = { (cell: SegmentLayout.Cell) -> NSRect in
                    self.backingAlignedRect(NSRect(x: cell.x, y: 0, width: cell.width, height: self.bounds.height), options: .alignAllEdgesNearest)
                }
                track.setFill()
                for cell in cells { rect(cell).fill() }
                base.setFill()
                for cell in cells.prefix(fill.base) { rect(cell).fill() }
                boost.setFill()
                for cell in cells.prefix(fill.boost) { rect(cell).fill() }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

extension ColorSpec {
    /// auto와 none은 nil. 호출하는 쪽이 기본 색을 고른다.
    var nsColorOrNil: NSColor? {
        guard case .rgba(let r, let g, let b, let a) = self else { return nil }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// 색조용: none은 nil.
    var nsColor: NSColor? { nsColorOrNil }
}

extension SymbolWeight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        }
    }
}

extension PanelAppearance {
    /// system은 nil(패널에 모양을 지정하지 않는다)
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        }
    }
}
