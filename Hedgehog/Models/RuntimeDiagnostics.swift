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
    private let maximumEntries = 500

    func record(_ message: String, level: DiagnosticLevel = .info, category: String = "Runtime") {
        entries.append(DiagnosticEntry(date: Date(), level: level, category: category, message: message))
        if entries.count > maximumEntries {
            entries.removeFirst(entries.count - maximumEntries)
        }
    }

    func clear() {
        entries.removeAll(keepingCapacity: true)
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
