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
            guard compatibleBundleID.map(isValidBundleIdentifier) == true || pidValue != nil else {
                return nil
            }

            let scriptData = normalizeBase64URL(value(["script-data", "scriptData", "script_data"]))
            if value(["script-data", "scriptData", "script_data"]) != nil && scriptData == nil {
                return nil
            }

            let callback = value(["callback", "scheme"])
            guard callback == nil || callback.map(isValidCallbackScheme) == true else {
                return nil
            }

            return StikDebugRequest(
                action: .enableJIT,
                bundleIdentifier: compatibleBundleID,
                processID: pidValue,
                scriptDataBase64: scriptData,
                scriptName: value(["script-name", "scriptName", "script_name"]),
                callbackScheme: callback
            )

        case "launch-app":
            guard let bundleID, isValidBundleIdentifier(bundleID) else { return nil }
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
            } else if let name = value(["name", "process-name", "processName", "process_name"]),
                      isValidProcessName(name) {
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
            callbackScheme: isValidCallbackScheme(app.callbackScheme) ? app.callbackScheme : nil
        )
    }

    func returning(to scheme: String) -> StikDebugRequest {
        StikDebugRequest(
            action: action,
            bundleIdentifier: bundleIdentifier,
            processID: processID,
            scriptDataBase64: scriptDataBase64,
            scriptName: scriptName,
            callbackScheme: scheme
        )
    }

    static func isValidCallbackScheme(_ value: String) -> Bool {
        guard value.count <= 64,
              let first = value.first,
              first.isASCII,
              first.isLetter else { return false }

        return value.unicodeScalars.dropFirst().allSatisfy { scalar in
            CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+.-")
                .contains(scalar)
        }
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 255 else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return parts.count >= 2 && parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy(allowed.contains)
        }
    }

    private static func isValidProcessName(_ value: String) -> Bool {
        !value.isEmpty &&
        value == (value as NSString).lastPathComponent &&
        !value.contains("\\")
    }

    private static func normalizeBase64URL(_ value: String?) -> String? {
        guard let value, value.utf8.count <= ScriptStore.maximumScriptBytes * 2 else { return nil }
        var base64 = value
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
