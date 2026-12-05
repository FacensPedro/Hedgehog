import Combine
import Foundation

enum DiagnosticLevel: String, CaseIterable, Identifiable {
    case info = "INFO"
    case success = "SUCCESS"
    case warning = "WARNING"
    case error = "ERROR"

    var id: String { rawValue }
}

struct DiagnosticEntry: Identifiable {
    let id = UUID()
    let date: Date
    let level: DiagnosticLevel
    let category: String
    let message: String

    var formatted: String {
        let formatter = ISO8601DateFormatter()
        return "[\(formatter.string(from: date))] [\(level.rawValue)] [\(category)] \(message)"
    }
}

@MainActor
final class DiagnosticsCenter: ObservableObject {
    static let shared = DiagnosticsCenter()

    @Published private(set) var entries: [DiagnosticEntry] = []
    private let maximumEntries = 300
    private let maximumMessageLength = 2_048
    private let trimBatchSize = 32

    func record(_ message: String, level: DiagnosticLevel = .info, category: String = "Runtime") {
        let boundedMessage: String
        if message.count > maximumMessageLength {
            boundedMessage = String(message.prefix(maximumMessageLength)) + "…"
        } else {
            boundedMessage = message
        }

        entries.append(
            DiagnosticEntry(
                date: Date(),
                level: level,
                category: String(category.prefix(64)),
                message: boundedMessage
            )
        )

        if entries.count > maximumEntries {
            let overflow = max(trimBatchSize, entries.count - maximumEntries)
            entries.removeFirst(min(overflow, entries.count))
        }
    }

    func clear() {
        entries.removeAll(keepingCapacity: false)
    }

    var exportText: String {
        entries.map(\.formatted).joined(separator: "\n")
    }
}

struct DeviceProcessInfo: Identifiable, Hashable {
    let pid: Int32
    let executablePath: String

    var id: Int32 { pid }
    var name: String { (executablePath as NSString).lastPathComponent }
}