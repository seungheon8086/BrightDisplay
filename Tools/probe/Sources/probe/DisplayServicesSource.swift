import CoreGraphics
import Darwin

/// `ds.`: DisplayServices 비공개 프레임워크의 읽기 함수. dlopen/dlsym으로 불러오고 링크하지 않는다. (#8)
@MainActor
struct DisplayServicesSource: Source {
    let prefix = "ds."
    let title = "DisplayServices"

    private static let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    private static let getBrightnessSymbol = "DisplayServicesGetBrightness"

    /// int DisplayServicesGetBrightness(CGDirectDisplayID display, float *brightness). 0이면 성공.
    typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private let getBrightness: Result<GetBrightness, ProbeFailure>

    init() {
        getBrightness = Self.load()
    }

    func read(_ scope: ReadScope) -> SourceReading {
        guard scope == .live else { return SourceReading() }
        let paths = [[Self.getBrightnessSymbol]]
        let column = columnName(prefix: prefix, path: paths[0])

        let function: GetBrightness
        switch getBrightness {
        case .success(let loaded): function = loaded
        case .failure(let failure): return .failed(prefix: prefix, paths: paths, reason: failure.reason)
        }
        guard let display = builtInDisplayID() else {
            return .failed(prefix: prefix, paths: paths, reason: "내장 디스플레이를 찾을 수 없음")
        }

        var brightness: Float = 0
        let status = function(display, &brightness)
        guard status == 0 else {
            return .failed(prefix: prefix, paths: paths, reason: "\(Self.getBrightnessSymbol) 호출 오류 (반환값 \(status))")
        }
        // Float를 Double로 바꿔도 값은 그대로다. cbd.의 같은 값과 글자 그대로 비교할 수 있다.
        return SourceReading(columns: [column], values: [column: .real(Double(brightness))])
    }

    /// `probe ramp`도 같은 방법으로 불러 쓴다.
    static func load() -> Result<GetBrightness, ProbeFailure> {
        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            return .failure(ProbeFailure("프레임워크를 불러올 수 없음 (\(lastDlError()))"))
        }
        guard let symbol = dlsym(handle, getBrightnessSymbol) else {
            return .failure(ProbeFailure("심볼 없음: \(getBrightnessSymbol)"))
        }
        return .success(unsafeBitCast(symbol, to: GetBrightness.self))
    }
}

private func lastDlError() -> String {
    guard let message = dlerror() else { return "이유 모름" }
    return String(cString: message)
}
