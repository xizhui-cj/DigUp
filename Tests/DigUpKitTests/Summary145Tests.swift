import Foundation
import Testing
@testable import DigUpKit

@Suite(.serialized) struct Summary145Tests {
    typealias Counts = IndexStore.FileSummary

    private func withStore(_ body: (IndexStore) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Summary145-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(IndexStore(directory: folder))
    }

    // Pre-145 Engine loop, including path lookup, row materialization and ID deduplication.
    private func previous(_ store: IndexStore, _ root: String) throws -> Counts {
        var summary = Counts()
        for file in try store.files(under: [root]) {
            summary.files += 1
            summary.kinds[file.kind, default: 0] += 1
            switch file.state {
            case "done": summary.indexed += 1
            case "partial":
                summary.indexed += 1
                summary.unfinished += 1
            case "pending": summary.pending += 1
            case "failed": summary.failed += 1
            default:
                summary.skipped += 1
                summary.skippedReasons[file.detail ?? "not read", default: 0] += 1
            }
        }
        return summary
    }

    private func compare(_ a: Counts, _ b: Counts) {
        #expect(a.files == b.files)
        #expect(a.indexed == b.indexed)
        #expect(a.unfinished == b.unfinished)
        #expect(a.failed == b.failed)
        #expect(a.pending == b.pending)
        #expect(a.skipped == b.skipped)
        #expect(a.kinds == b.kinds)
        #expect(a.skippedReasons == b.skippedReasons)
    }

    @Test func differential() throws {
        try withStore { store in
            let root = FolderSelection.realPath(store.directory.path) + "/资料 %_'"
            func add(_ path: String, _ kind: String, _ state: String, _ detail: String? = nil) throws {
                try store.db.run("""
                    INSERT INTO files(path, kind, size, mtime, inode, device, state, detail)
                    VALUES (?, ?, 12, 1, 1, 1, ?, ?)
                    """, [.text(path), .text(kind), .text(state), .optional(detail)])
            }
            try add(root, "pdf", "done")
            try add(root + "-copy/a", "pdf", "done")
            try add(root + "/a", "image", "done")
            try add(root + "/b", "pdf", "partial", "3/10")
            try add(root + "/c", "audio", "pending")
            try add(root + "/d", "video", "failed", "error")
            try add(root + "/e", "unknown", "unexpected")
            try add(root + "/f", "screenshot", "skipped", "")
            try add(root + "/sub/g", "doc", "skipped", "无文本")
            try add(root + "/sub/h", "doc", "skipped", "无文本")
            try add(root + "/sub/i", "code", "skipped", "无文本")
            store.scope = []
            for path in [root, root + "/sub", root + "/missing"] {
                let old = try previous(store, path)
                let current = try store.fileSummary(under: path)
                compare(old, current)
                let expected = try store.files(under: [path]).filter {
                    !["done", "partial", "pending"].contains($0.state)
                }
                let actual = try store.omissionRecords(under: path)
                #expect(actual.map(\.path).sorted() == expected.map(\.path).sorted())
            }
            let result = try store.fileSummary(under: root)
            #expect(result.files == 9)
            #expect(result.indexed == 2)
            #expect(result.unfinished == 1)
            #expect(result.kinds[.doc] == 3)
            #expect(result.skippedReasons == ["not read": 1, "": 1, "无文本": 3])

            // The old containment filter drops a slash-terminated root as its own child.
            for path in [root + "/", "/"] {
                let old = try previous(store, path)
                let current = try store.fileSummary(under: path)
                #expect(old.files == 0)
                #expect(current.files == (path == "/" ? 11 : 9))
            }
            #if !os(Windows)
            let alias = store.directory.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: store.directory)
            try add(alias.path + "/x", "pdf", "partial")
            let old = try previous(store, alias.path)
            let current = try store.fileSummary(under: alias.path)
            compare(old, current)
            #expect(current.files == 12)
            #endif
        }
    }

    // swift test -c release --filter Summary145Tests with DIGUP_BENCH_145=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIGUP_BENCH_145"] == "1"))
    func benchmark() throws {
        #if DEBUG
        Issue.record("Run DIGUP_BENCH_145=1 swift test -c release --filter Summary145Tests")
        #else
        for count in [1_000, 20_000, 100_000] {
            try withStore { store in
                let root = store.directory.path
                try store.db.run("""
                    WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < ?)
                    INSERT INTO files(path, kind, size, mtime, inode, device, state, detail)
                    SELECT ? || printf('/projects/%03d/lectures/document-%06d', n%127, n),
                        CASE n%7 WHEN 0 THEN 'image' WHEN 1 THEN 'audio' WHEN 2 THEN 'video'
                            WHEN 3 THEN 'pdf' WHEN 4 THEN 'code' WHEN 5 THEN 'doc' ELSE 'screenshot' END,
                        1024, 1, n, 1,
                        CASE n%20 WHEN 0 THEN 'pending' WHEN 1 THEN 'partial' WHEN 2 THEN 'skipped'
                            WHEN 3 THEN 'failed' ELSE 'done' END,
                        CASE n%20 WHEN 1 THEN printf('%d/100', n%97) WHEN 2 THEN 'no text'
                            WHEN 3 THEN 'error' END
                    FROM seq
                    """, [.int(Int64(count)), .text(root)])
                try store.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
                let reference = try previous(store, root)
                #expect(reference.files == count)
                compare(reference, try store.fileSummary(under: root))
                var before = [Double](), after = [Double]()
                for pair in 0..<8 {
                    for baseline in [pair.isMultiple(of: 2), !pair.isMultiple(of: 2)] {
                        let start = DispatchTime.now().uptimeNanoseconds
                        let result = try baseline ? previous(store, root) : store.fileSummary(under: root)
                        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                        compare(reference, result)
                        if baseline { before.append(ms) } else { after.append(ms) }
                    }
                }
                func median(_ values: [Double]) -> Double {
                    let s = values.sorted()
                    return (s[3] + s[4]) / 2
                }
                let ratios = zip(before, after).map { $0.0 / $0.1 }
                print("SUMMARY145 n=\(count) old_ms=\(before) sql_ms=\(after) old_median_ms=\(median(before)) sql_median_ms=\(median(after)) paired_median_speedup=\(median(ratios))")
            }
        }
        #endif
    }
}
