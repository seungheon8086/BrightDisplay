import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {   // 세로로 쌓기
            Text("AlwaysBrightDisplay")
                .font(.headline)
            Divider()                                // 가로 구분선
            Button("종료") {
                NSApplication.shared.terminate(nil)  // 앱 끝내기
            }
            .keyboardShortcut("q")                   // ⌘Q
        }
        .padding()
        .frame(width: 240)
    }
}
