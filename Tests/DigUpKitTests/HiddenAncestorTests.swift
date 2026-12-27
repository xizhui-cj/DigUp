#if os(macOS)
import Foundation
import Testing
@testable import DigUpKit

@Suite struct HiddenAncestorTests {
    @Test func partialWalkRespectsFinderHiddenFoldersBelowTheSelection() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var hidden = root.appendingPathComponent("Private", isDirectory: true)
        let nested = hidden.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try "note".write(to: nested.appendingPathComponent("note.txt"), atomically: false, encoding: .utf8)
        var flags = URLResourceValues()
        flags.isHidden = true
        try hidden.setResourceValues(flags)

        let options = IndexOptions()
        #expect(Crawler.crawl([root], options: options).candidates.isEmpty)
        #expect(Crawler.crawl([hidden], options: options, chosenRoots: [root]).candidates.isEmpty)
        #expect(Crawler.crawl([nested], options: options, chosenRoots: [root]).candidates.isEmpty)

        // An explicit selection starts a new boundary, even when it is itself hidden.
        #expect(Crawler.crawl([hidden], options: options).candidates.count == 1)
        #expect(Crawler.crawl([nested], options: options, chosenRoots: [root, hidden]).candidates.count == 1)
    }
}
#endif
