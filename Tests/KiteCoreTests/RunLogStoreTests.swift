import Foundation
import Testing
@testable import KiteCore

@Suite("Run log store tests")
struct RunLogStoreTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KiteRunLogTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test @MainActor func appendsTrimsAndPersistsAcrossInstances() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = RunLogStore(directory: directory, capacity: 3)
        for index in 0..<5 {
            store.log("event \(index)", category: "test")
        }

        #expect(store.entries.map(\.message) == ["event 2", "event 3", "event 4"])

        let reloaded = RunLogStore(directory: directory, capacity: 3)
        #expect(reloaded.entries.map(\.message) == ["event 2", "event 3", "event 4"])
        #expect(reloaded.entries.allSatisfy { $0.category == "test" && $0.level == .info })
    }

    @Test @MainActor func clearEmptiesMemoryAndDisk() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = RunLogStore(directory: directory, capacity: 10)
        store.log("something happened", level: .warning, category: "test")
        store.clear()

        #expect(store.entries.isEmpty)
        #expect(store.exportText().isEmpty)
        #expect(RunLogStore(directory: directory, capacity: 10).entries.isEmpty)
    }

    @Test @MainActor func exportTextIsOneLinePerEntryOldestFirst() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = RunLogStore(directory: directory, capacity: 10)
        store.log("first", category: "app", date: Date(timeIntervalSince1970: 0))
        store.log("second", level: .error, category: "account",
                  date: Date(timeIntervalSince1970: 60))

        let lines = store.exportText().split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix("[info] app: first"))
        #expect(lines[1].hasSuffix("[error] account: second"))
    }

    @Test @MainActor func trimmedKeepsNewestEntries() {
        let entries = (0..<4).map { RunLogStore.Entry(message: "m\($0)") }
        #expect(RunLogStore.trimmed(entries, capacity: 2).map(\.message) == ["m2", "m3"])
        #expect(RunLogStore.trimmed(entries, capacity: 10).count == 4)
        #expect(RunLogStore.trimmed(entries, capacity: 0).isEmpty)
    }
}
