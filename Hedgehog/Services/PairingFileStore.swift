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
        directoryURL.appendingPathComponent(fileName)
    }

    static var exists: Bool {
        FileManager.default.isReadableFile(atPath: url.path)
    }

    static func importFromPicker(_ sourceURL: URL) throws {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        guard FileManager.default.isReadableFile(atPath: sourceURL.path) else {
            throw CocoaError(.fileReadNoPermission)
        }

        var pairingFile: OpaquePointer?
        try checkFFI(sourceURL.path.withCString {
            rp_pairing_file_read($0, &pairingFile)
        }, fallback: "The selected file is not a valid iDevice pairing file.")

        guard let pairingFile else {
            throw PairingStoreError.invalidPairingFile
        }
        defer { rp_pairing_file_free(pairingFile) }

        try save(pairingFile)
    }

    static func save(_ pairingFile: OpaquePointer) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )

        let temporaryURL = directoryURL.appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? fileManager.removeItem(at: temporaryURL) }

        try checkFFI(temporaryURL.path.withCString {
            rp_pairing_file_write(pairingFile, $0)
        }, fallback: "Could not write the pairing file.")

        try fileManager.setAttributes(
            [.posixPermissions: 0o600,
             .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: temporaryURL.path
        )

        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: temporaryURL)
        } else {
            try fileManager.moveItem(at: temporaryURL, to: url)
        }

        try fileManager.setAttributes(
            [.posixPermissions: 0o600,
             .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    static func remove() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private static var directoryURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pairing", isDirectory: true)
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
            return "The selected file is not a valid iDevice pairing file."
        case .ffi(let message):
            return message
        }
    }
}
