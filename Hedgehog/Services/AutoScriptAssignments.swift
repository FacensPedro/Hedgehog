import Foundation

private struct AutoScriptAssignment {
    let appNames: Set<String>
    let scriptName: String
}

enum AutoScriptAssignments {
    private static let assignments: [AutoScriptAssignment] = [
        AutoScriptAssignment(
            appNames: [
                "Amethyst",
                "MeloNX",
                "XeniOS",
                "MeloCafé",
                "Manic EMU",
                "DukeX",
                "TachyonU",
                "touchHLE",
                "HyperHLE",
                "Applesauce",
                "RPCS3",
                "AetherPS4",
                "Husk"
            ],
            scriptName: "universal.js"
        ),
        AutoScriptAssignment(
            appNames: ["Geode"],
            scriptName: "Geode.js"
        ),
        AutoScriptAssignment(
            appNames: [
                "UTM",
                "DolphiniOS",
                "Flycast",
                "ARMSX2 iOS"
            ],
            scriptName: "legacy.js"
        ),
        AutoScriptAssignment(
            appNames: ["maciOS"],
            scriptName: "maciOS.js"
        )
    ]

    static func scriptName(for appName: String) -> String? {
        let normalizedName = normalize(appName)
        return assignments.first { assignment in
            assignment.appNames.contains { normalize($0) == normalizedName }
        }?.scriptName
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
