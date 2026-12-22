import SwiftUI

@main
struct NightSoundApp: App {
    @StateObject private var manager = NightManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
                .preferredColorScheme(.dark)
        }
    }
}
