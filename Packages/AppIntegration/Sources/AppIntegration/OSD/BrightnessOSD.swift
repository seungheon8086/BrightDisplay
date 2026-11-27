import AppKit
import CoreGraphics
import SystemBridge

/// 실제 OSD. `NSPanel` 창 하나를 만들어 다시 쓰고, 위치·모양·나타남과 사라짐을 맡는다. (#63 C2)
/// 비공개 API는 직접 부르지 않는다(P3. 필요한 것은 SystemBridge의 `LiquidGlassPanel`이 한다). 설정 값은 컨트롤러가 `apply(_:)`로 넘긴다. 설정 창과 저장은 앱·컨트롤러 쪽이다.
@MainActor
public final class BrightnessOSD: OSDPresenting {
    /// 바꾸면 보이는 중이면 바로 반영된다.
    public var appearance: OSDAppearance {
        didSet {
            guard appearance != oldValue else { return }
            applyLook()
            // 보이는 중에 크기가 바뀌면 새 크기로 위치를 다시 정한다(가장자리 자르기가 너비에 달려 있다). 안 보일 때는 보이기 시작할 때 정한다. (#75)
            if appearance.capsuleSize != oldValue.capsuleSize, sequencer.phase != .hidden {
                placeWindow()
            }
        }
    }

    /// 이 Mac에서 창 뒤 흐림을 쓸 수 있는지. 설정 창이 흐림 슬라이더를 켤지 정한다.
    public static var isBackgroundBlurAvailable: Bool { LiquidGlassPanel.isBackgroundBlurAvailable }

    private let window: OSDWindow
    private let surface: Surface
    private let sequencer: OSDSequencer
    private let anchorReader: any MenuBarAnchorReading
    private let accessibility: @MainActor () -> OSDAccessibility
    private var accessibilityObserver: (any NSObjectProtocol)?
    private var hasLoggedMenuBarItems = false

    public convenience init(appearance: OSDAppearance = OSDAppearance(), scheduler: any AppScheduler = TimerScheduler()) {
        self.init(
            appearance: appearance,
            scheduler: scheduler,
            anchorReader: AccessibilityMenuBarAnchorReader(),
            accessibility: Self.systemAccessibility
        )
    }

    init(
        appearance: OSDAppearance,
        scheduler: any AppScheduler,
        anchorReader: any MenuBarAnchorReading,
        accessibility: @escaping @MainActor () -> OSDAccessibility
    ) {
        self.appearance = appearance
        self.anchorReader = anchorReader
        self.accessibility = accessibility
        window = OSDWindow()
        surface = Surface()
        sequencer = OSDSequencer(
            surface: surface,
            scheduler: scheduler,
            timing: { [surface] in surface.owner?.timing() ?? .animated }
        )
        surface.owner = self

        // 접근성 설정이 바뀌면 바로 반영한다.
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyLook() }
        }
        applyLook()
    }

    isolated deinit {
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
        }
    }

    // MARK: - OSDPresenting

    public func show(_ bar: OSDBar) {
        // 안 보이다가 보이기 시작할 때만 화면을 찾는다. 못 찾으면(덮개를 닫음 등) 띄우지 않는다.
        if sequencer.phase == .hidden, targetScreenFrame() == nil {
            AppLog.osd.notice("표시할 화면이 없어 OSD를 띄우지 않음: \(self.appearance.screen.rawValue, privacy: .public)")
            return
        }
        sequencer.show(bar)
    }

    public func hide() {
        sequencer.hide()
    }

    public func apply(_ appearance: OSDAppearance) {
        self.appearance = appearance
    }

    // MARK: - 모양

    private func applyLook() {
        let look = appearance.resolved(with: accessibility())
        window.apply(appearance, look: look)
    }

    private func timing() -> OSDPhaseMachine.Timing {
        appearance.resolved(with: accessibility()).animates ? .animated : .instant
    }

    private static func systemAccessibility() -> OSDAccessibility {
        let workspace = NSWorkspace.shared
        return OSDAccessibility(
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
    }

    // MARK: - 위치

    /// 설정이 고른 화면의 틀(AppKit 좌표). 없으면 nil.
    private func targetScreenFrame() -> CGRect? {
        let screens = NSScreen.screens
        switch appearance.screen {
        case .builtIn:
            return screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
            }?.frame
        case .menuBarScreen:
            return screens.first?.frame
        case .mouseScreen:
            let mouse = NSEvent.mouseLocation
            return (screens.first { $0.frame.contains(mouse) } ?? screens.first)?.frame
        }
    }

    /// 보이기 시작할 때 부른다. 제어 센터 항목의 틀을 읽어 그 가운데로, 못 읽으면 고정 위치로 창 틀을 정한다.
    fileprivate func placeWindow() {
        guard let screenFrame = targetScreenFrame() else { return }
        var anchorFrame: CGRect?
        var method = "고정"
        var detail = ""

        switch anchorReader.readItems() {
        case .success(let items):
            if !hasLoggedMenuBarItems {
                hasLoggedMenuBarItems = true
                let list = items.map { "\($0.identifier ?? "(id 없음)") \($0.frame.map { NSStringFromRect($0) } ?? "(틀 없음)")" }
                AppLog.osd.notice("메뉴바 항목 \(items.count, privacy: .public)개(손쉬운 사용 좌표): \(list.joined(separator: " | "), privacy: .public)")
            }
            if let item = OSDGeometry.controlCenterItem(in: items), let frame = item.frame {
                let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
                anchorFrame = OSDGeometry.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: primaryHeight)
                detail = "제어 센터 항목 \(NSStringFromRect(frame))"
            } else {
                detail = "제어 센터 항목을 찾지 못함"
            }
        case .failure(let failure):
            detail = failure.description
        }

        let placement = OSDGeometry.windowFrame(anchor: anchorFrame, screenFrame: screenFrame, capsuleSize: appearance.capsuleSize)
        if placement.usedAnchor { method = "손쉬운 사용" } else if anchorFrame != nil { detail += ", 다른 화면" }
        AppLog.osd.notice("OSD 위치: \(method, privacy: .public)(\(detail, privacy: .public)), 창 틀 \(NSStringFromRect(placement.frame), privacy: .public)")
        window.place(frame: placement.frame)
    }

    // MARK: - 창 쪽

    /// 흐름(`OSDSequencer`)이 창에 일을 시키는 곳. `BrightnessOSD`가 자기 자신을 붙잡지 않게 약하게 가리킨다.
    @MainActor
    private final class Surface: OSDSurface {
        weak var owner: BrightnessOSD?

        func setBar(_ bar: OSDBar) { owner?.window.setBar(bar) }

        func appear(animated: Bool, fromCurrent: Bool) {
            guard let owner else { return }
            // 사라지는 중이던 창에서 이어 나타날 때는 이미 모양과 위치가 정해져 있다.
            if !fromCurrent {
                owner.applyLook()
                owner.placeWindow()
            }
            owner.window.appear(animated: animated, fromCurrent: fromCurrent)
        }

        func disappear(animated: Bool) { owner?.window.disappear(animated: animated) }
        func orderOut() { owner?.window.hideNow() }
    }
}
