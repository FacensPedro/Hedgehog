import Darwin
import Foundation
import UIKit
@_implementationOnly import idevice

enum RemoteAppLauncher {
    static func getAppIcon(
        bundleIdentifier: String,
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint
    ) throws -> UIImage {
        try withRemoteServer(pairingFile: pairingFile, endpoint: endpoint) { adapter, handshake, _ in
            var client: OpaquePointer?
            try checkFFI(
                springboard_services_connect_rsd(adapter, handshake, &client),
                fallback: "Could not connect to iDevice SpringBoard Services"
            )
            guard let client else {
                throw RemoteLaunchError.device("The iDevice SpringBoard Services client was not created.")
            }
            defer { springboard_services_free(client) }

            var rawIconData: UnsafeMutableRawPointer?
            var rawIconLength = 0
            try checkFFI(
                springboard_services_get_icon(client, bundleIdentifier, &rawIconData, &rawIconLength),
                fallback: "Could not retrieve the application icon from the iDevice"
            )
            guard let rawIconData, rawIconLength > 0 else {
                throw RemoteLaunchError.device("The iDevice returned empty application icon data.")
            }
            defer { free(rawIconData) }

            guard let image = UIImage(data: Data(bytes: rawIconData, count: rawIconLength)) else {
                throw RemoteLaunchError.device("The iDevice returned an unsupported application icon.")
            }
            return image
        }
    }

