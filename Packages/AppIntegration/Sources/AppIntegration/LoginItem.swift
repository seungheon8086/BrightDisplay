import AppKit
import Foundation
import Observation
import ServiceManagement

// 로그인 시 자동 실행 (FR-10, #84).
// 켜짐 여부의 원본은 시스템(`SMAppService.status`)뿐이다. `settings.json`에는 아무것도 저장하지 않고,
// 앱이 스스로 `register()`하지도 않는다(시작 때도, 처음 실행 때도). 사용자가 설정 창에서 켤 때만 등록한다.

/// 로그인 항목의 상태. `SMAppService.Status`를 테스트에서 만들 수 있는 값으로 옮긴 것이다.
public enum LoginItemStatus: Equatable, Sendable {
    /// 등록됨. 로그인 때 열린다.
    case enabled
    /// 등록 안 됨
    case notRegistered
    /// 등록은 했지만 사용자가 시스템 설정에서 허락해야 한다.
    case requiresApproval
    /// 시스템이 이 앱을 찾지 못함(앱이 옮겨졌거나 지워짐)
    case notFound
}

/// 설정 창이 토글 아래에 보일 한 줄의 이유. 문장은 화면(앱)이 만든다. (S2)
public enum LoginItemProblem: Equatable, Sendable {
    /// 시스템 설정에서 허락해야 로그인 때 열린다.
    case needsApproval
    /// 앱 위치를 찾지 못했다.
    case notFound
    /// 등록·해제가 실패했다. 값은 시스템이 준 오류 설명.
    case changeFailed(String)
}

/// 로그인 항목을 읽고 바꾸는 부품. 실제는 `SMAppLoginItem`, 테스트는 가짜.
@MainActor
public protocol LoginItemControlling: AnyObject {
    var status: LoginItemStatus { get }
    /// 켬이면 등록, 끔이면 해제한다. 시스템이 거부하면 던진다.
    func setEnabled(_ enabled: Bool) throws
    /// 시스템 설정의 로그인 항목 화면을 연다.
    func openSystemSettings()
}

/// `SMAppService.mainApp`을 감싼 실제 구현. 공개 API라 P3 제한과 관계없다.
@MainActor
public final class SMAppLoginItem: LoginItemControlling {
    private let service = SMAppService.mainApp

    public init() {}

    public var status: LoginItemStatus {
        switch service.status {
        case .enabled: return .enabled
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default:
            // 새 macOS가 값을 더하면 여기로 온다. 끔으로 보고 로그만 남긴다.
            // `rawValue`는 로그용이다. 새 값이 무엇인지 나중에 알 수 있게 한다.
            AppLog.loginItem.error("알 수 없는 로그인 항목 상태 \(self.service.status.rawValue, privacy: .public). 꺼짐으로 본다")
            return .notRegistered
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        guard Self.needsCall(enabling: enabled, current: status) else { return }
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// 이미 같은 상태인데 `register()`/`unregister()`를 부르면 시스템이 오류를 던질 수 있다. 그럴 때는 부르지 않는다.
    /// - 켬: 이미 `.enabled`면 부르지 않는다. `.requiresApproval`은 등록돼 있지만 허락 전이라 다시 불러도 해롭지 않다.
    /// - 끔: `.notRegistered`·`.notFound`면 해제할 것이 없다. `.requiresApproval`은 등록된 상태라 해제한다.
    static func needsCall(enabling: Bool, current: LoginItemStatus) -> Bool {
        if enabling {
            current != .enabled
        } else {
            current != .notRegistered && current != .notFound
        }
    }
}

/// 설정 창 "시작" 상자가 보는 값. 켜짐 여부와 토글 아래 한 줄을 든다.
///
/// 상태는 (1) 설정 창 "일반" 탭이 보일 때 (2) 앱이 다시 활성이 될 때 (3) 토글을 바꾼 직후에 읽는다.
/// (2)는 시스템 설정에서 항목을 끄고 돌아오는 경우를 따라가기 위해서다. 주기 타이머는 없다(NFR-6).
@MainActor
@Observable
public final class LoginItemModel {
    /// 토글이 켜져 있어야 하는가. `.enabled`와 `.requiresApproval`이 켬이다.
    public private(set) var isOn = false
    /// 토글 아래 한 줄. 없으면 nil
    public private(set) var problem: LoginItemProblem?

    @ObservationIgnored private let item: any LoginItemControlling
    @ObservationIgnored private let notificationCenter: NotificationCenter
    /// 지난번에 읽은 상태. 실패 한 줄을 남길지(상태가 그대로인지) 정하는 데 쓴다.
    @ObservationIgnored private var lastStatus: LoginItemStatus?
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?

    public init(item: any LoginItemControlling, notificationCenter: NotificationCenter = .default) {
        self.item = item
        self.notificationCenter = notificationCenter
    }

    /// 앱이 뜰 때 한 번: 상태를 읽어 로그에 남기고, 활성 알림을 구독한다. 등록하지 않는다. 다시 불러도 구독은 한 번뿐이다.
    public func start() {
        refresh()
        AppLog.loginItem.notice("로그인 시 자동 실행 상태: \(String(describing: self.item.status), privacy: .public)")
        guard activationObserver == nil else { return }
        // 이 모델은 앱이 끝날 때까지 산다(`AppModel.shared`가 들고 있다). 그래서 구독을 따로 해제하지 않는다.
        // `weak self`라 모델이 먼저 사라져도(테스트) 알림은 아무 일도 하지 않는다.
        activationObserver = notificationCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// 시스템의 현재 상태를 읽어 `isOn`과 `problem`을 맞춘다.
    /// 지난번과 상태가 같고 실패 한 줄이 떠 있으면 그 줄은 남긴다. 상태가 바뀌었으면 지운다.
    public func refresh() {
        apply(item.status, keepingFailure: true)
    }

    /// 사용자가 토글을 바꿨다. 성공하면 상태를 다시 읽고, 던지면 토글은 바꾸기 전 값으로 두고 실패 한 줄을 보인다.
    public func setOn(_ on: Bool) {
        do {
            try item.setEnabled(on)
        } catch {
            let message = error.localizedDescription
            AppLog.loginItem.error("로그인 항목을 \(on ? "등록" : "해제", privacy: .public)하지 못함: \(message, privacy: .public)")
            problem = .changeFailed(message)
            return
        }
        apply(item.status, keepingFailure: false)
    }

    public func openSystemSettings() {
        item.openSystemSettings()
    }

    private func apply(_ status: LoginItemStatus, keepingFailure: Bool) {
        if keepingFailure, case .changeFailed = problem, status == lastStatus {
            // 상태가 그대로면 실패 한 줄도 그대로. isOn도 이미 이 상태의 값이다.
            return
        }
        lastStatus = status
        switch status {
        case .enabled:
            isOn = true
            problem = nil
        case .notRegistered:
            isOn = false
            problem = nil
        case .requiresApproval:
            isOn = true
            problem = .needsApproval
        case .notFound:
            isOn = false
            problem = .notFound
        }
    }
}
