import Foundation

/// `corebrightnessdiag status-info` 출력을 읽지 못했다. (#34)
public enum DisplayBrightnessCapError: Error, Equatable, Sendable {
    case toolFailed(String)
    case unexpectedFormat(String)
}

/// `corebrightnessdiag status-info`에서 꺼낸 내장 디스플레이 값. 키 하나를 못 찾으면 그 값만 nil이다. (R5 S1)
///
/// 키 위치는 내장 디스플레이 항목(`CBDisplays.<UUID>`) 아래 경로다. probe의 `cbd.` 열과 같다.
public struct CoreBrightnessStatus: Sendable, Equatable {
    /// `Display.DisplayBrightnessCap`: 열·전력 상한(nit). D는 cap을 이 값 이하로만 쓴다(P2).
    public var displayBrightnessCap: Double?
    /// `Display.EDRState.Headroom`: 지금 적용된 headroom. NSScreen 값의 교차 확인용(Q11)
    public var headroom: Double?
    /// `Display.EDRState.RequestedHeadroom`: 앱들이 요청한 headroom. HDR이 없으면 1.2, HDR 영상이면 16이었다(hdr-signal-results H1·H2)
    public var requestedHeadroom: Double?
    /// `AutoBrightness.CBAutoBrightnessEnabled`: macOS 자동 밝기가 켜져 있는지(FR-7)
    public var autoBrightnessEnabled: Bool?
    /// `Display.EDRState.AvailableHeadroom`: 지금 프리셋이 낼 수 있는 headroom의 상한. XDR 프리셋은 7.09, P3-500은 1.0이었다(#104 d2-p3500 측정).
    /// P3-500에서는 `headroom`이 1.2로 남아 있어 NSScreen 값(1.0)과 어긋나므로, 교차 확인에는 둘 중 작은 값을 쓴다(`DisplaySnapshot.cbdEffectiveHeadroom`).
    public var availableHeadroom: Double?

    public init(
        displayBrightnessCap: Double? = nil, headroom: Double? = nil, requestedHeadroom: Double? = nil, autoBrightnessEnabled: Bool? = nil,
        availableHeadroom: Double? = nil
    ) {
        self.displayBrightnessCap = displayBrightnessCap
        self.headroom = headroom
        self.requestedHeadroom = requestedHeadroom
        self.autoBrightnessEnabled = autoBrightnessEnabled
        self.availableHeadroom = availableHeadroom
    }

    /// `min(headroom, availableHeadroom)`. 교차 확인(D2)에 쓰는 headroom이다. (#104)
    /// - `headroom`이 없으면 nil.
    /// - `availableHeadroom`이 없거나 유한한 양수가 아니면(0 이하, NaN, 무한대) `headroom` 그대로(옛 규칙). macOS가 키를 바꿔도 XDR에서는 지금처럼 동작한다.
    var effectiveHeadroom: Double? {
        guard let headroom else { return nil }
        guard let availableHeadroom, availableHeadroom.isFinite, availableHeadroom > 0 else { return headroom }
        return min(headroom, availableHeadroom)
    }
}

/// `status-info`에서 읽는 키의 경로(내장 디스플레이 항목 아래). 진단(`PrivateAPIDiagnostics`)도 이 경로로 이름을 만든다.
enum StatusInfoKey {
    static let displayBrightnessCap = ["Display", "DisplayBrightnessCap"]
    static let headroom = ["Display", "EDRState", "Headroom"]
    static let requestedHeadroom = ["Display", "EDRState", "RequestedHeadroom"]
    static let autoBrightnessEnabled = ["AutoBrightness", "CBAutoBrightnessEnabled"]
    static let availableHeadroom = ["Display", "EDRState", "AvailableHeadroom"]

    /// 점으로 이은 이름. 예: `Display.EDRState.Headroom`
    static func name(_ path: [String]) -> String {
        path.joined(separator: ".")
    }
}

/// `corebrightnessdiag status-info` 출력(plist) 해석. 실행과 떼어 두어 테스트한다. Tools/probe와 같은 방식이다.
public enum StatusInfo {
    /// 출력 전체가 plist가 아니거나 내장 디스플레이 항목이 없으면 던진다. 항목 안의 키가 없으면 그 값만 nil이다.
    public static func status(from output: Data) throws(DisplayBrightnessCapError) -> CoreBrightnessStatus {
        let display = try builtInDisplay(from: output)
        return CoreBrightnessStatus(
            displayBrightnessCap: number(display, StatusInfoKey.displayBrightnessCap)?.doubleValue,
            headroom: number(display, StatusInfoKey.headroom)?.doubleValue,
            requestedHeadroom: number(display, StatusInfoKey.requestedHeadroom)?.doubleValue,
            autoBrightnessEnabled: number(display, StatusInfoKey.autoBrightnessEnabled)?.boolValue,
            availableHeadroom: number(display, StatusInfoKey.availableHeadroom)?.doubleValue
        )
    }

