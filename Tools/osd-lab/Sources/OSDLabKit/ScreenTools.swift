import AppKit
import CoreGraphics
import ScreenCaptureKit

/// 화면과 시스템 설정을 읽는 공개 API 모음. 읽기만 한다. 밝기·슬라이더·키는 건드리지 않는다.
@MainActor
enum ScreenTools {
    /// 내장 디스플레이의 NSScreen. 없으면 주 화면.
    static func builtInScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(number) != 0
        } ?? NSScreen.main
    }

    /// 주 디스플레이(창 목록 좌표의 원점이 있는 화면)의 높이(pt)
    static func primaryScreenHeight() -> CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// 창 목록 좌표(왼쪽 위 원점)로 본 내장 화면의 틀
    static func builtInScreenFrameInWindowList() -> CGRect? {
        guard let screen = builtInScreen() else { return nil }
        return Geometry.windowListFrame(fromAppKitFrame: screen.frame, primaryScreenHeight: primaryScreenHeight())
    }

    /// 창 목록. 창 이름은 읽지 않는다. 기본은 모든 창(`state`는 화면에 있는 창만 읽는다).
    nonisolated static func windowList(options: CGWindowListOption = [.optionAll]) -> [WindowEntry] {
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { dict in
            guard let id = dict[kCGWindowNumber as String] as? UInt32,
                  let pid = dict[kCGWindowOwnerPID as String] as? Int32,
                  let layer = dict[kCGWindowLayer as String] as? Int,
                  let bounds = dict[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }
            return WindowEntry(
                id: id,
                ownerName: dict[kCGWindowOwnerName as String] as? String ?? "",
                ownerPID: pid, layer: layer, frame: frame,
                alpha: dict[kCGWindowAlpha as String] as? Double ?? 1,
                isOnscreen: dict[kCGWindowIsOnscreen as String] as? Bool ?? false
            )
        }
    }

    // MARK: - 지금 모드 (기록만 한다. 시스템 설정을 덮어쓰지 않는다)

    /// 밝음·어두움, 투명도 줄이기, 대비 증가, 움직임 줄이기, 메뉴바 자동 숨김, 배경 화면 경로
    static func modeDescription() -> (mode: String, accessibility: String, wallpaper: String) {
        let appearance = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "dark" : "light"
        let workspace = NSWorkspace.shared
        let accessibility = "reduceTransparency=\(workspace.accessibilityDisplayShouldReduceTransparency) "
            + "increaseContrast=\(workspace.accessibilityDisplayShouldIncreaseContrast) "
            + "reduceMotion=\(workspace.accessibilityDisplayShouldReduceMotion)"
        // 메뉴바 자동 숨김: 공개 문서가 없는 설정 키다. 읽기만 하고, 없으면 unknown.
        let autoHide = UserDefaults.standard.object(forKey: "_HIHideMenuBar").map { "\($0)" } ?? "unknown"
        let wallpaper = builtInScreen().flatMap { workspace.desktopImageURL(for: $0)?.path } ?? "unknown"
        return ("appearance=\(appearance) menuBarAutoHide=\(autoHide)", accessibility, wallpaper)
    }
}

/// ScreenCaptureKit으로 창 하나의 그림을 가져온다. 화면 기록 권한이 필요하다.
enum WindowCapture {
    enum CaptureError: Error, CustomStringConvertible {
        case windowNotShareable(UInt32)
        case failed(String)

        var description: String {
            switch self {
            case .windowNotShareable(let id): "ScreenCaptureKit 창 목록에 없음(창 번호 \(id))"
            case .failed(let reason): "캡처 실패: \(reason)"
            }
        }
    }

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// 권한이 없으면 요청 창을 띄운다(이번 실행에는 반영되지 않을 수 있다). 지금 권한이 있으면 true.
    static func requestPermission() -> Bool {
        CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }

    /// 창의 그림을 2배 해상도(픽셀 = pt × 2)로 캡처한다. 창 자신의 화소만 담긴다(뒤 배경은 없다).
    static func capture(windowID: UInt32, frame: CGRect) async throws(CaptureError) -> CGImage {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw CaptureError.windowNotShareable(windowID)
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = max(Int((frame.width * 2).rounded()), 1)
            configuration.height = max(Int((frame.height * 2).rounded()), 1)
            configuration.showsCursor = false
            configuration.capturesAudio = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch let error as CaptureError {
            throw error
        } catch {
            throw .failed(error.localizedDescription)
        }
    }
}

/// 배경을 포함한 화면 영역 캡처. 창 하나만 찍는 `WindowCapture`와 달리 디스플레이 필터로 화면 영역을 찍어서,
/// 유리 뒤의 배경 화면·뒤 창이 비친 모습이 그림에 담긴다. 화면 기록 권한이 필요하다.
extension WindowCapture {
    /// 창 틀 둘레(여백 20pt)의 화면 영역을 2배 해상도로 캡처한다. 창과 가장 많이 겹치는 화면을 쓰고, 영역은 화면 안으로 자른다.
    /// 돌려주는 영역은 창 목록 좌표다. 같은 영역을 `captureRegion(_:)`로 다시 찍으면 같은 자리를 비교할 수 있다.
    static func captureRegion(around windowFrame: CGRect) async throws(CaptureError) -> (image: CGImage, region: CGRect) {
        do {
            let displays = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays
            guard let index = RegionFrame.bestDisplayIndex(for: windowFrame, displays: displays.map(\.frame)),
                  let region = RegionFrame.region(around: windowFrame, within: displays[index].frame)
            else { throw CaptureError.failed("창이 어느 화면 안에도 없음") }
            return (try await capture(region: region, on: displays[index]), region)
        } catch let error as CaptureError {
            throw error
        } catch {
            throw .failed(error.localizedDescription)
        }
    }

    /// 이미 정한 영역(창 목록 좌표)을 캡처한다.
    static func captureRegion(_ region: CGRect) async throws(CaptureError) -> CGImage {
        do {
            let displays = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays
            guard let index = RegionFrame.bestDisplayIndex(for: region, displays: displays.map(\.frame)),
                  let clipped = RegionFrame.region(around: region, margin: 0, within: displays[index].frame)
            else { throw CaptureError.failed("영역이 어느 화면 안에도 없음") }
            return try await capture(region: clipped, on: displays[index])
        } catch let error as CaptureError {
            throw error
        } catch {
            throw .failed(error.localizedDescription)
        }
    }

    private static func capture(region: CGRect, on display: SCDisplay) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = RegionFrame.relative(region, to: display.frame)
        configuration.width = max(Int((region.width * 2).rounded()), 1)
        configuration.height = max(Int((region.height * 2).rounded()), 1)
        configuration.showsCursor = false
        configuration.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

/// CGImage ↔ PixelImage ↔ PNG
enum ImageConversion {
    /// sRGB, RGBA, 알파 곱한(premultiplied) 8비트로 다시 그려 PixelImage로 만든다.
    static func pixelImage(from image: CGImage) -> PixelImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PixelImage(width: width, height: height, rgba: bytes) : nil
    }

    static func cgImage(from pixels: PixelImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels.rgba) as CFData)
        else { return nil }
        return CGImage(
            width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let representation = NSBitmapImageRep(cgImage: image)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
    }
}
