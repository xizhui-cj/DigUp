import Foundation

/// One helper index owns one snapshot. Replacing a subtree must also clear omissions that disappeared.
struct OmissionSnapshot {
    private var directories: [String: OmissionGroups] = [:]

    mutating func update(_ report: inout CrawlReport, roots: [URL], scopes: [URL]?) {
        let selected = roots.map(\.path).sorted { $0.count > $1.count }
        if let scopes {
            let paths = scopes.map(\.path)
            directories = directories.filter { directory, _ in
                !paths.contains { directory == $0 || FolderSelection.isInside(directory, $0) }
            }
            directories.merge(report.omissionsByDirectory) { _, new in new }
        } else {
            directories = report.omissionsByDirectory
        }
        report.omissionsByDirectory = [:]
        report.leftOut = [:]
        report.omissionGroups = [:]
        for directory in directories.keys.sorted() {
            guard let owner = selected.first(where: { directory == $0 || FolderSelection.isInside(directory, $0) }),
                  let reasons = directories[directory] else { continue }
            for (reason, extensions) in reasons {
                for (ext, bucket) in extensions {
                    report.leftOut[owner, default: [:]][reason, default: 0] += bucket.count
                    report.omissionGroups[owner, default: [:]][reason, default: [:]][ext, default: OmissionBucket()]
                        .merge(bucket)
                }
            }
        }
    }
}

private extension OmissionBucket {
    mutating func merge(_ other: OmissionBucket) {
        count += other.count
        folders = other.folders
        paths.append(contentsOf: other.paths.prefix(3 - paths.count))
    }
}
