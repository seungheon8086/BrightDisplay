@testable import BoostEngines

/// 창을 띄우지 않는 가짜. `swift test`가 화면을 바꾸면 안 되기 때문이다.
@MainActor
final class FakeOverlaySystem: OverlaySystem {
    /// nil이면 내장 디스플레이가 없는 것으로 본다.
    var screen: ScreenEDRValues? = ScreenEDRValues(edrCurrent: 1.0, edrPotential: 16.0, edrReference: 0.0)
    /// 정하면 show가 이 오류를 던진다.
    var showError: BoostEngineError?

    /// 지금 "화면에 있는" 내용. nil이면 아무것도 없다.
    private(set) var displayed: OverlayFrame?
    private(set) var showCount = 0
    private(set) var hideCount = 0

    func builtInScreen() -> ScreenEDRValues? { screen }

    func show(_ frame: OverlayFrame, configuration: OverlayConfiguration) throws(BoostEngineError) {
        showCount += 1
        if let showError { throw showError }
        displayed = frame
    }

    func hide() {
        hideCount += 1
        displayed = nil
    }
}

/// probe까지 마친 엔진과 가짜
@MainActor
func makeProbedEngine(
    configuration: OverlayConfiguration = OverlayConfiguration()
) async -> (engine: OverlayEngine, system: FakeOverlaySystem) {
    let system = FakeOverlaySystem()
    let engine = OverlayEngine(configuration: configuration, system: system)
    _ = await engine.probe()
    return (engine, system)
}

/// apply가 던진 오류. 던지지 않았으면 nil
@MainActor
func applyError(_ engine: OverlayEngine, _ targetNits: Double) -> BoostEngineError? {
    do throws(BoostEngineError) {
        try engine.apply(targetNits: targetNits)
        return nil
    } catch {
        return error
    }
}

/// 엔진이 꺼져 있는지: 엔진 상태와 가짜 화면 둘 다 본다.
@MainActor
func isOff(_ engine: OverlayEngine, _ system: FakeOverlaySystem) -> Bool {
    engine.shownFrame == nil && system.displayed == nil
}
