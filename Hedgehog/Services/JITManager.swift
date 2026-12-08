import Combine
import Foundation
import UIKit

@MainActor
final class JITManager: ObservableObject {
    @Published private(set) var statusMessage = "Idle"
    @Published private(set) var isProcessing = false
    @Published private(set) var pendingExternalRequest: StikDebugRequest?
    @Published private(set) var installedApps: [SupportedApp] = []
    @Published private(set) var isLoadingApps = false

    private let workQueue = DispatchQueue(
        label: "com.hedgehog.jit.serial",
        qos: .userInitiated
    )
    private var activeOperationID: UUID?
    /// The callback of the running JIT request, opened once: on attach.
    private var pendingCallback: String?
    private var memoryWarningObserver: NSObjectProtocol?

    init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.releaseTransientMemory()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    private func releaseTransientMemory() {
        installedApps.removeAll(keepingCapacity: false)
        AppIconLoader.purgeMemoryCache()
    }

    func handleIncomingURL(_ url: URL) {
        guard let request = StikDebugRequest.parse(url) else {
            statusMessage = "Unsupported or invalid StikDebug request"
            return
        }
        guard !isProcessing, pendingExternalRequest == nil else {
            statusMessage = "Hedgehog is already handling another request"
            return
        }
        if url.scheme?.lowercased() == "hedgehog",
           case .enableJIT = request.action,
           let bundleIdentifier = request.bundleIdentifier,
           SupportedApp.isIDeck(bundleIdentifier),
           request.scriptDataBase64 != nil {
            enableJIT(for: request.returning(to: request.callbackScheme ?? SupportedApp.iDeckScheme))
            return
        }
        pendingExternalRequest = request
        if case .enableJIT = request.action,
           !(UserDefaults.standard.object(forKey: "confirmExternalJITLinks") as? Bool ?? true) {
            approveExternalRequest()
        }
    }

    func approveExternalRequest() {
        guard let request = pendingExternalRequest else { return }
        pendingExternalRequest = nil

        switch request.action {
        case .enableJIT:
            enableJIT(for: request)
        case .launchApp, .killProcess:
            performExternalProcessAction(request)
        }
    }

    func rejectExternalRequest() {
        pendingExternalRequest = nil
        statusMessage = "External request cancelled"
    }

    func refreshInstalledApps() {
        guard !isLoadingApps, !isProcessing else { return }
        guard PairingFileStore.exists else {
            installedApps = []
            return
        }
        isLoadingApps = true
        workQueue.async { [weak self] in
            guard let self else { return }
            let result: Result<[SupportedApp], Error> = autoreleasepool {
                do {
                    let pairingURL = try PairingFileStore.validatedURL()
                    let endpoint = try DeviceConnectionSettings.currentEndpoint()
                    return .success(try RemoteAppLauncher.listDebuggableApps(
                        pairingFile: pairingURL,
                        endpoint: endpoint
                    ))
                } catch {
                    return .failure(error)
                }
            }
            DispatchQueue.main.async {
                self.isLoadingApps = false
                switch result {
                case .success(let apps):
                    let eligibleApps = apps.filter { !SupportedApp.isHedgehog($0) }
                    self.installedApps = eligibleApps
                    self.statusMessage = eligibleApps.isEmpty
                        ? "No JIT-enabled apps were found on the paired device"
                        : "Found \\(eligibleApps.count) JIT-enabled apps"
                case .failure(let error):
                    self.statusMessage = "App discovery failed: \\(error.localizedDescription)"
                }
            }
        }
    }

    func enableJIT(for app: SupportedApp) {
        enableJIT(for: StikDebugRequest.forApp(app))
    }

