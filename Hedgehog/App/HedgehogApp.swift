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
                .onOpenURL { url in
                    if url.isFileURL {
                        do {
                            try pairingManager.importPairingFile(from: url)
                        } catch {
                            pairingManager.reportImportFailure(error)
                        }
                    } else {
                        jitManager.handleIncomingURL(url)
                    }
                }
        }
    }
}
