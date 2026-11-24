import Foundation

/// `DisplayBrightnessCap`(열·전력 상한, nit)을 읽지 못했다. (#34)
package enum DisplayBrightnessCapError: Error, Equatable, Sendable {
    case toolFailed(String)
    case unexpectedFormat(String)
}

/// `DisplayBrightnessCap` 읽기. 도구 실행이 오래 걸릴 수 있어 메인 스레드를 막지 않는다:
/// 다른 큐에서 읽고 결과만 메인에서 `completion`으로 돌려준다. 테스트는 가짜로 바꾼다.
@MainActor
package protocol DisplayBrightnessCapReading: AnyObject {
    func read(completion: @escaping @MainActor (Result<Double, DisplayBrightnessCapError>) -> Void)
}

/// `corebrightnessdiag status-info` 출력(plist)에서 내장 디스플레이의 `Display.DisplayBrightnessCap`을 꺼낸다. Tools/probe와 같은 방식이다.
package enum StatusInfo {
    package static func displayBrightnessCap(from output: Data) throws(DisplayBrightnessCapError) -> Double {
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
              let display = displays[builtInUUIDs[0]] as? [String: Any],
              let section = display["Display"] as? [String: Any],
              let cap = section["DisplayBrightnessCap"] as? NSNumber
        else {
            throw .unexpectedFormat("Display.DisplayBrightnessCap 없음")
        }
        return cap.doubleValue
    }
}

/// `/usr/libexec/corebrightnessdiag status-info`를 실행해 읽는다. 인자는 `status-info` 하나만 쓴다.
@MainActor
package final class CoreBrightnessCapReader: DisplayBrightnessCapReading {
    private nonisolated static let tool = URL(fileURLWithPath: "/usr/libexec/corebrightnessdiag")
    private nonisolated static let timeoutSeconds: Double = 2

    package init() {}

    package func read(completion: @escaping @MainActor (Result<Double, DisplayBrightnessCapError>) -> Void) {
        DispatchQueue.global().async {
            let result = Self.runAndParse()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// 다른 큐에서 부른다. 도구가 멈춰도 제한 시간 뒤에 끝낸다.
    private nonisolated static func runAndParse() -> Result<Double, DisplayBrightnessCapError> {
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
            return .success(try StatusInfo.displayBrightnessCap(from: output))
        } catch {
            return .failure(error)
        }
    }
}
