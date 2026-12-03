import Combine
import Darwin
import Foundation
import Network
import UIKit
import UserNotifications
@_implementationOnly import idevice

@MainActor
final class PairingManager: NSObject, ObservableObject, NetServiceDelegate {
    @Published private(set) var statusMessage = "Pairing file not installed"
    @Published private(set) var isPairing = false
    @Published private(set) var pinCode: String?
    @Published private(set) var pairedDeviceName: String?
    @Published private(set) var pairedDeviceModel: String?
    @Published private(set) var exportURL: URL?
    @Published private(set) var isRemotePairing = false

    private let localNetworkAuthorization = PairingLocalNetworkAuthorization()
    private var netService: NetService?
    private var listenerFD: Int32 = -1
    private var activeConnectionFD: Int32 = -1
    private var operationID: UUID?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    override init() {
        super.init()
        _ = try? PairingFileStore.validatedURL()
    }

    var hasPairingFile: Bool {
        PairingFileStore.exists
    }

    func importPairingFile(from url: URL) throws {
        try PairingFileStore.importFromPicker(url)
        pairedDeviceName = nil
        pairedDeviceModel = nil
        isRemotePairing = false
        statusMessage = "StikDebug-compatible pairing file installed"
    }

    func reportImportFailure(_ error: Error) {
        statusMessage = "Pairing file import failed: \(error.localizedDescription)"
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
        pairedDeviceName = nil
        pairedDeviceModel = nil
        let audioKeepAliveAvailable = PairingBackgroundAudioKeepAlive.shared.requestStart()
        statusMessage = audioKeepAliveAvailable
            ? "Requesting Local Network access…"
            : "Requesting Local Network access… Background audio keep-alive could not start."
        beginBackgroundTask(for: id)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        Task { @MainActor in
            let authorized = await localNetworkAuthorization.request()
            guard operationID == id else { return }
            guard authorized else {
                finish(
                    operationID: id,
                    result: .failure("Local Network permission is required. Enable it in Settings and try again.")
                )
                return
            }
            runPairing(operationID: id, hostname: hostname)
        }
    }

    func cancelPairing() {
        guard isPairing else { return }
        localNetworkAuthorization.cancel()
        operationID = nil
        isPairing = false
        pinCode = nil
        stopAdvertising()
        shutdownAndClose(&activeConnectionFD)
        shutdownAndClose(&listenerFD)
        PairingBackgroundAudioKeepAlive.shared.requestStop()
        endBackgroundTask()
        statusMessage = PairingFileStore.exists
            ? "Pairing cancelled; the existing pairing file was preserved"
            : "Pairing cancelled"

    }

