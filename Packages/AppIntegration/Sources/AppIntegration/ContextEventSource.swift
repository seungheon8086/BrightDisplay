import AppKit
import Foundation

/// 블랙박스 맥락 줄에 쓰는 사건. 기록만 하고 상태 머신·컨트롤러 동작에는 들어가지 않는다. (#77)
/// `SystemEvent`와 따로 둔 이유: `SystemEvent`는 컨트롤러가 받아 동작이 바뀌는 길이라, 케이스를 더하면 그 길로 들어갈 수 있다.
public enum ContextEvent: Equatable, Sendable {
    /// `NSWorkspace.activeSpaceDidChangeNotification`
    case spaceChanged
    /// `NSWorkspace.didActivateApplicationNotification`. 번들 ID만 남기고, 모르면 nil이다.
    case frontAppChanged(bundleIdentifier: String?)

    /// 로그에 남는 글
    var text: String {
        switch self {
        case .spaceChanged: "Space 바뀜"
        case .frontAppChanged(let id): "앞 앱 \(id ?? "-")"
        }
    }
}

/// Space·앞 앱 바뀜 알림을 `ContextEvent`로 바꿔 준다.
@MainActor
public protocol ContextEventSource: AnyObject {
    var onEvent: (@MainActor (ContextEvent) -> Void)? { get set }
    func start()
    func stop()
}

/// `NSWorkspace` 알림으로 받는다. 공개 API만 쓴다.
@MainActor
public final class WorkspaceContextSource: ContextEventSource {
    public var onEvent: (@MainActor (ContextEvent) -> Void)?
    private let center: NotificationCenter
    private var tokens: [any NSObjectProtocol] = []

    /// - Parameter center: 기본은 `NSWorkspace`의 알림 센터. 테스트는 따로 만든 센터를 넣는다.
    public init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
    }

    public func start() {
        guard tokens.isEmpty else { return }
        tokens.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.spaceChanged) }
        })
        tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = Self.bundleIdentifier(of: note)
            MainActor.assumeIsolated { self?.onEvent?(.frontAppChanged(bundleIdentifier: id)) }
        })
    }

    public func stop() {
        for token in tokens { center.removeObserver(token) }
        tokens = []
    }

    /// `NSWorkspace.applicationUserInfoKey`의 `NSRunningApplication`에서 번들 ID만 꺼낸다.
    nonisolated static func bundleIdentifier(of notification: Notification) -> String? {
        (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
    }
}