    func enableJIT(for request: StikDebugRequest) {
        guard request.action == .enableJIT, !isProcessing else { return }

        let operationID = UUID()
        activeOperationID = operationID
        isProcessing = true
        statusMessage = "Validating pairing and script…"
        pendingCallback = request.callbackScheme
        releaseTransientMemory()
        // The script answers the target's JIT requests while the target is in front,
        // so Hedgehog has to keep running in the background for the whole session.
        let keptAlive = PairingBackgroundAudioKeepAlive.shared.requestStart()

        workQueue.async { [weak self] in
            guard let self else { return }

            var launchedTarget: (pid: Int32, endpoint: DeviceConnectionEndpoint)?
            let result: Result<Int32, Error> = autoreleasepool {
                do {
                    let pairingURL = try PairingFileStore.validatedURL()
                    let script = try ScriptStore.resolve(
                        scriptName: request.scriptName,
                        scriptDataBase64: request.scriptDataBase64
                    )
                    let endpoint = try DeviceConnectionSettings.currentEndpoint()
                    let configuration = endpoint.jitConfiguration
                    let supportDirectory = try Self.makeSupportDirectory()
                    let ddiPaths = DDIPaths.default(in: supportDirectory)

                    self.publishStatus("Checking the Developer Disk Image…", operationID: operationID)
                    let readiness = StikJIT.prepareDevice(
                        pairingFile: pairingURL,
                        paths: ddiPaths,
                        configuration: configuration,
                        progress: { stage in
                            self.publishStatus(Self.message(for: stage), operationID: operationID)
                        }
                    )

                    switch readiness {
                    case .ready:
                        break
                    case .unreachable(let reason):
                        throw JITManagerError.deviceUnreachable(reason)
                    case .preparationFailed(let reason):
                        throw JITManagerError.preparationFailed(reason)
                    }

                    let targetPID: Int32
                    if let processID = request.processID {
                        targetPID = processID
                    } else if let bundleIdentifier = request.bundleIdentifier {
                        self.publishStatus("Launching target application suspended…", operationID: operationID)
                        targetPID = try RemoteAppLauncher.launch(
                            bundleIdentifier: bundleIdentifier,
                            pairingFile: pairingURL,
                            endpoint: endpoint,
                            startSuspended: true,
                            killExisting: false
                        )
                        launchedTarget = (targetPID, endpoint)
                    } else {
                        throw JITManagerError.missingTarget
                    }

                    self.publishStatus("Attaching debugserver and enabling JIT…", operationID: operationID)
                    try StikJIT.enableJIT(
                        targetPID: targetPID,
                        pairingFile: pairingURL,
                        ddiPaths: ddiPaths,
                        configuration: configuration,
                        script: script,
                        forceScript: false,
                        preparationProgress: { stage in
                            self.publishStatus(Self.message(for: stage), operationID: operationID)
                        },
                        progress: { message in
                            if message == "hedgehog:attached" {
                                self.didAttach(operationID: operationID, keptAlive: keptAlive)
                            } else {
                                self.publishStatus(message, operationID: operationID)
                            }
                        }
                    )

                    launchedTarget = nil
                    return .success(targetPID)
                } catch {
                    if let launchedTarget {
                        try? RemoteAppLauncher.killProcess(
                            target: .pid(launchedTarget.pid),
                            pairingFile: (try? PairingFileStore.validatedURL()) ?? PairingFileStore.url,
                            endpoint: launchedTarget.endpoint
                        )
                    }
                    return .failure(error)
                }
            }

            DispatchQueue.main.async {
                PairingBackgroundAudioKeepAlive.shared.requestStop()
                guard self.activeOperationID == operationID else { return }
                self.activeOperationID = nil
                self.isProcessing = false

                switch result {
                case .success(let pid):
                    self.statusMessage = "JIT enabled for PID \(pid)"
                    self.openPendingCallback()
                case .failure(let error):
                    self.statusMessage = "JIT failed: \(error.localizedDescription)"
                }
                if PairingFileStore.exists {
                    self.refreshInstalledApps()
                }
            }
        }
    }

    private func performExternalProcessAction(_ request: StikDebugRequest) {
        guard !isProcessing else { return }

        let operationID = UUID()
        activeOperationID = operationID
        isProcessing = true

        switch request.action {
        case .launchApp:
            statusMessage = "Launching requested application…"
        case .killProcess:
            statusMessage = "Terminating requested process…"
        case .enableJIT:
            activeOperationID = nil
            isProcessing = false
            return
        }

        workQueue.async { [weak self] in
            guard let self else { return }

            let result: Result<String, Error> = autoreleasepool {
                do {
                    let pairingURL = try PairingFileStore.validatedURL()
                    let endpoint = try DeviceConnectionSettings.currentEndpoint()

                    switch request.action {
                    case .launchApp:
                        guard let bundleIdentifier = request.bundleIdentifier else {
                            throw JITManagerError.missingTarget
                        }
                        let pid = try RemoteAppLauncher.launchWithoutDebug(
                            bundleIdentifier: bundleIdentifier,
                            pairingFile: pairingURL,
                            endpoint: endpoint
                        )
                        return .success("Application launched (PID \(pid))")

                    case .killProcess(let target):
                        try RemoteAppLauncher.killProcess(
                            target: target,
                            pairingFile: pairingURL,
                            endpoint: endpoint
                        )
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

    nonisolated private func didAttach(operationID: UUID, keptAlive: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeOperationID == operationID else { return }
            self.statusMessage = keptAlive
                ? "Debugger attached; serving JIT until the app detaches"
                : "Debugger attached, but background audio failed: keep Hedgehog open"
            if keptAlive { self.openPendingCallback() }
        }
    }

    private func openPendingCallback() {
        let callbackScheme = pendingCallback
        pendingCallback = nil
        guard let callbackScheme,
              StikDebugRequest.isValidCallbackScheme(callbackScheme),
              let url = URL(string: "\(callbackScheme)://") else { return }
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
            return "Developer Disk Image is ready"
        }
    }
}

private enum JITManagerError: LocalizedError {
    case missingTarget
    case deviceUnreachable(String)
    case preparationFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingTarget:
            return "The StikDebug request did not include a valid bundle identifier or process ID."
        case .deviceUnreachable(let reason):
            return "The iDevice is not reachable: \(reason)"
        case .preparationFailed(let reason):
            return "Developer Disk Image preparation failed: \(reason)"
        }
    }
}
