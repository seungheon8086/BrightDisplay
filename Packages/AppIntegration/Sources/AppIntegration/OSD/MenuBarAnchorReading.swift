import AppKit
import ApplicationServices

/// 메뉴바 항목의 틀을 읽는 쪽. 실제는 손쉬운 사용 API, 테스트는 가짜.
@MainActor
protocol MenuBarAnchorReading: AnyObject {
    /// 제어 센터 앱의 메뉴바 항목들. 읽을 수 없으면(권한 없음, 앱이 없음, 호출 실패) nil과 이유.
    func readItems() -> Result<[MenuBarItemInfo], MenuBarAnchorFailure>
}

enum MenuBarAnchorFailure: Error, Equatable, CustomStringConvertible {
    case notTrusted
    case appNotRunning
    case noExtrasMenuBar(Int32)
    case noChildren(Int32)

    var description: String {
        switch self {
        case .notTrusted: "손쉬운 사용 권한이 없음"
        case .appNotRunning: "제어 센터 앱이 실행 중이 아님"
        case .noExtrasMenuBar(let code): "AXExtrasMenuBar를 읽지 못함(AXError \(code))"
        case .noChildren(let code): "메뉴바 항목 목록을 읽지 못함(AXError \(code))"
        }
    }
}

/// 손쉬운 사용 API(ApplicationServices, 공개)로 제어 센터 앱의 메뉴바 항목을 읽는다.
///
/// 다른 앱의 UI를 읽는 일이라 손쉬운 사용 권한이 필요하다. 키 탭도 같은 권한이라 보통은 이미 있다.
/// 요청 대화상자를 띄우지 않고 `AXIsProcessTrusted()`로 권한만 본다.
/// 호출은 동기 IPC라 메인 스레드를 막을 수 있어 응답 대기 시간을 짧게 건다.
@MainActor
final class AccessibilityMenuBarAnchorReader: MenuBarAnchorReading {
    static let controlCenterBundleID = "com.apple.controlcenter"
    /// 항목 하나를 읽을 때 기다리는 최대 시간(초)
    static let messagingTimeout: Float = 0.1

    func readItems() -> Result<[MenuBarItemInfo], MenuBarAnchorFailure> {
        guard AXIsProcessTrusted() else { return .failure(.notTrusted) }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.controlCenterBundleID).first else {
            return .failure(.appNotRunning)
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)

        var extras: CFTypeRef?
        let extrasStatus = AXUIElementCopyAttributeValue(application, "AXExtrasMenuBar" as CFString, &extras)
        guard extrasStatus == .success, let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else {
            return .failure(.noExtrasMenuBar(extrasStatus.rawValue))
        }
        // 위에서 타입을 확인했다.
        let bar = unsafeDowncast(extras, to: AXUIElement.self)

        var children: CFTypeRef?
        let childrenStatus = AXUIElementCopyAttributeValue(bar, "AXChildren" as CFString, &children)
        guard childrenStatus == .success, let list = children as? [AXUIElement] else {
            return .failure(.noChildren(childrenStatus.rawValue))
        }
        return .success(list.map { child in
            AXUIElementSetMessagingTimeout(child, Self.messagingTimeout)
            return MenuBarItemInfo(identifier: Self.string(child, "AXIdentifier"), frame: Self.frame(of: child))
        })
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXPosition" as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, "AXSize" as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(positionValue, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(sizeValue, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
