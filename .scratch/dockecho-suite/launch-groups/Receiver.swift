import Foundation

// Run the compiled sample directly, not via Launch Services. Never open a user application.
let input = FileHandle.standardInput.readDataToEndOfFile()
let paths = try JSONDecoder().decode([String].self, from: input)
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path + "/"
let actual = Bundle.main.bundleURL.resolvingSymlinksInPath()
let id = Bundle.main.bundleIdentifier!
let proxy = id == "org.dockecho.sample.directory"
precondition(actual.path.hasPrefix(root))
let receiver = proxy ? URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app") : actual
precondition(paths[0] == receiver.path && paths.count <= 2)
let info = CFBundleCopyInfoDictionaryForURL(receiver as CFURL) as! [String: Any]
let recipient = info["CFBundleIdentifier"] as! String
var marker = "app-only"
if paths.count == 2 {
    let resource = URL(fileURLWithPath: paths[1]).resolvingSymlinksInPath()
    precondition(resource.path.hasPrefix(root) && resource.path == paths[1])
    let sample = proxy ? resource.appendingPathComponent("marker.txt") : resource
    marker = try String(contentsOf: sample, encoding: .utf8)
}
let receipt = [String(getpid()), actual.path, id, receiver.path, recipient, paths.count == 2 ? paths[1] : "", marker]
FileHandle.standardOutput.write(try JSONEncoder().encode(receipt))
