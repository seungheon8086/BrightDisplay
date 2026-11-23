import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import overlay_lab

/// 추가 테스트(사용자 승인). 시험 패턴 값이 T3 분석의 기준과 맞는지 본다. 화면을 바꾸지 않는다.
@Suite("시험 패턴 값")
struct PatternTests {
    @Test("회색 단계(선형 휘도)의 8비트 값")
    func grayCodes() {
        #expect(Patterns.grayStepsLinear.map(Patterns.srgbCode) == [0, 63, 89, 124, 188, 231, 255])
        #expect(Patterns.srgbCode(linear: 0.5) == 188)
    }

    @Test("chart: 위 줄은 회색 단계, 아래 줄은 sRGB 원색과 P3 원색. 태그는 Display P3")
    func chartPixels() throws {
        let chart = try #require(try Patterns.all().first { $0.fileName == "chart.png" })
        let image = try Patterns.render(chart, width: 70, height: 20)
        #expect(image.colorSpace?.name == CGColorSpace.displayP3)

        let pixels = try Pixels(image)
        for (index, code) in [0, 63, 89, 124, 188, 231, 255].enumerated() {
            #expect(pixels.rgb(x: index * 10 + 5, y: 5) == [code, code, code], "회색 \(index)")
        }

        let patchWidth = 70 / 6
        func bottom(_ index: Int) -> [Int] { pixels.rgb(x: index * 70 / 6 + patchWidth / 2, y: 15) }
        #expect(bottom(3) == [255, 0, 0])
        #expect(bottom(4) == [0, 255, 0])
        #expect(bottom(5) == [0, 0, 255])
        // sRGB 빨강은 Display P3에서 약 (234, 51, 35)다.
        let srgbRed = bottom(0)
        #expect(abs(srgbRed[0] - 234) <= 3 && abs(srgbRed[1] - 51) <= 3 && abs(srgbRed[2] - 35) <= 3, "\(srgbRed)")
    }

    @Test("단색 패턴의 값과 sRGB 태그")
    func solids() throws {
        let expected: [String: [Int]] = [
            "white.png": [255, 255, 255], "black.png": [0, 0, 0],
            "red.png": [255, 0, 0], "green.png": [0, 255, 0], "blue.png": [0, 0, 255],
            "gray-linear-50.png": [188, 188, 188],
        ]
        let patterns = try Patterns.all().filter { $0.fileName != "chart.png" }
        #expect(Set(patterns.map(\.fileName)) == Set(expected.keys))
        for pattern in patterns {
            let image = try Patterns.render(pattern, width: 8, height: 4)
            #expect(image.colorSpace?.name == CGColorSpace.sRGB, "\(pattern.fileName)")
            #expect(try Pixels(image).rgb(x: 3, y: 2) == expected[pattern.fileName], "\(pattern.fileName)")
        }
    }

    @Test("PNG로 쓴 뒤 읽어도 크기와 색 공간 태그가 남는다")
    func writesPNG() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-lab-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let written = try Patterns.write(to: folder, width: 70, height: 20)
        #expect(written.count == 7)

        func load(_ name: String) throws -> CGImage {
            let source = try #require(CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        let chart = try load("chart.png")
        #expect(chart.width == 70 && chart.height == 20)
        #expect(chart.colorSpace?.name == CGColorSpace.displayP3)
        #expect(try Pixels(chart).rgb(x: 45, y: 5) == [188, 188, 188])
        #expect(try load("white.png").colorSpace?.name == CGColorSpace.sRGB)
    }
}

/// 8비트 RGB 이미지의 화소를 읽는다. y는 위에서부터 센다.
private struct Pixels {
    let data: Data
    let bytesPerRow: Int
    let bytesPerPixel: Int

    init(_ image: CGImage) throws {
        let bytes = try #require(image.dataProvider?.data)
        data = bytes as Data
        bytesPerRow = image.bytesPerRow
        bytesPerPixel = image.bitsPerPixel / 8
        try #require(image.bitsPerComponent == 8)
    }

    func rgb(x: Int, y: Int) -> [Int] {
        let offset = y * bytesPerRow + x * bytesPerPixel
        return (0..<3).map { Int(data[offset + $0]) }
    }
}
