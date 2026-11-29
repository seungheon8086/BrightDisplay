import AppKit
import CoreGraphics

// 밝기 키 시각. 듣기 전용 이벤트 탭으로 눌림·반복·뗌 시각만 남긴다. 키를 바꾸거나 삼키지 않는다. (#88)
// osd-lab `record`의 KeyTap과 같은 풀이다(출처 `docs/research/brightness-keys.md` §2).
// 구조 규칙상 osd-lab과 코드를 공유하지 않아 probe 안에 따로 두었다. 다른 점은 Option·Shift 표시를 더한 것이다.

enum RampKey: String, Sendable {
    case up, down
}

enum RampKeyState: String, Sendable {
    case down, up
}

/// 키를 누를 때 함께 눌린 Option·Shift. 세밀 조절(Option+Shift)을 구별하려고 이 둘만 남긴다.
struct RampKeyModifiers: Equatable, Sendable {
    var option = false
    var shift = false

    /// 칸 글자: 없으면 빈 칸, 있으면 `opt`, `shift`, `opt+shift` (`brightness-keys.md` §5.2의 표기).
    var label: String {
        [option ? "opt" : nil, shift ? "shift" : nil].compactMap { $0 }.joined(separator: "+")
    }
}

struct RampKeyEvent: Equatable, Sendable {
    let key: RampKey
    let state: RampKeyState
    let isRepeat: Bool
    let modifiers: RampKeyModifiers
}

enum RampKeyDecoder {
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`
    static let auxControlSubtype = 8
    /// `NX_SYSDEFINED`
    static let systemDefinedType: UInt32 = 14
    /// `NX_KEYTYPE_BRIGHTNESS_UP`, `NX_KEYTYPE_BRIGHTNESS_DOWN`
    static let brightnessUp = 2
    static let brightnessDown = 3

    /// 밝기 키가 아니거나 눌림·뗌이 아니면 nil(버린다).
    /// data1: 위 16비트 = 키 종류, 아래 16비트의 위 8비트 = 0x0A 눌림 / 0x0B 뗌, 맨 아래 비트 = 반복.
    /// `eventFlags`는 `CGEventFlags`의 raw 값이다.
    static func decode(subtype: Int, data1: Int, eventFlags: UInt64) -> RampKeyEvent? {
        guard subtype == auxControlSubtype else { return nil }
        let keyType = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        let key: RampKey
        switch keyType {
        case brightnessUp: key = .up
        case brightnessDown: key = .down
        default: return nil
        }
        let state: RampKeyState
        switch (flags & 0xFF00) >> 8 {
        case 0x0A: state = .down
        case 0x0B: state = .up
        default: return nil
        }
        let modifiers = RampKeyModifiers(
            option: eventFlags & CGEventFlags.maskAlternate.rawValue != 0,
            shift: eventFlags & CGEventFlags.maskShift.rawValue != 0
        )
        return RampKeyEvent(key: key, state: state, isRepeat: flags & 0x1 != 0, modifiers: modifiers)
    }
}

/// 탭이 받은 일 하나. `ns`는 콜백에서 읽은 `MachClock` 값이다.
struct RampKeyRecord: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case key(RampKeyEvent)
        /// 시간 초과 등으로 꺼져서 다시 켠 일.
        case tapReenabled
    }

    let ns: UInt64
    let kind: Kind
}

/// 듣기 전용 이벤트 탭. 전용 스레드의 실행 루프에서 돌려서, 메인 스레드 지연이 시각에 섞이지 않게 한다.
final class RampKeyTap: @unchecked Sendable {
    enum Placement: String, Sendable {
        case hid = "cghidEventTap"
        case session = "cgSessionEventTap"
    }

    private let lock = NSLock()
    private var records: [RampKeyRecord] = []
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var running = false
    /// 탭 스레드가 실행 루프에 소스를 붙였는지. `start()`가 위치를 돌려주기 전에 확인한다.
    private var attached = false

    /// 탭을 만든다. HID 위치를 먼저, 안 되면 세션 위치, 그래도 안 되면 nil(입력 모니터링 권한이 없을 때).
    func start() -> Placement? {
        let mask: CGEventMask = 1 << CGEventMask(RampKeyDecoder.systemDefinedType)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        for placement in [Placement.hid, .session] {
            let location: CGEventTapLocation = placement == .hid ? .cghidEventTap : .cgSessionEventTap
            guard let port = CGEvent.tapCreate(
                tap: location, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: rampKeyTapCallback, userInfo: userInfo
            ) else { continue }
            lock.withLock {
                self.port = port
                running = true
                attached = false
            }
            let ready = DispatchSemaphore(value: 0)
            let thread = Thread { [self] in
                let loop = CFRunLoopGetCurrent()
                guard let source = lock.withLock({ self.port }).flatMap({ CFMachPortCreateRunLoopSource(kCFAllocatorDefault, $0, 0) }) else {
                    ready.signal()
                    return
                }
                lock.withLock { runLoop = loop }
                CFRunLoopAddSource(loop, source, .commonModes)
                if let port = lock.withLock({ self.port }) { CGEvent.tapEnable(tap: port, enable: true) }
                // 소스를 붙였다고 알린 뒤에 바깥을 깨운다.
                lock.withLock { attached = true }
                ready.signal()
                CFRunLoopRun()
                CFRunLoopRemoveSource(loop, source, .commonModes)
            }
            thread.name = "probe.ramp.keytap"
            thread.qualityOfService = .userInteractive
            thread.start()
            ready.wait()
            if lock.withLock({ attached }) { return placement }
            // 실행 루프 소스를 못 붙였다: 키가 안 잡히므로 이 탭을 정리하고 다음 위치를 시도한다.
            _ = stop()
        }
        return nil
    }

    /// 탭을 끄고 모은 기록을 돌려준다. 여러 번 불러도 안전하다.
    func stop() -> [RampKeyRecord] {
        lock.withLock {
            if running {
                running = false
                if let port {
                    CGEvent.tapEnable(tap: port, enable: false)
                    CFMachPortInvalidate(port)
                }
                if let runLoop { CFRunLoopStop(runLoop) }
                port = nil
                runLoop = nil
            }
            return records
        }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        let now = MachClock.nowNanoseconds()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.withLock {
                records.append(RampKeyRecord(ns: now, kind: .tapReenabled))
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
            }
        default:
            guard type.rawValue == RampKeyDecoder.systemDefinedType,
                  let nsEvent = NSEvent(cgEvent: event), nsEvent.type == .systemDefined,
                  let decoded = RampKeyDecoder.decode(
                      subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1, eventFlags: event.flags.rawValue
                  )
            else { return }
            lock.withLock { records.append(RampKeyRecord(ns: now, kind: .key(decoded))) }
        }
    }
}

/// C 함수 포인터로 넘기려고 값을 잡지 않는 전역 클로저로 둔다. 사건은 늘 그대로 돌려준다(듣기 전용).
private let rampKeyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        Unmanaged<RampKeyTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
