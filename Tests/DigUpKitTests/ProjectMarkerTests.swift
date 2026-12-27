import Foundation
import Testing
@testable import DigUpKit

extension ScopeEdge114Tests {
    @Test(arguments: ["App.xcodeproj", "App.xcworkspace", ".git"])
    func markerDirectoryChangesOnlyReconcileItsParent(_ name: String) throws {
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        let marker = docs.appendingPathComponent(name, isDirectory: true)
        let note = docs.appendingPathComponent("note.txt")
        let unrelated = root.appendingPathComponent("unrelated.txt")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("note".utf8).write(to: note)
        _ = try indexer.sync([root])
        try #require(try store.files(under: [root.path]).map(\.path) == [note.path])

        try Data("outside scope".utf8).write(to: unrelated)
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true)
        _ = try indexer.sync([root], changedPaths: [marker.path])
        #expect(try store.files(under: [root.path]).isEmpty)
        try FileManager.default.removeItem(at: marker)
        _ = try indexer.sync([root], changedPaths: [marker.path])
        #expect(try store.files(under: [root.path]).map(\.path) == [note.path])
    }

    #if canImport(UniformTypeIdentifiers)
    @Test(arguments: ["App.xcodeproj", "App.xcworkspace", "package.json", "Package.swift"])
    func watcherAllowsProjectMarkersButSkipsEnclosingPackages(_ name: String) throws {
        let marker = root.appendingPathComponent(name)
        let folder = ["xcodeproj", "xcworkspace"].contains(marker.pathExtension)
        if folder { try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true) }
        #expect(Rules.isWalked(marker.path, root: root.path, home: "", excluded: []))
        #expect(Rules.changeMayMatter(marker.path, isFolder: folder, excludedExtensions: ["json", "swift"]))
        let library = root.appendingPathComponent("Photos Library.photoslibrary", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        #expect(!Rules.changeMayMatter(library.path + "/" + name, isFolder: folder, excludedExtensions: []))
    }
    #endif
}
