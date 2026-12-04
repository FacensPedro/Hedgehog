import Foundation
import Network

@MainActor
final class PairingLocalNetworkAuthorization {
    private var browser: NWBrowser?
    private var listener: NWListener?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var timeoutWorkItem: DispatchWorkItem?

    func request(timeout: TimeInterval = 20) async -> Bool {
        guard continuation == nil else { return false }

        return await withCheckedContinuation { continuation in
            self.continuation = continuation

            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true

            do {
                let listener = try NWListener(using: parameters)
                listener.service = NWListener.Service(
                    name: "HedgehogPairingProbe",
                    type: "_stikpairprobe._tcp"
                )
                listener.newConnectionHandler = { connection in
                    connection.cancel()
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed = state {
                        Task { @MainActor in self?.finish(false) }
                    }
                }
                self.listener = listener
                listener.start(queue: .main)
            } catch {
                finish(false)
                return
            }

            let browser = NWBrowser(
                for: .bonjour(type: "_stikpairprobe._tcp", domain: nil),
                using: parameters
            )
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor in self?.finish(false) }
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard !results.isEmpty else { return }
                Task { @MainActor in self?.finish(true) }
            }
            self.browser = browser
            browser.start(queue: .main)

            let timeoutWorkItem = DispatchWorkItem { [weak self] in
                Task { @MainActor in self?.finish(false) }
            }
            self.timeoutWorkItem = timeoutWorkItem
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(timeout, 1),
                execute: timeoutWorkItem
            )
        }
    }

    func cancel() {
        finish(false)
    }

    private func finish(_ authorized: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        continuation.resume(returning: authorized)
    }
}