    private func runPairing(operationID id: UUID, hostname: String) {
        statusMessage = "Waiting for a device to connect…"
        let context = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = Self.performPairing(
                context: context,
                hostname: hostname,
                listenerReady: { fd, serviceID, txt in
                    DispatchQueue.main.sync {
                        guard self.operationID == id else { return false }
                        let duplicated = Darwin.dup(fd)
                        guard duplicated >= 0 else {
                            self.statusMessage = "Could not keep the pairing listener open"
                            return false
                        }
                        self.listenerFD = duplicated
                        self.startAdvertising(serviceID: serviceID, port: Self.listenerPort(fd), txt: txt)
                        self.statusMessage = "Open Settings → Privacy & Security → Developer Mode and select Pair with \(hostname)"
                        return true
                    }
                },
                connectionAccepted: { fd in
                    DispatchQueue.main.sync {
                        guard self.operationID == id else { return false }
                        let duplicated = Darwin.dup(fd)
                        guard duplicated >= 0 else { return false }
                        self.activeConnectionFD = duplicated
                        return true
                    }
                },
                peerConnected: { isLocal in
                    DispatchQueue.main.sync {
                        guard self.operationID == id else { return false }
                        self.isRemotePairing = !isLocal
                        self.statusMessage = isLocal
                            ? "Completing pairing with this iPhone or iPad…"
                            : "Verifying the remote iPhone or iPad pairing…"
                        return true
                    }
                },
                isActive: {
                    DispatchQueue.main.sync { self.operationID == id }
                }
            )

            DispatchQueue.main.async {
                self.finish(operationID: id, result: result)
            }
        }
    }

    private func finish(operationID id: UUID, result: PairingOperationResult) {
        guard operationID == id else { return }
        operationID = nil
        isPairing = false
        pinCode = nil
        stopAdvertising()
        shutdownAndClose(&activeConnectionFD)
        shutdownAndClose(&listenerFD)
        PairingBackgroundAudioKeepAlive.shared.requestStop()
        endBackgroundTask()

        switch result {
        case .success(let pairing):
            pairedDeviceName = pairing.name
            pairedDeviceModel = pairing.model
            isRemotePairing = !pairing.isLocal
            if let newExport = pairing.exportURL {
                clearExport()
                exportURL = newExport
            }
            statusMessage = pairing.isLocal
                ? "Pairing file created for this device"
                : "Pairing file created for \(pairing.name). Share or import the exported file."
        case .failure(let message):
            statusMessage = message
        }
    }

    private func beginBackgroundTask(for id: UUID) {
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "HedgehogPairing") { [weak self] in
            Task { @MainActor in
                guard let self, self.operationID == id else { return }
                self.cancelPairing()
                self.statusMessage = "Pairing timed out while Hedgehog was in the background. Start pairing again."
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func shutdownAndClose(_ descriptor: inout Int32) {
        guard descriptor >= 0 else {
            descriptor = -1
            return
        }
        Darwin.shutdown(descriptor, SHUT_RDWR)
        Darwin.close(descriptor)
        descriptor = -1
    }

    private func clearExport() {
        if let exportURL {
            try? FileManager.default.removeItem(at: exportURL)
        }
        exportURL = nil
    }

    private func startAdvertising(serviceID: String, port: UInt16, txt: [String: Data]) {
        stopAdvertising()
        let service = NetService(
            domain: "",
            type: "_remotepairing-pairable-host._tcp.",
            name: serviceID,
            port: Int32(port)
        )
        service.delegate = self
        service.includesPeerToPeer = true
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        netService = service
    }

    private func stopAdvertising() {
        netService?.stop()
        netService = nil
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let detail = errorDict
            .map { "\($0.key)=\($0.value)" }
            .sorted()
            .joined(separator: ", ")
        Task { @MainActor in
            guard self.netService === sender, self.isPairing else { return }
            self.cancelPairing()
            self.statusMessage = "Could not publish the pairing service: \(detail)"
        }
    }

    fileprivate func presentPIN(_ pin: String) {
        guard isPairing else { return }
        pinCode = pin
        statusMessage = "Pairing PIN: \(pin)"

        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Hedgehog pairing code"
        content.body = "Enter \(pin) on the iPhone or iPad to finish pairing."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(
                identifier: "hedgehog.pairing.pin",
                content: content,
                trigger: nil
            )
        )
    }

    nonisolated private static func performPairing(
        context: UInt,
        hostname: String,
        listenerReady: (Int32, String, [String: Data]) -> Bool,
        connectionAccepted: (Int32) -> Bool,
        peerConnected: (Bool) -> Bool,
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

        guard let host, let serviceIDPointer, let txtPointer, txtLength > 0 else {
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

        var connectionDescriptor = pollfd()
        connectionDescriptor.fd = listener
        connectionDescriptor.events = Int16(POLLIN)

        let pollResult = Darwin.poll(&connectionDescriptor, nfds_t(1), 120_000)
        guard pollResult > 0, connectionDescriptor.revents & Int16(POLLIN) != 0 else {
            return .failure(pollResult == 0
                ? "Pairing timed out after 120 seconds"
                : "Pairing listener was interrupted or failed: \(posixMessage())")
        }
        guard isActive() else { return .failure("Pairing was cancelled") }

        let connection = Darwin.accept(listener, nil, nil)
        guard connection >= 0 else {
            return .failure(errno == EBADF || errno == EINVAL
                ? "Pairing was cancelled"
                : "Could not accept the pairing connection: \(posixMessage())")
        }
        defer { Darwin.close(connection) }

        guard connectionAccepted(connection), isActive() else {
            return .failure("Pairing was cancelled")
        }

        var socketTimeout = timeval(tv_sec: 90, tv_usec: 0)
        _ = Darwin.setsockopt(
            connection,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &socketTimeout,
            socklen_t(MemoryLayout<timeval>.size)
        )
        _ = Darwin.setsockopt(
            connection,
            SOL_SOCKET,
            SO_SNDTIMEO,
            &socketTimeout,
            socklen_t(MemoryLayout<timeval>.size)
        )

        guard let peerAddress = phoneAddress(for: connection) else {
            return .failure("The connecting device did not provide a valid IPv4 address")
        }
        let (remoteAddress, isLocal) = peerAddress
        guard peerConnected(isLocal) else {
            return .failure("Pairing was cancelled")
        }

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
            let message = consumePairingError(pairingError, fallback: "Device pairing failed")
            rp_pairing_file_free(pairingFile)
            rppairing_peer_device_free(peer)
            return .failure(message)
        }

        guard let pairingFile else {
            rppairing_peer_device_free(peer)
            return .failure("Pairing completed without returning a pairing file")
        }
        defer {
            rp_pairing_file_free(pairingFile)
            rppairing_peer_device_free(peer)
        }

        guard isActive() else { return .failure("Pairing was cancelled") }

        if !isLocal {
            do {
                let addressData = withUnsafeBytes(of: remoteAddress) { Data($0) }
                let resolvedAddress = try PairedDeviceDiscovery(address: addressData).resolve(timeout: 8)
                guard isActive() else { return .failure("Pairing was cancelled") }

                var socketAddress = sockaddr_storage()
                withUnsafeMutableBytes(of: &socketAddress) { bytes in
                    _ = resolvedAddress.copyBytes(to: bytes)
                }

                var verified = false
                var lastFailure = "Could not verify the remote iPhone or iPad pairing."
                for attempt in 0..<3 {
                    guard isActive() else { return .failure("Pairing was cancelled") }
                    var verificationPeer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
                    let verificationError = withUnsafePointer(to: &socketAddress) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                            hostname.withCString { name in
                                rppairing_pair_network(
                                    address,
                                    socklen_t(resolvedAddress.count),
                                    name,
                                    pairingFile,
                                    nil,
                                    nil,
                                    &verificationPeer
                                )
                            }
                        }
                    }
                    rppairing_peer_device_free(verificationPeer)

                    if let verificationError {
                        lastFailure = consumePairingError(
                            verificationError,
                            fallback: "Could not verify the remote iPhone or iPad pairing"
                        )
                        if attempt < 2 {
                            Thread.sleep(forTimeInterval: 0.5)
                        }
                    } else {
                        verified = true
                        break
                    }
                }

                guard verified else { return .failure(lastFailure) }
            } catch {
                return .failure(error.localizedDescription)
            }
        }

        guard isActive() else { return .failure("Pairing was cancelled") }

        let name = peer?.pointee.name.flatMap { String(validatingUTF8: $0) } ?? "Unknown device"
        let model = peer?.pointee.model.flatMap { String(validatingUTF8: $0) } ?? ""
        let udid = peer?.pointee.udid.flatMap { String(validatingUTF8: $0) }

        do {
            if isLocal {
                try PairingFileStore.save(pairingFile)
                return .success(PairingResult(
                    name: name,
                    model: model,
                    isLocal: true,
                    exportURL: nil
                ))
            }

            let exportURL = try PairingFileStore.saveExport(
                pairingFile,
                deviceName: name,
                deviceUDID: udid
            )
            return .success(PairingResult(
                name: name,
                model: model,
                isLocal: false,
                exportURL: exportURL
            ))
        } catch {
            return .failure("Pairing succeeded, but the pairing file could not be saved: \(error.localizedDescription)")
        }
    }

    nonisolated private static func phoneAddress(for connection: Int32) -> (sockaddr_in, Bool)? {
        var peer = sockaddr_in()
        var local = sockaddr_in()
        var peerLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        var localLength = socklen_t(MemoryLayout<sockaddr_in>.size)

        let peerResult = withUnsafeMutablePointer(to: &peer) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getpeername(connection, $0, &peerLength)
            }
        }
        let localResult = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(connection, $0, &localLength)
            }
        }

        guard peerResult == 0,
              localResult == 0,
              peer.sin_family == sa_family_t(AF_INET),
              local.sin_family == sa_family_t(AF_INET) else {
            return nil
        }
        return (peer, peer.sin_addr.s_addr == local.sin_addr.s_addr)
    }

    nonisolated private static func makeStikDebugHostname() -> String {
        let characters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        var suffix = [
            characters[Int.random(in: 0..<26)],
            characters[Int.random(in: 26..<characters.count)]
        ]
        suffix += (0..<4).map { _ in characters[Int.random(in: 0..<characters.count)] }
        suffix.shuffle()
        return "StikDebug-\(String(suffix))"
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

private struct PairingResult {
    let name: String
    let model: String
    let isLocal: Bool
    let exportURL: URL?
}

private enum PairingOperationResult {
    case success(PairingResult)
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
    return message.isEmpty ? fallback : message
}

private func posixMessage() -> String {
    String(cString: strerror(errno))
}
