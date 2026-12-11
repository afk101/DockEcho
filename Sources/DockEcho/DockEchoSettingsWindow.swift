import AppKit

/// DockEcho's preferences, separate from the real Dock's System Settings pane.
@MainActor
final class DockEchoSettingsWindow: NSObject {
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: true)
    private let limit = NSPopUpButton(frame: .zero, pullsDown: false)

    override init() {
        super.init()
        window.title = "DockEcho Settings"
        window.isReleasedWhenClosed = false
        configurePicker()
        let content = makeContent()
        window.contentView = content
        let width = SettingsWindowLayout.groupWidth + 2 * SettingsWindowLayout.margin
        window.setContentSize(NSSize(width: width, height: content.fittingSize.height))
        window.initialFirstResponder = limit
        window.center()
    }

    func show() {
        limit.selectItem(withTag: UserDefaults.standard.vsCodeRecentProjectLimit)
        window.animationBehavior = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .none : .default
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(limit)
    }

    private func configurePicker() {
        for value in VSCodeRecentProjectLimit.allowed {
            limit.addItem(withTitle: value == 0 ? "0 (Off)" : String(value))
            limit.lastItem?.tag = value
        }
        limit.target = self
        limit.action = #selector(changeLimit)
        limit.setAccessibilityLabel("Maximum recent projects")
        limit.setAccessibilityHelp("Choose 0 to hide the project list.")
        limit.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.pickerWidth).isActive = true
    }

    @objc private func changeLimit() {
        UserDefaults.standard.vsCodeRecentProjectLimit = limit.selectedTag()
    }

    private func makeContent() -> NSStackView {
        let title = NSTextField(labelWithString: "Recent projects")
        title.font = .preferredFont(forTextStyle: .title2)
        let context = NSTextField(labelWithString: "Visual Studio Code (stable release)")
        context.textColor = .secondaryLabelColor

        let content = NSStackView(views: [title, context, makeLimitGroup()])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = SettingsWindowLayout.labelGap
        content.setCustomSpacing(SettingsWindowLayout.sectionGap, after: context)
        let m = SettingsWindowLayout.margin
        content.edgeInsets = NSEdgeInsets(top: m, left: m, bottom: m, right: m)
        return content
    }

    private func makeLimitGroup() -> NSBox {
        let label = NSTextField(labelWithString: "Maximum projects")
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let hint = NSTextField(labelWithString: "Choose 0 to hide the project list.")
        hint.font = .preferredFont(forTextStyle: .callout)
        hint.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [label, hint])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = SettingsWindowLayout.labelGap

        let box = NSBox()
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        let row = NSStackView(views: [labels, NSView(), limit])
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        let inside = box.contentView!
        inside.addSubview(row)
        let inset = SettingsWindowLayout.rowInset
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: SettingsWindowLayout.groupWidth),
            row.leadingAnchor.constraint(equalTo: inside.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: inside.trailingAnchor, constant: -inset),
            row.topAnchor.constraint(equalTo: inside.topAnchor, constant: inset),
            row.bottomAnchor.constraint(equalTo: inside.bottomAnchor, constant: -inset)
        ])
        return box
    }
}
