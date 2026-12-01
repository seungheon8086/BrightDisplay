import CoreGraphics
import Darwin

/// 밝기 슬라이더(DisplayServices) 접근 오류 (#34)
public enum SliderError: Error, Equatable, Sendable {
    case frameworkUnavailable(String)
    case symbolMissing(String)
    /// 함수가 0이 아닌 값을 돌려줬다.
    case callFailed(symbol: String, status: Int32)
    /// 쓰려는 값이 NaN이나 무한이라 아무것도 부르지 않았다. (#91)
    case invalidValue(Float)
}

/// `setSmoothly`가 실제로 한 일. (#91)
public enum SliderWriteMode: Equatable, Sendable {
    /// `…Smooth`로 보냈다. macOS 키처럼 약 0.26초에 걸쳐 바뀐다.
    case smooth
    /// 이미 목표 값이라 아무것도 부르지 않았다.
    case unchanged
    /// `…Smooth`를 못 써서 `set`으로 바로 썼다.
    case instant(SliderFallbackReason)
}

/// `setSmoothly`가 `set`으로 물러난 이유. (#91)
public enum SliderFallbackReason: Equatable, Sendable {
    /// `DisplayServicesSetBrightnessSmooth` 심볼이 없다.
    case smoothUnavailable
    /// `…Smooth`가 0이 아닌 값을 돌려줬다.
    case smoothFailed(status: Int32)
    /// 변화량을 계산하려고 `get()`을 불렀는데 실패했다.
    case readFailed
}

/// 슬라이더 위치(0–1) 읽기·쓰기. 실제 구현은 `DisplayServicesSlider`이고, 테스트는 가짜로 바꾼다.
@MainActor
public protocol SliderAccess: AnyObject {
    /// `DisplayServicesCanChangeBrightness`
    func canChange() -> Bool
    func get() throws(SliderError) -> Float
    func set(_ value: Float) throws(SliderError)
    /// macOS 밝기 키처럼 약 0.26초에 걸쳐 target(0–1)으로 바꾼다.
    ///
    /// - `target`이 0–1 밖이면 0–1로 잘라서 쓴다. NaN이나 무한이면 아무것도 부르지 않고 `SliderError.invalidValue`를 던진다.
    /// - 부드러운 전환을 못 쓰면 `set`으로 바로 쓰고 이유를 `.instant`로 알린다. 그 `set`까지 실패하면 그 오류를 던진다.
    @discardableResult
    func setSmoothly(_ target: Float) throws(SliderError) -> SliderWriteMode
}

/// `setSmoothly`의 계산. 부르는 일 없이 "무엇을 보낼지"만 정한다. (#91)
enum SmoothStep: Equatable {
    /// 잘린 목표 값과 지금 값의 차이가 이보다 작으면 이미 목표로 본다.
    /// Float 눈금(0.5 근처에서 약 6e-8)보다 크고, 슬라이더 한 칸(1/64 ≈ 0.0156)보다 한참 작다.
    static let unchangedTolerance: Float = 1e-6

    /// NaN·무한. 아무것도 부르지 않는다.
    case invalid
    /// 이미 목표라 아무것도 부르지 않는다.
    case unchanged
    /// 잘린 목표 값. 변화량 없이 `set`으로 쓸 때도 이 값을 쓴다.
    case send(clamped: Float, delta: Float)

    /// - Parameters:
    ///   - target: 쓰는 쪽이 준 목표 값
    ///   - current: 지금 슬라이더 값(`get()`). 앞 `…Smooth`가 정한 목표를 즉시 돌려준다.
    static func plan(target: Float, current: Float) -> SmoothStep {
        guard target.isFinite else { return .invalid }
        // 0 아래로 가는 변화량을 넘기면 macOS가 램프 없이 뛴다(#88 2차 시험). 그래서 0–1로 자른다.
        let clamped = min(max(target, 0), 1)
        let delta = clamped - current
        if abs(delta) < unchangedTolerance { return .unchanged }
        return .send(clamped: clamped, delta: delta)
    }
}

