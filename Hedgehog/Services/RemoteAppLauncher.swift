import Darwin
import Foundation
import Network
@_implementationOnly import idevice

enum RemoteAppLauncher {
    private static let deviceAddress = "10.7.0.1"

    static func launch(bundleIdentifier: String, pairingFile: URL) throws -> Int32 {
        guard !bundleIdentifier.isEmpty else {
            throw RemoteLaunchError.invalidBundleIdentifier
        }

        let rsdPort = RemotePairingPortResolver.resolve(fallback: 49152, timeout: 5)
        var pairingHandle: OpaquePointer?
        try checkFFI(pairingFile.path.withCString {
            rp_pairing_file_read($0, &pairingHandle)
        }, fallback: "Could not read the pairing file")

        guard let pairingHandle else {
            throw RemoteLaunchError.invalidPairingFile
        }
        defer { rp_pairing_file_free(pairingHandle) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = rsdPort.bigEndian

        guard deviceAddress.withCString({
            inet_pton(AF_INET, $0, &address.sin_addr)
        }) == 1 else {
            throw RemoteLaunchError.invalidDeviceAddress
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        try checkFFI(
            "StikDebug".withCString { hostname in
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
            },
            fallback: "Could not create the iDevice RSD tunnel"
        )

        guard let adapter, let handshake else {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
            throw RemoteLaunchError.tunnelUnavailable
        }
        defer {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
        }

        var remoteServer: OpaquePointer?
        try checkFFI(
            remote_server_connect_rsd(adapter, handshake, &remoteServer),
            fallback: "Could not connect to the iDevice remote server"
        )
        guard let remoteServer else {
            throw RemoteLaunchError.remoteServerUnavailable
        }
        defer { remote_server_free(remoteServer) }

        var processControl: OpaquePointer?
        try checkFFI(
            process_control_new(remoteServer, &processControl),
            fallback: "Could not open iDevice process control"
        )
        guard let processControl else {
            throw RemoteLaunchError.processControlUnavailable
        }
        defer { process_control_free(processControl) }

        var processID: UInt64 = 0
        try checkFFI(
            bundleIdentifier.withCString {
                process_control_launch_app(
                    processControl,
                    $0,
                    nil,
                    0,
                    nil,
                    0,
                    true,
                    false,
                    &processID
                )
            },
            fallback: "The iDevice could not launch the requested application"
        )

        guard processID > 0, processID <= UInt64(Int32.max) else {
            throw RemoteLaunchError.invalidProcessIdentifier
        }

        return Int32(processID)
    }

    private static func checkFFI(
        _ error: UnsafeMutablePointer<IdeviceFfiError>?,
        fallback: String
    ) throws {
        guard let error else { return }
        let detail = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(error)
        throw RemoteLaunchError.device(detail.isEmpty ? fallback : detail)
    }
}

private enum RemoteLaunchError: LocalizedError {
    case invalidBundleIdentifier
    case invalidPairingFile
    case invalidDeviceAddress
    case tunnelUnavailable
    case remoteServerUnavailable
    case processControlUnavailable
    case invalidProcessIdentifier
    case device(String)

    var errorDescription: String? {
        switch self {
        case .invalidBundleIdentifier:
            return "The application bundle identifier is empty."
        case .invalidPairingFile:
            return "The pairing file is missing or invalid."
        case .invalidDeviceAddress:
            return "The configured iDevice address is invalid."
        case .tunnelUnavailable:
            return "The iDevice tunnel was created without valid handles."
        case .remoteServerUnavailable:
            return "The iDevice remote server could not be opened."
        case .processControlUnavailable:
            return "The iDevice process-control service could not be opened."
        case .invalidProcessIdentifier:
            return "The iDevice returned an invalid process identifier."
        case .device(let message):
            return message
        }
    }
}
