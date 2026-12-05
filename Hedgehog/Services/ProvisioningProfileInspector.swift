import Foundation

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
        let xmlStart = Data("<?xml".utf8)
        let plistEnd = Data("</plist>".utf8)

        guard let startRange = data.range(of: xmlStart),
              let endRange = data.range(of: plistEnd, in: startRange.lowerBound..<data.endIndex),
              endRange.upperBound > startRange.lowerBound else {
            throw ProvisioningProfileError.cannotReadContent
        }

        let plistData = data.subdata(in: startRange.lowerBound..<endRange.upperBound)
        let plist = try PropertyListSerialization.propertyList(
            from: plistData,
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
    case cannotReadContent
    case invalidProfile

    var errorDescription: String? {
        switch self {
        case .cannotReadContent:
            return "The embedded provisioning profile payload could not be extracted."
        case .invalidProfile:
            return "The embedded provisioning profile is missing required fields."
        }
    }
}
