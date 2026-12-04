import Foundation

struct SupportedApp: Identifiable, Hashable {
    var id: String { bundleIdentifier }
    let name: String
    let bundleIdentifier: String
    let urlScheme: String
    let category: String
}

extension SupportedApp {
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
