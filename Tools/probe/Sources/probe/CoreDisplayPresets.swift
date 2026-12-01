import CoreGraphics
import Darwin
import Foundation

/// CoreDisplay 비공개 프레임워크의 디스플레이 프리셋 함수 다섯 개. dlopen/dlsym으로 불러오고 링크하지 않는다. (#102)
///
/// 비공개 함수를 부르는 곳은 이 파일뿐이다. 다른 파일은 여기서 나온 Swift 타입(`PresetSlot` 등)만 쓴다.
/// 선언은 refmode 설계 문서에 적힌 추정이다(Apple이 보장하지 않음). 출처는 `docs/research/private-apis.md`.
/// `…FactoryResetPreset` 같은 이름이 비슷한 다른 함수는 부르지 않는다(보정값까지 지울 수 있음).
enum CoreDisplayPresets {
    static let frameworkPath = "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay"

    /// 칸 수 상한. 넘으면 읽지 않고 오류로 끝낸다.
    static let maximumSlotCount = 4096

    /// 다섯 함수의 이름. 출력 순서이기도 하다.
    enum Symbol: String, CaseIterable {
        case getPresetCount = "CoreDisplay_Display_GetPresetCount"
        case getActivePresetIndex = "CoreDisplay_Display_GetActivePresetIndex"
        case copyPreset = "CoreDisplay_Display_CopyPreset"
        case setActivePresetIndex = "CoreDisplay_Display_SetActivePresetIndex"
        case getFactoryDefaultPresetIndex = "CoreDisplay_Display_GetFactoryDefaultPresetIndex"

        /// 읽기만 하는 함수인가. `probe preset list`는 읽기 함수 넷만 있으면 돈다.
        var isRead: Bool { self != .setActivePresetIndex }
    }

    // 추정 선언. CGDirectDisplayID는 UInt32.
    typealias GetPresetCount = @convention(c) (CGDirectDisplayID) -> UInt32
    typealias GetActivePresetIndex = @convention(c) (CGDirectDisplayID) -> Int32
    /// 이름이 Copy이므로 돌려받은 사전은 우리가 놓아야 한다(+1).
    typealias CopyPreset = @convention(c) (CGDirectDisplayID, UInt32) -> Unmanaged<CFDictionary>?
    typealias SetActivePresetIndex = @convention(c) (CGDirectDisplayID, UInt32) -> Bool
    typealias GetFactoryDefaultPresetIndex = @convention(c) (CGDirectDisplayID) -> Int32

    /// 불러오기 결과. 프레임워크를 못 열면 `handle`이 nil이다.
    struct Loaded {
        /// 함수 이름마다 찾았는지. 프레임워크를 못 열었으면 모두 false.
        let found: [Symbol: Bool]
        let failure: ProbeFailure?
        fileprivate let getPresetCount: GetPresetCount?
        fileprivate let getActivePresetIndex: GetActivePresetIndex?
        fileprivate let copyPreset: CopyPreset?
        fileprivate let setActivePresetIndex: SetActivePresetIndex?
        fileprivate let getFactoryDefaultPresetIndex: GetFactoryDefaultPresetIndex?

        var missingReadSymbols: [Symbol] {
            Symbol.allCases.filter { $0.isRead && found[$0] != true }
        }

        var canRead: Bool { failure == nil && missingReadSymbols.isEmpty }
        var canSet: Bool { canRead && found[.setActivePresetIndex] == true }
    }

