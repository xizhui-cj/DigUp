import Foundation
import Testing
@testable import DigUpKit

@Suite struct OmissionSnapshotTests {
    @Test func partialSyncKeepsBoundedSamplesAndDropsDeletedSubtrees() throws {
        let fixture = IncrementalSyncTests()
        let indexer = try fixture.indexer(IndexStore(directory: fixture.base.appendingPathComponent("db")))
        defer { indexer.finish() }
        let root = fixture.base.appendingPathComponent("root")
        for i in 0..<6 { try fixture.write("root/a/skip\(i).zzzunknown") }
        let b = try fixture.write("root/b/keep.zzzunknown")
        let a = root.appendingPathComponent("a")
        func bucket(_ paths: [String]?) throws -> OmissionBucket? {
            let report = try indexer.sync([root], changedPaths: paths).crawl
            return report.omissionGroups[root.path]?["other type"]?[".zzzunknown"]
        }
        let initial = try #require(try bucket(nil))
        #expect(initial.count == 7 && initial.paths.count == 3)
        #expect(try bucket([]) == initial)
        #expect(try bucket([b.path]) == initial)
        try FileManager.default.removeItem(at: a)
        let final = try #require(try bucket([a.path + "/skip0.zzzunknown"]))
        #expect(final.count == 1 && final.paths == [b.path])
        #expect(try bucket(nil) == final)
    }

    @Test func removingCacheTagClearsFolderOmission() throws {
        let fixture = IncrementalSyncTests()
        let indexer = try fixture.indexer(IndexStore(directory: fixture.base.appendingPathComponent("db")))
        defer { indexer.finish() }
        let root = fixture.base.appendingPathComponent("root")
        let tag = try fixture.write("root/sub/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
        try fixture.write("root/sub/note.txt")
        let initial = try indexer.sync([root])
        #expect(initial.crawl.leftOut[root.path]?["folders cache folder"] == 1)
        try FileManager.default.removeItem(at: tag)
        let delta = try indexer.sync([root], changedPaths: [tag.path])
        #expect(delta.added == 1)
        #expect(delta.crawl.leftOut.isEmpty && delta.crawl.omissionGroups.isEmpty)
    }

    @Test func nestedSelectionCountsOmissionOnlyOnce() throws {
        let fixture = IncrementalSyncTests()
        let indexer = try fixture.indexer(IndexStore(directory: fixture.base.appendingPathComponent("db")))
        defer { indexer.finish() }
        let root = fixture.base.appendingPathComponent("root")
        let file = try fixture.write("root/sub/skip.zzzunknown")
        let sub = file.deletingLastPathComponent()
        let initial = try indexer.sync([root, sub])
        let delta = try indexer.sync([root, sub], changedPaths: [file.path])
        #expect(initial.crawl.leftOut == [sub.path: ["other type": 1]])
        #expect(delta.crawl.omissionGroups == initial.crawl.omissionGroups)
    }
}
