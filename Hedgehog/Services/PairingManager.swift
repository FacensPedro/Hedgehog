import Combine
import Darwin
import Foundation
import Network
@_implementationOnly import idevice

@MainActor
final class PairingManager: ObservableObject {
    @Published private(set) var statusMessage = "Pairing file not installed"
    @Published private(set) var isPairing = false
    @Published private(set) var pinCode: String?
    @Published private(set) var pairedDeviceName: String?

    private var netService: NetService?
    private var listenerFD: Int32 = -1
    private var operationID: UUID?

    var hasPairingFile: Bool {
        PairingFileStore.exists
    }

    func importPairingFile(from url: URL) throws {
        try PairingFileStore.importFromPicker(url)
        pairedDeviceName = nil
        statusMessage = "StikDebug-compatible pairing file installed"
    }

    func startOnDevicePairing() {
        guard !isPairing else { return }
        guard #available(iOS 27.0, *) else {
            statusMessage = "On-device pairing requires iOS/iPadOS 27 or later"
            return
        }

        let id = UUID()
        let hostname = Self.makeStikDebugHostname()
        operationID = id
        isPairing = true
        pinCode = nil
        statusMessage = "Preparing StikDebug-compatible pairing service…"

        let context = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = Self.performPairing(
                context: context,
                hostname: hostname,
                listenerReady: { fd, serviceID, txt in
                    DispatchQueue.main.sync {
                        guard self.operationID == id else { return false }
                        self.listenerFD = Darwin.dup(fd)
                        guard self.listenerFD >= 0 else { return false }
                        self.startAdvertising(serviceID: serviceID, port: Self.listenerPort(fd), txt: txt)
                        self.statusMessage = "Waiting for the device pairing request…"
                        return true
                    }
                },
                isActive: {
                    DispatchQueue.main.sync { self.operationID == id }
                }
            )

