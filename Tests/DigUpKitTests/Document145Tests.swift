import Foundation
import Testing
@testable import DigUpKit

@Suite final class Document145Tests {
    private let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("DigUpDocuments-\(UUID().uuidString)", isDirectory: true)
    private var files: URL { folder.appendingPathComponent("files", isDirectory: true) }

    init() throws {
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func resize(_ url: URL, to bytes: Int64) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(bytes))
    }

    @Test func crawlIncludesExactly64MiBAndExemptsPDFs() throws {
        let limit: Int64 = 64 << 20
        let options = IndexOptions()
        #expect(options.maxDocumentBytes == limit)
        // Sparse files exercise the real metadata lookup without loading their contents.
        for (name, size) in [("below.txt", limit - 1), ("at.txt", limit),
                             ("above.txt", limit + 1), ("above.pdf", limit + 1)] {
            let url = files.appendingPathComponent(name)
            try Data().write(to: url)
            try resize(url, to: size)
        }
        let report = Crawler.crawl([files], options: options)
        let kinds = Dictionary(uniqueKeysWithValues: report.candidates.map {
            (URL(fileURLWithPath: $0.path).lastPathComponent, $0.kind)
        })
        #expect(kinds == ["below.txt": .doc, "at.txt": .doc, "above.pdf": .pdf])
        #expect(report.skipped["document over 64 MB"] == 1)
    }

    @Test func extractionRechecksSizeAfterSync() throws {
        var options = IndexOptions()
        options.maxDocumentBytes = 1 << 20
        let url = files.appendingPathComponent("growing.txt")
        try Data("Initially readable text".utf8).write(to: url)
        let store = try IndexStore(directory: folder.appendingPathComponent("index"))
        let embedder = FakeEmbedder()
        let indexer = try Indexer(store: store, options: options, makeEmbedder: { embedder })
        #expect(try indexer.sync([files]).added == 1)
        try resize(url, to: options.maxDocumentBytes + 1)
        #expect(try indexer.run() == ["skipped": 1])
        let records = try store.files(under: [files.path])
        #expect(records.map(\.detail) == ["document over 1 MB"])
        #expect(embedder.texts == 0)
    }

    @Test func backfillKeepsEachDocumentsChunksInOrder() throws {
        var options = IndexOptions()
        options.docStep = 2
        let store = try IndexStore(directory: folder.appendingPathComponent("index"))
        let indexer = try Indexer(store: store, options: options, makeEmbedder: { FakeEmbedder() })
        var expected: [String: [String]] = [:]
        for name in ["orchid", "violet"] {
            let url = files.appendingPathComponent("\(name).txt")
            let text = (1...400).map { "\(name) field observations for specimen number \($0)." }
                .joined(separator: "\n")
            try Data(text.utf8).write(to: url)
            let chunks = DocExtractor.chunks(text, limit: options.maxChunks)
            try #require(chunks.count > 2 * options.docStep)
            expected[url.lastPathComponent] = chunks
        }
        #expect(try indexer.sync([files]).added == 2)
        #expect(try indexer.run() == ["partial": 2])
        #expect(try indexer.finishLongFiles() == ["done": 2])
        let records = try store.files(under: [files.path])
        try #require(records.count == expected.count)
        for record in records {
            let chunks = try #require(expected[URL(fileURLWithPath: record.path).lastPathComponent])
            var stored: [String] = []
            try store.db.query("""
                SELECT coalesce(fts.original, fts.body) FROM fts JOIN segments s ON s.id = fts.rowid
                WHERE s.file = ? AND s.kind = 'chunk' ORDER BY s.loc
                """, [.int(record.id)]) { stored.append($0.text(0) ?? "") }
            #expect(stored == chunks)
        }
    }
}
