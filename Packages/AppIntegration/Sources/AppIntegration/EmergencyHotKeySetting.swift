// 출처: MonitorTool/MonitorTool/Support/PanelShortcut.swift의 "직접 정한 조합 녹화" 부분 (MonitorTool 커밋 38440ec, 사용자 본인 코드)
// 바꾼 것: 켜기·끄기, fn + Space, 손쉬운 사용 흐름, 메뉴 키 표시를 뺐다(긴급 해제는 끌 수 없다, P5).
// 문구는 문장이 아니라 `EmergencyHotKeyProblem` 값으로 두고 앱이 만든다(S2). 녹화 키 처리는 `NSEvent` 없이 값으로 받아 테스트한다.
// 시작 때 저장된 조합이 등록에 실패하면 ⌃⌥⌘B로 대신 등록한다(#90 Q4).

import AppKit
import Carbon.HIToolbox
import Observation
import SystemBridge

// 긴급 해제 단축키를 설정 창에서 바꾼다 (FR-8, #90).
// 저장된 조합(`combo`)과 지금 실제로 등록된 조합(`activeCombo`)을 나눠서 든다. 대신 등록(Q4) 때 둘이 다르다.

/// 전역 단축키를 등록하고 푸는 부품. 실제는 `EmergencyHotKey`(Carbon), 테스트는 가짜.
@MainActor
public protocol HotKeyRegistering: AnyObject {
    /// 등록한다. 이미 등록된 키가 있으면 먼저 풀고, 실패하면 등록된 키가 없는 상태로 OSStatus를 돌려준다(성공은 noErr).
    func register(_ combo: HotKeyCombo, onPress: @escaping @MainActor () -> Void) -> OSStatus
    /// 등록을 푼다. 등록돼 있지 않아도 안전하다.
    func unregister()
}

extension EmergencyHotKey: HotKeyRegistering {}

/// 설정 창이 칸 아래에 보일 한 줄의 이유. 문장은 화면(앱)이 만든다. (S2, `LoginItemProblem`과 같다)
public enum EmergencyHotKeyProblem: Equatable, Sendable {
    /// 녹화 중 눌렀는데 ⌃·⌥·⌘가 하나도 없다. 녹화는 계속된다.
    case missingModifier
    /// 녹화한 조합(또는 기본값으로 되돌리기)을 등록하지 못했다. 다른 앱이 쓰고 있을 수 있다. 원래 조합으로 돌아갔다.
    case changeFailed(HotKeyCombo)
    /// 시작 때 저장된 조합을 등록하지 못해 ⌃⌥⌘B로 대신 등록했다. 저장값은 그대로다.
    case usingDefaultInstead(saved: HotKeyCombo)
    /// ⌃⌥⌘B도 등록하지 못해 단축키가 없다. 메뉴의 긴급 해제 버튼은 쓸 수 있다.
    case notRegistered
}

/// 녹화할 때 받은 키 입력. `NSEvent`를 값으로 옮겨 테스트에서 만들 수 있게 한다.
struct RecordedKey: Equatable, Sendable {
    var keyCode: UInt32
    /// Carbon 수정키 값(`HotKeyCombo.carbonModifiers(from:)`로 바꾼 것)
    var carbonModifiers: UInt32
    /// 수정키를 뺀 입력 글자
    var characters: String
    var isRepeat: Bool
}

/// 설정 창 "긴급 해제 단축키" 칸이 보는 값과 동작.
///
/// 앱이 뜰 때 `start()`로 등록하고, 종료 때 `shutDown()`으로 푼다. 설정 창을 닫을 때와 키 창에서 물러날 때는 `cancelRecording()`을 부른다.
@MainActor
@Observable
public final class EmergencyHotKeyModel {
    /// 저장된 조합. 칸에 보인다. 대신 등록 중이어도 저장값이다.
    public private(set) var combo: HotKeyCombo
    /// 지금 실제로 등록된 조합. 메뉴가 보인다. 녹화 중이거나 등록이 없으면 nil이다.
    public private(set) var activeCombo: HotKeyCombo?
    /// 새 조합을 기다리는 중인가
    public private(set) var isRecording = false
    /// 칸 아래 한 줄
    public private(set) var problem: EmergencyHotKeyProblem?

    @ObservationIgnored private let registrar: any HotKeyRegistering
    @ObservationIgnored private let save: @MainActor (HotKeyCombo) -> Void
    @ObservationIgnored private let onPress: @MainActor () -> Void
    @ObservationIgnored private var keyMonitor: Any?

    /// - Parameters:
    ///   - registrar: 키를 등록하는 부품
    ///   - combo: 저장돼 있던 조합
    ///   - save: 새 조합을 저장하는 함수. 등록에 성공한 조합만 넘긴다. 실제는 `controller.setEmergencyHotKey`
    ///   - onPress: 키를 눌렀을 때 할 일. 실제는 `controller.emergencyRelease()`
    public init(
        registrar: any HotKeyRegistering,
        combo: HotKeyCombo,
        save: @escaping @MainActor (HotKeyCombo) -> Void,
        onPress: @escaping @MainActor () -> Void
    ) {
        self.registrar = registrar
        self.combo = combo
        self.save = save
        self.onPress = onPress
    }

    // MARK: - 시작·종료

