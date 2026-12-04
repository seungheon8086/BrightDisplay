import SwiftUI

/// 0–200% 2색 슬라이더. 왼쪽 절반(0–100%)과 오른쪽 절반(100–200%)을 다른 색으로 칠한다. 숫자와 눈금은 보이지 않는다. (FR-1)
/// 값은 0.0–2.0이고 칸에 맞추지 않는다.
/// 오른쪽 절반(부스트 구간)의 색은 `boostColor`다. 설정 창의 "메뉴 슬라이더에도 같은 색"이 꺼져 있으면 주황이다.
struct TwoToneSlider: View {
    @Binding var value: Double
    var boostColor: Color = .orange

    private let trackHeight: CGFloat = 6
    private let knobSize: CGFloat = 18
    /// 키보드·보조 기능으로 조절할 때 한 번에 움직이는 양(1칸 = 1/16)
    private let adjustStep = 1.0 / 16

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let usable = max(width - knobSize, 1)
            let half = width / 2
            ZStack(alignment: .leading) {
                // 트랙: 반쪽씩 다른 색. 채운 부분만 진하게 보인다.
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.accentColor.opacity(0.2))
                        Rectangle().fill(boostColor.opacity(0.2))
                    }
                    Rectangle().fill(Color.accentColor)
                        .frame(width: half * min(max(value, 0), 1))
                    Rectangle().fill(boostColor)
                        .frame(width: half * min(max(value - 1, 0), 1))
                        .offset(x: half)
                }
                .frame(height: trackHeight)
                .clipShape(Capsule())

                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: knobSize, height: knobSize)
                    .offset(x: value / 2 * usable)
            }
            .frame(height: knobSize)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let ratio = (drag.location.x - knobSize / 2) / usable
                    value = min(max(ratio * 2, 0), 2)
                }
            )
        }
        .frame(height: knobSize)
        .accessibilityElement()
        .accessibilityLabel("밝기")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + adjustStep, 2)
            case .decrement: value = max(value - adjustStep, 0)
            @unknown default: break
            }
        }
    }
}