    static func load() -> Loaded {
        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "이유 모름"
            return Loaded(
                found: Dictionary(uniqueKeysWithValues: Symbol.allCases.map { ($0, false) }),
                failure: ProbeFailure("CoreDisplay.framework를 불러올 수 없음 (\(reason))"),
                getPresetCount: nil, getActivePresetIndex: nil, copyPreset: nil,
                setActivePresetIndex: nil, getFactoryDefaultPresetIndex: nil
            )
        }
        func symbol(_ symbol: Symbol) -> UnsafeMutableRawPointer? { dlsym(handle, symbol.rawValue) }
        let count = symbol(.getPresetCount)
        let active = symbol(.getActivePresetIndex)
        let copy = symbol(.copyPreset)
        let setter = symbol(.setActivePresetIndex)
        let factory = symbol(.getFactoryDefaultPresetIndex)
        return Loaded(
            found: [
                .getPresetCount: count != nil, .getActivePresetIndex: active != nil, .copyPreset: copy != nil,
                .setActivePresetIndex: setter != nil, .getFactoryDefaultPresetIndex: factory != nil,
            ],
            failure: nil,
            getPresetCount: count.map { unsafeBitCast($0, to: GetPresetCount.self) },
            getActivePresetIndex: active.map { unsafeBitCast($0, to: GetActivePresetIndex.self) },
            copyPreset: copy.map { unsafeBitCast($0, to: CopyPreset.self) },
            setActivePresetIndex: setter.map { unsafeBitCast($0, to: SetActivePresetIndex.self) },
            getFactoryDefaultPresetIndex: factory.map { unsafeBitCast($0, to: GetFactoryDefaultPresetIndex.self) }
        )
    }

    /// 칸 하나를 읽은 결과: 형 검사를 거친 값과 원래 사전.
    struct SlotRead {
        let slot: PresetSlot
        let dictionary: CFDictionary?
    }

    /// 읽기. 한 디스플레이에 대해 부른다.
    struct Reader {
        private let loaded: Loaded
        let display: CGDirectDisplayID

        /// 읽기 함수 넷이 모두 있을 때만 만든다.
        init?(_ loaded: Loaded, display: CGDirectDisplayID) {
            guard loaded.canRead else { return nil }
            self.loaded = loaded
            self.display = display
        }

        var slotCount: Int { Int(loaded.getPresetCount!(display)) }

        /// 지금 프리셋 번호. 음수(없음)는 nil.
        var activeIndex: Int? {
            let value = loaded.getActivePresetIndex!(display)
            return value >= 0 ? Int(value) : nil
        }

        var factoryDefaultIndex: Int? {
            let value = loaded.getFactoryDefaultPresetIndex!(display)
            return value >= 0 ? Int(value) : nil
        }

        /// 칸 하나의 사전. 함수가 nil을 주면 nil.
        func rawSlot(_ index: Int) -> CFDictionary? {
            guard index >= 0, index < slotCount else { return nil }
            return loaded.copyPreset!(display, UInt32(index))?.takeRetainedValue()
        }

        /// 모든 칸을 읽는다. 칸 수가 상한을 넘으면 읽지 않고 실패.
        /// `--keys`가 사전을 다시 보여 줄 수 있도록 원래 사전도 함께 돌려준다.
        func readSlots() -> Result<[SlotRead], ProbeFailure> {
            let count = slotCount
            guard count <= maximumSlotCount else {
                return .failure(ProbeFailure("프리셋 칸 수가 상한(\(maximumSlotCount))을 넘음: \(count)"))
            }
            return .success((0..<count).map { index in
                let dictionary = rawSlot(index)
                return SlotRead(slot: PresetSlot.parse(index: index, dictionary: dictionary), dictionary: dictionary)
            })
        }
    }

    /// 바꾸기. 이 구조체는 `canSet`일 때만 만들어지고, `apply`를 부르는 곳은 `probe preset set`뿐이다.
    struct Setter {
        private let loaded: Loaded
        let display: CGDirectDisplayID

        init?(_ loaded: Loaded, display: CGDirectDisplayID) {
            guard loaded.canSet else { return nil }
            self.loaded = loaded
            self.display = display
        }

        /// setter를 한 번 부른다. 돌려받은 Bool은 성공의 증거가 아니다(다시 읽어서 확인한다).
        func apply(index: Int) -> Bool {
            loaded.setActivePresetIndex!(display, UInt32(index))
        }
    }
}
