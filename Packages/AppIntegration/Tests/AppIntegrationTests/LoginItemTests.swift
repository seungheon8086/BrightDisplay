import AppKit
import Foundation
import Testing
@testable import AppIntegration

/// 시험용 가짜 로그인 항목. 시스템 쪽 상태를 테스트가 마음대로 바꾼다.
@MainActor
final class FakeLoginItem: LoginItemControlling {
    var status: LoginItemStatus
    /// 있으면 `setEnabled`가 이것을 던진다.
    var failure: (any Error)?
    private(set) var setEnabledCalls: [Bool] = []
    private(set) var openCount = 0

    init(status: LoginItemStatus = .notRegistered) {
        self.status = status
    }

    func setEnabled(_ enabled: Bool) throws {
        setEnabledCalls.append(enabled)
        if let failure { throw failure }
        status = enabled ? .enabled : .notRegistered
    }

    func openSystemSettings() {
        openCount += 1
    }
}

private struct RegisterRefused: LocalizedError {
    var errorDescription: String? { "등록 거부" }
}

/// FR-10 로그인 시 자동 실행 (#84)
@Suite("로그인 시 자동 실행")
@MainActor
struct LoginItemTests {
    // MARK: - 상태 읽기

    @Test("상태 넷마다 refresh 뒤 isOn과 problem", arguments: [
        (LoginItemStatus.enabled, true, LoginItemProblem?.none),
        (.notRegistered, false, nil),
        (.requiresApproval, true, .needsApproval),
        (.notFound, false, .notFound),
    ])
    func refreshMapsStatus(status: LoginItemStatus, isOn: Bool, problem: LoginItemProblem?) {
        let model = LoginItemModel(item: FakeLoginItem(status: status))
        model.refresh()
        #expect(model.isOn == isOn)
        #expect(model.problem == problem)
    }

    @Test("시스템 쪽 상태가 바뀐 뒤 refresh하면 따라간다 (시스템 설정에서 끈 경우)")
    func refreshFollowsSystem() {
        let item = FakeLoginItem(status: .enabled)
        let model = LoginItemModel(item: item)
        model.refresh()
        #expect(model.isOn)

        item.status = .notRegistered
        model.refresh()
        #expect(model.isOn == false)
        #expect(model.problem == nil)
    }

    // MARK: - 바꾸기

    @Test("꺼짐에서 켜면 setEnabled(true)를 한 번 부르고 상태를 다시 읽는다")
    func turnOn() {
        let item = FakeLoginItem(status: .notRegistered)
        let model = LoginItemModel(item: item)
        model.refresh()

        model.setOn(true)
        #expect(item.setEnabledCalls == [true])
        #expect(model.isOn)
        #expect(model.problem == nil)
    }

    @Test("켜면 허락이 필요한 상태가 될 수 있다: 켬 + needsApproval")
    func turnOnNeedsApproval() {
        // 등록은 되지만 시스템이 허락을 기다리는 상태를 흉내 낸다.
        let model = LoginItemModel(item: ApprovalItem())
        model.refresh()
        model.setOn(true)
        #expect(model.isOn)
        #expect(model.problem == .needsApproval)
    }

    @Test("켜다가 던지면 토글은 그대로 꺼짐이고 실패 한 줄이 생긴다")
    func turnOnFails() {
        let item = FakeLoginItem(status: .notRegistered)
        item.failure = RegisterRefused()
        let model = LoginItemModel(item: item)
        model.refresh()

        model.setOn(true)
        #expect(model.isOn == false)
        #expect(model.problem == .changeFailed("등록 거부"))
    }

    @Test("실패 한 줄은 상태가 그대로면 남고, 상태가 바뀌면 지워진다")
    func failureLineLifetime() {
        let item = FakeLoginItem(status: .notRegistered)
        item.failure = RegisterRefused()
        let model = LoginItemModel(item: item)
        model.refresh()
        model.setOn(true)

        model.refresh()
        #expect(model.problem == .changeFailed("등록 거부"))

        item.status = .enabled
        model.refresh()
        #expect(model.problem == nil)
        #expect(model.isOn)
    }

    @Test("실패 뒤 다음 성공이면 실패 한 줄이 지워진다")
    func failureClearedBySuccess() {
        let item = FakeLoginItem(status: .notRegistered)
        item.failure = RegisterRefused()
        let model = LoginItemModel(item: item)
        model.refresh()
        model.setOn(true)
        #expect(model.problem != nil)

        item.failure = nil
        model.setOn(true)
        #expect(model.problem == nil)
        #expect(model.isOn)
    }

    @Test("openSystemSettings는 시스템 설정 열기를 그대로 넘긴다")
    func opensSettings() {
        let item = FakeLoginItem(status: .requiresApproval)
        LoginItemModel(item: item).openSystemSettings()
        #expect(item.openCount == 1)
    }

    // MARK: - 시작과 알림

    @Test("start는 상태를 읽을 뿐 등록하지 않는다 (Q1-5)")
    func startDoesNotRegister() {
        let item = FakeLoginItem(status: .notRegistered)
        let model = LoginItemModel(item: item, notificationCenter: NotificationCenter())
        model.start()
        #expect(item.setEnabledCalls.isEmpty)
        #expect(model.isOn == false)
    }

    @Test("앱이 다시 활성이 되면 상태를 다시 읽는다 (Q1-3)")
    func refreshesOnActivation() async {
        let center = NotificationCenter()
        let item = FakeLoginItem(status: .enabled)
        let model = LoginItemModel(item: item, notificationCenter: center)
        model.start()
        #expect(model.isOn)

        item.status = .notRegistered
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(model.isOn == false)
    }

    // MARK: - 실제 구현의 호출 여부

    @Test("이미 같은 상태면 register·unregister를 부르지 않는다", arguments: [
        (true, LoginItemStatus.enabled, false),
        (true, .notRegistered, true),
        (true, .requiresApproval, true),
        (true, .notFound, true),
        (false, .notRegistered, false),
        (false, .notFound, false),
        (false, .enabled, true),
        (false, .requiresApproval, true),
    ])
    func needsCall(enabling: Bool, current: LoginItemStatus, expected: Bool) {
        #expect(SMAppLoginItem.needsCall(enabling: enabling, current: current) == expected)
    }

    // MARK: - 설정 파일

    @Test("AppSettings JSON에 로그인 관련 키가 없다")
    func settingsHaveNoLoginKey() throws {
        let data = try JSONEncoder().encode(AppSettings())
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in object.keys {
            #expect(!key.lowercased().contains("login"), "로그인 키가 저장됨: \(key)")
            #expect(!key.lowercased().contains("launch"), "실행 키가 저장됨: \(key)")
        }
    }

    @Test("기존 settings.json 형식은 그대로 읽힌다")
    func oldSettingsStillDecode() throws {
        let json = #"{"nativeMaxNits":600,"followsSystemAutoBrightness":true}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.nativeMaxNitsOverride == 600)
        #expect(settings.followsSystemAutoBrightness == true)
    }
}

/// 켜면 `.requiresApproval`이 되는 가짜
@MainActor
private final class ApprovalItem: LoginItemControlling {
    var status: LoginItemStatus = .notRegistered
    func setEnabled(_ enabled: Bool) throws { status = enabled ? .requiresApproval : .notRegistered }
    func openSystemSettings() {}
}
