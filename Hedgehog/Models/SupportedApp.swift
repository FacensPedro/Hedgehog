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
        SupportedApp(name: "DolphiniOS", bundleIdentifier: "me.oatmealdome.DolphiniOS", urlScheme: "dolphinios://", category: "GameCube / Wii"),
        SupportedApp(name: "UTM", bundleIdentifier: "com.utmapp.UTM", urlScheme: "utm://", category: "Virtualization"),
        SupportedApp(name: "PPSSPP", bundleIdentifier: "org.ppsspp.ppsspp", urlScheme: "ppsspp://", category: "PSP"),
        SupportedApp(name: "Folium", bundleIdentifier: "com.antique.Folium", urlScheme: "folium://", category: "3DS / GBA / NDS"),
        SupportedApp(name: "RetroArch", bundleIdentifier: "com.libretro.RetroArchiOS", urlScheme: "retroarch://", category: "Multi-System"),
        SupportedApp(name: "Flycast", bundleIdentifier: "com.flyinghead.Flycast", urlScheme: "flycast://", category: "Dreamcast"),
        SupportedApp(name: "Provenance", bundleIdentifier: "org.provenance-emu.provenance", urlScheme: "provenance://", category: "Multi-System"),
        SupportedApp(name: "PojavLauncher", bundleIdentifier: "net.kdt.pojavlaunch", urlScheme: "pojavlauncher://", category: "Java")
    ]
}
