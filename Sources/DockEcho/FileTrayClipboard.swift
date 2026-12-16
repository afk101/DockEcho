import AppKit

extension FileTrayTable {
    private var clipboardTray: FileTrayView? {
        guard let panel = window as? FileTray, panel.isVisible, panel.isKeyWindow,
              panel.firstResponder === self, panel.contentView === panel.tray, panel.tray.table === self,
              isEnabled, !isHiddenOrHasHiddenAncestor, panel.tray.defaults.canUseTrayClipboard else { return nil }
        return panel.tray
    }

    // 非激活面板没有自己的编辑菜单，按键和标准响应者动作走同一条路径。
    func performClipboardKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window === window,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased(), key == "c" || key == "v",
              clipboardTray != nil else { return false }
        let action = key == "c" ? #selector(NSText.copy(_:)) : #selector(NSText.paste(_:))
        return event.isARepeat || tryToPerform(action, with: self)
    }

    @objc func copy(_ sender: Any?) {
        guard let tray = clipboardTray else { return }
        let rows = selectedRowIndexes
        guard let last = rows.last, last < numberOfRows else {
            tray.showClipboardResult(FileTrayConstants.selectBeforeCopy)
            return
        }
        let original = tray.store.items
        let board = pasteboard()
        guard clipboardTray === tray else { return }
        let urls = try? FolderLocalIO.withoutDownloads { () -> [URL]? in
            guard last < original.count, rows.allSatisfy({ FolderLocalIO.isLocal(original[$0].url) }),
                  let urls = tray.store.dragURLs(at: rows), urls.allSatisfy(FileTrayItem.readable) else { return nil }
            return urls
        }
        // 取得剪贴板和检查权限之后，再核对焦点、保护与原选区。任何一项失败都不清板。
        guard clipboardTray === tray, selectedRowIndexes == rows, tray.store.items == original else { return }
        guard let urls else {
            // 只更新所选行的失效标识，让用户可以直接取消选择或移除失效项。
            reloadData(forRowIndexes: rows, columnIndexes: [0])
            tray.showClipboardResult(FileTrayConstants.unavailableSelection)
            return
        }
        board.clearContents()
        tray.showClipboardResult(board.writeObjects(urls as [NSURL])
            ? "已复制 \(urls.count) 项引用" : FileTrayConstants.failedCopy)
    }

    @objc func paste(_ sender: Any?) {
        guard let tray = clipboardTray else { return }
        let board = pasteboard()
        guard clipboardTray === tray else { return }
        let revision = board.changeCount
        let filesOnly = FileDrop.offersOnlyFiles(board)
        let urls = filesOnly ? FileDrop.urls(from: board) : nil
        // 来源可以延迟提供 URL。等待期间可能已经换板、退焦或开启演示保护。
        guard board.changeCount == revision, clipboardTray === tray else { return }
        let incoming = urls.flatMap(FileTrayItem.localReferences)
        guard clipboardTray === tray else { return }
        guard let incoming, board.changeCount == revision else {
            tray.showClipboardResult(FileTrayConstants.failedPaste)
            return
        }
        let before = tray.store.items
        tray.store.addVerified(incoming)
        tray.showClipboardResult(before == tray.store.items
            ? FileTrayConstants.duplicatePaste : "已加入暂存 · 共 \(tray.store.items.count) 项")
    }
}
