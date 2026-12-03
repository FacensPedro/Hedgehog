import Foundation

struct StikDebugRequest: Identifiable, Equatable {
    let id = UUID()
    let action: Action
    let bundleIdentifier: String?
    let processID: Int32?
    let scriptDataBase64: String?
    let scriptName: String?
    let callbackScheme: String?

    enum Action: Equatable {
        case enableJIT
        case launchApp
        case killProcess(StikDebugKillTarget)
    }

    static func parse(_ url: URL) -> StikDebugRequest? {
        guard ["stikdebug", "stikjit", "hedgehog"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(),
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

        let bundleID = value(["bundle-id", "bundleID", "bundle_id", "bundleId"])
        let pidValue = value(["pid"]).flatMap(Int32.init).flatMap { $0 > 0 ? $0 : nil }

        switch host {
        case "enable-jit":
            let compatibleBundleID = bundleID ?? value(["app"])
            guard compatibleBundleID != nil || pidValue != nil else { return nil }

            return StikDebugRequest(
                action: .enableJIT,
                bundleIdentifier: compatibleBundleID,
                processID: pidValue,
                scriptDataBase64: normalizeBase64URL(value(["script-data", "scriptData", "script_data"])),
                scriptName: value(["script-name", "scriptName", "script_name"]),
                callbackScheme: value(["callback", "scheme"])
            )

        case "launch-app":
            guard let bundleID, !bundleID.isEmpty else { return nil }
            return StikDebugRequest(
                action: .launchApp,
                bundleIdentifier: bundleID,
                processID: nil,
                scriptDataBase64: nil,
                scriptName: nil,
                callbackScheme: nil
            )

        case "kill-process":
            let target: StikDebugKillTarget
            if let pidValue {
                target = .pid(pidValue)
            } else if let name = value(["name", "process-name", "processName", "process_name"]) {
                target = .name(name)
            } else {
                return nil
            }
            return StikDebugRequest(
                action: .killProcess(target),
                bundleIdentifier: nil,
                processID: nil,
                scriptDataBase64: nil,
                scriptName: nil,
                callbackScheme: nil
            )

        default:
            return nil
        }
    }

    static func forApp(_ app: SupportedApp) -> StikDebugRequest {
        StikDebugRequest(
            action: .enableJIT,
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
