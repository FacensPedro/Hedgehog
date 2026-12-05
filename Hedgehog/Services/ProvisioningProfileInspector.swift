import Foundation
import Security

struct ProvisioningProfileInfo {
    let name: String
    let teamIdentifier: String
    let expirationDate: Date
    let applicationIdentifier: String
    let allowsDebugging: Bool

    var isExpired: Bool { expirationDate <= Date() }
    var daysUntilExpiration: Int {
        Calendar.current.dateComponents([.day], from: Date(), to: expirationDate).day ?? 0
    }

    static func loadEmbeddedProfile() throws -> ProvisioningProfileInfo? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
            return nil
        }
        let data = try Data(contentsOf: url)
        var decoder: CMSDecoderRef?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder else {
            throw ProvisioningProfileError.cannotDecode
        }
        let updateStatus = data.withUnsafeBytes { bytes in
            CMSDecoderUpdateMessage(decoder, bytes.bindMemory(to: UInt8.self).baseAddress, data.count)
        }
        guard updateStatus == errSecSuccess,
              CMSDecoderFinalizeMessage(decoder) == errSecSuccess else {
            throw ProvisioningProfileError.cannotDecode
        }
        var content: CFData?
        guard CMSDecoderCopyContent(decoder, &content) == errSecSuccess,
              let content else {
            throw ProvisioningProfileError.cannotReadContent
        }
        let plist = try PropertyListSerialization.propertyList(
            from: content as Data,
            format: nil
        )
        guard let dictionary = plist as? [String: Any],
              let name = dictionary["Name"] as? String,
              let expiration = dictionary["ExpirationDate"] as? Date,
              let teams = dictionary["TeamIdentifier"] as? [String],
              let team = teams.first,
              let entitlements = dictionary["Entitlements"] as? [String: Any],
              let applicationIdentifier = entitlements["application-identifier"] as? String else {
            throw ProvisioningProfileError.invalidProfile
        }
        let allowsDebugging = (entitlements["get-task-allow"] as? Bool)
            ?? (entitlements["get-task-allow"] as? NSNumber)?.boolValue
            ?? false
        return ProvisioningProfileInfo(
            name: name,
            teamIdentifier: team,
            expirationDate: expiration,
            applicationIdentifier: applicationIdentifier,
            allowsDebugging: allowsDebugging
        )
    }
}

private enum ProvisioningProfileError: LocalizedError {
    case cannotDecode
    case cannotReadContent
    case invalidProfile

    var errorDescription: String? {
        switch self {
        case .cannotDecode: return "The embedded provisioning profile could not be decoded."
        case .cannotReadContent: return "The provisioning profile payload could not be read."
        case .invalidProfile: return "The embedded provisioning profile is missing required fields."
        }
    }
}
