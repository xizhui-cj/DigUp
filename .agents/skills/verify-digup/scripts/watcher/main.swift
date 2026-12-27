import Foundation
import Darwin

final class Events: @unchecked Sendable {
    var batches: [([String],Bool)] = []
}
let events = Events()
let q = DispatchQueue(label:"digup.live")
let fm = FileManager.default
let folder = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
let root = folder.appendingPathComponent("watched")
func path(_ name:String) -> URL { root.appendingPathComponent(name) }
try fm.createDirectory(at: path("sub/.git/info"), withIntermediateDirectories:true)
try fm.createDirectory(at: path(".hidden"), withIntermediateDirectories:true)
defer { try? fm.removeItem(at: folder) }
// FSEvents reports the physical /private/var path even when Foundation spells it /var.
guard let rawRoot = realpath(root.path, nil) else { exit(2) }
let physical = String(cString: rawRoot)
free(rawRoot)
let old = path("sub/old.txt")
let new = path("sub/new.txt")
let sub = path("sub").path
guard let watcher = FolderWatcher(paths:[root.path],latency:0.25,queue:q, handler:{ paths, full in
    let batch = paths.map { item in
        let p = item.path
        let matches = p == physical || p.hasPrefix(physical + "/")
        let normalized = matches ? root.path + String(p.dropFirst(physical.count)) : p
        return normalized + (item.isFolder ? "/" : "")
    }
    events.batches.append((batch,full))
}) else { print("ERROR cannot start FSEvents"); exit(2) }
print("root",root.path)
Thread.sleep(forTimeInterval:0.7)
var failures = 0
func check(_ label:String, _ expected:Set<String>, full:Bool = false, _ action:()throws->Void) rethrows {
    q.sync { events.batches = [] }
    try action()
    for _ in 0..<(expected.isEmpty && !full ? 12 : 40) {
        Thread.sleep(forTimeInterval:0.1)
        if !expected.isEmpty || full {
            if q.sync(execute: { Set(events.batches.flatMap{$0.0}).isSuperset(of:expected) && events.batches.contains(where:{$0.1}) == full }) {break}
        }
    }
    Thread.sleep(forTimeInterval:0.45)
    let got = q.sync { events.batches }
    let actual = Set(got.flatMap{$0.0})
    let matches = full ? actual.allSatisfy { $0 == root.path || $0 == root.path+"/" } && !actual.isEmpty : actual == expected
    let ok = matches && got.contains(where:{$0.1}) == full && (!expected.isEmpty || full || got.isEmpty)
    print(ok ? "PASS" : "FAIL",label,got)
    if !ok {failures += 1}
}
try withExtendedLifetime(watcher) {
    try check("create",[old.path]) {try Data("hello".utf8).write(to:old)}
    try check("modify",[old.path]) {try Data("hello again".utf8).write(to:old)}
    try check("rename",[old.path,new.path]) {try fm.moveItem(at:old,to:new)}
    try check("delete",[new.path]) {try fm.removeItem(at:new)}
    try check("hidden",[]) {
        for name in [".DS_Store",".hidden/file.txt",".hidden/.gitignore","sub/.git/HEAD"] {
            try Data("ignored".utf8).write(to:path(name))
        }
    }
    for name in ["sub/.gitignore","sub/.git/info/exclude","sub/.git/index"] {
        try check(name,[sub+"/"]) {try Data("rule".utf8).write(to:path(name))}
    }
    try check("git directory",[root.path+"/"]) {try fm.createDirectory(at:path(".git"),withIntermediateDirectories:false)}
    try check("visible directory",[path("visible").path+"/"]) {try fm.createDirectory(at:path("visible"),withIntermediateDirectories:false)}
    let marker = path("sub/App.xcodeproj")
    try check("project creation", [marker.path + "/"]) {
        try fm.createDirectory(at: marker, withIntermediateDirectories: false)
    }
    try check("project deletion", [marker.path + "/"]) { try fm.removeItem(at: marker) }
    try check("root rename",[root.path+"/"],full:true) {try fm.moveItem(at:root,to:folder.appendingPathComponent("moved"))}
}
print("failures",failures)
exit(failures == 0 ? 0 : 1)