    static func listDebuggableApps(
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint
    ) throws -> [SupportedApp] {
        try withRemoteServer(pairingFile: pairingFile, endpoint: endpoint) { adapter, handshake, _ in
            var client: OpaquePointer?
            if let error = installation_proxy_connect_rsd(adapter, handshake, &client) {
                let message = consume(error: error, fallback: "Could not open iDevice InstallationProxy")
                installation_proxy_client_free(client)
                throw RemoteLaunchError.device(message)
            }
            guard let client else { throw RemoteLaunchError.appServiceUnavailable }
            defer { installation_proxy_client_free(client) }

            var rawApps: UnsafeMutableRawPointer?
            var count = 0
            try checkFFI(
                installation_proxy_get_apps(client, nil, nil, 0, &rawApps, &count),
                fallback: "Could not enumerate installed applications"
            )
            guard let rawApps, count > 0 else { return [] }
            let apps = rawApps.assumingMemoryBound(to: plist_t?.self)
            defer {
                for index in 0..<count { plist_free(apps[index]) }
                idevice_data_free(
                    rawApps.assumingMemoryBound(to: UInt8.self),
                    UInt(count * MemoryLayout<plist_t?>.stride)
                )
            }

            var discovered: [SupportedApp] = []
            discovered.reserveCapacity(count)
            for index in 0..<count {
                var binaryPlist: UnsafeMutablePointer<CChar>?
                var binaryLength: UInt32 = 0
                guard plist_to_bin(apps[index], &binaryPlist, &binaryLength) == PLIST_ERR_SUCCESS,
                      let binaryPlist, binaryLength > 0 else { continue }
                let data = Data(bytes: binaryPlist, count: Int(binaryLength))
                plist_mem_free(binaryPlist)
                guard let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let bundleID = dictionary["CFBundleIdentifier"] as? String,
                      Self.isValidBundleIdentifier(bundleID),
                      !SupportedApp.isHedgehog(
                          bundleID,
                          name: (dictionary["CFBundleDisplayName"] as? String) ?? (dictionary["CFBundleName"] as? String)
                      ),
                      let entitlements = dictionary["Entitlements"] as? [String: Any],
                      (entitlements["get-task-allow"] as? Bool ?? (entitlements["get-task-allow"] as? NSNumber)?.boolValue ?? false) else {
                    continue
                }
                let name = (dictionary["CFBundleDisplayName"] as? String)
                    .flatMap { $0.isEmpty ? nil : $0 }
                    ?? (dictionary["CFBundleName"] as? String)
                    ?? bundleID
                discovered.append(SupportedApp(name: name, bundleIdentifier: bundleID, urlScheme: ""))
            }
            return discovered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }
    static func launch(
        bundleIdentifier: String,
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint,
        startSuspended: Bool = true,
        killExisting: Bool = false
    ) throws -> Int32 {
        guard isValidBundleIdentifier(bundleIdentifier) else {
            throw RemoteLaunchError.invalidBundleIdentifier
        }

        return try withRemoteServer(pairingFile: pairingFile, endpoint: endpoint) { currentAdapter, currentHandshake, remoteServer in
            var processControl: OpaquePointer?
            if let error = process_control_new(remoteServer, &processControl) {
                let message = consume(error: error, fallback: "Could not open iDevice process control")
                process_control_free(processControl)
                throw RemoteLaunchError.device(message)
            }
            guard let processControl else {
                throw RemoteLaunchError.processControlUnavailable
            }
            defer { process_control_free(processControl) }

            var processID: UInt64 = 0
            let launchError = bundleIdentifier.withCString {
                process_control_launch_app(
                    processControl,
                    $0,
                    nil,
                    0,
                    nil,
                    0,
                    startSuspended,
                    killExisting,
                    &processID
                )
            }
            if let launchError {
                let detail = consume(error: launchError, fallback: "The iDevice could not launch the requested application")
                if detail.localizedCaseInsensitiveContains("expected integer pid in launch app response"),
                   let recoveredPID = try? resolveRunningPID(
                    bundleIdentifier: bundleIdentifier,
                    adapter: currentAdapter,
                    handshake: currentHandshake
                   ) {
                    return recoveredPID
                }
                throw RemoteLaunchError.device(detail)
            }

            guard processID > 0, processID <= UInt64(Int32.max) else {
                throw RemoteLaunchError.invalidProcessIdentifier
            }
            return Int32(processID)
        }
    }

    static func launchWithoutDebug(
        bundleIdentifier: String,
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint
    ) throws -> Int32 {
        try launch(
            bundleIdentifier: bundleIdentifier,
            pairingFile: pairingFile,
            endpoint: endpoint,
            startSuspended: false,
            killExisting: true
        )
    }

    static func killProcess(
        target: StikDebugKillTarget,
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint
    ) throws {
        try withRemoteServer(pairingFile: pairingFile, endpoint: endpoint) { adapter, handshake, _ in
            var appService: OpaquePointer?
            if let error = app_service_connect_rsd(adapter, handshake, &appService) {
                let message = consume(error: error, fallback: "Could not open iDevice AppService")
                app_service_free(appService)
                throw RemoteLaunchError.device(message)
            }
            guard let appService else {
                throw RemoteLaunchError.appServiceUnavailable
            }
            defer { app_service_free(appService) }

            let pid: UInt32
            switch target {
            case .pid(let value):
                guard value > 0 else { throw RemoteLaunchError.invalidProcessIdentifier }
                pid = UInt32(value)
            case .name(let name):
                pid = try resolveProcessID(named: name, appService: appService)
            }

            var response: UnsafeMutablePointer<SignalResponseC>?
            let signalError = app_service_send_signal(
                appService,
                pid,
                UInt32(SIGKILL),
                &response
            )
            defer {
                if let response {
                    app_service_free_signal_response(response)
                }
            }
            try checkFFI(signalError, fallback: "Could not terminate the requested process")
        }
    }

    private static func resolveRunningPID(
        bundleIdentifier: String,
        adapter: OpaquePointer,
        handshake: OpaquePointer
    ) throws -> Int32? {
        var installationClient: OpaquePointer?
        try checkFFI(
            installation_proxy_connect_rsd(adapter, handshake, &installationClient),
            fallback: "Could not open InstallationProxy to recover the launched process"
        )
        guard let installationClient else { throw RemoteLaunchError.appServiceUnavailable }
        defer { installation_proxy_client_free(installationClient) }

        var rawApps: UnsafeMutableRawPointer?
        var appCount = 0
        try checkFFI(
            installation_proxy_get_apps(installationClient, nil, nil, 0, &rawApps, &appCount),
            fallback: "Could not read installed application metadata"
        )
        guard let rawApps, appCount > 0 else { return nil }
        let apps = rawApps.assumingMemoryBound(to: plist_t?.self)
        var executable: String?
        defer {
            for index in 0..<appCount { plist_free(apps[index]) }
            idevice_data_free(
                rawApps.assumingMemoryBound(to: UInt8.self),
                UInt(appCount * MemoryLayout<plist_t?>.stride)
            )
        }
        for index in 0..<appCount {
            var binaryPlist: UnsafeMutablePointer<CChar>?
            var binaryLength: UInt32 = 0
            guard plist_to_bin(apps[index], &binaryPlist, &binaryLength) == PLIST_ERR_SUCCESS,
                  let binaryPlist, binaryLength > 0 else { continue }
            let data = Data(bytes: binaryPlist, count: Int(binaryLength))
            plist_mem_free(binaryPlist)
            guard let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  dictionary["CFBundleIdentifier"] as? String == bundleIdentifier,
                  let name = dictionary["CFBundleExecutable"] as? String,
                  !name.isEmpty else { continue }
            executable = name
            break
        }
        guard let executable else { return nil }

        var appService: OpaquePointer?
        try checkFFI(
            app_service_connect_rsd(adapter, handshake, &appService),
            fallback: "Could not open AppService to recover the launched process"
        )
        guard let appService else { throw RemoteLaunchError.appServiceUnavailable }
        defer { app_service_free(appService) }

        var processes: UnsafeMutablePointer<ProcessTokenC>?
        var processCount: UInt = 0
        try checkFFI(
            app_service_list_processes(appService, &processes, &processCount),
            fallback: "Could not list processes after launching the application"
        )
        guard let processes, processCount > 0 else { return nil }
        defer { app_service_free_process_list(processes, processCount) }

        let matches = (0..<Int(processCount)).compactMap { index -> Int32? in
            guard let pathPointer = processes[index].executable_url,
                  let path = String(validatingUTF8: pathPointer),
                  (path as NSString).lastPathComponent == executable,
                  let pid = Int32(exactly: processes[index].pid),
                  pid > 0 else { return nil }
            return pid
        }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }

    private static func resolveProcessID(
        named name: String,
        appService: OpaquePointer
    ) throws -> UInt32 {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty,
              normalizedName == (normalizedName as NSString).lastPathComponent else {
            throw RemoteLaunchError.invalidProcessName
        }

        var processes: UnsafeMutablePointer<ProcessTokenC>?
        var count: UInt = 0
        if let error = app_service_list_processes(appService, &processes, &count) {
            let message = consume(error: error, fallback: "Could not list running iDevice processes")
            if let processes {
                app_service_free_process_list(processes, count)
            }
            throw RemoteLaunchError.device(message)
        }
        defer {
            if let processes {
                app_service_free_process_list(processes, count)
            }
        }

        guard let processes, count > 0 else {
            throw RemoteLaunchError.processNotFound(normalizedName)
        }

        var matchedPID: UInt32?
        for index in 0..<Int(count) {
            guard let executableURL = processes[index].executable_url,
                  let path = String(validatingUTF8: executableURL) else { continue }

            let processName: String
            if let fileURL = URL(string: path), fileURL.isFileURL {
                processName = fileURL.lastPathComponent
            } else {
                processName = (path as NSString).lastPathComponent
            }

            guard processName == normalizedName else { continue }
            guard matchedPID == nil else {
                throw RemoteLaunchError.ambiguousProcessName(normalizedName)
            }
            matchedPID = processes[index].pid
        }

        guard let matchedPID else {
            throw RemoteLaunchError.processNotFound(normalizedName)
        }
        return matchedPID
    }

    private static func withRemoteServer<T>(
        pairingFile: URL,
        endpoint: DeviceConnectionEndpoint,
        _ body: (OpaquePointer, OpaquePointer, OpaquePointer) throws -> T
    ) throws -> T {
        guard endpoint.port > 0, DeviceConnectionSettings.isValidIPv4(endpoint.address) else {
            throw RemoteLaunchError.invalidDeviceAddress
        }

        var pairingHandle: OpaquePointer?
        if let pairingError = pairingFile.path.withCString({
            rp_pairing_file_read($0, &pairingHandle)
        }) {
            let detail = consume(error: pairingError, fallback: "Could not read the pairing file")
            rp_pairing_file_free(pairingHandle)
            throw RemoteLaunchError.device(detail)
        }
        guard let pairingHandle else {
            throw RemoteLaunchError.invalidPairingFile
        }
        defer { rp_pairing_file_free(pairingHandle) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = endpoint.port.bigEndian

        guard endpoint.address.withCString({
            inet_pton(AF_INET, $0, &address.sin_addr)
        }) == 1 else {
            throw RemoteLaunchError.invalidDeviceAddress
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        let tunnelError = "StikDebug".withCString { hostname in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    tunnel_create_rppairing(
                        $0,
                        socklen_t(MemoryLayout<sockaddr_in>.stride),
                        hostname,
                        pairingHandle,
                        nil,
                        nil,
                        &adapter,
                        &handshake
                    )
                }
            }
        }

        if let tunnelError {
            let detail = consume(error: tunnelError, fallback: "Could not create the iDevice RSD tunnel")
            rsd_handshake_free(handshake)
            adapter_free(adapter)
            throw RemoteLaunchError.device(detail)
        }

        guard let adapter, let handshake else {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
            throw RemoteLaunchError.tunnelUnavailable
        }
        defer {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
        }

        var remoteServer: OpaquePointer?
        if let serverError = remote_server_connect_rsd(adapter, handshake, &remoteServer) {
            let detail = consume(error: serverError, fallback: "Could not connect to the iDevice remote server")
            remote_server_free(remoteServer)
            throw RemoteLaunchError.device(detail)
        }
        guard let remoteServer else {
            throw RemoteLaunchError.remoteServerUnavailable
        }
        defer { remote_server_free(remoteServer) }

        return try body(adapter, handshake, remoteServer)
    }

    fileprivate static func isValidBundleIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 255 else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy(allowed.contains)
        }
    }

    private static func consume(
        error: UnsafeMutablePointer<IdeviceFfiError>,
        fallback: String
    ) -> String {
        let detail = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(error)
        return detail.isEmpty ? fallback : detail
    }

    private static func checkFFI(
        _ error: UnsafeMutablePointer<IdeviceFfiError>?,
        fallback: String
    ) throws {
        guard let error else { return }
        throw RemoteLaunchError.device(consume(error: error, fallback: fallback))
    }
}

