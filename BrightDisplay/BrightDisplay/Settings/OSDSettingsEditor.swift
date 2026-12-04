import AppIntegration
import SwiftUI

/// 설정 창의 OSD 탭 둘("OSD 모양", "OSD 표시")이 함께 쓰는 값 잇기. (#63 C2, #75)
///
/// 값을 바꾸면 곧바로 컨트롤러에 넘기고(`setOSDAppearance`) 진짜 자리에 OSD를 띄워 보인다(`previewOSD`).
/// 슬라이더는 끄는 동안에도 계속 반영한다. 저장은 컨트롤러가 0.3초 모아서 한다.
/// 두 탭이 같은 이 값을 쓰므로 `binding`·`change`·미리 보기가 두 벌로 갈라지지 않는다.
@MainActor
struct OSDSettingsEditor {
    let controller: BrightnessController

    var osd: OSDAppearance { controller.settings.osd }

    /// `@Observable` 컨트롤러의 값을 SwiftUI 컨트롤이 읽고 쓰게 잇는다.
    /// 읽을 때는 `controller.settings.osd`를 읽으므로(관찰됨) 값이 바뀌면 화면이 다시 그려진다.
    /// 쓸 때는 설정 전체를 복사해 한 칸만 고친 뒤 `setOSDAppearance`로 넘기고 OSD를 미리 보인다.
    func binding<Value>(_ keyPath: WritableKeyPath<OSDAppearance, Value> & Sendable) -> Binding<Value> {
        Binding(
            get: { controller.settings.osd[keyPath: keyPath] },
            set: { newValue in change { $0[keyPath: keyPath] = newValue } }
        )
    }

    /// 0.5pt 단위로 맞춰 쓰는 크기 값 연결
    func sizeBinding(_ keyPath: WritableKeyPath<OSDAppearance, Double> & Sendable) -> Binding<Double> {
        Binding(
            get: { controller.settings.osd[keyPath: keyPath] },
            set: { newValue in change { $0[keyPath: keyPath] = (newValue * 2).rounded() / 2 } }
        )
    }

    func change(_ edit: (inout OSDAppearance) -> Void) {
        var updated = controller.settings.osd
        edit(&updated)
        controller.setOSDAppearance(updated)
        controller.previewOSD()
    }

    func preview() {
        controller.previewOSD()
    }
}

/// 두 OSD 탭의 맨 아래 단추. "이 탭 기본으로"는 그 탭의 항목만 되돌린다(다른 탭의 값을 몰래 바꾸지 않는다).
struct OSDSettingsFooter: View {
    let editor: OSDSettingsEditor
    /// 이 탭의 값이 모두 기본값인가
    let isDefault: Bool
    /// 이 탭의 값만 기본값으로 되돌린다
    let reset: (inout OSDAppearance) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Spacer(minLength: 0)
            Button("이 탭 기본으로") {
                editor.change(reset)
            }
            .disabled(isDefault)
            Button("OSD 미리 보기") {
                editor.preview()
            }
        }
        .padding(.top, 8)
    }
}
