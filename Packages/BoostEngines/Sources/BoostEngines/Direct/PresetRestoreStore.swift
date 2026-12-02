import SystemBridge

/// 자동 전환 전의 프리셋 ID를 적어 두는 곳. (#104 결정 4, E2)
///
/// 엔진은 프리셋을 바꾸기 **전에** 원래 ID를 여기에 적고, 되돌린 것을 확인하면 지운다.
/// 앱이 도중에 죽으면 값이 남아 있으므로, 다음 실행의 `DirectEngine.restoreSystemValues()`가 보고 되돌린다.
/// 이 값이 있어야 크래시 뒤에도 사용자가 P3-500에 갇히지 않는다.
///
/// `AppIntegration`의 `CrashMarkerStore`와 같은 모양이다. 앱의 구현(UserDefaults)은 4단계에서 AppIntegration에 둔다.
@MainActor
public protocol PresetRestoreStore: AnyObject {
    /// 적어 둔 원래 프리셋 ID. 없으면 nil
    var savedPresetID: DisplayPresetID? { get }
    /// 적는다. nil이면 지운다.
    func save(_ id: DisplayPresetID?)
}

/// 메모리에만 둔다. 프로세스가 끝나면 사라지므로 크래시 뒤 복원은 되지 않는다. lab과 테스트용이다.
@MainActor
public final class InMemoryPresetRestoreStore: PresetRestoreStore {
    public private(set) var savedPresetID: DisplayPresetID?

    public init() {}

    public func save(_ id: DisplayPresetID?) {
        savedPresetID = id
    }
}
