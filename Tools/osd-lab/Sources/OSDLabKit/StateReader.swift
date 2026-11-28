import AppKit
import ApplicationServices

/// `state`가 화면 상태 후보 신호를 읽는 곳. 공개 API만 쓰고 읽기만 한다(설정을 덮어쓰지 않는다. 비공개 API 없음).
///
/// 목적: 진짜 macOS OSD는 전체 화면이거나 메뉴 막대 자동 가리기가 "항상"일 때 화면 위 가운데에 뜬다.
/// 앱이 공개 API로 이 상태를 알 수 있는 신호를 찾으려고 후보를 한꺼번에 기록한다. 어느 것이 쓸 만한지는 도구가 가리지 않는다.
///
/// 제어 센터 항목 읽기(5번)는 앱(`Packages/AppIntegration`의 `AccessibilityMenuBarAnchorReader`)과 같은 방식이지만
/// osd-lab은 `Packages/`에 의존하지 않으므로 여기에 따로 둔다.
@MainActor
enum StateReader {
    /// 손쉬운 사용 호출 하나를 기다리는 최대 시간(초). 앱과 같다.
    static let messagingTimeout: Float = 0.1
    /// 메뉴바 항목을 읽을 앱, 먼저 읽을 것부터(앱과 같다)
    static let menuBarBundleIDs = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]
    /// 설정 키(읽기만). 값이 없으면 `unknown`.
    static let defaultsKeys = ["_HIHideMenuBar", "AppleMenuBarVisibleInFullscreen"]

    /// 전체를 한 번 읽는다. `spaceChange`는 활성 Space가 바뀐 알림을 받은 기록(받은 횟수, 마지막 시각)을 글로 옮긴 것이다.
    static func read(spaceChange: String) -> StateSnapshot {
        var snapshot = StateSnapshot()
        readScreens(into: &snapshot)
        readDefaults(into: &snapshot)
        readFrontmost(into: &snapshot)
        readWindows(into: &snapshot)
        snapshot.add("controlcenter", readControlCenterItems())
        snapshot.add("space.change", spaceChange)
        return snapshot
    }

    // MARK: 1. 화면

    private static func readScreens(into snapshot: inout StateSnapshot) {
        let main = NSScreen.main
        for (index, screen) in NSScreen.screens.enumerated() {
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            snapshot.add("screen.\(index).frame", EventLog.text(of: screen.frame))
            snapshot.add("screen.\(index).visibleFrame", EventLog.text(of: screen.visibleFrame))
            snapshot.add("screen.\(index).builtin", number.map { CGDisplayIsBuiltin($0) != 0 ? "true" : "false" } ?? "unknown")
            snapshot.add("screen.\(index).main", screen == main ? "true" : "false")
        }
    }

    // MARK: 2. 전역 설정

    private static func readDefaults(into snapshot: inout StateSnapshot) {
        for key in defaultsKeys {
            snapshot.add("default.\(key)", UserDefaults.standard.object(forKey: key).map { "\($0)" } ?? "unknown")
        }
    }

    // MARK: 3. 맨 앞 앱

    private static func readFrontmost(into snapshot: inout StateSnapshot) {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            snapshot.add("front.app", "없음")
            return
        }
        snapshot.add("front.bundle", app.bundleIdentifier ?? "unknown")
        snapshot.add("front.pid", String(app.processIdentifier))
        guard AXIsProcessTrusted() else {
            for name in ["focused", "main"] {
                snapshot.add("front.\(name).fullScreen", "읽기 실패: 손쉬운 사용 권한 없음")
                snapshot.add("front.\(name).frame", "읽기 실패: 손쉬운 사용 권한 없음")
            }
            return
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        for (name, attribute) in [("focused", "AXFocusedWindow"), ("main", "AXMainWindow")] {
            switch windowElement(of: element, attribute: attribute) {
            case .failure(let failure):
                snapshot.add("front.\(name).fullScreen", failure.description)
                snapshot.add("front.\(name).frame", failure.description)
            case .success(let window):
                snapshot.add("front.\(name).fullScreen", fullScreenText(of: window))
                snapshot.add("front.\(name).frame", frame(of: window).map { EventLog.text(of: $0) } ?? "읽기 실패: AXPosition·AXSize")
            }
        }
    }

    private static func windowElement(of application: AXUIElement, attribute: String) -> Result<AXUIElement, ReadFailure> {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(application, attribute as CFString, &value)
        guard status == .success else { return .failure(ReadFailure(attribute: attribute, status: status)) }
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return .failure(ReadFailure(attribute: attribute, status: nil))
        }
        // 위에서 타입을 확인했다.
        let window = unsafeDowncast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(window, messagingTimeout)
        return .success(window)
    }

    private static func fullScreenText(of window: AXUIElement) -> String {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value)
        guard status == .success else { return ReadFailure(attribute: "AXFullScreen", status: status).description }
        guard let flag = value as? Bool else { return ReadFailure(attribute: "AXFullScreen", status: nil).description }
        return flag ? "true" : "false"
    }

    /// 읽기 실패 이유. AXError 번호와 이름을 같이 남긴다.
    private struct ReadFailure: Error, CustomStringConvertible {
        let attribute: String
        /// nil이면 호출은 성공했지만 값이 기대한 모양이 아니다.
        let status: AXError?

        var description: String {
            guard let status else { return "읽기 실패: \(attribute) 값이 기대한 종류가 아님" }
            return "읽기 실패: \(attribute) AXError \(status.rawValue)(\(Self.name(of: status)))"
        }

        static func name(of status: AXError) -> String {
            switch status {
            case .success: "success"
            case .failure: "failure"
            case .illegalArgument: "illegalArgument"
            case .invalidUIElement: "invalidUIElement"
            case .cannotComplete: "cannotComplete"
            case .attributeUnsupported: "attributeUnsupported"
            case .noValue: "noValue"
            case .notImplemented: "notImplemented"
            case .apiDisabled: "apiDisabled"
            default: "기타"
            }
        }
    }

    // MARK: 4. 창 목록

    private static func readWindows(into snapshot: inout StateSnapshot) {
        let windows = ScreenTools.windowList(options: [.optionOnScreenOnly])
        let sizes = NSScreen.screens.map(\.frame.size)
        snapshot.add("window.layer0.screenSized", StateWindowPicking.describe(StateWindowPicking.screenSizedWindows(in: windows, screenSizes: sizes)))
        snapshot.add("window.layer20.dock", StateWindowPicking.describe(StateWindowPicking.windows(onLayer: 20, in: windows).filter { $0.ownerName == "Dock" }))
        for layer in [24, 25] {
            snapshot.add("window.layer\(layer)", StateWindowPicking.describe(StateWindowPicking.windows(onLayer: layer, in: windows)))
        }
    }

    // MARK: 5. 제어 센터 항목 틀

    /// 메뉴바 항목 중 identifier에 `controlcenter`가 든 것의 틀. 읽지 못하면 이유.
    private static func readControlCenterItems() -> String {
        guard AXIsProcessTrusted() else { return "읽기 실패: 손쉬운 사용 권한 없음" }
        var lastFailure = "읽기 실패: MenuBarAgent·제어 센터 앱이 실행 중이 아님"
        for bundleID in menuBarBundleIDs {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            switch readMenuBarItems(of: app, bundleID: bundleID) {
            case .failure(let failure):
                lastFailure = failure.reason
            case .success(let items):
                let matches = items.filter { $0.identifier?.lowercased().contains("controlcenter") == true }
                guard !matches.isEmpty else {
                    lastFailure = "\(bundleID)에서 읽은 항목 \(items.count)개 중 controlcenter 없음"
                    continue
                }
                return matches
                    .map { "\($0.identifier ?? "") " + ($0.frame.map { EventLog.text(of: $0) } ?? "틀 없음") }
                    .joined(separator: "; ")
            }
        }
        return lastFailure
    }

    /// 메뉴바 항목을 못 읽은 이유(기록에 그대로 쓴다)
    private struct MenuBarReadFailure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    private struct MenuBarItem {
        var identifier: String?
        var frame: CGRect?
    }

    private static func readMenuBarItems(of app: NSRunningApplication, bundleID: String) -> Result<[MenuBarItem], MenuBarReadFailure> {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)

        var extras: CFTypeRef?
        let extrasStatus = AXUIElementCopyAttributeValue(application, "AXExtrasMenuBar" as CFString, &extras)
        guard extrasStatus == .success, let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else {
            return .failure(MenuBarReadFailure("읽기 실패: \(bundleID) AXExtrasMenuBar AXError \(extrasStatus.rawValue)"))
        }
        // 위에서 타입을 확인했다.
        let bar = unsafeDowncast(extras, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(bar, messagingTimeout)

        guard let groups = children(of: bar) else {
            return .failure(MenuBarReadFailure("읽기 실패: \(bundleID) 메뉴바 항목 목록(AXChildren)"))
        }
        // macOS 27: 틀은 그룹에, AXIdentifier는 그룹 아래 AXMenuBarItem에 있다. 그룹 자신의 id가 있으면 그것을 쓴다(앱과 같은 규칙).
        return .success(groups.map { group in
            func usable(_ id: String?) -> String? { id.flatMap { $0.isEmpty ? nil : $0 } }
            let ownFrame = frame(of: group)
            if let own = usable(string(group, "AXIdentifier")) { return MenuBarItem(identifier: own, frame: ownFrame) }
            let kids = (children(of: group) ?? []).map { MenuBarItem(identifier: usable(string($0, "AXIdentifier")), frame: frame(of: $0)) }
            guard let source = kids.first(where: { $0.identifier != nil }) else { return MenuBarItem(identifier: nil, frame: ownFrame) }
            return MenuBarItem(identifier: source.identifier, frame: ownFrame ?? source.frame)
        })
    }

    // MARK: 손쉬운 사용 읽기 도구

    private static func children(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return nil }
        for child in list { AXUIElementSetMessagingTimeout(child, messagingTimeout) }
        return list
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// 손쉬운 사용 좌표(왼쪽 위 원점, 주 디스플레이 기준)의 틀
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

