import Darwin
import Foundation
@_implementationOnly import idevice

enum DeviceProcessService {
    static func listProcesses() throws -> [DeviceProcessInfo] {
        let pairingURL = try PairingFileStore.validatedURL()
        let endpoint = try DeviceConnectionSettings.currentEndpoint()

        var pairing: OpaquePointer?
        if let error = pairingURL.path.withCString({ rp_pairing_file_read($0, &pairing) }) {
            let message = consume(error, fallback: "Could not read the device pairing file")
            rp_pairing_file_free(pairing)
            throw DeviceProcessError.device(message)
        }
        guard let pairing else { throw DeviceProcessError.invalidPairing }
        defer { rp_pairing_file_free(pairing) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = endpoint.port.bigEndian
        guard endpoint.address.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw DeviceProcessError.invalidEndpoint
        }

        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        let tunnelError = "Hedgehog".withCString { hostname in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    tunnel_create_rppairing(
                        $0,
                        socklen_t(MemoryLayout<sockaddr_in>.size),
                        hostname,
                        pairing,
                        nil,
                        nil,
                        &adapter,
                        &handshake
                    )
                }
            }
        }
        if let tunnelError {
            let message = consume(tunnelError, fallback: "Could not create the iDevice RSD tunnel")
            rsd_handshake_free(handshake)
            adapter_free(adapter)
            throw DeviceProcessError.device(message)
        }
        guard let adapter, let handshake else {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
            throw DeviceProcessError.tunnelUnavailable
        }
        defer {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
        }

        var service: OpaquePointer?
        if let error = app_service_connect_rsd(adapter, handshake, &service) {
            let message = consume(error, fallback: "Could not connect to iDevice AppService")
            app_service_free(service)
            throw DeviceProcessError.device(message)
        }
        guard let service else { throw DeviceProcessError.serviceUnavailable }
        defer { app_service_free(service) }

        var processes: UnsafeMutablePointer<ProcessTokenC>?
        var count: UInt = 0
        if let error = app_service_list_processes(service, &processes, &count) {
            let message = consume(error, fallback: "Could not enumerate device processes")
            if let processes { app_service_free_process_list(processes, count) }
            throw DeviceProcessError.device(message)
        }
        guard let processes else { return [] }
        defer { app_service_free_process_list(processes, count) }
        guard count > 0 else { return [] }

        return (0..<Int(count)).compactMap { index in
            let item = processes[index]
            guard let rawPath = item.executable_url,
                  let path = String(validatingUTF8: rawPath),
                  let pid = Int32(exactly: item.pid),
                  pid > 0 else { return nil }
            return DeviceProcessInfo(pid: pid, executablePath: path)
        }.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func consume(
        _ error: UnsafeMutablePointer<IdeviceFfiError>,
        fallback: String
    ) -> String {
        let message = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(error)
        return message.isEmpty ? fallback : message
    }
}

private enum DeviceProcessError: LocalizedError {
    case invalidPairing
    case invalidEndpoint
    case tunnelUnavailable
    case serviceUnavailable
    case device(String)

    var errorDescription: String? {
        switch self {
        case .invalidPairing: return "The device pairing file is invalid."
        case .invalidEndpoint: return "The configured device address or port is invalid."
        case .tunnelUnavailable: return "The iDevice RSD tunnel could not be created."
        case .serviceUnavailable: return "The iDevice AppService is unavailable."
        case .device(let message): return message
        }
    }
}