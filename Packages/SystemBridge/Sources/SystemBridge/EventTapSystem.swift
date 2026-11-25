import AppKit
import ApplicationServices
import CoreGraphics

/// 만든 탭 하나. 실제는 `CGEventTapHandle`, 테스트는 가짜다.
@MainActor
protocol EventTapHandle: AnyObject {
    /// `CGEventTapEnable`
    func setEnabled(_ enabled: Bool)
    /// 탭을 실행 루프에서 빼고 없앤다. 여러 번 불러도 된다.
    func invalidate()
}

/// 권한 확인과 탭 만들기. `BrightnessKeyTap`이 이것만 거쳐 시스템을 부른다. (R6 B)
@MainActor
protocol EventTapSystem: AnyObject {
    /// 손쉬운 사용 권한이 있는가(`AXIsProcessTrusted`)
    func isTrusted() -> Bool
    /// 권한 요청 대화상자를 띄운다(`AXIsProcessTrustedWithOptions`, 프롬프트 켬). 결과는 기다리지 않는다.
    func requestTrust()
    /// 세션 위치 능동 탭을 만들어 메인 실행 루프에 넣는다. 실패하면 nil
    /// - Parameter process: 사건 하나를 받아 넘기면 true, 버리면 false를 돌려준다.
    func createTap(includeKeyEvents: Bool, process: @escaping @MainActor (TapInput) -> Bool) -> (any EventTapHandle)?
}

// MARK: - 실제 구현

/// CoreGraphics 이벤트 탭 (공개 API)
@MainActor
final class CGEventTapSystem: EventTapSystem {
    /// `kAXTrustedCheckOptionPrompt`의 값. 전역 변수를 Swift 6에서 바로 읽으면 동시성 경고가 나서 글자로 쓴다.
    private static let promptOptionKey = "AXTrustedCheckOptionPrompt"
    /// `NX_SYSDEFINED` (IOLLEvent.h)
    nonisolated static let systemDefinedType: UInt32 = 14

    func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func requestTrust() {
        _ = AXIsProcessTrustedWithOptions([Self.promptOptionKey: true] as CFDictionary)
    }

    func createTap(includeKeyEvents: Bool, process: @escaping @MainActor (TapInput) -> Bool) -> (any EventTapHandle)? {
        var mask = CGEventMask(1) << CGEventMask(Self.systemDefinedType)
        if includeKeyEvents {
            mask |= CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)
            mask |= CGEventMask(1) << CGEventMask(CGEventType.keyUp.rawValue)
        }
        let box = TapCallbackBox(process: process)
        // C 콜백은 값을 붙잡을 수 없어서, 처리 함수를 상자에 넣고 그 주소를 userInfo로 넘긴다.
        // 상자는 핸들이 붙잡고, 핸들을 없애기 전에 탭을 먼저 없앤다.
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let box = Unmanaged<TapCallbackBox>.fromOpaque(userInfo).takeUnretainedValue()
            // 탭을 메인 실행 루프에 넣었으므로 콜백은 메인 스레드에서 돈다.
            let pass = MainActor.assumeIsolated { box.process(CGEventTapSystem.input(type: type, event: event)) }
            return pass ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(box).toOpaque()
        ) else {
            return nil
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEventTapHandle(port: port, source: source, box: box)
    }

    /// CoreGraphics 사건을 `TapInput`으로 바꾼다. 밝기와 상관없는 키 사건은 키 코드만 본다(기록하지 않는다).
    nonisolated static func input(type: CGEventType, event: CGEvent) -> TapInput {
        switch type {
        case .tapDisabledByTimeout:
            return .tapTurnedOff(.timeout)
        case .tapDisabledByUserInput:
            return .tapTurnedOff(.userInput)
        case .keyDown, .keyUp:
            return .keyboard(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                isDown: type == .keyDown,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                flags: event.flags.rawValue,
                timestampNanoseconds: event.timestamp
            )
        default:
            guard type.rawValue == systemDefinedType, let nsEvent = NSEvent(cgEvent: event) else { return .other }
            return .systemDefined(
                subtype: nsEvent.subtype.rawValue, data1: nsEvent.data1,
                flags: event.flags.rawValue, timestampNanoseconds: event.timestamp
            )
        }
    }
}

/// 탭 콜백이 부를 처리 함수를 담는 상자
final class TapCallbackBox {
    let process: @MainActor (TapInput) -> Bool

    init(process: @escaping @MainActor (TapInput) -> Bool) {
        self.process = process
    }
}

@MainActor
final class CGEventTapHandle: EventTapHandle {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    /// 콜백이 쓰는 상자. 탭이 살아 있는 동안 붙잡는다.
    private var box: TapCallbackBox?

    init(port: CFMachPort, source: CFRunLoopSource, box: TapCallbackBox) {
        self.port = port
        self.source = source
        self.box = box
    }

    func setEnabled(_ enabled: Bool) {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: enabled)
    }

    func invalidate() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        port = nil
        source = nil
        box = nil
    }
}
