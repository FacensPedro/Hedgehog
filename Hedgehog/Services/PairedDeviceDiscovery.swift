import Darwin
import Foundation

final class PairedDeviceDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private let peerHost: String?
    private var resolvedAddress: Data?

    init(address: Data) {
        peerHost = Self.numericHost(address)
        super.init()
        browser.delegate = self
        browser.includesPeerToPeer = true
    }

    static func numericHost(_ address: Data) -> String? {
        guard address.count >= MemoryLayout<sockaddr>.size else { return nil }
        return address.withUnsafeBytes { bytes in
            guard let baseAddress = bytes.baseAddress else { return nil }
            let socketAddress = baseAddress.assumingMemoryBound(to: sockaddr.self)
            let family = Int32(socketAddress.pointee.sa_family)
            let length: Int
            switch family {
            case AF_INET:
                length = MemoryLayout<sockaddr_in>.size
            case AF_INET6:
                length = MemoryLayout<sockaddr_in6>.size
            default:
                return nil
            }

            guard address.count >= length else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                socketAddress,
                socklen_t(length),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { return nil }
            return String(cString: host)
        }
    }

    func resolve(timeout: TimeInterval = 8) throws -> Data {
        guard peerHost != nil else {
            throw PairedDeviceDiscoveryError.invalidAddress
        }

        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        defer {
            browser.stop()
            services.forEach { $0.stop() }
        }

        let deadline = Date().addingTimeInterval(max(timeout, 0.1))
        while resolvedAddress == nil && Date() < deadline {
            RunLoop.current.run(until: min(deadline, Date().addingTimeInterval(0.05)))
        }

        guard let resolvedAddress else {
            throw PairedDeviceDiscoveryError.notFound
        }
        return resolvedAddress
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.includesPeerToPeer = true
        service.delegate = self
        service.resolve(withTimeout: 6)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard resolvedAddress == nil else { return }
        if let address = sender.addresses?.first(where: { Self.numericHost($0) == peerHost }) {
            resolvedAddress = address
        }
    }
}

enum PairedDeviceDiscoveryError: LocalizedError {
    case invalidAddress
    case notFound

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "The device returned an invalid network address."
        case .notFound:
            return "Could not discover the paired device's Remote Pairing service. Keep both devices on the same network and try again."
        }
    }
}
