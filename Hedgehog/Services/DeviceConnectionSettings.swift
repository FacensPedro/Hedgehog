import Darwin
import Foundation

struct DeviceConnectionEndpoint: Sendable {
    let address: String
    let port: UInt16

    var jitConfiguration: StikJIT.Configuration {
        StikJIT.Configuration(
            deviceAddress: address,
            rsdPort: port,
            automaticallyDiscoverRSDPort: false
        )
    }
}

enum DeviceConnectionSettings {
    static let defaultAddress = "10.7.0.1"
    static let addressKey = "targetDeviceIP"
    static let portKey = "TunnelRemotePairingPort"

    static var configuredAddress: String {
        let stored = UserDefaults.standard.string(forKey: addressKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else { return defaultAddress }
        return stored
    }

    static var configuredPort: UInt16? {
        let stored = UserDefaults.standard.string(forKey: portKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !stored.isEmpty,
              let value = UInt16(stored),
              value > 0 else { return nil }
        return value
    }

    static func isValidIPv4(_ value: String) -> Bool {
        var address = in_addr()
        return value.withCString { inet_pton(AF_INET, $0, &address) == 1 }
    }

    static func currentEndpoint(timeout: TimeInterval = 8) throws -> DeviceConnectionEndpoint {
        let address = configuredAddress
        guard isValidIPv4(address) else {
            throw DeviceConnectionSettingsError.invalidAddress(address)
        }

        if let configuredPort {
            return DeviceConnectionEndpoint(address: address, port: configuredPort)
        }

        if address == defaultAddress {
            let port = RemotePairingPortResolver.resolve(fallback: 49152, timeout: timeout)
            return DeviceConnectionEndpoint(address: address, port: port)
        }

        var socketAddress = sockaddr_in()
        socketAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        socketAddress.sin_family = sa_family_t(AF_INET)
        guard address.withCString({ inet_pton(AF_INET, $0, &socketAddress.sin_addr) }) == 1 else {
            throw DeviceConnectionSettingsError.invalidAddress(address)
        }

        let addressData = withUnsafeBytes(of: &socketAddress) { Data($0) }
        let resolved = try PairedDeviceDiscovery(address: addressData).resolve(timeout: timeout)
        guard resolved.count >= MemoryLayout<sockaddr_in>.size else {
            throw DeviceConnectionSettingsError.invalidResolvedAddress
        }

        var remoteAddress = sockaddr_in()
        withUnsafeMutableBytes(of: &remoteAddress) { bytes in
            _ = resolved.copyBytes(to: bytes)
        }
        let port = UInt16(bigEndian: remoteAddress.sin_port)
        guard port > 0 else {
            throw DeviceConnectionSettingsError.invalidResolvedAddress
        }

        return DeviceConnectionEndpoint(address: address, port: port)
    }
}

enum DeviceConnectionSettingsError: LocalizedError {
    case invalidAddress(String)
    case invalidResolvedAddress

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let value):
            return "The iDevice IPv4 address '\(value)' is invalid."
        case .invalidResolvedAddress:
            return "The iDevice Remote Pairing service returned an invalid address or port."
        }
    }
}
