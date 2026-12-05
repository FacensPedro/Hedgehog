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

    static func isHedgehog(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == hedgehogBundleIdentifier ||
        bundleIdentifier.hasPrefix(hedgehogBundleIdentifier + ".")
    }

    /// iDeck, also as re-signed by sideloaders that append a suffix to the identifier.
    static func isIDeck(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == iDeckBundleIdentifier ||
        bundleIdentifier.hasPrefix(iDeckBundleIdentifier + ".")
    }

    /// The URL scheme without "://", as a callback is given.
    var callbackScheme: String { String(urlScheme.prefix { $0 != ":" }) }

}
