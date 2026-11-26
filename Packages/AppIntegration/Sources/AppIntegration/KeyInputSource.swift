import SystemBridge

/// 밝기 키 입력. 실제는 `BrightnessKeyTap`이고, 테스트는 처리 함수를 직접 부르는 가짜로 바꾼다.
/// `BrightnessKeyTap`의 가짜 주입 `init`이 `internal`이라 앱 쪽에 얇은 프로토콜을 둔다. (R6 C1 Q1)
@MainActor
public protocol KeyInputSource: AnyObject {
    var status: BrightnessKeyTapStatus { get }
    var onStatusChange: (@MainActor (BrightnessKeyTapStatus) -> Void)? { get set }
    @discardableResult
    func start(handler: @escaping @MainActor (BrightnessKeyEvent) -> KeyDisposition) -> BrightnessKeyTapStatus
    func stop()
}

extension BrightnessKeyTap: KeyInputSource {}
