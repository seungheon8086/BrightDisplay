import AppKit
import ApplicationServices

/// 지금 공간의 메뉴 막대 모드를 읽는 쪽. 실제는 손쉬운 사용 API와 전역 설정, 테스트는 가짜.
/// 진짜 OSD가 가운데에 뜨는지는 "지금 막대가 보이는가"가 아니라 이 모드로 정해진다(`docs/research/native-osd.md`, #86).
@MainActor
protocol MenuBarModeReading: AnyObject {
    /// 맨 앞 앱의 포커스 창이 전체 화면인가. 그 창이 `screenFrame`(AppKit 좌표) 위에 있지 않으면 false.
    /// 읽을 수 없으면(손쉬운 사용 권한 없음, 맨 앞 앱이나 포커스 창을 못 읽음, 호출 실패) nil.
    func frontmostWindowIsFullScreen(on screenFrame: CGRect) -> Bool?
    /// 시스템 설정의 "메뉴 막대 자동으로 가리기"가 데스크탑에서 켜져 있는가(`_HIHideMenuBar`). 키가 없으면 nil.
    var hidesMenuBarOnDesktop: Bool? { get }
    /// 전체 화면에서도 메뉴 막대를 보이게 하는가(`AppleMenuBarVisibleInFullscreen`). 키가 없으면 nil.
    var showsMenuBarInFullScreen: Bool? { get }
}

/// 공개 API로 읽는다: 손쉬운 사용(AX), `NSWorkspace`, `UserDefaults`. 비공개 API는 없고(P3 대상 아님) 설정은 읽기만 한다.
///
/// 설정 두 개는 전역 설정(`UserDefaults.standard`이 앱 설정 다음에 읽는 전역 도메인)에 있다. 문서에 없는 키라서
/// 없거나 macOS가 바꾸면 nil이 되고, 규칙은 nil을 false로 본다.
/// 권한은 키 탭과 같은 손쉬운 사용이다. 요청 대화상자를 띄우지 않고 `AXIsProcessTrusted()`로 권한만 본다.
@MainActor
final class SystemMenuBarModeReader: MenuBarModeReading {
    static let hideOnDesktopKey = "_HIHideMenuBar"
    static let showInFullScreenKey = "AppleMenuBarVisibleInFullscreen"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hidesMenuBarOnDesktop: Bool? { Self.bool(defaults, Self.hideOnDesktopKey) }
    var showsMenuBarInFullScreen: Bool? { Self.bool(defaults, Self.showInFullScreenKey) }

    /// 불 값(`-bool`)과 0/1 숫자(`-int`)를 모두 받는다. 키가 없거나 다른 형식이면 nil.
    static func bool(_ defaults: UserDefaults, _ key: String) -> Bool? {
        guard let number = defaults.object(forKey: key) as? NSNumber else { return nil }
        return number.boolValue
    }

    func frontmostWindowIsFullScreen(on screenFrame: CGRect) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        // 두 좌표계는 메뉴바가 있는 화면의 위·아래 모서리를 원점으로 삼는다(`OSDGeometry.appKitFrame`).
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }

        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, AccessibilityMenuBarAnchorReader.messagingTimeout)

        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, "AXFocusedWindow" as CFString, &windowValue) == .success,
              let windowValue, CFGetTypeID(windowValue) == AXUIElementGetTypeID()
        else { return nil }
        // 위에서 타입을 확인했다.
        let window = unsafeDowncast(windowValue, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(window, AccessibilityMenuBarAnchorReader.messagingTimeout)

        var fullScreenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreenValue) == .success,
              let isFullScreen = fullScreenValue as? Bool
        else { return nil }
        // 전체 화면이 아니면 어느 화면에 있든 답은 false다. 틀은 전체 화면일 때만 읽는다.
        guard isFullScreen else { return false }
        guard let frame = AccessibilityMenuBarAnchorReader.frame(of: window) else { return nil }

        let appKitFrame = OSDGeometry.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: primaryHeight)
        return screenFrame.contains(CGPoint(x: appKitFrame.midX, y: appKitFrame.midY))
    }
}
