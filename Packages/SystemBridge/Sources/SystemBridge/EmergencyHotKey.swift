import Carbon

/// 긴급 키(기본 ⌃⌥⌘B, 앱은 설정에서 바꿈). Carbon `RegisterEventHotKey`는 손쉬운 사용 권한 없이 전역 단축키를 받는다. (#22, R6 C1 Q11, #90)
///
/// Carbon 이벤트는 메인 스레드의 실행 루프(NSApplication)가 전달한다.
/// 공개 API만 쓴다. 앱과 시험 도구(overlay-lab, direct-lab, direct-engine-lab, key-lab)가 함께 쓴다.
/// 시험 도구는 조합을 넘기지 않고 `register(onPress:)`로 부르므로 늘 ⌃⌥⌘B다.
@MainActor
public final class EmergencyHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// C 콜백은 값을 붙잡을(capture) 수 없어서, 누를 때 할 일을 타입 속성에 둔다. 단축키는 하나뿐이다.
    private static var onPress: (@MainActor () -> Void)?

    public init() {}

    /// 등록한다. 실패하면 OSStatus를 돌려준다(성공은 noErr).
    ///
    /// 여러 번 불러도 안전하다. 이미 등록된 키가 있으면 먼저 풀고 새로 등록한다.
    /// 이벤트 처리기는 설치돼 있지 않을 때만 설치한다. 실패하면 등록된 키가 없는 상태로 돌아온다.
    /// - Parameters:
    ///   - combo: 등록할 조합. 생략하면 ⌃⌥⌘B(기본 인자: 부르는 쪽이 값을 안 주면 쓰는 값)
    ///   - onPress: 누를 때 할 일
    public func register(_ combo: HotKeyCombo = .emergencyDefault, onPress: @escaping @MainActor () -> Void) -> OSStatus {
        releaseKey()
        Self.onPress = onPress

        if handlerRef == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let handler: EventHandlerUPP = { _, _, _ in
                MainActor.assumeIsolated { EmergencyHotKey.onPress?() }
                return noErr
            }
            var installed: EventHandlerRef?
            let installStatus = InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, &installed)
            guard installStatus == noErr else {
                Self.onPress = nil
                return installStatus
            }
            handlerRef = installed
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4252_4C42), id: 1)  // 'BRLB'
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &registered)
        guard status == noErr else {
            Self.onPress = nil
            return status
        }
        hotKeyRef = registered
        return noErr
    }

    /// 등록을 푼다. 등록한 적 없거나 이미 풀었어도 안전하다. 앱 종료 때 부른다.
    public func unregister() {
        releaseKey()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        Self.onPress = nil
    }

    /// 키 등록만 푼다. 처리기는 남겨 둔다. 이미 풀렸어도 안전하다.
    private func releaseKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }
}
