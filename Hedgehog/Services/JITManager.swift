import Foundation
import Network
import NetworkExtension
import UIKit

@MainActor
final class JITManager: ObservableObject {
    @Published var statusMessage: String = "Idle"
    @Published var isProcessing: Bool = false
    @Published var activeTunnel: Bool = false

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.hedgehog.jit.queue", qos: .userInitiated)

    func enableJIT(for app: SupportedApp) {
        guard !isProcessing else { return }
        isProcessing = true
        statusMessage = "Connecting to local tunnel for \(app.name)..."

        startTunnelAndAttach(bundleID: app.bundleIdentifier) { [weak self] success in
            Task { @MainActor in
                guard let self = self else { return }
                if success {
                    self.statusMessage = "JIT enabled for \(app.name). Detaching..."
                    self.launchApp(urlScheme: app.urlScheme)
                    self.detach()
                } else {
                    self.statusMessage = "Failed to enable JIT for \(app.name)."
                }
                self.isProcessing = false
            }
        }
    }

    private func startTunnelAndAttach(bundleID: String, completion: @escaping (Bool) -> Void) {
        let host = NWEndpoint.Host("127.0.0.1")
        let port = NWEndpoint.Port(integerLiteral: 65432)
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        let conn = NWConnection(host: host, port: port, using: params)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.activeTunnel = true
                self?.sendDebugserverAttach(bundleID: bundleID, on: conn, completion: completion)
            case .failed, .cancelled:
                self?.activeTunnel = false
                completion(false)
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    private func sendDebugserverAttach(bundleID: String, on conn: NWConnection, completion: @escaping (Bool) -> Void) {
        let packet = "$vAttachName;\(bundleID.utf8.map { String(format: "%02x", $0) }.joined())#"
        let checksum = packet.dropFirst().dropLast().utf8.reduce(0) { ($0 + UInt8($1)) & 0xFF }
        let fullPacket = "\(packet)\(String(format: "%02x", checksum))"

        guard let data = fullPacket.data(using: .utf8) else {
            completion(false)
            return
        }

        conn.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                completion(false)
                return
            }
            self?.sendDetachCommand(on: conn, completion: completion)
        })
    }

    private func sendDetachCommand(on conn: NWConnection, completion: @escaping (Bool) -> Void) {
        let detachPacket = "$D#44"
        guard let data = detachPacket.data(using: .utf8) else {
            completion(false)
            return
        }

        conn.send(content: data, completion: .contentProcessed { _ in
            completion(true)
        })
    }

    private func detach() {
        connection?.cancel()
        connection = nil
        activeTunnel = false
    }

    private func launchApp(urlScheme: String) {
        guard let url = URL(string: urlScheme) else { return }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
    }
}
