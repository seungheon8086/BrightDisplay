import AppKit
import ApplicationServices

/// 메뉴바 항목의 틀을 읽는 쪽. 실제는 손쉬운 사용 API, 테스트는 가짜.
@MainActor
protocol MenuBarAnchorReading: AnyObject {
    /// 메뉴바 오른쪽 시스템 항목들. 읽을 수 없으면(권한 없음, 앱이 없음, 호출 실패) 이유.
    func readItems() -> Result<[MenuBarItemInfo], MenuBarAnchorFailure>
}

enum MenuBarAnchorFailure: Error, Equatable, CustomStringConvertible {
    case notTrusted
    case appNotRunning
    /// `app`은 실패한 앱의 번들 ID
    case noExtrasMenuBar(app: String, code: Int32)
    case noChildren(app: String, code: Int32)

    var description: String {
        switch self {
        case .notTrusted: "손쉬운 사용 권한이 없음"
        case .appNotRunning: "MenuBarAgent·제어 센터 앱이 실행 중이 아님"
        case .noExtrasMenuBar(let app, let code): "\(app)의 AXExtrasMenuBar를 읽지 못함(AXError \(code))"
        case .noChildren(let app, let code): "\(app)의 메뉴바 항목 목록을 읽지 못함(AXError \(code))"
        }
    }
}

/// 손쉬운 사용 API(ApplicationServices, 공개)로 메뉴바 오른쪽 시스템 항목을 읽는다.
///
/// macOS 27에서 이 항목들은 `com.apple.MenuBarAgent`의 `AXExtrasMenuBar`에 있다. `com.apple.controlcenter` 앱은
/// 같은 속성이 값 없음(AXError -25212)이다(`docs/research/native-osd.md` 3절). 그래서 MenuBarAgent를 먼저 읽고,
/// 안 되면 제어 센터 앱을 읽는다(macOS 26처럼 그쪽에 있는 경우 대비).
///
/// 다른 앱의 UI를 읽는 일이라 손쉬운 사용 권한이 필요하다. 키 탭도 같은 권한이라 보통은 이미 있다.
/// 요청 대화상자를 띄우지 않고 `AXIsProcessTrusted()`로 권한만 본다.
/// 호출은 동기 IPC라 메인 스레드를 막을 수 있어 응답 대기 시간을 짧게 건다.
@MainActor
final class AccessibilityMenuBarAnchorReader: MenuBarAnchorReading {
    /// 읽어 볼 앱, 먼저 읽을 것부터
    static let bundleIDs = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]
    /// 항목 하나를 읽을 때 기다리는 최대 시간(초)
    static let messagingTimeout: Float = 0.1

    func readItems() -> Result<[MenuBarItemInfo], MenuBarAnchorFailure> {
        guard AXIsProcessTrusted() else { return .failure(.notTrusted) }
        // 앱이 하나도 안 떠 있을 때만 appNotRunning이다. 떠 있는 앱을 읽다 실패했으면 그 이유를 남긴다.
        var lastFailure = MenuBarAnchorFailure.appNotRunning
        for bundleID in Self.bundleIDs {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            switch readItems(of: app, bundleID: bundleID) {
            case .success(let items): return .success(items)
            case .failure(let failure): lastFailure = failure
            }
        }
        return .failure(lastFailure)
    }

    private func readItems(of app: NSRunningApplication, bundleID: String) -> Result<[MenuBarItemInfo], MenuBarAnchorFailure> {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)

        var extras: CFTypeRef?
        let extrasStatus = AXUIElementCopyAttributeValue(application, "AXExtrasMenuBar" as CFString, &extras)
        guard extrasStatus == .success, let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else {
            return .failure(.noExtrasMenuBar(app: bundleID, code: extrasStatus.rawValue))
        }
        // 위에서 타입을 확인했다.
        let bar = unsafeDowncast(extras, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(bar, Self.messagingTimeout)

        let groups: [AXUIElement]
        switch Self.children(of: bar) {
        case .success(let list): groups = list
        case .failure(let error): return .failure(.noChildren(app: bundleID, code: error.code.rawValue))
        }
        return .success(groups.map { group in
            // 그룹 아래에 AXIdentifier를 가진 AXMenuBarItem이 있다. 그룹 자신에는 id가 없다.
            let children = ((try? Self.children(of: group).get()) ?? []).map { child in
                MenuBarItemInfo(identifier: Self.string(child, "AXIdentifier"), frame: Self.frame(of: child))
            }
            return MenuBarItemInfo.resolve(
                ownIdentifier: Self.string(group, "AXIdentifier"),
                ownFrame: Self.frame(of: group),
                children: children
            )
        })
    }

    private struct ReadError: Error { var code: AXError }

    /// 자식 요소들. 자식마다 응답 대기 시간을 건다. 읽지 못하면 AXError.
    private static func children(of element: AXUIElement) -> Result<[AXUIElement], ReadError> {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &value)
        guard status == .success, let list = value as? [AXUIElement] else {
            // 값은 왔는데 배열이 아닌 경우는 success 코드가 그대로 남는다.
            return .failure(ReadError(code: status))
        }
        for child in list { AXUIElementSetMessagingTimeout(child, messagingTimeout) }
        return .success(list)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// 요소의 틀(손쉬운 사용 좌표). `MenuBarModeReading`의 실제 구현도 쓴다.
    static func frame(of element: AXUIElement) -> CGRect? {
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
