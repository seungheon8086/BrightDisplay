import Foundation

/// 밝기 키 가로채기. 세션 위치 능동 이벤트 탭 하나로 밝기 키를 macOS보다 먼저 받는다. (R6 B)
///
/// ## 쓰는 법
/// ```swift
/// let tap = BrightnessKeyTap()
/// tap.onStatusChange = { status in … }
/// let status = tap.start { event in
///     // 메인 스레드에서 바로 정한다. 오래 걸리면 macOS가 탭을 끈다.
///     return shouldBoost(event) ? .swallow : .pass
/// }
/// ```
///
/// ## 정한 것 (R6 B Issue)
/// - 늘 능동 탭이라 손쉬운 사용 권한이 필요하다(Q1). 권한이 없으면 `start()`가 요청 대화상자를 띄우고 `.permissionDenied`를 돌려준다.
/// - 처리 함수는 밝기 키 **누름**(반복 포함)마다 메인 스레드에서 동기로 불린다(Q2, Q3).
///   뗌은 처리 함수에 보내지 않고, 한 번 누름(누름 → 반복들 → 뗌) 안에서 **넘긴 누름이 하나라도 있으면 넘기고, 모두 삼켰을 때만 삼킨다.**
///   macOS가 받은 누름에는 늘 뗌이 가야 macOS가 밝기 OSD를 닫는다(#60). 짝 없는 뗌은 넘긴다.
/// - 꺼짐은 `reenableWindow` 안에 `reenableLimit`번까지 다시 켠다. 그보다 많으면 탭을 내린다(Q5).
/// - 돌고 있는 동안 `permissionCheckInterval`마다 권한을 확인해, 빠졌으면 탭을 내린다(Q5 ㄱ).
///   능동 탭이 살아 있는 채로 권한이 빠지면 시스템 입력이 멈췄다는 보고가 있다(`docs/research/brightness-keys.md` §1).
/// - 탭이 없으면 키는 모두 macOS로 간다. 그래서 어떤 실패든 macOS 기본 동작으로 돌아간다.
@MainActor
public final class BrightnessKeyTap {
    public static let reenableLimit = 3
    public static let reenableWindow: Duration = .seconds(10)
    public static let permissionCheckInterval: Duration = .seconds(1)
    public static let slowHandlerThreshold: Duration = .milliseconds(50)

    public private(set) var status: BrightnessKeyTapStatus = .stopped {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }

    /// 상태가 바뀔 때마다 메인 스레드에서 부른다.
    public var onStatusChange: (@MainActor (BrightnessKeyTapStatus) -> Void)?
    /// 진단 알림. 앱은 쓰지 않아도 된다.
    public var onDiagnostic: (@MainActor (BrightnessKeyDiagnostic) -> Void)?

