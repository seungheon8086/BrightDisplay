/// 밝기 키 방향. BrightnessCore의 타입과 따로 둔다. 앱(C)이 둘을 잇는다. (R6 B)
public enum BrightnessKeyDirection: Equatable, Hashable, Sendable {
    case up
    case down
}

/// 밝기 키와 함께 눌린 수식키 (R6 B Q3)
public struct BrightnessKeyModifiers: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let option = BrightnessKeyModifiers(rawValue: 1 << 0)
    public static let shift = BrightnessKeyModifiers(rawValue: 1 << 1)
    public static let control = BrightnessKeyModifiers(rawValue: 1 << 2)
    public static let command = BrightnessKeyModifiers(rawValue: 1 << 3)
    /// fn(🌐) 키
    public static let function = BrightnessKeyModifiers(rawValue: 1 << 4)
}

/// 밝기 키 누름 하나. 누르고 있어서 온 반복도 하나씩 온다(`isRepeat`). 뗌은 바깥에 보내지 않는다. (R6 B Q3, Q4)
public struct BrightnessKeyEvent: Equatable, Sendable {
    public var direction: BrightnessKeyDirection
    /// 누르고 있어서 온 반복이면 true
    public var isRepeat: Bool
    public var modifiers: BrightnessKeyModifiers
    /// 탭이 사건을 받은 시각. SystemBridge 스냅숏과 같은 시계다.
    public var timestamp: ContinuousClock.Instant

    public init(
        direction: BrightnessKeyDirection, isRepeat: Bool, modifiers: BrightnessKeyModifiers,
        timestamp: ContinuousClock.Instant
    ) {
        self.direction = direction
        self.isRepeat = isRepeat
        self.modifiers = modifiers
        self.timestamp = timestamp
    }

    /// 세밀 조절(FR-2, 1/4 단계). Option과 Shift **만** 눌렸을 때 true다.
    /// fn은 세지 않는다. 내장 키보드에서 밝기 키를 누를 때 fn 비트가 함께 올 수 있어서다(가설, 시험으로 확인).
    public var isFine: Bool {
        modifiers.subtracting(.function) == [.option, .shift]
    }
}

/// 처리 함수가 돌려주는 결정 (R6 B Q2)
public enum KeyDisposition: Equatable, Sendable {
    /// macOS에 그대로 넘긴다.
    case pass
    /// 버린다. macOS는 이 키를 받지 못한다.
    case swallow
}

/// 탭이 스스로 내려간 이유 (R6 B Q5)
public enum BrightnessKeyTapDisableReason: Equatable, Sendable {
    /// 시간 초과 꺼짐이 제한보다 많이 왔다.
    case tooManyTimeouts
    /// 사용자 입력 꺼짐이 제한보다 많이 왔다.
    case tooManyUserInputDisables
    /// 돌고 있는 동안 손쉬운 사용 권한이 빠졌다.
    case permissionRevoked
}

/// `BrightnessKeyTap`의 상태. 탭이 없으면 키는 모두 macOS로 간다(안전한 실패).
public enum BrightnessKeyTapStatus: Equatable, Sendable {
    /// 시작 전이거나 `stop()` 뒤
    case stopped
    /// 탭이 돌고 있다.
    case running
    /// 손쉬운 사용 권한이 없다. 요청 대화상자는 띄웠다. 허용 뒤 `start()`를 다시 부른다.
    case permissionDenied
    /// 권한은 있지만 탭을 만들지 못했다.
    case tapCreationFailed
    /// 돌다가 스스로 내려갔다. `start()`를 다시 부르면 처음부터 시작한다.
    case disabled(BrightnessKeyTapDisableReason)
}

/// macOS가 탭을 끈 이유 (`kCGEventTapDisabledBy…`)
public enum BrightnessKeyTapOffCause: Equatable, Sendable {
    case timeout
    case userInput
}

/// 진단 알림. 앱은 쓰지 않아도 된다. 시험 도구가 events.csv를 쓰는 데 쓴다. (R6 B 제안 4)
public enum BrightnessKeyDiagnostic: Equatable, Sendable {
    /// macOS가 탭을 껐다.
    case tapTurnedOff(BrightnessKeyTapOffCause)
    /// 꺼진 탭을 다시 켰다.
    case tapReenabled(BrightnessKeyTapOffCause)
    /// 처리 함수가 기준(`BrightnessKeyTap.slowHandlerThreshold`)보다 오래 걸렸다.
    case slowHandler(Duration)
    /// 밝기·키보드 조명 관련 사건 하나의 원값과 결정
    case raw(BrightnessKeyRawRecord)
}

/// 사건 원값 기록. 밝기 키, 키보드 조명 키, (진단 옵션을 켰을 때) 키 코드 144·145만 만든다. 다른 키는 만들지 않는다.
public struct BrightnessKeyRawRecord: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// 시스템 정의 사건(종류 14, 하위 종류 8)
        case systemDefined
        case keyDown
        case keyUp
    }

    public var source: Source
    /// 시스템 정의 사건이면 `NX_KEYTYPE_*` 번호, 일반 키 사건이면 키 코드
    public var keyType: Int
    public var isDown: Bool
    public var isRepeat: Bool
    public var modifiers: BrightnessKeyModifiers
    /// 시스템 정의 사건의 `data1` 원값. 일반 키 사건이면 nil
    public var data1: Int?
    /// 사건 자체 시각(`CGEventTimestamp`, 부팅 뒤 나노초)
    public var eventTimestampNanoseconds: UInt64
    /// 탭이 받은 시각
    public var receivedAt: ContinuousClock.Instant
    public var disposition: KeyDisposition
    /// 처리 함수를 불렀으면 걸린 시간. 부르지 않았으면 nil
    public var handlerDuration: Duration?

    public init(
        source: Source, keyType: Int, isDown: Bool, isRepeat: Bool, modifiers: BrightnessKeyModifiers, data1: Int?,
        eventTimestampNanoseconds: UInt64, receivedAt: ContinuousClock.Instant, disposition: KeyDisposition,
        handlerDuration: Duration?
    ) {
        self.source = source
        self.keyType = keyType
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.modifiers = modifiers
        self.data1 = data1
        self.eventTimestampNanoseconds = eventTimestampNanoseconds
        self.receivedAt = receivedAt
        self.disposition = disposition
        self.handlerDuration = handlerDuration
    }
}
