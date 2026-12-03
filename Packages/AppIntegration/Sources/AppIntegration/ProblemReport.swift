import Darwin
import Foundation

/// 메뉴 "문제 알리기…"가 여는 GitHub Issue 양식 주소를 만든다. (PR 2, Q5)
///
/// 양식 파일(`model-report.yml`)은 PR 3에 있다. 필드 id는 그쪽과 맞춘다: `model`, `macos`, `n100`.
/// 진단 글은 주소에 넣지 않는다(주소 길이 제한). 사용자가 진단 탭에서 복사해 붙여 넣는다.
/// 주소를 만드는 일만 하고 여는 일(`NSWorkspace`)은 앱 쪽이 한다.
public enum ProblemReport {
    /// 저장소 주소. 공개 저장소 주소가 바뀌면 이 상수만 바꾼다.
    public static let repositoryURL = "https://github.com/seungheon8086/AlwaysBrightDisplay"
    /// Issue 양식 파일 이름(`.github/ISSUE_TEMPLATE/` 아래)
    public static let templateName = "model-report.yml"

    /// 양식을 여는 주소.
    /// - Parameters:
    ///   - model: 기종 식별자. 모르면 nil이고 `model=`은 빈 값이다.
    ///   - macOS: 예: `27.2.1 (26B131)`
    ///   - n100: 예: `500 (프리셋)` (`N100Resolution.reportText`)
    public static func url(model: String?, macOS: String, n100: String) -> URL? {
        let query = [
            ("template", templateName),
            ("model", model ?? ""),
            ("macos", macOS),
            ("n100", n100),
        ]
        .map { "\($0.0)=\(percentEncoded($0.1))" }
        .joined(separator: "&")
        return URL(string: "\(repositoryURL)/issues/new?\(query)")
    }

    /// 영문자·숫자·`-._~` 말고는 모두 퍼센트 인코딩한다. 공백은 `%20`, 괄호·쉼표·한글도 인코딩한다.
    /// `URLComponents`는 `+`와 `&`를 값 안에서 그대로 두는 경우가 있어서, 모호하지 않게 직접 한다.
    static func percentEncoded(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // `alphanumerics`에는 한글 등 유니코드 글자도 들어 있다. ASCII 글자·숫자만 남기고 나머지는 인코딩한다.
        return text.unicodeScalars.map { scalar -> String in
            if scalar.isASCII, allowed.contains(scalar) { return String(scalar) }
            return String(scalar).addingPercentEncoding(withAllowedCharacters: CharacterSet()) ?? ""
        }.joined()
    }
}

/// `27.2.1 (26B131)` 같은 macOS 버전 글. 진단 보고서(`DiagnosticsReport.osVersion`)와 같은 모양이다.
public enum MacOSVersionText {
    public static func current() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let text = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        guard let build = buildNumber() else { return text }
        return "\(text) (\(build))"
    }

    /// `kern.osversion`(예: `26B131`). 읽지 못하면 nil
    private static func buildNumber() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
