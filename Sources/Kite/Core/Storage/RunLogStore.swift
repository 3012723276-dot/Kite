import Combine
import Foundation

/// Lightweight in-app run log: a bounded ring buffer persisted as JSON under
/// Application Support, so the iOS 运行日志 page can show, copy and clear
/// recent diagnostic events across launches. Deliberately independent of
/// account scope — entries must never contain credentials or cookies.
@MainActor
final class RunLogStore: ObservableObject {
    static let shared = RunLogStore()

    enum Level: String, Codable, CaseIterable {
        case info
        case warning
        case error

        var displayName: String {
            switch self {
            case .info: return String(localized: "信息")
            case .warning: return String(localized: "警告")
            case .error: return String(localized: "错误")
            }
        }
    }

    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let date: Date
        let level: Level
        let category: String
        let message: String

        init(id: UUID = UUID(), date: Date = Date(), level: Level = .info,
             category: String = "app", message: String) {
            self.id = id
            self.date = date
            self.level = level
            self.category = category
            self.message = message
        }

        /// One-line export form, e.g. `2026-12-24T08:16:26Z [info] app: …`.
        var exportLine: String {
            "\(ISO8601DateFormatter().string(from: date)) [\(level.rawValue)] \(category): \(message)"
        }
    }

    nonisolated static let defaultCapacity = 500

    @Published private(set) var entries: [Entry] = []

    private let capacity: Int
    private let fileURL: URL

    /// - Parameters:
    ///   - directory: storage directory; defaults to `KitePaths.applicationSupport`.
    ///     Tests inject a temporary directory.
    ///   - capacity: maximum retained entries; oldest are dropped first.
    init(directory: URL? = nil, capacity: Int = RunLogStore.defaultCapacity) {
        self.capacity = max(1, capacity)
        self.fileURL = (directory ?? KitePaths.applicationSupport)
            .appendingPathComponent("run-log.json")
        self.entries = Self.trimmed(Self.load(from: fileURL), capacity: self.capacity)
    }

    func log(_ message: String, level: Level = .info, category: String = "app",
             date: Date = Date()) {
        entries.append(Entry(date: date, level: level, category: category, message: message))
        entries = Self.trimmed(entries, capacity: capacity)
        persist()
    }

    func clear() {
        entries = []
        persist()
    }

    /// Plain-text export, oldest first, one entry per line.
    func exportText() -> String {
        entries.map(\.exportLine).joined(separator: "\n")
    }

    /// Keeps only the newest `capacity` entries.
    nonisolated static func trimmed(_ entries: [Entry], capacity: Int) -> [Entry] {
        guard capacity > 0 else { return [] }
        guard entries.count > capacity else { return entries }
        return Array(entries.suffix(capacity))
    }

    private static func load(from fileURL: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Logging must never break the app; a failed write just means
            // this session's entries stay in memory only.
        }
    }
}
