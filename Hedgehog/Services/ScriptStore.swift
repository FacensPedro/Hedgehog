import Foundation

enum ScriptStore {
    static let maximumScriptBytes = 1_048_576
    static let bundledScriptNames = ["universal.js", "legacy.js", "Geode.js", "maciOS.js"]

    static var directoryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scripts", isDirectory: true)
    }

    static func importScript(from sourceURL: URL) throws -> URL {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        guard sourceURL.pathExtension.caseInsensitiveCompare("js") == .orderedSame else {
            throw ScriptStoreError.invalidExtension
        }

        let values = try sourceURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumScriptBytes else {
            throw ScriptStoreError.invalidSize
        }

        let data = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        guard data.count <= maximumScriptBytes,
              let source = String(data: data, encoding: .utf8),
              !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ScriptStoreError.invalidContent
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        let name = sanitizeFilename(sourceURL.lastPathComponent)
        let destination = directoryURL.appendingPathComponent(name)
        try data.write(to: destination, options: .atomic)
        try fileManager.setAttributes(
            [
                .posixPermissions: 0o600,
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ],
            ofItemAtPath: destination.path
        )
        return destination
    }

    static func resolve(
        scriptName: String?,
        scriptDataBase64: String?
    ) throws -> StikJIT.Script {
        if let encoded = scriptDataBase64 {
            guard !encoded.isEmpty,
                  encoded.utf8.count <= maximumScriptBytes * 2 else {
                throw ScriptStoreError.invalidEncodedScript
            }
            return .customBase64(encoded)
        }

        let requestedName = scriptName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch requestedName.lowercased() {
        case "", "universal", "universal.js":
            return .universal
        case "legacy", "legacy.js":
            return .legacy
        case "geode", "geode.js":
            return try bundledScript(named: "Geode")
        case "macios", "macios.js":
            return try bundledScript(named: "maciOS")
        default:
            break
        }

        guard requestedName == URL(fileURLWithPath: requestedName).lastPathComponent,
              URL(fileURLWithPath: requestedName).pathExtension.caseInsensitiveCompare("js") == .orderedSame else {
            throw ScriptStoreError.invalidName
        }

        let scriptURL = directoryURL.appendingPathComponent(requestedName)
        let values = try scriptURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumScriptBytes,
              FileManager.default.isReadableFile(atPath: scriptURL.path) else {
            throw ScriptStoreError.notFound(requestedName)
        }

        return .custom(scriptURL)
    }

    private static func bundledScript(named name: String) throws -> StikJIT.Script {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
            throw ScriptStoreError.notFound("\(name).js")
        }
        return .custom(url)
    }

    static func scriptNames() -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return items
            .filter { $0.pathExtension.caseInsensitiveCompare("js") == .orderedSame }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func removeScript(named name: String) throws {
        guard name == URL(fileURLWithPath: name).lastPathComponent,
              URL(fileURLWithPath: name).pathExtension.caseInsensitiveCompare("js") == .orderedSame else {
            throw ScriptStoreError.invalidName
        }
        let url = directoryURL.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let base = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = String(base.unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        }).trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        let finalName = String((sanitized.isEmpty ? "script" : sanitized).prefix(80))
        return finalName + ".js"
    }
}

enum ScriptStoreError: LocalizedError {
    case invalidExtension
    case invalidSize
    case invalidContent
    case invalidEncodedScript
    case invalidName
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidExtension:
            return "Only JavaScript (.js) files can be imported."
        case .invalidSize:
            return "The script must be a regular file smaller than 1 MB."
        case .invalidContent:
            return "The script is empty or is not valid UTF-8 text."
        case .invalidEncodedScript:
            return "The supplied StikDebug script data is invalid or exceeds the 1 MB limit."
        case .invalidName:
            return "The requested script name is invalid."
        case .notFound(let name):
            return "The script '\(name)' is not installed. Import it under Documents/Scripts first."
        }
    }
}
