import Foundation

// Local identity check only. Do not register the targets with any recent-items service.
let files = FileManager.default
let root = files.temporaryDirectory.appendingPathComponent("DockEcho-bookmark-" + UUID().uuidString,
                                                          isDirectory: true)
try files.createDirectory(at: root, withIntermediateDirectories: false)
defer { try? files.removeItem(at: root) }

let targets = ["甲/演示", "乙/演示", "本地.code-workspace"].map { root.appendingPathComponent($0) }
for directory in targets.prefix(2) {
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
}
try Data(#"{"folders":[{"path":"甲/演示"},{"path":"乙/演示"}]}"#.utf8).write(to: targets[2])

var found = Set<String>()
for target in targets {
    let bookmark = try target.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    var stale = false
    let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    let result = url.resolvingSymlinksInPath().standardizedFileURL.path
    let expected = target.resolvingSymlinksInPath().standardizedFileURL.path
    guard !stale, result == expected, found.insert(result).inserted else { exit(1) }
}
print("3/3 distinct complete synthetic targets, 0 stale; no history APIs called")
