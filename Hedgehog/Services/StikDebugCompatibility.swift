import Foundation

struct StikDebugRequest: Identifiable, Equatable {
    let id = UUID()
    let bundleIdentifier: String?
    let processID: Int32?
    let scriptDataBase64: String?
    let scriptName: String?
    let callbackScheme: String?

    static func parse(_ url: URL) -> StikDebugRequest? {
        guard ["stikdebug", "stikjit", "hedgehog"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(),
              host == "enable-jit",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        func value(_ names: [String]) -> String? {
            for name in names {
                guard let raw = components.queryItems?.first(where: {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                })?.value else { continue }

                let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normalized.isEmpty { return normalized }
            }
            return nil
        }

        let bundleID = value(["bundle-id", "bundleID", "bundle_id", "bundleId", "app"])
        let pid = value(["pid"]).flatMap(Int32.init).flatMap { $0 > 0 ? $0 : nil }
        guard bundleID != nil || pid != nil else { return nil }

        let scriptValue = value(["script-data", "scriptData", "script_data"])
        let scriptName = value(["script-name", "scriptName", "script_name"])
        let callback = value(["callback", "scheme"])

        return StikDebugRequest(
            bundleIdentifier: bundleID,
            processID: pid,
            scriptDataBase64: normalizeBase64URL(scriptValue),
            scriptName: scriptName,
            callbackScheme: callback
        )
    }

    static func forApp(_ app: SupportedApp) -> StikDebugRequest {
        StikDebugRequest(
            bundleIdentifier: app.bundleIdentifier,
            processID: nil,
            scriptDataBase64: nil,
            scriptName: nil,
            callbackScheme: app.urlScheme
        )
    }

    private static func normalizeBase64URL(_ value: String?) -> String? {
        guard let value else { return nil }
        let unescaped = value.removingPercentEncoding ?? value
        var base64 = unescaped
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: " ", with: "+")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return base64
    }
}