    private let system: any EventTapSystem
    private let now: @MainActor () -> ContinuousClock.Instant
    private let schedulePermissionCheck: @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)
    private let observeKeyCodeEvents: Bool

    private var handle: (any EventTapHandle)?
    private var handler: (@MainActor (BrightnessKeyEvent) -> KeyDisposition)?
    private var cancelPermissionCheck: (@MainActor () -> Void)?
    /// 방향마다, 지금 누르고 있는 한 번 누름 안에서 macOS로 넘긴 누름(첫 누름이든 반복이든)이 있었는가.
    /// 키가 없으면 누르고 있지 않은 것이다. 뗌이 이 값으로 정해지고 지운다.
    private var passedInPress: [BrightnessKeyDirection: Bool] = [:]
    private var turnOffTimes: [BrightnessKeyTapOffCause: [ContinuousClock.Instant]] = [:]

    /// - Parameter observeKeyCodeEvents: 진단용. 켜면 일반 키 사건도 받아, 키 코드 144·145만 `onDiagnostic`으로 알린다.
    ///   이 키는 처리 함수에 보내지 않고 늘 넘긴다. 다른 키는 보지도 기록하지도 않는다. 앱은 끈 채로 쓴다.
    public convenience init(observeKeyCodeEvents: Bool = false) {
        self.init(system: CGEventTapSystem(), observeKeyCodeEvents: observeKeyCodeEvents)
    }

    init(
        system: any EventTapSystem,
        observeKeyCodeEvents: Bool = false,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now },
        schedulePermissionCheck: @escaping @MainActor (@escaping @MainActor () -> Void) -> (@MainActor () -> Void)
            = BrightnessKeyTap.repeatingTimer
    ) {
        self.system = system
        self.observeKeyCodeEvents = observeKeyCodeEvents
        self.now = now
        self.schedulePermissionCheck = schedulePermissionCheck
    }

    /// 탭을 시작한다. 이미 돌고 있으면 처리 함수만 바꾼다.
    /// - Returns: 바뀐 뒤의 `status`. `.running`이 아니면 키는 모두 macOS로 간다.
    @discardableResult
    public func start(handler: @escaping @MainActor (BrightnessKeyEvent) -> KeyDisposition) -> BrightnessKeyTapStatus {
        self.handler = handler
        if status == .running { return status }

        guard system.isTrusted() else {
            system.requestTrust()
            self.handler = nil
            status = .permissionDenied
            return status
        }
        guard let handle = system.createTap(includeKeyEvents: observeKeyCodeEvents, process: { [weak self] input in
            self?.process(input) ?? true
        }) else {
            self.handler = nil
            status = .tapCreationFailed
            return status
        }
        self.handle = handle
        passedInPress = [:]
        turnOffTimes = [:]
        cancelPermissionCheck = schedulePermissionCheck { [weak self] in self?.checkPermission() }
        status = .running
        return status
    }

    /// 탭을 내린다. 언제 몇 번 불러도 된다.
    public func stop() {
        tearDown()
        status = .stopped
    }

    // MARK: - 내부 (테스트가 직접 부른다)

    /// 사건 하나를 처리한다. 넘기면 true, 버리면 false
    @discardableResult
    func process(_ input: TapInput) -> Bool {
        switch input {
        case .tapTurnedOff(let cause):
            handleTurnOff(cause)
            return true
        case .systemDefined(let subtype, let data1, let flags, let timestamp):
            return processSystemDefined(subtype: subtype, data1: data1, flags: flags, timestamp: timestamp)
        case .keyboard(let keyCode, let isDown, let isRepeat, let flags, let timestamp):
            if observeKeyCodeEvents, BrightnessKeyCodes.diagnostic.contains(keyCode) {
                report(.raw(BrightnessKeyRawRecord(
                    source: isDown ? .keyDown : .keyUp, keyType: Int(keyCode), isDown: isDown, isRepeat: isRepeat,
                    modifiers: BrightnessKeyModifiers(eventFlags: flags), data1: nil,
                    eventTimestampNanoseconds: timestamp, receivedAt: now(), disposition: .pass, handlerDuration: nil
                )))
            }
            return true
        case .other:
            return true
        }
    }

    /// 돌고 있는 동안 주기적으로 부른다. 권한이 빠졌으면 탭을 내린다.
    func checkPermission() {
        guard status == .running, !system.isTrusted() else { return }
        disable(.permissionRevoked)
    }

    // MARK: - 사건 처리

    /// 밝기 키 사건 하나를 정한다.
    ///
    /// 누름은 처리 함수가 정한다(반복도 하나씩). 뗌은 처리 함수에 보내지 않고, 같은 한 번 누름에서
    /// 넘긴 누름이 하나라도 있었으면 넘기고 모두 삼켰을 때만 삼킨다.
    /// 이유(#60): 위 키를 누른 채 100%를 넘으면 첫 누름은 macOS로 가서 OSD가 뜨고 반복은 삼켜진다.
    /// 뗌까지 삼키면 macOS는 누름만 받고 뗌을 못 받아 OSD를 닫지 않는다. 거꾸로 부스트에서 아래 키를
    /// 누른 채 100% 아래로 내려갈 때(첫 누름 삼킴, 반복 넘김)도 macOS가 받은 반복에는 뗌이 가야 한다.
    private func processSystemDefined(subtype: Int16, data1: Int, flags: UInt64, timestamp: UInt64) -> Bool {
        guard let aux = AuxKeyData(subtype: subtype, data1: data1) else { return true }
        let receivedAt = now()
        let modifiers = BrightnessKeyModifiers(eventFlags: flags)

        guard let direction = aux.direction else {
            if aux.isIllumination {
                report(.raw(record(aux, data1: data1, modifiers: modifiers, timestamp: timestamp, receivedAt: receivedAt,
                                   disposition: .pass, handlerDuration: nil)))
            }
            return true
        }

        var disposition = KeyDisposition.pass
        var duration: Duration?
        if aux.isDown {
            if let handler {
                let event = BrightnessKeyEvent(
                    direction: direction, isRepeat: aux.isRepeat, modifiers: modifiers, timestamp: receivedAt
                )
                disposition = handler(event)
                let elapsed = now() - receivedAt
                duration = elapsed
                if elapsed > Self.slowHandlerThreshold { report(.slowHandler(elapsed)) }
            }
            // 반복이 아닌 누름은 새 한 번 누름의 시작이다(앞의 뗌을 놓쳤어도 이어 세지 않는다).
            let passedBefore = aux.isRepeat ? (passedInPress[direction] ?? false) : false
            passedInPress[direction] = passedBefore || disposition == .pass
        } else {
            // 짝 없는 뗌(탭이 켜지기 전에 누른 키)은 넘긴다.
            let passedAny = passedInPress.removeValue(forKey: direction) ?? true
            disposition = passedAny ? .pass : .swallow
        }
        report(.raw(record(aux, data1: data1, modifiers: modifiers, timestamp: timestamp, receivedAt: receivedAt,
                           disposition: disposition, handlerDuration: duration)))
        return disposition == .pass
    }

    private func record(
        _ aux: AuxKeyData, data1: Int, modifiers: BrightnessKeyModifiers, timestamp: UInt64,
        receivedAt: ContinuousClock.Instant, disposition: KeyDisposition, handlerDuration: Duration?
    ) -> BrightnessKeyRawRecord {
        BrightnessKeyRawRecord(
            source: .systemDefined, keyType: aux.keyType, isDown: aux.isDown, isRepeat: aux.isRepeat,
            modifiers: modifiers, data1: data1, eventTimestampNanoseconds: timestamp, receivedAt: receivedAt,
            disposition: disposition, handlerDuration: handlerDuration
        )
    }

    // MARK: - 꺼짐과 안전 장치

    private func handleTurnOff(_ cause: BrightnessKeyTapOffCause) {
        guard status == .running, let handle else { return }
        report(.tapTurnedOff(cause))
        let current = now()
        var times = turnOffTimes[cause, default: []].filter { current - $0 < Self.reenableWindow }
        times.append(current)
        turnOffTimes[cause] = times
        guard times.count <= Self.reenableLimit else {
            disable(cause == .timeout ? .tooManyTimeouts : .tooManyUserInputDisables)
            return
        }
        handle.setEnabled(true)
        report(.tapReenabled(cause))
    }

    private func disable(_ reason: BrightnessKeyTapDisableReason) {
        tearDown()
        status = .disabled(reason)
    }

    private func tearDown() {
        handle?.invalidate()
        handle = nil
        handler = nil
        cancelPermissionCheck?()
        cancelPermissionCheck = nil
        passedInPress = [:]
        turnOffTimes = [:]
    }

    private func report(_ diagnostic: BrightnessKeyDiagnostic) {
        onDiagnostic?(diagnostic)
    }

    /// 메인 실행 루프의 반복 타이머. 돌려준 함수를 부르면 멈춘다.
    static func repeatingTimer(_ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) {
        let (seconds, attoseconds) = permissionCheckInterval.components
        let interval = TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { action() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
}
