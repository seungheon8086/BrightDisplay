import Foundation
import IOKit

/// IORegistry의 `AppleCLCD2`(내장 프레임버퍼)를 읽고 쓴다. (#34)
///
/// - 찾는 방법은 Tools/probe와 같다: 이름이 `disp0`인 서비스의 자식 중 `AppleCLCD2`. probe 코드를 가져다 쓰지 않고 새로 쓴다.
/// - 쓰기는 공개 함수 `IORegistryEntrySetCFProperty`다. 쓸 수 있는 키는 `FramebufferKey` 두 개뿐이다.
/// - 헤더 설명: 이 함수는 속성을 레지스트리 항목의 객체에 넘기고, 속성은 그 객체가 해석하며, 반환값은 객체가 돌려준 `kern_return_t`다.
///   항목에 속성 쓰기가 일반적으로 지원되는 것은 아니라고 적혀 있다. 반환값이 성공이어도 값이 저장됐다는 보장은 없으므로 늘 다시 읽는다.
@MainActor
package final class RegistryFramebuffer: FramebufferAccess {
    private let entry: io_registry_entry_t

    package init() throws(FramebufferError) {
        guard let entry = Self.findFramebuffer() else { throw .serviceNotFound }
        self.entry = entry
    }

    deinit {
        IOObjectRelease(entry)
    }

    package func read(_ key: FramebufferKey) throws(FramebufferError) -> Double {
        let number = try currentNumber(key)
        var raw: Int64 = 0
        guard CFNumberGetValue(number, .sInt64Type, &raw) else { throw .unreadable(key) }
        return FixedPoint1616.nits(fromRaw: raw)
    }

    package func write(_ key: FramebufferKey, nits: Double) throws(FramebufferError) {
        // 읽은 값과 같은 CFNumber 형식으로 쓴다. 정수 형식이 아니면 쓰지 않는다.
        let type = CFNumberGetType(try currentNumber(key))
        guard let raw = FixedPoint1616.raw(fromNits: nits) else { throw .notRepresentable(key, nits: nits) }
        guard let number = Self.makeNumber(raw, type: type) else {
            throw Self.isSupportedInteger(type) ? .notRepresentable(key, nits: nits) : .unsupportedNumberType(key, rawType: type.rawValue)
        }
        let status = IORegistryEntrySetCFProperty(entry, key.rawValue as CFString, number)
        guard status == KERN_SUCCESS else { throw .writeRejected(key, status: status) }
    }

    // MARK: - 내부

    private func currentNumber(_ key: FramebufferKey) throws(FramebufferError) -> CFNumber {
        guard let value = IORegistryEntryCreateCFProperty(entry, key.rawValue as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              CFGetTypeID(value) == CFNumberGetTypeID()
        else { throw .unreadable(key) }
        return unsafeDowncast(value, to: CFNumber.self)
    }

    private static func isSupportedInteger(_ type: CFNumberType) -> Bool {
        switch type {
        case .sInt32Type, .intType, .sInt64Type, .longLongType, .longType, .cfIndexType, .nsIntegerType: true
        default: false
        }
    }

    /// 형식의 너비에 맞춰 만든다. 지원하지 않는 형식이거나 값이 들어가지 않으면 nil.
    private static func makeNumber(_ raw: Int64, type: CFNumberType) -> CFNumber? {
        switch type {
        case .sInt32Type, .intType:
            guard var value = Int32(exactly: raw) else { return nil }
            return CFNumberCreate(kCFAllocatorDefault, type, &value)
        case .sInt64Type, .longLongType, .longType, .cfIndexType, .nsIntegerType:
            var value = raw
            return CFNumberCreate(kCFAllocatorDefault, type, &value)
        default:
            return nil
        }
    }

    private static func findFramebuffer() -> io_registry_entry_t? {
        let parent = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("disp0"))
        guard parent != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(parent, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != IO_OBJECT_NULL {
            if IOObjectConformsTo(child, "AppleCLCD2") != 0 { return child }
            IOObjectRelease(child)
        }
        return nil
    }
}
