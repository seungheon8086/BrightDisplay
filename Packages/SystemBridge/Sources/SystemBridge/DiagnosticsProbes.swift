import AppKit
import Darwin
import Foundation
import ObjectiveC

/// `PrivateAPIDiagnostics`가 쓰는 찾기·읽기를 한데 묶은 것. 계산과 판정을 실제 `dlsym` 없이 시험하려고 나눴다.
/// `DisplayServicesSlider.Calls`와 같은 방식이다. 실제 구현은 `live()`, 테스트는 가짜 값을 넣는다.
///
/// 여기에 있는 모든 호출은 읽기만 한다. 값을 쓰는 함수는 이름을 찾는 일(`dlsym`)까지만 한다.
@MainActor
struct DiagnosticsProbes {
    /// 예: "27.2.1"
    var osVersion: () -> String
    /// 예: "26B131". 못 읽으면 nil
    var osBuild: () -> String?
    var model: () -> String?
    var now: () -> Date

    /// DisplayServices 프레임워크를 열 수 있는가
    var displayServicesLoaded: () -> Bool
    /// DisplayServices 안에서 이 이름의 심볼을 찾을 수 있는가
    var displayServicesHasSymbol: (String) -> Bool
    var hasBuiltInDisplay: () -> Bool
    /// `DisplayServicesGetBrightness`를 내장 디스플레이로 부른다. 상태 코드와 값
    var callGetBrightness: () -> (status: Int32, value: Float)
    /// `DisplayServicesCanChangeBrightness`를 내장 디스플레이로 부른다.
    var callCanChangeBrightness: () -> Bool

    /// CoreDisplay 프레임워크를 열 수 있는가
    var coreDisplayLoaded: () -> Bool
    /// CoreDisplay 안에서 이 이름의 심볼을 찾을 수 있는가
    var coreDisplayHasSymbol: (String) -> Bool
    /// `CoreDisplay_Display_GetPresetCount`를 내장 디스플레이로 부른다. 부를 수 없으면 nil
    var callGetPresetCount: () -> UInt32?
    /// `CoreDisplay_Display_GetActivePresetIndex`를 내장 디스플레이로 부른다. 부를 수 없으면 nil
    var callGetActivePresetIndex: () -> Int32?

    /// `NSPanel`의 인스턴스 메서드 타입 인코딩. 메서드가 없으면 nil
    var panelMethodEncoding: (String) -> String?
    /// 이미 불러온 라이브러리 전체(`RTLD_DEFAULT`)에서 이 이름의 심볼을 찾을 수 있는가
    var hasGlobalSymbol: (String) -> Bool

    /// `AppleCLCD2`를 연다. 읽기 전용으로만 쓴다.
    var openFramebuffer: () -> Result<any FramebufferAccess, FramebufferError>
    /// `corebrightnessdiag status-info`를 읽는다. 다른 큐에서 읽고 메인 액터에서 돌아온다.
    var readCoreBrightness: () async -> Result<CoreBrightnessStatus, DisplayBrightnessCapError>
}

extension DiagnosticsProbes {
    /// DisplayServices 프레임워크 핸들. 프로세스에서 한 번만 연다. 못 열면 nil.
    /// `static let`은 처음 쓸 때 한 번만 초기화되므로 `live()`를 몇 번 불러도 `dlopen`은 한 번이다.
    /// 닫지 않는다(앱이 이미 `DisplayServicesSlider`로 열어 두고 쓴다).
    private static let displayServicesHandle: UnsafeMutableRawPointer? =
        dlopen(DisplayServicesSlider.frameworkPath, RTLD_LAZY | RTLD_LOCAL)

    /// CoreDisplay 프레임워크 핸들. `displayServicesHandle`와 같은 방식이다. 못 열면 nil.
    private static let coreDisplayHandle: UnsafeMutableRawPointer? =
        dlopen(CoreDisplayPresetAccess.frameworkPath, RTLD_LAZY | RTLD_LOCAL)