/// DisplayServices 비공개 프레임워크의 슬라이더 함수. `dlopen`/`dlsym`으로 불러오고 링크하지 않는다. (#34)
///
/// 쓰는 함수는 넷이다: `DisplayServicesGetBrightness`, `DisplayServicesSetBrightness`, `DisplayServicesCanChangeBrightness`,
/// 그리고 `DisplayServicesSetBrightnessSmooth`(#91). 앞의 셋은 없으면 `init`이 던지고, `…Smooth`는 없어도 된다.
/// `…WithType`, `…SetLinearBrightness`, 알림 등록 함수는 부르지 않는다.
/// 선언은 Get과 짝으로 본 가설이다. 그래서 direct-lab은 시작할 때 같은 값을 다시 써 보고 Get으로 확인한 뒤에만 쓴다.
///
/// `set`은 값을 바로 바꾼다(램프 없음). `setSmoothly`는 `…Smooth`로 macOS 밝기 키와 같은 램프(8ms 간격, 약 0.26초)를 쓴다.
/// `…Smooth`에 넘기는 float는 목표 값이 아니라 **앞 목표에 더하는 변화량**이다(`private-apis.md`).
/// 그래서 `target − get()`을 넘긴다. `get()`은 `…Smooth`를 부른 즉시 새 목표를 돌려준다.
@MainActor
public final class DisplayServicesSlider: SliderAccess {
    typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias SetBrightnessSmooth = @convention(c) (CGDirectDisplayID, Float) -> Int32
    typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    /// 진단(`PrivateAPIDiagnostics`)도 이 경로와 아래 이름·함수 형식을 쓴다. 한 곳에서만 적는다.
    static let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    public static let getSymbol = "DisplayServicesGetBrightness"
    public static let setSymbol = "DisplayServicesSetBrightness"
    public static let smoothSymbol = "DisplayServicesSetBrightnessSmooth"
    public static let canChangeSymbol = "DisplayServicesCanChangeBrightness"

    /// 실제 함수 호출 넷을 감싼 것. 계산과 물러남 규칙을 실제 `dlsym` 없이 시험하려고 나눴다. (#91)
    struct Calls {
        var canChange: () -> Bool
        /// 상태 코드와 읽은 값. 상태가 0이 아니면 값은 쓰지 않는다.
        var get: () -> (status: Int32, value: Float)
        var set: (Float) -> Int32
        /// nil이면 `…Smooth` 심볼이 없다.
        var smooth: ((Float) -> Int32)?
    }

    private let calls: Calls

    /// 프레임워크와 필수 심볼 셋을 불러온다. 하나라도 없으면 던진다. 아무것도 부르지 않는다.
    /// `…Smooth`는 없어도 던지지 않는다. 그때는 `setSmoothly`가 `set`으로 물러난다.
    public init(display: CGDirectDisplayID) throws(SliderError) {
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            throw .frameworkUnavailable(dlerror().map { String(cString: $0) } ?? "이유 모름")
        }
        guard let get = dlsym(handle, Self.getSymbol) else { throw .symbolMissing(Self.getSymbol) }
        guard let set = dlsym(handle, Self.setSymbol) else { throw .symbolMissing(Self.setSymbol) }
        guard let canChange = dlsym(handle, Self.canChangeSymbol) else { throw .symbolMissing(Self.canChangeSymbol) }
        let getFunction = unsafeBitCast(get, to: GetBrightness.self)
        let setFunction = unsafeBitCast(set, to: SetBrightness.self)
        let canChangeFunction = unsafeBitCast(canChange, to: CanChangeBrightness.self)
        let smoothFunction = dlsym(handle, Self.smoothSymbol).map { unsafeBitCast($0, to: SetBrightnessSmooth.self) }
        calls = Calls(
            canChange: { canChangeFunction(display) },
            get: {
                var value: Float = 0
                let status = getFunction(display, &value)
                return (status, value)
            },
            set: { setFunction(display, $0) },
            smooth: smoothFunction.map { function in { function(display, $0) } }
        )
    }

    /// 테스트용: 호출을 가짜로 바꿔 만든다.
    init(calls: Calls) {
        self.calls = calls
    }

    public func canChange() -> Bool {
        calls.canChange()
    }

    public func get() throws(SliderError) -> Float {
        let (status, value) = calls.get()
        guard status == 0 else { throw .callFailed(symbol: Self.getSymbol, status: status) }
        return value
    }

    public func set(_ value: Float) throws(SliderError) {
        let status = calls.set(value)
        guard status == 0 else { throw .callFailed(symbol: Self.setSymbol, status: status) }
    }

    @discardableResult
    public func setSmoothly(_ target: Float) throws(SliderError) -> SliderWriteMode {
        // NaN·무한은 읽기 전에 거른다. 아무것도 부르지 않는다.
        guard target.isFinite else { throw .invalidValue(target) }
        let clamped = min(max(target, 0), 1)

        guard let smooth = calls.smooth else {
            try set(clamped)
            return .instant(.smoothUnavailable)
        }
        let current: Float
        do {
            current = try get()
        } catch {
            try set(clamped)
            return .instant(.readFailed)
        }
        switch SmoothStep.plan(target: target, current: current) {
        case .invalid:
            throw .invalidValue(target)
        case .unchanged:
            return .unchanged
        case .send(let clamped, let delta):
            let status = smooth(delta)
            if status == 0 { return .smooth }
            try set(clamped)
            return .instant(.smoothFailed(status: status))
        }
    }
}
