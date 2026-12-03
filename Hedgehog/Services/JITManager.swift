import Combine
import Foundation
import UIKit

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

        switch request.action {
        case .enableJIT:
            enableJIT(for: request)
        case .launchApp:
            performExternalProcessAction(request)
        case .killProcess:
            performExternalProcessAction(request)
        }
    }

    func rejectExternalRequest() {
        pendingExternalRequest = nil
        statusMessage = "External request cancelled"
    }

    func enableJIT(for app: SupportedApp) {
        enableJIT(for: StikDebugRequest.forApp(app))
    }

    func enableJIT(for request: StikDebugRequest) {
        guard request.action == .enableJIT else { return }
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
                    let script = try Self.script(for: request)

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

    private func performExternalProcessAction(_ request: StikDebugRequest) {
        guard !isProcessing else { return }
        guard PairingFileStore.exists else {
            statusMessage = "Import or create a pairing file before running this action"
            return
        }

        let operationID = UUID()
        let pairingURL = PairingFileStore.url
        activeOperationID = operationID
        isProcessing = true

        switch request.action {
        case .launchApp:
            statusMessage = "Launching requested application…"
        case .killProcess:
            statusMessage = "Terminating requested process…"
        case .enableJIT:
            return
        }

        workQueue.async { [weak self] in
            guard let self else { return }

            let result: Result<String, Error> = autoreleasepool {
                do {
                    switch request.action {
                    case .launchApp:
                        guard let bundleIdentifier = request.bundleIdentifier else {
                            throw JITManagerError.missingTarget
                        }
                        let pid = try RemoteAppLauncher.launchWithoutDebug(
                            bundleIdentifier: bundleIdentifier,
                            pairingFile: pairingURL
                        )
                        return .success("Application launched (PID \(pid))")
                    case .killProcess(let target):
                        try RemoteAppLauncher.killProcess(target: target, pairingFile: pairingURL)
                        switch target {
                        case .pid(let pid):
                            return .success("Process \(pid) terminated")
                        case .name(let name):
                            return .success("Process \(name) terminated")
                        }
                    case .enableJIT:
                        throw JITManagerError.missingTarget
                    }
                } catch {
                    return .failure(error)
                }
            }

            DispatchQueue.main.async {
                guard self.activeOperationID == operationID else { return }
                self.activeOperationID = nil
                self.isProcessing = false
                switch result {
                case .success(let message):
                    self.statusMessage = message
                case .failure(let error):
                    self.statusMessage = "External action failed: \(error.localizedDescription)"
                }
            }
        }
    }

    nonisolated private func publishStatus(_ message: String, operationID: UUID) {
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
        guard let url = URL(string: formattedScheme) else { return }
        UIApplication.shared.open(url)
    }

    nonisolated private static func makeSupportDirectory() throws -> URL {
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

    nonisolated private static func script(for request: StikDebugRequest) throws -> StikJIT.Script {
        if let scriptData = request.scriptDataBase64 {
            return .customBase64(scriptData)
        }

        let requestedName = request.scriptName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = requestedName.lowercased()
        if name.isEmpty || name == "universal" || name == "universal.js" {
            return .universal
        }
        if name == "legacy" || name == "legacy.js" {
            return .legacy
        }

        guard requestedName == URL(fileURLWithPath: requestedName).lastPathComponent,
              requestedName.lowercased().hasSuffix(".js") else {
            throw JITManagerError.invalidScriptName
        }

        let fileManager = FileManager.default
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let candidates = [
            documents.appendingPathComponent("Scripts", isDirectory: true).appendingPathComponent(requestedName),
            support.appendingPathComponent("Hedgehog/Scripts", isDirectory: true).appendingPathComponent(requestedName)
        ]

        guard let scriptURL = candidates.first(where: { fileManager.isReadableFile(atPath: $0.path) }) else {
            throw JITManagerError.scriptNotFound(requestedName)
        }
        return .custom(scriptURL)
    }

    nonisolated private static func message(for stage: StikJIT.PreparationStage) -> String {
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
    case invalidScriptName
    case scriptNotFound(String)

    var errorDescription: String? {
        switch self {
        case .missingTarget:
            return "The StikDebug request did not include a bundle identifier or process ID."
        case .invalidScriptName:
            return "The requested script name is invalid."
        case .scriptNotFound(let name):
            return "The script \(name) was not found. Place custom scripts in Documents/Scripts."
        }
    }
}
