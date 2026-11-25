/// 부스트를 멈추게 하는 이유의 집합. 하나라도 걸려 있으면 "잠자는 중"이다. (R6 C1 Q12-1)
///
/// 시스템 잠자기, 화면 잠자기, 화면 잠금은 겹쳐서 올 수 있다(예: 화면이 꺼진 뒤 잠금). 상태 머신에는 `willSleep`/`didWake`를
/// 한 번씩만 넣어야 하므로, 집합이 비었다가 생길 때와 다시 빌 때만 알려 준다. 시스템과 상관없는 순수 타입이라 따로 시험한다.
struct SleepReasons: Equatable {
    enum Reason: Hashable, CaseIterable {
        /// `NSWorkspace.willSleepNotification` … `didWakeNotification`
        case systemSleep
        /// `NSWorkspace.screensDidSleepNotification` … `screensDidWakeNotification`
        case screenSleep
        /// 분산 알림 `com.apple.screenIsLocked` … `com.apple.screenIsUnlocked`
        case screenLocked
    }

    /// 집합이 바뀌어 상태 머신에 알려야 하는 때
    enum Transition: Equatable {
        /// 비어 있다가 처음 생겼다 → `willSleep`
        case becameAsleep
        /// 마지막 이유가 풀렸다 → `didWake`
        case becameAwake
    }

    private(set) var active: Set<Reason> = []

    var isEmpty: Bool { active.isEmpty }

    /// 이유 하나를 걸거나 푼다. 알릴 일이 있을 때만 `Transition`을 돌려준다.
    /// 이미 걸린 이유를 또 걸거나, 걸리지 않은 이유를 푸는 것은 아무 일도 아니다.
    mutating func set(_ reason: Reason, active isActive: Bool) -> Transition? {
        let wasEmpty = active.isEmpty
        if isActive {
            active.insert(reason)
        } else {
            active.remove(reason)
        }
        switch (wasEmpty, active.isEmpty) {
        case (true, false): return .becameAsleep
        case (false, true): return .becameAwake
        default: return nil
        }
    }
}
