import Carbon

/// 긴급 키 ⌃⌥⌘B. Carbon `RegisterEventHotKey`는 손쉬운 사용 권한 없이 전역 단축키를 받는다. (#22, R6 C1 Q11)
///
/// Carbon 이벤트는 메인 스레드의 실행 루프(NSApplication)가 전달한다.
/// 공개 API만 쓴다. 앱과 시험 도구(overlay-lab, direct-lab, direct-engine-lab, key-lab)가 함께 쓴다.
@MainActor
public final class EmergencyHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// C 콜백은 값을 붙잡을(capture) 수 없어서, 누를 때 할 일을 타입 속성에 둔다. 단축키는 하나뿐이다.
    private static var onPress: (@MainActor () -> Void)?

    public init() {}

    /// 등록한다. 실패하면 OSStatus를 돌려준다(성공은 noErr).
    public func register(onPress: @escaping @MainActor () -> Void) -> OSStatus {
        Self.onPress = onPress

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, _ in
            MainActor.assumeIsolated { EmergencyHotKey.onPress?() }
            return noErr
        }
        let installStatus = InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, &handlerRef)
        guard installStatus == noErr else { return installStatus }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4252_4C42), id: 1)  // 'BRLB'
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        return RegisterEventHotKey(UInt32(kVK_ANSI_B), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    /// 등록을 푼다. 등록한 적 없거나 이미 풀었어도 안전하다. 앱 종료 때 부른다.
    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        Self.onPress = nil
    }
}