            DispatchQueue.main.async {
                guard self.operationID == id else { return }
                self.operationID = nil
                self.isPairing = false
                self.pinCode = nil
                self.stopAdvertising()
                self.closeListener()

                switch result {
                case .success(let name):
                    self.pairedDeviceName = name
                    self.statusMessage = "Pairing file created for \(name)"
                case .failure(let message):
                    self.statusMessage = message
                }
            }
        }
    }

    func cancelPairing() {
        operationID = nil
        isPairing = false
        pinCode = nil
        stopAdvertising()
        closeListener()
        statusMessage = PairingFileStore.exists ? "Pairing cancelled; existing pairing file preserved" : "Pairing cancelled"
    }

    private func startAdvertising(serviceID: String, port: UInt16, txt: [String: Data]) {
        stopAdvertising()
        let service = NetService(
            domain: "",
            type: "_remotepairing-pairable-host._tcp.",
            name: serviceID,
            port: Int32(port)
        )
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        netService = service
    }

    private func stopAdvertising() {
        netService?.stop()
        netService = nil
    }

    private func closeListener() {
        guard listenerFD >= 0 else { return }
        Darwin.shutdown(listenerFD, SHUT_RDWR)
        Darwin.close(listenerFD)
        listenerFD = -1
    }

    fileprivate func presentPIN(_ pin: String) {
        guard isPairing else { return }
        pinCode = pin
        statusMessage = "Pairing PIN: \(pin)"
    }

    nonisolated private static func performPairing(
        context: UInt,
        hostname: String,
        listenerReady: (Int32, String, [String: Data]) -> Bool,
        isActive: () -> Bool
    ) -> PairingOperationResult {
        var host: OpaquePointer?
        var serviceIDPointer: UnsafeMutablePointer<CChar>?
        var txtPointer: UnsafeMutablePointer<UInt8>?
        var txtLength: UInt = 0
        var hostAltIRK = [UInt8](repeating: 0, count: 16)

        let prepareError = hostAltIRK.withUnsafeMutableBufferPointer { buffer in
            hostname.withCString { name in
                "Mac17,7".withCString { model in
                    pairable_host_prepare(
                        name,
                        model,
                        false,
                        &host,
                        &serviceIDPointer,
                        &txtPointer,
                        &txtLength,
                        buffer.baseAddress
                    )
                }
            }
        }

        if let prepareError {
            let message = consumePairingError(prepareError, fallback: "Failed to prepare the pairing host")
            pairable_host_free(host)
            idevice_string_free(serviceIDPointer)
            idevice_data_free(txtPointer, txtLength)
            return .failure(message)
        }

        guard let host, let serviceIDPointer, let txtPointer else {
            pairable_host_free(host)
            idevice_string_free(serviceIDPointer)
            idevice_data_free(txtPointer, txtLength)
            return .failure("The pairing library did not return valid Bonjour service information")
        }

        defer {
            pairable_host_free(host)
            idevice_string_free(serviceIDPointer)
            idevice_data_free(txtPointer, txtLength)
        }

        let serviceID = String(cString: serviceIDPointer)
        let txtData = Data(bytes: txtPointer, count: Int(txtLength))
        guard let txt = bonjourTXT(from: txtData) else {
            return .failure("The pairing library returned invalid Bonjour TXT data")
        }

        let listener: Int32
        do {
            listener = try makeListener()
        } catch {
            return .failure("Could not start the pairing listener: \(error.localizedDescription)")
        }
        defer { Darwin.close(listener) }

        guard listenerReady(listener, serviceID, txt) else {
            return .failure("Pairing was cancelled")
        }

        let connection = Darwin.accept(listener, nil, nil)
        guard connection >= 0 else {
            return .failure(errno == EBADF || errno == EINVAL ? "Pairing was cancelled" : "Could not accept the pairing connection: \(posixMessage())")
        }
        defer { Darwin.close(connection) }

        guard isActive() else { return .failure("Pairing was cancelled") }

        var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
        var pairingFile: OpaquePointer?
        let callbackContext = UnsafeMutableRawPointer(bitPattern: context)
        if let pairingError = pairable_host_accept_fd(
            host,
            connection,
            onDevicePairingPINCallback,
            callbackContext,
            &peer,
            &pairingFile
        ) {
            return .failure(consumePairingError(pairingError, fallback: "Device pairing failed"))
        }

        defer {
            rp_pairing_file_free(pairingFile)
            rppairing_peer_device_free(peer)
        }

        guard let pairingFile else {
            return .failure("Pairing completed without returning a pairing file")
        }
        guard isActive() else { return .failure("Pairing was cancelled") }

        do {
            try PairingFileStore.save(pairingFile)
        } catch {
            return .failure("Pairing succeeded, but the file could not be stored: \(error.localizedDescription)")
        }

        let name = peer?.pointee.name.flatMap { String(validatingUTF8: $0) }
        return .success(name.flatMap { $0.isEmpty ? nil : $0 } ?? "this device")
    }

    nonisolated private static func makeStikDebugHostname() -> String {
        let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()
        return "StikDebug-\(suffix)"
    }

    nonisolated private static func makeListener() throws -> Int32 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }

        var reuseAddress: Int32 = 1
        guard Darwin.setsockopt(
            fd,
            SOL_SOCKET,
            SO_REUSEADDR,
            &reuseAddress,
            socklen_t(MemoryLayout.size(ofValue: reuseAddress))
        ) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            Darwin.close(fd)
            throw error
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindResult = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bindResult == 0, Darwin.listen(fd, 1) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            Darwin.close(fd)
            throw error
        }
        return fd
    }

    nonisolated private static func listenerPort(_ fd: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &length)
            }
        }
        return result == 0 ? UInt16(bigEndian: address.sin_port) : 0
    }

    nonisolated private static func bonjourTXT(from data: Data) -> [String: Data]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any] else { return nil }

        return dictionary.reduce(into: [:]) { result, entry in
            if let value = entry.value as? String {
                result[entry.key] = Data(value.utf8)
            } else if let value = entry.value as? Data {
                result[entry.key] = value
            } else if let value = entry.value as? NSNumber {
                result[entry.key] = Data(value.stringValue.utf8)
            }
        }
    }
}

private enum PairingOperationResult {
    case success(String)
    case failure(String)
}

private let onDevicePairingPINCallback: PairableHostPinCb = { pin, context in
    guard let pin, let context else { return }
    let manager = Unmanaged<PairingManager>.fromOpaque(context).takeUnretainedValue()
    let value = String(cString: pin)
    DispatchQueue.main.async {
        manager.presentPIN(value)
    }
}

private func consumePairingError(
    _ error: UnsafeMutablePointer<IdeviceFfiError>,
    fallback: String
) -> String {
    let message = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
    idevice_error_free(error)
    return message
}

private func posixMessage() -> String {
    String(cString: strerror(errno))
}
