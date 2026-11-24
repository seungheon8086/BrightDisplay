import Foundation
import Synchronization

/// `cbd.`: `corebrightnessdiag status-info` 출력에서 내장 디스플레이 항목(CBDisplays.<UUID>)의 키. (#8)
/// status-info만 실행한다. 열 이름에는 UUID를 넣지 않는다.
@MainActor
struct CoreBrightnessSource: Source {
    let prefix = "cbd."
    let title = "corebrightnessdiag status-info"

    private static let tool = URL(fileURLWithPath: "/usr/libexec/corebrightnessdiag")
    private static let timeout: Duration = .seconds(2)

    static let liveKeys: [PropertyPath] = [
        "Display.DisplayServicesBrightness",
        "Display.DisplayServicesLinearBrightness",
        "Display.DisplayNitsKey",
        "Display.NitsPhysical",
        "Display.BrightnessLimit",
        "Display.DisplayBrightnessCap",
        "Display.AppliedCompensations.HarmonyComp",
        "Display.AppliedCompensations.HarmonyEnabled",
        "Display.AppliedCompensations.BLRComp",
        "Display.AppliedCompensations.BLREnabled",
        "Display.EDRState.SDR",
        "Display.EDRState.Headroom",
        "Display.EDRState.RequestedHeadroom",
        "Display.EDRState.AvailableHeadroom",
        "Display.EDRState.MaxHeadroom",
        "Display.EDRState.PanelMax",
        "Display.EDRState.BrightnessCap",
        "AutoBrightness.AggregatedLux",
        "AutoBrightness.CBAutoBrightnessEnabled",
        "ColorModule.ColorModule.ColorAdaptationEnabled",
        "ColorModule.ColorModule.ColorAdaptationActive",
        "ColorModule.ColorModule.ColorAdaptationStrength",
        "ColorModule.ColorModule.ColorRamp.ColorRampWhitePointTarget",
    ].map(propertyPath)

    static let constantKeys: [PropertyPath] = [
        "BrightnessControlCapabilities.MaxNits",
        "BrightnessControlCapabilities.MinNits",
        "BrightnessControlCapabilities.NitsToUserBrightnessTable",
        "BrightnessControlCapabilities.ThermalMitigation",
        "BrightnessControlCapabilities.ThermalMitigationMinCap",
        "Display.Slider",
    ].map(propertyPath)

    func read(_ scope: ReadScope) -> SourceReading {
        let paths = scope == .live ? Self.liveKeys : Self.constantKeys
        do {
            let output = try runTool(Self.tool, arguments: ["status-info"], timeout: Self.timeout)
            return StatusInfo.reading(from: output, prefix: prefix, paths: paths)
        } catch {
            return .failed(prefix: prefix, paths: paths, reason: error.reason)
        }
    }
}

/// status-info 출력(plist) 읽기. 실행과 떼어 두어 테스트할 수 있게 한다. (#8)
enum StatusInfo {
    static func reading(from output: Data, prefix: String, paths: [PropertyPath]) -> SourceReading {
        do {
            let display = try builtInDisplay(in: output)
            return .collect(prefix: prefix, paths: paths, in: display)
        } catch {
            return .failed(prefix: prefix, paths: paths, reason: error.reason)
        }
    }

    /// CBDisplayInfo에서 builtIn이 true인 UUID를 찾고, CBDisplays.<UUID> 항목을 꺼낸다.
    static func builtInDisplay(in output: Data) throws(ProbeFailure) -> PropertyNode {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: output, format: nil)
        } catch {
            throw ProbeFailure("출력 형식이 다름: plist가 아님")
        }
        guard let root = PropertyNode(object) else {
            throw ProbeFailure("출력 형식이 다름: plist를 읽을 수 없음")
        }
        guard case .array(let displays)? = root.node(at: ["CBDisplayInfo"]) else {
            throw ProbeFailure("출력 형식이 다름: CBDisplayInfo 없음")
        }
        let builtInUUIDs = displays.compactMap { info -> String? in
            guard info.node(at: ["builtIn"]) == .value(.bool(true)),
                  case .value(.string(let uuid))? = info.node(at: ["UUID"]) else { return nil }
            return uuid
        }
        guard builtInUUIDs.count == 1 else {
            throw ProbeFailure(builtInUUIDs.isEmpty ? "내장 디스플레이 항목 없음" : "내장 디스플레이 항목이 여러 개")
        }
        guard let display = root.node(at: ["CBDisplays", builtInUUIDs[0]]) else {
            throw ProbeFailure("출력 형식이 다름: CBDisplays에 내장 디스플레이 항목 없음")
        }
        return display
    }
}

/// 외장 도구를 실행해 표준 출력을 받는다. timeout이 지나면 멈추고 실패로 본다. (#8)
private func runTool(_ url: URL, arguments: [String], timeout: Duration) throws(ProbeFailure) -> Data {
    let process = Process()
    process.executableURL = url
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    // waitUntilExit()는 끝난 뒤에도 60ms쯤 더 기다리므로, 종료 알림을 세마포어로 받는다.
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    do {
        try process.run()
    } catch {
        throw ProbeFailure("\(url.lastPathComponent)를 실행할 수 없음 (\(error.localizedDescription))")
    }

    // 출력은 다른 스레드에서 끝까지 읽는다. 도구가 멈춰도 여기서 기다리는 시간을 제한하기 위해서다.
    let output = OutputBox()
    let reader = pipe.fileHandleForReading
    let finished = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        output.store((try? reader.readToEnd()) ?? Data())
        finished.signal()
    }
    let deadline = DispatchTime.now() + timeout.timeInterval
    guard finished.wait(timeout: deadline) == .success, exited.wait(timeout: deadline) == .success else {
        process.terminate()
        throw ProbeFailure("\(url.lastPathComponent) 시간 초과 (\(timeout))")
    }
    guard process.terminationReason == .exit else {
        throw ProbeFailure("\(url.lastPathComponent)가 신호로 끝남 (\(process.terminationStatus))")
    }
    guard process.terminationStatus == 0 else {
        throw ProbeFailure("\(url.lastPathComponent) 종료 코드 \(process.terminationStatus)")
    }
    return output.load()
}

/// 다른 스레드에서 받은 출력을 넘겨받는 상자.
private final class OutputBox: Sendable {
    private let data = Mutex(Data())

    func store(_ value: Data) {
        data.withLock { $0 = value }
    }

    func load() -> Data {
        data.withLock { $0 }
    }
}
