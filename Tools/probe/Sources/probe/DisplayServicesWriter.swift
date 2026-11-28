import CoreGraphics
import Darwin

/// `DisplayServicesSetBrightness`와 `DisplayServicesSetBrightnessSmooth`. `probe ramp-smooth`만 쓴다. (#88)
/// dlopen/dlsym으로 불러오고 링크하지 않는다. 둘 다 슬라이더 위치(0–1)를 쓴다. 선언은 `docs/research/private-apis.md`.
enum DisplayServicesWriter {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"

    /// int DisplayServicesSetBrightness[Smooth](CGDirectDisplayID display, float brightness). 0이면 성공.
    typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    struct Functions {
        let set: SetBrightness
        let smooth: SetBrightness

        func function(_ which: RampSmoothFunction) -> SetBrightness {
            switch which {
            case .set: set
            case .smooth: smooth
            }
        }
    }

    /// 둘 다 찾아야 성공이다. 못 찾으면 어느 심볼인지 이유에 적는다.
    static func load() -> Result<Functions, ProbeFailure> {
        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "이유 모름"
            return .failure(ProbeFailure("프레임워크를 불러올 수 없음 (\(reason))"))
        }
        func symbol(_ function: RampSmoothFunction) -> Result<SetBrightness, ProbeFailure> {
            guard let found = dlsym(handle, function.rawValue) else {
                return .failure(ProbeFailure("심볼 없음: \(function.rawValue)"))
            }
            return .success(unsafeBitCast(found, to: SetBrightness.self))
        }
        switch (symbol(.set), symbol(.smooth)) {
        case (.success(let set), .success(let smooth)): return .success(Functions(set: set, smooth: smooth))
        case (.failure(let failure), _), (_, .failure(let failure)): return .failure(failure)
        }
    }
}
