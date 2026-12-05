import Foundation

struct SupportedApp: Identifiable, Hashable {
    var id: String { bundleIdentifier }
    let name: String
    let bundleIdentifier: String
    let urlScheme: String
}

extension SupportedApp {
    static let iDeckBundleIdentifier = "com.ideck.ideck"
    static let iDeckScheme = "ideck"
    static let hedgehogBundleIdentifier = "com.hedgehog.app"

    static func isHedgehog(_ bundleIdentifier: String, name: String? = nil) -> Bool {
        let normalizedIdentifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ownIdentifier = Bundle.main.bundleIdentifier?.lowercased()
        let normalizedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        return normalizedIdentifier == hedgehogBundleIdentifier ||
            normalizedIdentifier.hasPrefix(hedgehogBundleIdentifier + ".") ||
            normalizedIdentifier == ownIdentifier ||
            normalizedIdentifier.hasPrefix((ownIdentifier ?? "\u{0}") + ".") ||
            normalizedName == "hedgehog"
    }

    static func isHedgehog(_ app: SupportedApp) -> Bool {
        isHedgehog(app.bundleIdentifier, name: app.name)
    }

    /// iDeck, also as re-signed by sideloaders that append a suffix to the identifier.
    static func isIDeck(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == iDeckBundleIdentifier ||
        bundleIdentifier.hasPrefix(iDeckBundleIdentifier + ".")
    }

    /// The URL scheme without "://", as a callback is given.
    var callbackScheme: String { String(urlScheme.prefix { $0 != ":" }) }

}
