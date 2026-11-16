import SwiftUI

@main
struct AlwaysBrightDisplayApp: App {
    var body: some Scene {
        MenuBarExtra("AlwaysBrightDisplay", systemImage: "sun.max") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
