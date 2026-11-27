import CoreGraphics
import Foundation
import SystemBridge

/// 블랙박스가 쓰는 읽기 소스를 만든다. 엔진의 소스와는 따로다. (#77 Q1)
///
/// 읽기만 한다: `PeriodicSnapshotSource`는 `FramebufferAccess.read`, `SliderAccess.get`만 부른다.
/// 비공개 API는 SystemBridge의 공개 타입 안에서만 불린다(P3).
@MainActor
enum LiveBlackBoxSource {
    /// 실제 부품으로 만든다. 프레임버퍼나 슬라이더를 만들지 못하면 그 값 없이(nil) 읽고 `note`로 한 줄 남긴다.
    /// 블랙박스 실패가 부스트에 영향을 주지 않도록 던지지 않는다.
    static func make(note: @MainActor (String) -> Void) -> any SnapshotSource {
        var framebuffer: (any FramebufferAccess)?
        do {
            framebuffer = try RegistryFramebuffer()
        } catch {
            note("프레임버퍼를 만들지 못해 level·cap 없이 읽음: \(String(describing: error))")
        }

        var slider: (any SliderAccess)?
        if let display = builtInDisplayID() {
            do {
                slider = try DisplayServicesSlider(display: display)
            } catch {
                note("슬라이더를 만들지 못해 slider 없이 읽음: \(String(describing: error))")
            }
        } else {
            note("내장 디스플레이를 찾지 못해 slider 없이 읽음")
        }
        return assemble(framebuffer: framebuffer, slider: slider)
    }

    /// 부품을 `PeriodicSnapshotSource`로 묶는다. 모드는 `start(mode: .boosting)`으로 정해진다(전체를 읽는다).
    static func assemble(
        framebuffer: (any FramebufferAccess)?,
        slider: (any SliderAccess)?,
        screen: any ScreenHeadroomReading = BuiltInScreenHeadroom(),
        coreBrightness: any CoreBrightnessStatusReading = CoreBrightnessStatusReader()
    ) -> PeriodicSnapshotSource {
        PeriodicSnapshotSource(framebuffer: framebuffer, slider: slider, screen: screen, coreBrightness: coreBrightness)
    }
}
