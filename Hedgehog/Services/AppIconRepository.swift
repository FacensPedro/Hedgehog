import Foundation
import SwiftUI
import UIKit

private let appIconFetchSemaphore = DispatchSemaphore(value: 3)

@MainActor
final class AppIconLoader: ObservableObject {
    @Published private(set) var image: UIImage?

    private static let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 8 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()

    private static let cacheDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent("AppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    private let bundleIdentifier: String
    private var loadTask: Task<Void, Never>?

    init(bundleIdentifier: String) {
        self.bundleIdentifier = bundleIdentifier
        image = Self.memoryCache.object(forKey: bundleIdentifier as NSString)
    }

    func load() {
        guard image == nil, loadTask == nil else { return }
        let bundleIdentifier = self.bundleIdentifier
        let lookupBundleIdentifier = Self.canonicalBundleIdentifier(for: bundleIdentifier)
        loadTask = Task {
            defer { loadTask = nil }
            let file = Self.cacheDirectory.appendingPathComponent(Self.fileName(for: bundleIdentifier))

            if let cachedData = await Self.readCachedData(at: file),
               let cachedImage = UIImage(data: cachedData) {
                Self.memoryCache.setObject(
                    cachedImage,
                    forKey: bundleIdentifier as NSString,
                    cost: Self.memoryCost(of: cachedImage)
                )
                image = cachedImage
                return
            }

            if PairingFileStore.exists {
                let deviceImage = await Task.detached(priority: .utility) { () -> UIImage? in
                    appIconFetchSemaphore.wait()
                    defer { appIconFetchSemaphore.signal() }
                    guard let pairingURL = try? PairingFileStore.validatedURL(),
                          let endpoint = try? DeviceConnectionSettings.currentEndpoint() else {
                        return nil
                    }
                    if let image = try? RemoteAppLauncher.getAppIcon(
                        bundleIdentifier: bundleIdentifier,
                        pairingFile: pairingURL,
                        endpoint: endpoint
                    ) {
                        return image
                    }
                    guard lookupBundleIdentifier != bundleIdentifier else { return nil }
                    return try? RemoteAppLauncher.getAppIcon(
                        bundleIdentifier: lookupBundleIdentifier,
                        pairingFile: pairingURL,
                        endpoint: endpoint
                    )
                }.value

                if let deviceImage, let imageData = deviceImage.pngData() {
                    Self.memoryCache.setObject(
                        deviceImage,
                        forKey: bundleIdentifier as NSString,
                        cost: Self.memoryCost(of: deviceImage)
                    )
                    if imageData.count <= 1_500_000 {
                        try? await Self.writeCachedData(imageData, to: file)
                    }
                    image = deviceImage
                    return
                }
            }

            guard !Task.isCancelled, let url = Self.lookupURL(for: lookupBundleIdentifier) else { return }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 8
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let response = response as? HTTPURLResponse,
                      (200..<300).contains(response.statusCode),
                      let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let results = payload["results"] as? [[String: Any]],
                      let first = results.first,
                      let artwork = first["artworkUrl100"] as? String ?? first["artworkUrl512"] as? String,
                      let artworkURL = URL(string: artwork) else { return }

                let (imageData, imageResponse) = try await URLSession.shared.data(from: artworkURL)
                guard !Task.isCancelled,
                      imageData.count <= 1_500_000,
                      let imageHTTP = imageResponse as? HTTPURLResponse,
                      (200..<300).contains(imageHTTP.statusCode),
                      let downloaded = UIImage(data: imageData) else { return }

                Self.memoryCache.setObject(
                    downloaded,
                    forKey: bundleIdentifier as NSString,
                    cost: Self.memoryCost(of: downloaded)
                )
                try? await Self.writeCachedData(imageData, to: file)
                image = downloaded
            } catch {
                return
            }
        }
    }

    private static func readCachedData(at url: URL) async -> Data? {
        await Task.detached(priority: .utility) {
            try? Data(contentsOf: url, options: .mappedIfSafe)
        }.value
    }

    private static func writeCachedData(_ data: Data, to url: URL) async throws {
        try await Task.detached(priority: .utility) {
            try data.write(to: url, options: .atomic)
        }.value
    }

    private static func memoryCost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 128 * 128 * 4 }
        return cgImage.bytesPerRow * cgImage.height
    }

    private static func canonicalBundleIdentifier(for bundleIdentifier: String) -> String {
        let components = bundleIdentifier.split(separator: ".", omittingEmptySubsequences: false)
        guard let suffix = components.last,
              suffix.count >= 8,
              suffix.count <= 12,
              suffix.contains(where: { $0.isNumber }),
              suffix.contains(where: { $0.isLetter }),
              suffix.allSatisfy({ $0.isASCII && ($0.isNumber || ("A"..."Z").contains(String($0))) }),
              components.count > 2 else {
            return bundleIdentifier
        }
        return components.dropLast().joined(separator: ".")
    }

    private static func lookupURL(for bundleIdentifier: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIdentifier),
            URLQueryItem(name: "entity", value: "software")
        ]
        return components?.url
    }

    private static func fileName(for bundleIdentifier: String) -> String {
        Data(bundleIdentifier.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-") + ".img"
    }

    deinit {
        loadTask?.cancel()
    }
}

struct AppIconView: View {
    @StateObject private var loader: AppIconLoader
    let size: CGFloat

    init(bundleIdentifier: String, size: CGFloat = 48) {
        self.size = size
        _loader = StateObject(wrappedValue: AppIconLoader(bundleIdentifier: bundleIdentifier))
    }

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.24)
                    .background(Color(uiColor: .tertiarySystemBackground))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .onAppear { loader.load() }
        .accessibilityHidden(true)
    }
}