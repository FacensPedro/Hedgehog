import Combine
import Foundation
import UIKit
@preconcurrency import StikJIT

@MainActor
final class JITManager: ObservableObject {
    @Published private(set) var statusMessage = "Idle"
    @Published private(set) var isProcessing = false
    @Published private(set) var pendingExternalRequest: StikDebugRequest?

    private let workQueue = DispatchQueue(
        label: "com.hedgehog.jit.serial",
        qos: .userInitiated
    )
    private var activeOperationID: UUID?

    func handleIncomingURL(_ url: URL) {
        guard let request = StikDebugRequest.parse(url) else {
            statusMessage = "Unsupported StikDebug request"
            return
        }
        pendingExternalRequest = request
    }

    func approveExternalRequest() {
        guard let request = pendingExternalRequest else { return }
        pendingExternalRequest = nil
        enableJIT(for: request)
    }

    func rejectExternalRequest() {
        pendingExternalRequest = nil
        statusMessage = "External JIT request cancelled"
    }

    func enableJIT(for app: SupportedApp) {
        enableJIT(for: StikDebugRequest.forApp(app))
    }

    func enableJIT(for request: StikDebugRequest) {
        guard !isProcessing else { return }
        guard PairingFileStore.exists else {
            statusMessage = "Import or create a pairing file before enabling JIT"
            return
        }

        let operationID = UUID()
        activeOperationID = operationID
        isProcessing = true
        statusMessage = "Preparing iDevice connection…"

        let pairingURL = PairingFileStore.url
        let callbackScheme = request.callbackScheme

        workQueue.async { [weak self] in
            guard let self else { return }

            let result: Result<Int32, Error> = autoreleasepool {
                do {
                    let targetPID: Int32
                    if let processID = request.processID {
                        targetPID = processID
                    } else if let bundleIdentifier = request.bundleIdentifier {
                        self.publishStatus("Launching target application…", operationID: operationID)
                        targetPID = try RemoteAppLauncher.launch(
                            bundleIdentifier: bundleIdentifier,
                            pairingFile: pairingURL
                        )
                    } else {
                        throw JITManagerError.missingTarget
                    }

                    let supportDirectory = try Self.makeSupportDirectory()
                    let ddiPaths = DDIPaths.default(in: supportDirectory)
                    let script = Self.script(for: request)

                    self.publishStatus("Preparing the Developer Disk Image…", operationID: operationID)
                    try StikJIT.enableJIT(
                        targetPID: targetPID,
                        pairingFile: pairingURL,
                        ddiPaths: ddiPaths,
                        configuration: .default,
                        script: script,
                        forceScript: false,
                        preparationProgress: { stage in
                            let message = Self.message(for: stage)
                            self.publishStatus(message, operationID: operationID)
                        },
                        progress: { message in
                            self.publishStatus(message, operationID: operationID)
                        }
                    )
                    return .success(targetPID)
                } catch {
                    return .failure(error)
                }
            }

            DispatchQueue.main.async {
                guard self.activeOperationID == operationID else { return }
                self.activeOperationID = nil
                self.isProcessing = false

                switch result {
                case .success(let pid):
                    self.statusMessage = "JIT enabled for PID \(pid)"
                    self.openCallback(callbackScheme)
                case .failure(let error):
                    self.statusMessage = "JIT failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func publishStatus(_ message: String, operationID: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeOperationID == operationID else { return }
            self.statusMessage = message
        }
    }

    private func openCallback(_ callbackScheme: String?) {
        guard let callbackScheme, !callbackScheme.isEmpty else { return }
        let formattedScheme = callbackScheme.contains("://")
            ? callbackScheme
            : "\(callbackScheme)://"
        guard let url = URL(string: formattedScheme),
              UIApplication.shared.canOpenURL(url) else { return }
        UIApplication.shared.open(url)
    }

    private static func makeSupportDirectory() throws -> URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        let directory = applicationSupport.appendingPathComponent("Hedgehog", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        return directory
    }

    private static func script(for request: StikDebugRequest) -> StikJIT.Script {
        if let scriptData = request.scriptDataBase64 {
            return .customBase64(scriptData)
        }

        let name = request.scriptName?.lowercased() ?? ""
        if name == "legacy" || name == "legacy.js" {
            return .legacy
        }
        return .universal
    }

    private static func message(for stage: StikJIT.PreparationStage) -> String {
        switch stage {
        case .checkingReachability:
            return "Checking the iDevice connection…"
        case .checkingDDI:
            return "Checking the Developer Disk Image…"
        case .downloadingDDI(_, let status):
            return status
        case .mountingDDI(let fraction):
            return "Mounting Developer Disk Image (\(Int(fraction * 100))%)…"
        case .verifyingDDI:
            return "Verifying Developer Disk Image…"
        case .ready:
            return "Device is ready; enabling JIT…"
        }
    }
}

private enum JITManagerError: LocalizedError {
    case missingTarget

    var errorDescription: String? {
        "The StikDebug request did not include a bundle identifier or process ID."
    }
}
