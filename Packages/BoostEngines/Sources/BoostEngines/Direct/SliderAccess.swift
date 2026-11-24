import CoreGraphics
import Darwin

/// 밝기 슬라이더(DisplayServices) 접근 오류 (#34)
package enum SliderError: Error, Equatable, Sendable {
    case frameworkUnavailable(String)
    case symbolMissing(String)
    /// 함수가 0이 아닌 값을 돌려줬다.
    case callFailed(symbol: String, status: Int32)
}

/// 슬라이더 위치(0–1) 읽기·쓰기. 실제 구현은 `DisplayServicesSlider`이고, 테스트는 가짜로 바꾼다.
@MainActor
package protocol SliderAccess: AnyObject {
    /// `DisplayServicesCanChangeBrightness`
    func canChange() -> Bool
    func get() throws(SliderError) -> Float
    func set(_ value: Float) throws(SliderError)
}

/// DisplayServices 비공개 프레임워크의 슬라이더 함수. `dlopen`/`dlsym`으로 불러오고 링크하지 않는다. (#34)
///
/// 쓰는 함수는 셋이다: `DisplayServicesGetBrightness`, `DisplayServicesSetBrightness`, `DisplayServicesCanChangeBrightness`.
/// `…Smooth`, `…WithType`, `…SetLinearBrightness`, 알림 등록 함수는 부르지 않는다.
/// 선언은 Get과 짝으로 본 가설이다. 그래서 direct-lab은 시작할 때 같은 값을 다시 써 보고 Get으로 확인한 뒤에만 쓴다.
@MainActor
package final class DisplayServicesSlider: SliderAccess {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    private static let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    package static let getSymbol = "DisplayServicesGetBrightness"
    package static let setSymbol = "DisplayServicesSetBrightness"
    package static let canChangeSymbol = "DisplayServicesCanChangeBrightness"

    private let display: CGDirectDisplayID
    private let getFunction: GetBrightness
    private let setFunction: SetBrightness
    private let canChangeFunction: CanChangeBrightness

    /// 프레임워크와 심볼 세 개를 불러온다. 하나라도 없으면 던진다. 아무것도 부르지 않는다.
    package init(display: CGDirectDisplayID) throws(SliderError) {
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            throw .frameworkUnavailable(dlerror().map { String(cString: $0) } ?? "이유 모름")
        }
        guard let get = dlsym(handle, Self.getSymbol) else { throw .symbolMissing(Self.getSymbol) }
        guard let set = dlsym(handle, Self.setSymbol) else { throw .symbolMissing(Self.setSymbol) }
        guard let canChange = dlsym(handle, Self.canChangeSymbol) else { throw .symbolMissing(Self.canChangeSymbol) }
        self.display = display
        getFunction = unsafeBitCast(get, to: GetBrightness.self)
        setFunction = unsafeBitCast(set, to: SetBrightness.self)
        canChangeFunction = unsafeBitCast(canChange, to: CanChangeBrightness.self)
    }

    package func canChange() -> Bool {
        canChangeFunction(display)
    }

    package func get() throws(SliderError) -> Float {
        var value: Float = 0
        let status = getFunction(display, &value)
        guard status == 0 else { throw .callFailed(symbol: Self.getSymbol, status: status) }
        return value
    }

    package func set(_ value: Float) throws(SliderError) {
        let status = setFunction(display, value)
        guard status == 0 else { throw .callFailed(symbol: Self.setSymbol, status: status) }
    }
}