    /// 이 Mac의 실제 찾기·읽기
    static func live() -> DiagnosticsProbes {
        let handle = displayServicesHandle
        let coreDisplay = coreDisplayHandle

        return DiagnosticsProbes(
            osVersion: {
                let version = ProcessInfo.processInfo.operatingSystemVersion
                return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            },
            osBuild: { sysctlString("kern.osversion") },
            model: { hardwareModelIdentifier() },
            now: { Date() },
            displayServicesLoaded: { handle != nil },
            displayServicesHasSymbol: { name in
                guard let handle else { return false }
                return dlsym(handle, name) != nil
            },
            hasBuiltInDisplay: { builtInDisplayID() != nil },
            callGetBrightness: {
                // 호출 전에 프레임워크·심볼·디스플레이를 확인했지만, 어긋나면 상태 -1로 실패를 알린다.
                guard let handle, let display = builtInDisplayID(), let symbol = dlsym(handle, DisplayServicesSlider.getSymbol) else {
                    return (-1, 0)
                }
                var value: Float = 0
                let status = unsafeBitCast(symbol, to: DisplayServicesSlider.GetBrightness.self)(display, &value)
                return (status, value)
            },
            callCanChangeBrightness: {
                guard let handle, let display = builtInDisplayID(), let symbol = dlsym(handle, DisplayServicesSlider.canChangeSymbol) else {
                    return false
                }
                return unsafeBitCast(symbol, to: DisplayServicesSlider.CanChangeBrightness.self)(display)
            },
            coreDisplayLoaded: { coreDisplay != nil },
            coreDisplayHasSymbol: { name in
                guard let coreDisplay else { return false }
                return dlsym(coreDisplay, name) != nil
            },
            callGetPresetCount: {
                // 읽기 함수만 부른다. setter(`SetActivePresetIndex`)는 이름도 여기서 찾지 않는다.
                guard let coreDisplay, let display = builtInDisplayID(),
                      let symbol = dlsym(coreDisplay, CoreDisplayPresetAccess.countSymbol) else { return nil }
                return unsafeBitCast(symbol, to: CoreDisplayPresetAccess.GetPresetCount.self)(display)
            },
            callGetActivePresetIndex: {
                guard let coreDisplay, let display = builtInDisplayID(),
                      let symbol = dlsym(coreDisplay, CoreDisplayPresetAccess.activeIndexSymbol) else { return nil }
                return unsafeBitCast(symbol, to: CoreDisplayPresetAccess.GetActivePresetIndex.self)(display)
            },
            panelMethodEncoding: { name in
                // `class_getInstanceMethod`: 클래스에서 이름(셀렉터)으로 메서드를 찾는다. 부모 클래스까지 올라가며 찾는다.
                // `method_getTypeEncoding`: 그 메서드의 인자·반환 형식을 적은 글(예: `B16@0:8`)을 돌려준다.
                // 메서드를 부르지는 않는다. `LiquidGlassPanel`이 아니라 `NSPanel`을 보므로, 우리가 덮어쓰기 전 AppKit의 것을 확인한다.
                guard let method = class_getInstanceMethod(NSPanel.self, NSSelectorFromString(name)) else { return nil }
                return method_getTypeEncoding(method).map { String(cString: $0) } ?? ""
            },
            hasGlobalSymbol: { name in
                // RTLD_DEFAULT(= -2)는 Swift로 바로 가져오지 못해 `WindowBlur`와 같이 값으로 쓴다.
                dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) != nil
            },
            openFramebuffer: {
                do throws(FramebufferError) {
                    return .success(try RegistryFramebuffer())
                } catch {
                    return .failure(error)
                }
            },
            readCoreBrightness: {
                let reader = CoreBrightnessStatusReader()
                // 콜백으로 돌아오는 `read(completion:)`를 `async` 함수처럼 쓰게 감싼다.
                // `withCheckedContinuation`: 여기서 멈췄다가, 콜백이 `resume`을 부르면 그 값으로 이어 간다.
                // 기다리는 동안 메인 스레드는 막히지 않는다. 도구 실행은 다른 큐에서 하기 때문이다.
                return await withCheckedContinuation { continuation in
                    reader.read { continuation.resume(returning: $0) }
                }
            }
        )
    }
}

/// `sysctlbyname`으로 글자 값을 읽는다. 못 읽으면 nil. (`hardwareModelIdentifier`와 같은 방식)
private func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    let value = String(decoding: bytes, as: UTF8.self)
    return value.isEmpty ? nil : value
}
