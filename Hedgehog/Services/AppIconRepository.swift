import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppIconLoader: ObservableObject {
    @Published private(set) var image: UIImage?

    private static let memoryCache = NSCache<NSString, UIImage>()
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
        if let cached = Self.memoryCache.object(forKey: bundleIdentifier as NSString) {
            image = cached
        } else {
            let file = Self.cacheDirectory.appendingPathComponent(Self.fileName(for: bundleIdentifier))
            if let data = try? Data(contentsOf: file), let cached = UIImage(data: data) {
                image = cached
                Self.memoryCache.setObject(cached, forKey: bundleIdentifier as NSString)
            }
        }
    }

    func load() {
        guard image == nil, loadTask == nil else { return }
        let bundleIdentifier = self.bundleIdentifier
        loadTask = Task {
            defer { loadTask = nil }
            guard let url = Self.lookupURL(for: bundleIdentifier) else { return }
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
                      let artwork = first["artworkUrl512"] as? String ?? first["artworkUrl100"] as? String,
                      let artworkURL = URL(string: artwork) else { return }

                let (imageData, imageResponse) = try await URLSession.shared.data(from: artworkURL)
                guard let imageHTTP = imageResponse as? HTTPURLResponse,
                      (200..<300).contains(imageHTTP.statusCode),
                      let downloaded = UIImage(data: imageData) else { return }

                Self.memoryCache.setObject(downloaded, forKey: bundleIdentifier as NSString)
                let file = Self.cacheDirectory.appendingPathComponent(Self.fileName(for: bundleIdentifier))
                try? imageData.write(to: file, options: .atomic)
                image = downloaded
            } catch {
                return
            }
        }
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