    /// 앱이 뜰 때 한 번: 저장된 조합을 등록한다. 실패하면 ⌃⌥⌘B로 대신하고, 그것도 안 되면 등록 없이 계속한다.
    public func start() {
        registerSaved()
    }

    /// 종료 때 한 번: 녹화 감시를 떼고 등록을 푼다.
    public func shutDown() {
        stopKeyMonitor()
        registrar.unregister()
        activeCombo = nil
    }

    // MARK: - 녹화

    /// 새 조합 기다리기를 시작한다. 다음에 누르는 조합이 새 단축키가 되고, Esc를 누르면 취소된다.
    ///
    /// 지금 단축키를 그대로 다시 누를 수도 있게 등록을 잠깐 풀어 둔다.
    /// 녹화 중 받은 키는 모두 삼킨다(감시가 `nil`을 돌려주면 그 키는 앱의 다른 곳으로 가지 않는다).
    public func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        problem = nil
        registrar.unregister()
        activeCombo = nil
        AppLog.controller.notice("긴급 키 녹화 시작")
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let key = RecordedKey(
                keyCode: UInt32(event.keyCode),
                carbonModifiers: HotKeyCombo.carbonModifiers(from: event.modifierFlags),
                characters: event.charactersIgnoringModifiers ?? "",
                isRepeat: event.isARepeat
            )
            // 키 입력은 메인 스레드에서 들어온다. 그 사실을 컴파일러에게 알려 주고 처리한다.
            let handled = MainActor.assumeIsolated { self?.handle(key) ?? false }
            return handled ? nil : event
        }
    }

    /// 기다리기를 그만두고 원래 조합으로 다시 등록한다. 녹화 중이 아니면 아무것도 하지 않는다. (설정 창을 닫을 때와 키 창에서 물러날 때도 부른다)
    public func cancelRecording() {
        guard isRecording else { return }
        stopKeyMonitor()
        AppLog.controller.notice("긴급 키 녹화 취소")
        registerSaved()
    }

    /// 기본값(⌃⌥⌘B)으로 바꾼다. 녹화 중이면 녹화를 끝낸다.
    public func resetToStandard() {
        stopKeyMonitor()
        change(to: .emergencyDefault)
    }

    /// 녹화 중 받은 키 하나를 처리한다. 삼켰으면 true, 지나가게 두면 false.
    func handle(_ key: RecordedKey) -> Bool {
        guard isRecording else { return false }
        // 키를 계속 누르고 있어서 오는 반복 입력은 아무 일도 하지 않고 삼킨다.
        guard !key.isRepeat else { return true }
        if key.keyCode == UInt32(kVK_Escape) {
            cancelRecording()
            return true
        }
        let newCombo = HotKeyCombo(keyCode: key.keyCode, carbonModifiers: key.carbonModifiers, characters: key.characters)
        guard newCombo.hasRequiredModifier else {
            problem = .missingModifier
            return true
        }
        stopKeyMonitor()
        change(to: newCombo)
        return true
    }

    // MARK: - 등록

    /// 새 조합을 등록해 보고, 되면 저장한다. 안 되면 원래 조합으로 다시 등록하고 저장하지 않는다.
    private func change(to newCombo: HotKeyCombo) {
        let status = registrar.register(newCombo, onPress: onPress)
        guard status == noErr else {
            AppLog.controller.error("긴급 키 \(newCombo.displayText, privacy: .public)로 바꾸지 못함: OSStatus \(status, privacy: .public). 원래대로")
            registerSaved()
            problem = .changeFailed(newCombo)
            return
        }
        let changed = newCombo != combo
        combo = newCombo
        activeCombo = newCombo
        problem = nil
        if changed { save(newCombo) }
        AppLog.controller.notice("긴급 키 \(newCombo.displayText, privacy: .public) 등록")
    }

    /// 저장된 조합을 등록한다. 실패하고 저장값이 기본값이 아니면 ⌃⌥⌘B로 대신 등록한다. 그것도 실패하면 등록 없이 둔다.
    /// 시작 때, 녹화를 취소할 때, 바꾸기에 실패했을 때 같은 길을 쓴다.
    private func registerSaved() {
        var status = registrar.register(combo, onPress: onPress)
        if status == noErr {
            activeCombo = combo
            problem = nil
            AppLog.controller.notice("긴급 키 \(self.combo.displayText, privacy: .public) 등록")
            return
        }

        if combo != .emergencyDefault {
            AppLog.controller.error("긴급 키 \(self.combo.displayText, privacy: .public)를 등록하지 못함: OSStatus \(status, privacy: .public). ⌃⌥⌘B로 대신")
            status = registrar.register(.emergencyDefault, onPress: onPress)
            if status == noErr {
                activeCombo = .emergencyDefault
                problem = .usingDefaultInstead(saved: combo)
                AppLog.controller.notice("긴급 키 \(HotKeyCombo.emergencyDefault.displayText, privacy: .public) 등록")
                return
            }
        }
        activeCombo = nil
        problem = .notRegistered
        AppLog.controller.error("긴급 키를 등록하지 못함: OSStatus \(status, privacy: .public). 메뉴의 긴급 해제 버튼은 쓸 수 있다")
    }

    private func stopKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        isRecording = false
    }
}