/// `state [초]` 한 번의 실행. 0.25초마다 읽어 바뀐 값만 `onChange`로 알린다.
/// Space 전환 알림이 오면 그 순간 한 번 더 읽는다. 모두 메인 액터에서 돌므로 읽기가 겹치지 않는다.
@MainActor
final class StateWatcher {
    static let interval: Duration = .milliseconds(250)

    /// 바뀐 값들과 시작 뒤 경과 초. 처음 한 번은 모든 값이 온다.
    typealias Handler = (_ changes: [StateField], _ elapsed: Double, _ isInitial: Bool) -> Void

    private let onChange: Handler
    private let clock = ContinuousClock()
    private var started: ContinuousClock.Instant?
    private var previous: StateSnapshot?
    private var spaceChanges = 0
    private var lastSpaceChange = "없음"
    private var observer: (any NSObjectProtocol)?

    init(onChange: @escaping Handler) {
        self.onChange = onChange
    }

    /// `seconds`초 동안 읽는다. 끝나면 알림 구독을 풀고 돌아온다.
    func run(seconds: Double) async {
        let start = clock.now
        started = start
        // 알림은 NSWorkspace 전용 센터로 온다(NotificationCenter.default가 아니다). 메인 큐로 받는다.
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceDidChange() }
        }
        defer {
            if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            observer = nil
        }

        tick()
        let deadline = start + .seconds(seconds)
        var next = start + Self.interval
        while next <= deadline {
            try? await Task.sleep(until: next, clock: clock)
            tick()
            next += Self.interval
        }
    }

    private func spaceDidChange() {
        spaceChanges += 1
        lastSpaceChange = "\(spaceChanges)번째 +\(String(format: "%.3f", elapsed))초"
        tick()
    }

    private var elapsed: Double {
        guard let started else { return 0 }
        return (clock.now - started).timeInterval
    }

    private func tick() {
        let current = StateReader.read(spaceChange: lastSpaceChange)
        let changes = StateDiff.changes(from: previous, to: current)
        let isInitial = previous == nil
        previous = current
        if !changes.isEmpty { onChange(changes, elapsed, isInitial) }
    }
}
