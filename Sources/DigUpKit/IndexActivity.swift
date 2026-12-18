import Foundation

/// Live pipeline stages and a bounded history of completed file steps.
public struct IndexActivity: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let path: String
        public let date: Date
        public let state: String
        public let detail: String
        public var id: String { path }
    }

    public var stages: [String: Set<String>] = [:]
    public var recent: [Entry] = []

    public init() {}

    public mutating func stage(path: String, name: String, active: Bool) {
        if active {
            stages[name, default: []].insert(path)
        } else {
            stages[name]?.remove(path)
            if stages[name]?.isEmpty == true { stages.removeValue(forKey: name) }
        }
    }

    /// Completion is independent of the stages of other files currently in the pipeline.
    public mutating func complete(path: String, state: String, detail: String, at date: Date = Date()) {
        recent.removeAll { $0.path == path }
        recent.insert(Entry(path: path, date: date, state: state, detail: detail), at: 0)
        if recent.count > 50 { recent.removeLast(recent.count - 50) }
    }

    public mutating func clearStages() { stages.removeAll() }
}
