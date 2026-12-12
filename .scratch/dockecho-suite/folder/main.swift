import AppKit
import SwiftUI
import Carbon.HIToolbox

// Rasterize the actual AppKit views without ordering any window onto the desktop.
NSApplication.shared.setActivationPolicy(.prohibited)
let out = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    .appendingPathComponent(".build/folder-check", isDirectory: true)
let fixture = out.appendingPathComponent(UUID().uuidString, isDirectory: true)
let folder = fixture.appendingPathComponent("下载", isDirectory: true)
let suite = "DockEcho.FolderRender." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: fixture)
}

func snapshot(_ view: NSView, _ name: String) throws {
    precondition(view.window?.isVisible == false)
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let file = out.appendingPathComponent("evidence/\(name).png")
    try rep.representation(using: .png, properties: [:])!.write(to: file)
    print(name, view.bounds.size, "\(rep.pixelsWide)×\(rep.pixelsHigh)")
}

let names = [
    "设计评审纪要.pdf", "发布素材", "跨显示器文件夹浏览与窗口预览交互验收报告（修订版）.pptx",
    "主屏布局.png", "下周计划.txt", "交付清单.xlsx", "配色参考.zip", "原型录屏.mov",
    "会议手记.md", "排期表.csv", "示例代码.swift", "第二版海报.jpg", "归档材料", "说明文档.pdf",
    "预览动效.mov", "意向图.png", "参考链接.txt", "初版草图.pdf"
]
for (i, name) in names.enumerated() {
    let url = folder.appendingPathComponent(name)
    if url.pathExtension.isEmpty { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
    else { try Data().write(to: url) }
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(100 - i))],
                                          ofItemAtPath: url.path)
}
let files = try FolderListing.read(folder, sortedBy: .modified, showHidden: false)!
precondition(files.map(\.lastPathComponent) == names)
let preferences = FolderPreviewPreferences(defaults: defaults)
preferences.enabled = true
preferences.sort = .modified

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let page = VStack(alignment: .leading, spacing: 16) {
        Text("文件夹浏览").font(.title2).bold()
        FolderPreviewSettingsPage(preferences: preferences)
    }
    .frame(width: dark ? 340 : 480).padding(20)
    .background(Color(nsColor: .windowBackgroundColor))
    .environment(\.colorScheme, dark ? .dark : .light)
    let host = NSHostingView(rootView: page)
    let settings = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: .borderless, backing: .buffered, defer: false)
    settings.appearance = appearance
    settings.contentView = host
    try snapshot(host, "settings-\(suffix)")

    let panel = FolderPreviewPanel()
    panel.appearance = appearance
    let visible = NSRect(x: 0, y: 0, width: dark ? 288 : 540, height: dark ? 367 : 440)
    let anchor = NSRect(x: 90, y: 0, width: 48, height: 66)
    func show(_ items: [URL]?) {
        let frame = FolderPreviewPanel.frame(visible: visible, anchor: anchor, edge: .bottom, count: items?.count ?? 0)!
        panel.setFrame(frame, display: false)
        panel.content.show(folder: folder, items: items, sort: preferences.sort)
    }
    show(files)
    try snapshot(panel.content, "list-\(suffix)")
    let table = panel.content.table
    table.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "",
        charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_End))!)
    precondition(table.selectedRow == names.count - 1 && table.visibleRect.contains(table.rect(ofRow: table.selectedRow)))
    try snapshot(panel.content, "last-\(suffix)")
    show(dark ? nil : [])
    try snapshot(panel.content, dark ? "unreadable-dark" : "empty-light")
}
