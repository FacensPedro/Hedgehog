import SwiftUI

@main
struct HedgehogApp: App {
    @StateObject private var jitManager = JITManager()
    @StateObject private var pairingManager = PairingManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(jitManager)
                .environmentObject(pairingManager)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    if url.isFileURL {
                        try? pairingManager.importPairingFile(from: url)
                    } else {
                        jitManager.handleIncomingURL(url)
                    }
                }
        }
    }
}
