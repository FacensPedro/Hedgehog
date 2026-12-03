import Foundation
import Network

final class RemotePairingPortResolver {
    private let queue = DispatchQueue(label: "com.hedgehog.rsd-discovery")
    private let completion = DispatchSemaphore(value: 0)
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var resolvedPort: UInt16?
    private var finished = false

    static func resolve(fallback: UInt16 = 49152, timeout: TimeInterval = 5) -> UInt16 {
        let worker = RemotePairingPortResolver()
        worker.queue.async { worker.start() }
        _ = worker.completion.wait(timeout: .now() + max(timeout, 0.1))
        return worker.queue.sync {
            worker.finish()
            return worker.resolvedPort ?? fallback
        }
    }

    private func start() {
        guard !finished else { return }
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(
            for: .bonjour(type: "_remotepairing._tcp", domain: "local."),
            using: parameters
        )
        self.browser = browser

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, !self.finished, self.connection == nil,
                  let service = results.first(where: {
                      if case .service = $0.endpoint { return true }
                      return false
                  }) else { return }

            let connection = NWConnection(to: service.endpoint, using: parameters)
            self.connection = connection
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard let self, let connection, self.connection === connection, !self.finished else { return }
                switch state {
                case .ready, .waiting:
                    self.recordPort(from: connection)
                case .failed, .cancelled:
                    self.finish()
                default:
                    break
                }
            }
            connection.pathUpdateHandler = { [weak self, weak connection] path in
                guard let self, let connection, self.connection === connection,
                      path.status == .satisfied, !self.finished else { return }
                self.recordPort(from: connection)
            }
            connection.start(queue: self.queue)
        }

        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.finish()
            }
        }
        browser.start(queue: queue)
    }

    private func recordPort(from connection: NWConnection) {
        guard case .hostPort(_, let port) = connection.currentPath?.remoteEndpoint,
              port.rawValue > 0 else { return }
        resolvedPort = port.rawValue
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser?.cancel()
        browser = nil
        connection?.cancel()
        connection = nil
        completion.signal()
    }
}
