import Foundation
import Testing
@testable import DigUpKit

@Suite struct VerifyPartialSyncTests {
    // Both databases see exactly the same filesystem, including inodes and mtimes.
    private final class Pair {
        let fixture: IncrementalSyncTests
        let roots: [URL]
        let partial: Indexer
        let full: Indexer

        init(_ fixture: IncrementalSyncTests, _ names: [String]) throws {
            self.fixture = fixture
            roots = names.map { fixture.base.appendingPathComponent($0, isDirectory: true) }
            partial = try fixture.indexer(IndexStore(directory: fixture.base.appendingPathComponent("partial")))
            full = try fixture.indexer(IndexStore(directory: fixture.base.appendingPathComponent("full")))
            _ = try partial.sync(roots)
            _ = try full.sync(roots)
        }

        deinit { partial.finish(); full.finish() }

        func rows(_ indexer: Indexer) throws -> [FileRecord] {
            try indexer.store.files(under: roots.map(\.path)).sorted { $0.path < $1.path }
        }

        @discardableResult
        func compare(_ events: [URL]) throws -> Indexer.SyncSummary {
            let result = try partial.sync(roots, changedPaths: events.map(\.path))
            let reference = try full.sync(roots)
            // Unchanged counts and local SQLite IDs depend on traversal scope and order.
            #expect(result.added == reference.added)
            #expect(result.changed == reference.changed)
            #expect(result.moved == reference.moved)
            #expect(result.removed == reference.removed)
            let a = try rows(partial), b = try rows(full)
            #expect(a.map(\.path) == b.map(\.path))
            for (x, y) in zip(a, b) {
                #expect(x.kind == y.kind && x.size == y.size && x.mtime == y.mtime)
                #expect(x.device == y.device && x.inode == y.inode)
                #expect(x.state == y.state && x.detail == y.detail)
            }
            return result
        }
    }

    @Test func crossRootMoveAndDeletedSubtreeInOneBatch() throws {
        let f = IncrementalSyncTests()
        let old = try f.write("A/out/中文.txt")
        let gone = try f.write("A/old/deep/deleted.txt")
        try f.write("A/old/another.txt")
        let survivor = try f.write("A/older/keep.txt")
        let edited = try f.write("B/in/edited.txt")
        let pair = try Pair(f, ["A", "B"])
        let initial = try pair.rows(pair.partial)
        let id = try #require(initial.first { $0.path == old.path }?.id)
        let destination = f.base.appendingPathComponent("B/in/renamed.txt")
        try FileManager.default.moveItem(at: old, to: destination)
        try FileManager.default.removeItem(at: f.base.appendingPathComponent("A/old"))
        try Data("longer replacement".utf8).write(to: edited, options: .atomic)
        let result = try pair.compare([destination, old, gone, gone.deletingLastPathComponent(),
                                       edited, destination, f.base.appendingPathComponent("B/in")])
        #expect(result.moved == 1 && result.removed == 2 && result.changed == 1)
        let after = try pair.rows(pair.partial)
        #expect(after.first { $0.path == destination.path }?.id == id)
        #expect(after.contains { $0.path == survivor.path })
        let stale = try pair.compare([old, gone, f.base.appendingPathComponent("A-other/missing.txt")])
        #expect(stale.removed == 0 && stale.moved == 0)
    }

    @Test func projectMarkerChangesVisibilityOfExistingDescendants() throws {
        let f = IncrementalSyncTests()
        let note = try f.write("root/work/docs/note.txt")
        try f.write("root/elsewhere/keep.txt")
        let pair = try Pair(f, ["root"])
        let marker = try f.write("root/work/package.json", "{}")
        let hidden = try pair.compare([marker])
        #expect(hidden.removed == 1)
        try f.write("root/work/docs/note.txt", "new contents while hidden")
        try pair.compare([note])
        try FileManager.default.removeItem(at: marker)
        let restored = try pair.compare([marker])
        #expect(restored.added == 1)
        #expect(try pair.rows(pair.partial).contains { $0.path == note.path })
    }

    @Test func crossingDatasetThresholdInBothDirections() throws {
        let f = IncrementalSyncTests()
        for i in 0..<299 { try f.write(String(format: "root/photos/frame_%06d.jpg", i)) }
        let note = try f.write("root/photos/keep.txt")
        let pair = try Pair(f, ["root"])
        let last = try f.write("root/photos/frame_000299.jpg")
        let hidden = try pair.compare([last])
        #expect(hidden.removed == 299)
        #expect(try pair.rows(pair.partial).map(\.path) == [note.path])
        try FileManager.default.removeItem(at: last)
        let restored = try pair.compare([last])
        #expect(restored.added == 299)
    }
}
