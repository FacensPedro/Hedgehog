import SwiftUI

@main
struct HedgehogApp: App {
    @StateObject private var jitManager = JITManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(jitManager)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    jitManager.handleIncomingURL(url)
                }
        }
    }
}
