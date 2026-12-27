import Foundation
import Testing
@testable import DigUpKit

@Suite struct Sync114Benchmark {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DIGUP_BENCH_114"] == "1"))
    func compareWarmSync() throws {
        let f = IncrementalSyncTests()
        let roots = (0..<7).map { f.base.appendingPathComponent("R\($0)") }
        for r in 0..<7 {
            for i in 0..<1000 { try f.write("R\(r)/D\(i/50)/file\(i).txt") }
        }
        let store = try IndexStore(directory: f.base.appendingPathComponent("db"))
        let indexer = try f.indexer(store)
        defer { indexer.finish() }
        let target = roots[0].appendingPathComponent("D0/file0.txt")
        let seed = try indexer.sync(roots)
        try #require(seed.added == 7000)
        for i in 0..<16 {
            let partial = [false,true,true,false][i % 4]
            let value = Data(repeating: 65, count: 40+i)
            try value.write(to: target)
            let start = DispatchTime.now().uptimeNanoseconds
            let result = try indexer.sync(roots, changedPaths: partial ? [target.path] : nil)
            let ms = Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
            let count = result.crawl.candidates.count
            try #require(count == (partial ? 50 : 7000))
            try #require(result.changed == 1 && result.added == 0 && result.removed == 0 && result.moved == 0)
            let rows = try store.files(under: roots.map(\.path))
            try #require(rows.count == 7000 && rows.first(where: { $0.path == target.path })?.size == Int64(value.count))
            print("BENCH114",i,partial ? "partial" : "full",count,ms)
        }
    }
}
