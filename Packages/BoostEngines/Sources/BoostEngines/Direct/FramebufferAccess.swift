/// 내장 프레임버퍼 `AppleCLCD2`에서 읽고 쓸 수 있는 속성. 두 개뿐이다. (#34)
///
/// 쓰기 함수는 이 열거형만 키로 받는다. 키 이름을 글로 받는 길을 만들지 않는다(P2: 온도 보정 키 등을 못 쓰게).
package enum FramebufferKey: String, CaseIterable, Sendable {
    /// 현재 밝기 레벨(nit × 65536)
    case level = "IOMFBBrightnessLevel"
    /// 레벨 상한(nit × 65536)
    case cap = "BLNitsCap"
}

package enum FramebufferError: Error, Equatable, Sendable {
    /// `disp0` 아래 `AppleCLCD2`를 찾지 못했다.
    case serviceNotFound
    /// 속성이 없거나 숫자가 아니다.
    case unreadable(FramebufferKey)
    /// 속성이 정수가 아닌 형식(`CFNumberGetType` 값을 담는다)이라 16.16 정수로 쓸 수 없다. 형식을 바꿔 쓰지 않는다.
    case unsupportedNumberType(FramebufferKey, rawType: Int)
    /// 값을 정수로 바꿀 수 없거나, 읽은 값의 형식에 들어가지 않는다. 아무것도 쓰지 않았다.
    case notRepresentable(FramebufferKey, nits: Double)
    /// 쓰기 호출이 `kern_return_t`로 실패했다. 성공을 돌려줘도 DCP가 받았다는 뜻은 아니므로 늘 다시 읽는다.
    case writeRejected(FramebufferKey, status: Int32)
}

/// 프레임버퍼 밝기 읽기·쓰기. 실제 구현은 `RegistryFramebuffer`이고, 테스트는 가짜로 바꾼다.
/// 값은 모두 nit다(16.16 변환은 구현 안에서 한다).
@MainActor
package protocol FramebufferAccess: AnyObject {
    func read(_ key: FramebufferKey) throws(FramebufferError) -> Double
    func write(_ key: FramebufferKey, nits: Double) throws(FramebufferError)
}
