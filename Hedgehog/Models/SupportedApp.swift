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

    /// iDeck, also as re-signed by sideloaders that append a suffix to the identifier.
    static func isIDeck(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == iDeckBundleIdentifier ||
        bundleIdentifier.hasPrefix(iDeckBundleIdentifier + ".")
    }

    /// The URL scheme without "://", as a callback is given.
    var callbackScheme: String { String(urlScheme.prefix { $0 != ":" }) }

    static let defaultList: [SupportedApp] = [
        SupportedApp(name: "DolphiniOS", bundleIdentifier: "me.oatmealdome.DolphiniOS", urlScheme: "dolphinios://"),
        SupportedApp(name: "UTM", bundleIdentifier: "com.utmapp.UTM", urlScheme: "utm://"),
        SupportedApp(name: "PPSSPP", bundleIdentifier: "org.ppsspp.ppsspp", urlScheme: "ppsspp://"),
        SupportedApp(name: "Folium", bundleIdentifier: "com.antique.Folium", urlScheme: "folium://"),
        SupportedApp(name: "RetroArch", bundleIdentifier: "com.libretro.RetroArchiOS", urlScheme: "retroarch://"),
        SupportedApp(name: "Flycast", bundleIdentifier: "com.flyinghead.Flycast", urlScheme: "flycast://"),
        SupportedApp(name: "Provenance", bundleIdentifier: "org.provenance-emu.provenance", urlScheme: "provenance://"),
        SupportedApp(name: "PojavLauncher", bundleIdentifier: "net.kdt.pojavlaunch", urlScheme: "pojavlauncher://"),
        SupportedApp(name: "iDeck", bundleIdentifier: "com.ideck.ideck", urlScheme: "ideck://")
    ]
}
