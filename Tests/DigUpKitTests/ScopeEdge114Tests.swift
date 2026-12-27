import Foundation
import Testing
@testable import DigUpKit

@Suite final class ScopeEdge114Tests {
    let base: URL
    let root: URL
    let store: IndexStore
    let indexer: Indexer

    init() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        base = URL(fileURLWithPath: FolderSelection.realPath(temporary.path), isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = try IndexStore(directory: base.appendingPathComponent("index"))
        indexer = try Indexer(store: store, options: IndexOptions(),
                              makeEmbedder: { throw WorkerError.notFound("sync doesn't need a model") })
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func indexedPaths() throws -> [String] {
        try store.files(under: [root.path]).map(\.path).sorted()
    }

    #if os(macOS)
    @Test func editingFileInsideFinderHiddenFolderRespectsHiddenFlag() throws {
        var folder = root.appendingPathComponent("Private", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = folder.appendingPathComponent("note.txt")
        try Data("private".utf8).write(to: note)
        var attributes = URLResourceValues()
        attributes.isHidden = true
        try folder.setResourceValues(attributes)
        let hidden = try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isHiddenKey]).isHidden
        try #require(hidden == true)
        _ = try indexer.sync([root])
        try #require(try indexedPaths().isEmpty)

        try Data("edited private note".utf8).write(to: note)
        _ = try indexer.sync([root], changedPaths: [note.path])
        let partial = try indexedPaths()
        _ = try indexer.sync([root])
        let full = try indexedPaths()
        #expect(full.isEmpty)
        #expect(partial == full)
    }
    #endif

    @Test func creatingXcodeProjectReclassifiesSiblingDocuments() throws {
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let note = docs.appendingPathComponent("note.txt")
        try Data("notes".utf8).write(to: note)
        _ = try indexer.sync([root])
        try #require(try indexedPaths() == [note.path])

        let project = docs.appendingPathComponent("App.xcodeproj", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        _ = try indexer.sync([root], changedPaths: [project.path])
        let partial = try indexedPaths()
        _ = try indexer.sync([root])
        let full = try indexedPaths()
        #expect(full.isEmpty)
        #expect(partial == full)
    }
}
