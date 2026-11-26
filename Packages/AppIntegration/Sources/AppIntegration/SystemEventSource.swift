import AppKit
import Foundation

/// 잠자기·잠금 알림. 컨트롤러가 이유 집합(`SleepReasons`)으로 바꾼다. (R6 C1 Q12-1)
public enum SystemEvent: Equatable, Sendable {
    case willSleep
    case didWake
    case screensDidSleep
    case screensDidWake
    case screenLocked
    case screenUnlocked
}

/// 시스템 알림을 `SystemEvent`로 바꿔 준다. 실제는 `WorkspaceEventSource`, 테스트는 컨트롤러에 직접 넣는다.
@MainActor
public protocol SystemEventSource: AnyObject {
    var onEvent: (@MainActor (SystemEvent) -> Void)? { get set }
    func start()
    func stop()
}

/// `NSWorkspace`와 분산 알림으로 받는다.
/// 잠금 알림(`com.apple.screenIsLocked`/`Unlocked`)은 공식 문서가 없지만 널리 쓰인다. (Q12-1)
@MainActor
public final class WorkspaceEventSource: SystemEventSource {
    public var onEvent: (@MainActor (SystemEvent) -> Void)?
    private var tokens: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    public init() {}

    public func start() {
        guard tokens.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification, .willSleep)
        observe(workspace, NSWorkspace.didWakeNotification, .didWake)
        observe(workspace, NSWorkspace.screensDidSleepNotification, .screensDidSleep)
        observe(workspace, NSWorkspace.screensDidWakeNotification, .screensDidWake)
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked)
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked)
    }

    public func stop() {
        for entry in tokens { entry.center.removeObserver(entry.token) }
        tokens = []
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: SystemEvent) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(event) }
        }
        tokens.append((center, token))
    }
}
