import AppKit
import CoreGraphics

/// 밝기 키 사건 풀이. 순수 함수라 화면·권한 없이 시험한다.
/// 형식은 `docs/research/brightness-keys.md` §2(SDK 헤더로 확인한 부분과 §5.2의 이 기기 시험 결과).
enum BrightnessKey: String, Sendable {
    case up, down
}

enum KeyState: String, Sendable {
    case down, up
}

struct BrightnessKeyEvent: Equatable, Sendable {
    let key: BrightnessKey
    let state: KeyState
    let isRepeat: Bool
}

enum BrightnessKeyDecoder {
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`
    static let auxControlSubtype = 8
    /// `NX_SYSDEFINED`
    static let systemDefinedType: UInt32 = 14
    /// `NX_KEYTYPE_BRIGHTNESS_UP`, `NX_KEYTYPE_BRIGHTNESS_DOWN`
    static let brightnessUp = 2
    static let brightnessDown = 3

    /// 밝기 키가 아니거나 눌림·뗌이 아니면 nil(버린다).
    /// data1: 위 16비트 = 키 종류, 아래 16비트의 위 8비트 = 0x0A 눌림 / 0x0B 뗌, 맨 아래 비트 = 반복.
    static func decode(subtype: Int, data1: Int) -> BrightnessKeyEvent? {
        guard subtype == auxControlSubtype else { return nil }
        let keyType = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        let key: BrightnessKey
        switch keyType {
        case brightnessUp: key = .up
        case brightnessDown: key = .down
        default: return nil
        }
        let state: KeyState
        switch (flags & 0xFF00) >> 8 {
        case 0x0A: state = .down
        case 0x0B: state = .up
        default: return nil
        }
        return BrightnessKeyEvent(key: key, state: state, isRepeat: flags & 0x1 != 0)
    }
}

/// 탭 콜백이 받은 밝기 키 사건 하나. `ns`는 콜백에서 읽은 `MachClock` 값, `eventNs`는 CGEvent가 가진 시각(원본, 같은 시계인지 확인용).
struct KeyRecord: Equatable, Sendable {
    let ns: UInt64
    let eventNs: UInt64
    let event: BrightnessKeyEvent
}

/// 듣기 전용 이벤트 탭으로 밝기 키의 눌림·뗌 시각만 남긴다. 키를 바꾸거나 삼키지 않는다(`.listenOnly`, 콜백은 늘 사건을 그대로 돌려준다).
/// 탭은 전용 스레드의 실행 루프에서 돌려서, 메인 스레드 지연이 시각에 섞이지 않게 한다.
final class KeyTap: @unchecked Sendable {
    enum Placement: String, Sendable {
        case hid = "cghidEventTap"
        case session = "cgSessionEventTap"
    }

    struct Result: Sendable {
        var records: [KeyRecord]
        /// 시간 초과 등으로 꺼져서 다시 켠 때(콜백에서 읽은 `MachClock` 값)
        var reenabledNs: [UInt64]
    }

    private let lock = NSLock()
    private var records: [KeyRecord] = []
    private var reenabledNs: [UInt64] = []
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var running = false

    /// 탭을 만든다. HID 위치를 먼저, 안 되면 세션 위치, 그래도 안 되면 nil(입력 모니터링 권한이 없을 때).
    func start() -> Placement? {
        let mask: CGEventMask = 1 << CGEventMask(BrightnessKeyDecoder.systemDefinedType)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        for placement in [Placement.hid, .session] {
            let location: CGEventTapLocation = placement == .hid ? .cghidEventTap : .cgSessionEventTap
            guard let port = CGEvent.tapCreate(
                tap: location, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: keyTapCallback, userInfo: userInfo
            ) else { continue }
            lock.withLock {
                self.port = port
                running = true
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
                ready.signal()
                CFRunLoopRun()
                CFRunLoopRemoveSource(loop, source, .commonModes)
            }
            thread.name = "osd-lab.record.keytap"
            thread.qualityOfService = QualityOfService.userInteractive
            thread.start()
            ready.wait()
            return placement
        }
        return nil
    }

    /// 탭을 끄고 모은 기록을 돌려준다. 여러 번 불러도 안전하다.
    func stop() -> Result {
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
            return Result(records: records, reenabledNs: reenabledNs)
        }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        let now = MachClock.nowNanoseconds()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.withLock {
                reenabledNs.append(now)
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
            }
        default:
            guard type.rawValue == BrightnessKeyDecoder.systemDefinedType,
                  let nsEvent = NSEvent(cgEvent: event), nsEvent.type == .systemDefined,
                  let decoded = BrightnessKeyDecoder.decode(subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1)
            else { return }
            lock.withLock { records.append(KeyRecord(ns: now, eventNs: event.timestamp, event: decoded)) }
        }
    }
}

/// C 함수 포인터로 넘기려고 값을 잡지 않는 전역 클로저로 둔다. 사건은 늘 그대로 돌려준다(듣기 전용).
private let keyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        Unmanaged<KeyTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
