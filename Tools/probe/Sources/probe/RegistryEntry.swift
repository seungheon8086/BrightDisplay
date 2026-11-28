import Foundation
import IOKit

/// IORegistry 항목 하나. 다 쓰면 IOObjectRelease로 놓는다. 읽기만 한다. (#8)
final class RegistryEntry {
    private let object: io_registry_entry_t

    private init?(_ object: io_registry_entry_t) {
        guard object != IO_OBJECT_NULL else { return nil }
        self.object = object
    }

    deinit {
        IOObjectRelease(object)
    }

    /// 조건에 맞는 첫 서비스.
    static func service(matching: CFDictionary) -> RegistryEntry? {
        RegistryEntry(IOServiceGetMatchingService(kIOMainPortDefault, matching))
    }

    /// IOService 평면의 부모.
    func parent() -> RegistryEntry? {
        var parent: io_registry_entry_t = IO_OBJECT_NULL
        guard IORegistryEntryGetParentEntry(object, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        return RegistryEntry(parent)
    }

    /// IOService 평면에서 이 클래스(또는 그 하위 클래스)인 첫 자식.
    func child(conformingTo className: String) -> RegistryEntry? {
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(object, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while let child = RegistryEntry(IOIteratorNext(iterator)) {
            if IOObjectConformsTo(child.object, className) != 0 { return child }
        }
        return nil
    }

    /// 속성 하나. 없으면 nil.
    func property(_ key: String) -> PropertyNode? {
        guard let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return PropertyNode(value.takeRetainedValue())
    }

    /// 숫자 속성 하나를 Int64로. 없거나 숫자가 아니면 nil. 4ms 간격 읽기(`probe ramp`)에서 값을 거치지 않고 바로 꺼낸다.
    func integerProperty(_ key: String) -> Int64? {
        guard let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        let number = value.takeRetainedValue()
        guard CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        var result: Int64 = 0
        guard CFNumberGetValue((number as! CFNumber), .sInt64Type, &result) else { return nil }
        return result
    }

    /// 속성 전부. 속성이 적은 항목에만 쓴다.
    func properties() -> PropertyNode? {
        var dictionary: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(object, &dictionary, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary else { return nil }
        return PropertyNode(dictionary.takeRetainedValue())
    }
}
