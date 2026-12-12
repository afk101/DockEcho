import AppKit

// A background-only AppKit process. Standard output after readiness is the
// independent log of any sensitive label reads, menu tracking or action calls.
setbuf(stdout, nil)
final class Recorder: NSObject, NSMenuDelegate {
    @objc func record(_ sender: Any?) { print("ACTION") }
    // AppKit itself can request preparation while servicing AXChildren.
    func menuWillOpen(_ menu: NSMenu) { print("PREPARE:" + menu.title) }
}

final class Sensitive: NSMenuItem {
    override func accessibilityTitle() -> String? {
        print("PRIVATE TITLE")
        return super.accessibilityTitle()
    }
}

let app = NSApplication.shared
precondition(app.activationPolicy() == .prohibited)
let recorder = Recorder()
let tracking = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil,
                                                      queue: .main) { _ in print("TRACKING") }

func group(_ title: String, in menu: NSMenu) -> NSMenu {
    let group = NSMenu(title: title)
    group.autoenablesItems = false
    group.delegate = recorder
    menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = group
    return group
}

func command(_ title: String, _ key: String, _ flags: NSEvent.ModifierFlags, in menu: NSMenu, enabled: Bool = true) {
    let item = menu.addItem(withTitle: title, action: #selector(Recorder.record(_:)), keyEquivalent: key)
    item.target = recorder
    item.keyEquivalentModifierMask = flags
    item.isEnabled = enabled
}

let bar = NSMenu()
bar.autoenablesItems = false
_ = group("绘图", in: bar)
let file = group("文件", in: bar)
command("新建", "n", .command, in: file)
command("导出…", "e", [.command, .shift], in: group("图像", in: file))
command("导出…", "e", [.option, .control], in: group("文本", in: file), enabled: false)
file.addItem(.separator())
command("页面设置…", "", [], in: file)
command("导出为用于印刷的高分辨率透明背景图像…", "p", [.control, .option, .shift, .command], in: file)
let edit = group("编辑", in: bar)
command("全选", "a", .command, in: edit)
for menu in [group("打开最近使用", in: file), group("窗口", in: bar), group("个人资料", in: bar),
             group("名字不明的动态列表", in: group("导出", in: file))] {
    let item = Sensitive(title: "保密文档-9821.pdf", action: #selector(Recorder.record(_:)), keyEquivalent: "")
    item.target = recorder
    menu.addItem(item)
}
if CommandLine.arguments.contains("--limits") {
    let deep = group("格式", in: group("表格", in: group("布局", in: file)))
    command("超过深度", "", [], in: deep)
    for title in ["排列", "工具", "图像", "视图", "文本"] {
        let menu = group(title, in: bar)
        for index in 1...110 { command("项目\(index)", "", [], in: menu) }
    }
}
app.mainMenu = bar
FileHandle.standardInput.readabilityHandler = { handle in
    if handle.availableData.isEmpty { exit(0) }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(2) }
DispatchQueue.main.async {
    precondition(!app.isActive && !app.windows.contains(where: \.isVisible))
    print("ready=\(getpid())")
}
app.run()