enum StikDebugKillTarget: Equatable {
    case pid(Int32)
    case name(String)
}

private enum RemoteLaunchError: LocalizedError {
    case invalidBundleIdentifier
    case invalidPairingFile
    case invalidDeviceAddress
    case tunnelUnavailable
    case remoteServerUnavailable
    case processControlUnavailable
    case appServiceUnavailable
    case invalidProcessIdentifier
    case invalidProcessName
    case processNotFound(String)
    case ambiguousProcessName(String)
    case device(String)

    var errorDescription: String? {
        switch self {
        case .invalidBundleIdentifier:
            return "The application bundle identifier is invalid."
        case .invalidPairingFile:
            return "The pairing file is missing or invalid."
        case .invalidDeviceAddress:
            return "The configured iDevice address or Remote Pairing port is invalid."
        case .tunnelUnavailable:
            return "The iDevice tunnel was created without valid handles."
        case .remoteServerUnavailable:
            return "The iDevice remote server could not be opened."
        case .processControlUnavailable:
            return "The iDevice process-control service could not be opened."
        case .appServiceUnavailable:
            return "The iDevice AppService could not be opened."
        case .invalidProcessIdentifier:
            return "The iDevice returned an invalid process identifier."
        case .invalidProcessName:
            return "A single process executable name is required."
        case .processNotFound(let name):
            return "No running process named \(name) was found."
        case .ambiguousProcessName(let name):
            return "More than one process is named \(name). Use a PID to select the process."
        case .device(let message):
            return message
        }
    }
}
