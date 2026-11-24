import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 시험 패턴 PNG. 미리보기 앱으로 전체 화면에 띄운다. 화면을 바꾸지 않는다. (#22 Claude 제안 6)
///
/// - 단색(흰색, 검정, R·G·B, 선형 50% 회색)은 sRGB 태그다.
/// - chart.png는 Display P3 태그다. 위 줄은 회색 단계, 아래 줄은 sRGB 원색 R·G·B와 P3 원색 R·G·B다.
///   sRGB와 Display P3는 전달 곡선과 흰점이 같아서 회색의 8비트 값은 두 태그에서 같다.
/// - 회색 단계의 %는 선형 휘도다. 8비트 값은 sRGB 인코딩 뒤 반올림이다.
enum Patterns {
    /// 회색 단계(선형 휘도). 8비트 값으로 0, 63, 89, 124, 188, 231, 255
    static let grayStepsLinear: [Double] = [0, 0.05, 0.10, 0.20, 0.50, 0.80, 1.00]

    struct Pattern {
        let fileName: String
        let colorSpace: CGColorSpace
        /// 위에서 아래로 줄, 줄 안에서는 왼쪽에서 오른쪽. 패치가 화면을 빈틈없이 나눈다.
        let rows: [[CGColor]]
    }

    enum PatternError: Error, CustomStringConvertible {
        case colorSpaceUnavailable
        case renderFailed(String)
        case writeFailed(String)

        var description: String {
            switch self {
            case .colorSpaceUnavailable: "색 공간을 만들 수 없다"
            case .renderFailed(let name): "패턴을 그리지 못했다: \(name)"
            case .writeFailed(let path): "PNG를 쓰지 못했다: \(path)"
            }
        }
    }

    /// 선형 휘도(0–1)를 sRGB 전달 곡선으로 인코딩한 8비트 값
    static func srgbCode(linear: Double) -> Int {
        let clamped = min(max(linear, 0), 1)
        let encoded = clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
        return Int((encoded * 255).rounded())
    }

    static func all() throws(PatternError) -> [Pattern] {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let p3 = CGColorSpace(name: CGColorSpace.displayP3)
        else { throw .colorSpaceUnavailable }

        func color(_ space: CGColorSpace, _ red: Int, _ green: Int, _ blue: Int) throws(PatternError) -> CGColor {
            let components = [red, green, blue].map { CGFloat($0) / 255 } + [1]
            guard let color = CGColor(colorSpace: space, components: components) else { throw .colorSpaceUnavailable }
            return color
        }
        func solid(_ name: String, _ red: Int, _ green: Int, _ blue: Int) throws(PatternError) -> Pattern {
            Pattern(fileName: name, colorSpace: srgb, rows: [[try color(srgb, red, green, blue)]])
        }

        let half = srgbCode(linear: 0.5)
        var grays: [CGColor] = []
        for step in grayStepsLinear {
            let code = srgbCode(linear: step)
            grays.append(try color(p3, code, code, code))
        }
        // sRGB 원색은 sRGB 색으로 칠하고, Core Graphics가 Display P3 값으로 바꾼다.
        let primaries = [
            try color(srgb, 255, 0, 0), try color(srgb, 0, 255, 0), try color(srgb, 0, 0, 255),
            try color(p3, 255, 0, 0), try color(p3, 0, 255, 0), try color(p3, 0, 0, 255),
        ]

        return [
            try solid("white.png", 255, 255, 255),
            try solid("black.png", 0, 0, 0),
            try solid("red.png", 255, 0, 0),
            try solid("green.png", 0, 255, 0),
            try solid("blue.png", 0, 0, 255),
            try solid("gray-linear-50.png", half, half, half),
            Pattern(fileName: "chart.png", colorSpace: p3, rows: [grays, primaries]),
        ]
    }

    /// 8비트 RGB(알파 없음)로 그린다.
    static func render(_ pattern: Pattern, width: Int, height: Int) throws(PatternError) -> CGImage {
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: pattern.colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw .renderFailed(pattern.fileName) }

        for (rowIndex, row) in pattern.rows.enumerated() {
            // 위에서부터 센 줄 경계. Core Graphics 좌표는 아래에서 위로 간다.
            let top = rowIndex * height / pattern.rows.count
            let bottom = (rowIndex + 1) * height / pattern.rows.count
            for (index, color) in row.enumerated() {
                let left = index * width / row.count
                let right = (index + 1) * width / row.count
                context.setFillColor(color)
                context.fill(CGRect(x: left, y: height - bottom, width: right - left, height: bottom - top))
            }
        }
        guard let image = context.makeImage() else { throw .renderFailed(pattern.fileName) }
        return image
    }

    /// 폴더에 모든 패턴을 쓴다. 같은 이름의 파일은 덮어쓴다(내용이 늘 같다).
    @discardableResult
    static func write(to folder: URL, width: Int, height: Int) throws(PatternError) -> [URL] {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .writeFailed(folder.path)
        }
        var written: [URL] = []
        for pattern in try all() {
            let image = try render(pattern, width: width, height: height)
            let url = folder.appendingPathComponent(pattern.fileName)
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw .writeFailed(url.path)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw .writeFailed(url.path) }
            written.append(url)
        }
        return written
    }
}
