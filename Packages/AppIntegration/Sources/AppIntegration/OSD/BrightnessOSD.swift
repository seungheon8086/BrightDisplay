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

    let window: OSDWindow
    private let surface: Surface
    private let sequencer: OSDSequencer
    private let anchorReader: any MenuBarAnchorReading
    private let modeReader: any MenuBarModeReading
    private let targetScreen: @MainActor (OSDAppearance.Screen) -> OSDTargetScreen?
    private let accessibility: @MainActor () -> OSDAccessibility
    private var accessibilityObserver: (any NSObjectProtocol)?
    private var hasLoggedMenuBarItems = false

    public convenience init(appearance: OSDAppearance = OSDAppearance(), scheduler: any AppScheduler = TimerScheduler()) {
        self.init(
            appearance: appearance,
            scheduler: scheduler,
            anchorReader: AccessibilityMenuBarAnchorReader(),
            modeReader: SystemMenuBarModeReader(),
            targetScreen: Self.systemTargetScreen,
            accessibility: Self.systemAccessibility
        )
    }

    init(
        appearance: OSDAppearance,
        scheduler: any AppScheduler,
        anchorReader: any MenuBarAnchorReading,
        modeReader: any MenuBarModeReading,
        targetScreen: @escaping @MainActor (OSDAppearance.Screen) -> OSDTargetScreen?,
        accessibility: @escaping @MainActor () -> OSDAccessibility
    ) {
        self.appearance = appearance
        self.anchorReader = anchorReader
        self.modeReader = modeReader
        self.targetScreen = targetScreen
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
        if sequencer.phase == .hidden, targetScreen(appearance.screen) == nil {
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

    /// 설정이 고른 화면. 없으면 nil.
    private static func systemTargetScreen(_ choice: OSDAppearance.Screen) -> OSDTargetScreen? {
        let screens = NSScreen.screens
        let target: NSScreen?
        switch choice {
        case .builtIn:
            target = screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
            }
        case .menuBarScreen:
            target = screens.first
        case .mouseScreen:
            let mouse = NSEvent.mouseLocation
            target = screens.first { $0.frame.contains(mouse) } ?? screens.first
        }
        return target.map { OSDTargetScreen(frame: $0.frame, primaryHeight: screens.first?.frame.height ?? $0.frame.height) }
    }

    /// 보이기 시작할 때 부른다. 지금 공간의 메뉴 막대 모드가 자동 숨김이면 화면 가운데로, 아니면 제어 센터 항목의 틀을 읽어
    /// 그 가운데로, 못 읽으면 고정 위치로 창 틀을 정한다. 진짜 OSD도 떠 있는 동안 자리를 바꾸지 않으므로 보이기 시작할 때만 부른다.
    fileprivate func placeWindow() {
        guard let target = targetScreen(appearance.screen) else { return }
        let screenFrame = target.frame

        let isFullScreen = modeReader.frontmostWindowIsFullScreen(on: screenFrame)
        let hidesOnDesktop = modeReader.hidesMenuBarOnDesktop
        let showsInFullScreen = modeReader.showsMenuBarInFullScreen
        let centers = OSDGeometry.centersOnScreen(isFullScreen: isFullScreen, hidesOnDesktop: hidesOnDesktop, showsInFullScreen: showsInFullScreen)

        let anchor = centers ? nil : controlCenterAnchor(primaryHeight: target.primaryHeight)
        let result = OSDGeometry.windowFrame(
            placement: centers ? .screenCenter : .anchor(anchor?.frame),
            screenFrame: screenFrame,
            capsuleSize: appearance.capsuleSize
        )

        let method: String
        var detail = anchor?.detail ?? ""
        switch result.method {
        case .center:
            method = (isFullScreen ?? false) ? "가운데(전체 화면)" : "가운데(막대 자동 숨김)"
        case .anchor:
            method = "손쉬운 사용"
        case .fixed:
            method = "고정"
            if anchor?.frame != nil { detail += ", 다른 화면" }
        }
        let modes = "전체 화면 \(Self.describe(isFullScreen, none: "읽지 못함")), _HIHideMenuBar \(Self.describe(hidesOnDesktop, none: "없음")), AppleMenuBarVisibleInFullscreen \(Self.describe(showsInFullScreen, none: "없음"))"
        let detailText = detail.isEmpty ? "" : "(\(detail))"
        AppLog.osd.notice("OSD 위치: \(method, privacy: .public)\(detailText, privacy: .public), \(modes, privacy: .public), 창 틀 \(NSStringFromRect(result.frame), privacy: .public)")
        window.place(frame: result.frame)
    }

    private static func describe(_ value: Bool?, none: String) -> String {
        value.map { $0 ? "예" : "아니오" } ?? none
    }

    /// 제어 센터 항목의 틀(AppKit 좌표)과 로그에 남길 설명. 못 읽으면 틀은 nil.
    private func controlCenterAnchor(primaryHeight: CGFloat) -> (frame: CGRect?, detail: String) {
        switch anchorReader.readItems() {
        case .success(let items):
            if !hasLoggedMenuBarItems {
                hasLoggedMenuBarItems = true
                let list = items.map { "\($0.identifier ?? "(id 없음)") \($0.frame.map { NSStringFromRect($0) } ?? "(틀 없음)")" }
                AppLog.osd.notice("메뉴바 항목 \(items.count, privacy: .public)개(손쉬운 사용 좌표): \(list.joined(separator: " | "), privacy: .public)")
            }
            if let item = OSDGeometry.controlCenterItem(in: items), let frame = item.frame {
                return (OSDGeometry.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: primaryHeight), "제어 센터 항목 \(NSStringFromRect(frame))")
            }
            return (nil, "제어 센터 항목을 찾지 못함")
        case .failure(let failure):
            return (nil, failure.description)
        }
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

/// 설정이 고른 화면의 틀(AppKit 좌표)과, 손쉬운 사용 좌표를 바꿀 때 쓰는 메뉴바 화면의 높이
struct OSDTargetScreen: Equatable {
    var frame: CGRect
    var primaryHeight: CGFloat
}
