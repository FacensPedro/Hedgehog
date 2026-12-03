import Foundation
import UniformTypeIdentifiers
@_implementationOnly import idevice

enum PairingFileStore {
    static let fileName = "pairingFile.plist"

    static let supportedContentTypes: [UTType] = [
        UTType(filenameExtension: "mobiledevicepairing", conformingTo: .data)!,
        UTType(filenameExtension: "mobiledevicepair", conformingTo: .data)!,
        .propertyList
    ]

    static var url: URL {
        supportDirectory.appendingPathComponent(fileName)
    }

    static var exists: Bool {
        FileManager.default.isReadableFile(atPath: url.path)
    }

    @discardableResult
    static func validatedURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(
            at: supportDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        let candidates = [
            documentsURL,
            legacyDocumentsURL,
            legacySupportURL,
            url
        ]

        let source = candidates.first(where: { isValidPairingFile(at: $0) })
        guard let source else {
            throw PairingStoreError.invalidPairingFile
        }

        if source.standardizedFileURL != url.standardizedFileURL {
            try replaceItem(at: url, with: source, fileManager: fileManager)
        }

        try protectPairingFile(at: url, fileManager: fileManager)

        if source.standardizedFileURL != documentsURL.standardizedFileURL {
            try replaceItem(at: documentsURL, with: url, fileManager: fileManager)
        }
        try protectPairingFile(at: documentsURL, fileManager: fileManager)
        removeLegacyCopies(fileManager: fileManager)
        return url
    }

    static func importFromPicker(
        _ sourceURL: URL,
        fileManager: FileManager = .default
    ) throws {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        guard fileManager.isReadableFile(atPath: sourceURL.path) else {
            throw CocoaError(.fileReadNoPermission)
        }
        guard isValidPairingFile(at: sourceURL) else {
            throw PairingStoreError.invalidPairingFile
        }

        try replace(with: sourceURL, fileManager: fileManager)
    }

    static func replace(
        with sourceURL: URL,
        fileManager: FileManager = .default
    ) throws {
        guard isValidPairingFile(at: sourceURL) else {
            throw PairingStoreError.invalidPairingFile
        }

        try fileManager.createDirectory(
            at: supportDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        if sourceURL.standardizedFileURL != url.standardizedFileURL {
            try replaceItem(at: url, with: sourceURL, fileManager: fileManager)
        }
        try protectPairingFile(at: url, fileManager: fileManager)

        if sourceURL.standardizedFileURL != documentsURL.standardizedFileURL {
            try replaceItem(at: documentsURL, with: url, fileManager: fileManager)
        } else {
            try replaceItem(at: url, with: sourceURL, fileManager: fileManager)
        }
        try protectPairingFile(at: documentsURL, fileManager: fileManager)
        removeLegacyCopies(fileManager: fileManager)
    }

    static func save(_ pairingFile: OpaquePointer) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: supportDirectory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        let temporaryURL = supportDirectory.appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? fileManager.removeItem(at: temporaryURL) }

        try checkFFI(
            temporaryURL.path.withCString { rp_pairing_file_write(pairingFile, $0) },
            fallback: "Could not write the pairing file."
        )

        guard isValidPairingFile(at: temporaryURL) else {
            throw PairingStoreError.invalidPairingFile
        }

        try protectPairingFile(at: temporaryURL, fileManager: fileManager)
        try replaceItem(at: url, with: temporaryURL, fileManager: fileManager)
        try protectPairingFile(at: url, fileManager: fileManager)
        try replaceItem(at: documentsURL, with: url, fileManager: fileManager)
        try protectPairingFile(at: documentsURL, fileManager: fileManager)
        removeLegacyCopies(fileManager: fileManager)
    }

    static func saveExport(
        _ pairingFile: OpaquePointer,
        deviceName: String,
        deviceUDID: String?
    ) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hedgehog-Pairing-Exports", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        let safeName = sanitize(deviceUDID ?? deviceName)
        let exportURL = directory.appendingPathComponent("\(safeName)-\(UUID().uuidString.prefix(8)).mobiledevicepairing")

        do {
            try checkFFI(
                exportURL.path.withCString { rp_pairing_file_write(pairingFile, $0) },
                fallback: "Could not create the pairing export."
            )
        } catch {
            try? FileManager.default.removeItem(at: exportURL)
            throw error
        }

        guard isValidPairingFile(at: exportURL) else {
            try? FileManager.default.removeItem(at: exportURL)
            throw PairingStoreError.invalidPairingFile
        }
        try protectPairingFile(at: exportURL, fileManager: .default)
        return exportURL
    }

    static func remove(fileManager: FileManager = .default) throws {
        for candidate in [url, documentsURL, legacyDocumentsURL, legacySupportURL] {
            if fileManager.fileExists(atPath: candidate.path) {
                try fileManager.removeItem(at: candidate)
            }
        }
    }

    private static func isValidPairingFile(at fileURL: URL) -> Bool {
        guard FileManager.default.isReadableFile(atPath: fileURL.path) else { return false }
        var pairingFile: OpaquePointer?
        let error = fileURL.path.withCString { rp_pairing_file_read($0, &pairingFile) }
        if let error {
            idevice_error_free(error)
            rp_pairing_file_free(pairingFile)
            return false
        }
        guard let pairingFile else { return false }
        rp_pairing_file_free(pairingFile)
        return true
    }

    private static func replaceItem(
        at destination: URL,
        with source: URL,
        fileManager: FileManager
    ) throws {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }

        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? fileManager.removeItem(at: temporary) }

        try fileManager.copyItem(at: source, to: temporary)
        try protectPairingFile(at: temporary, fileManager: fileManager)

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: destination)
        }
    }

    private static func protectPairingFile(
        at fileURL: URL,
        fileManager: FileManager
    ) throws {
        try fileManager.setAttributes(
            [
                .posixPermissions: 0o600,
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ],
            ofItemAtPath: fileURL.path
        )
    }

    private static func removeLegacyCopies(fileManager: FileManager) {
        for legacyURL in [legacyDocumentsURL, legacySupportURL]
        where fileManager.fileExists(atPath: legacyURL.path) {
            try? fileManager.removeItem(at: legacyURL)
        }
    }

    private static func sanitize(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let result = String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return String(result.prefix(64)).isEmpty ? "device" : String(result.prefix(64))
    }

    private static var supportDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pairing", isDirectory: true)
    }

    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    private static var legacyDocumentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("rp_pairing_file.plist")
    }

    private static var legacySupportURL: URL {
        supportDirectory.appendingPathComponent("rp_pairing_file.plist")
    }

    private static func checkFFI(
        _ error: UnsafeMutablePointer<IdeviceFfiError>?,
        fallback: String
    ) throws {
        guard let error else { return }
        let detail = error.pointee.message.flatMap { String(validatingUTF8: $0) } ?? fallback
        idevice_error_free(error)
        throw PairingStoreError.ffi(detail.isEmpty ? fallback : detail)
    }
}

enum PairingStoreError: LocalizedError {
    case invalidPairingFile
    case ffi(String)

    var errorDescription: String? {
        switch self {
        case .invalidPairingFile:
            return "The pairing file is missing, unreadable, or invalid."
        case .ffi(let message):
            return message
        }
    }
}
