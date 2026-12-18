import Foundation
import Testing
@testable import DigUpKit

struct IndexActivityTests {
    @Test func omissionSamplesStayBounded() {
        var bucket = OmissionBucket()
        for i in 0..<8 { bucket.add(path: "/root/\(i).swift") }
        #expect(bucket.count == 8)
        #expect(bucket.paths.count == 3)
        #expect(!bucket.folders)
        #expect(OmissionBucket.extensionKey("/root/File.SWIFT") == ".swift")
        #expect(OmissionBucket.extensionKey("/root/README") == "(no extension)")
    }

    @Test func stagesAndHistoryAreIndependent() {
        var activity = IndexActivity()
        activity.stage(path: "/a", name: "reading", active: true)
        activity.stage(path: "/b", name: "reading", active: true)
        activity.stage(path: "/a", name: "reading", active: false)
        activity.complete(path: "/a", state: "done", detail: "")
        #expect(activity.stages["reading"] == ["/b"])
        for i in 0..<60 { activity.complete(path: "/file\(i)", state: "done", detail: "") }
        #expect(activity.recent.count == 50)
        activity.complete(path: "/file59", state: "failed", detail: "error")
        #expect(activity.recent.count == 50)
        #expect(activity.recent.first?.state == "failed")
        #expect(activity.stages["reading"] == ["/b"])
    }
}