    /// `Display.DisplayBrightnessCap`만 꺼낸다. 없으면 던진다. (#34의 direct-lab이 쓴다)
    public static func displayBrightnessCap(from output: Data) throws(DisplayBrightnessCapError) -> Double {
        guard let cap = try status(from: output).displayBrightnessCap else {
            throw .unexpectedFormat("Display.DisplayBrightnessCap 없음")
        }
        return cap
    }

    private static func builtInDisplay(from output: Data) throws(DisplayBrightnessCapError) -> [String: Any] {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: output, format: nil)
        } catch {
            throw .unexpectedFormat("plist가 아님")
        }
        guard let root = object as? [String: Any], let infos = root["CBDisplayInfo"] as? [[String: Any]] else {
            throw .unexpectedFormat("CBDisplayInfo 없음")
        }
        let builtInUUIDs = infos.compactMap { info -> String? in
            guard (info["builtIn"] as? Bool) == true else { return nil }
            return info["UUID"] as? String
        }
        guard builtInUUIDs.count == 1 else {
            throw .unexpectedFormat(builtInUUIDs.isEmpty ? "내장 디스플레이 항목 없음" : "내장 디스플레이 항목이 여러 개")
        }
        guard let displays = root["CBDisplays"] as? [String: Any],
              let display = displays[builtInUUIDs[0]] as? [String: Any]
        else {
            throw .unexpectedFormat("CBDisplays에 내장 디스플레이 항목 없음")
        }
        return display
    }

    /// 경로를 따라 내려가 숫자(불값 포함, plist의 true/false는 NSNumber다)를 꺼낸다.
    private static func number(_ node: [String: Any], _ path: [String]) -> NSNumber? {
        var current: Any = node
        for key in path {
            guard let dictionary = current as? [String: Any], let next = dictionary[key] else { return nil }
            current = next
        }
        return current as? NSNumber
    }
}

/// `corebrightnessdiag status-info` 읽기. 도구 실행이 오래 걸릴 수 있어 메인 스레드를 막지 않는다:
/// 다른 큐에서 읽고 결과만 메인에서 `completion`으로 돌려준다. 테스트는 가짜로 바꾼다. (R5 S1)
@MainActor
public protocol CoreBrightnessStatusReading: AnyObject {
    func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void)
}

/// `DisplayBrightnessCap`만 읽기. direct-lab(#34)이 쓴다.
@MainActor
public protocol DisplayBrightnessCapReading: AnyObject {
    func read(completion: @escaping @MainActor (Result<Double, DisplayBrightnessCapError>) -> Void)
}

/// `/usr/libexec/corebrightnessdiag status-info`를 실행해 읽는다. 인자는 `status-info` 하나만 쓴다.
@MainActor
public final class CoreBrightnessStatusReader: CoreBrightnessStatusReading {
    private nonisolated static let tool = URL(fileURLWithPath: "/usr/libexec/corebrightnessdiag")
    private nonisolated static let timeoutSeconds: Double = 2

    public init() {}

    public func read(completion: @escaping @MainActor (Result<CoreBrightnessStatus, DisplayBrightnessCapError>) -> Void) {
        DispatchQueue.global().async {
            let result = Self.runAndParse()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// 다른 큐에서 부른다. 도구가 멈춰도 제한 시간 뒤에 끝낸다.
    private nonisolated static func runAndParse() -> Result<CoreBrightnessStatus, DisplayBrightnessCapError> {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["status-info"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failure(.toolFailed("실행할 수 없음 (\(error.localizedDescription))"))
        }
        // 제한 시간이 지나면 끝낸다. 끝나면 아래 읽기도 돌아온다.
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) {
            if process.isRunning { process.terminate() }
        }
        let output = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return .failure(.toolFailed("정상 종료하지 않음 (코드 \(process.terminationStatus))"))
        }
        do {
            return .success(try StatusInfo.status(from: output))
        } catch {
            return .failure(error)
        }
    }
}

/// `CoreBrightnessStatusReader`로 읽고 `DisplayBrightnessCap`만 돌려준다. (#34)
@MainActor
public final class CoreBrightnessCapReader: DisplayBrightnessCapReading {
    private let reader = CoreBrightnessStatusReader()

    public init() {}

    public func read(completion: @escaping @MainActor (Result<Double, DisplayBrightnessCapError>) -> Void) {
        reader.read { result in
            completion(result.flatMap { status in
                status.displayBrightnessCap.map { .success($0) } ?? .failure(.unexpectedFormat("Display.DisplayBrightnessCap 없음"))
            })
        }
    }
}
