import SwiftUI

/// Use Divider() between related rows. Each group supplies its own heading and material.
struct SettingsGroup<Content: View>: View {
    private let title: String
    private let content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsWindowLayout.groupRadius, style: .continuous)
        VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
            if !title.isEmpty {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsWindowLayout.rowInset)
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor),
                                            lineWidth: contrast == .increased ? 1 : 0.5))
        }
    }
}

struct SettingsRow<Control: View>: View {
    @Environment(\.settingsSearchPage) private var page
    private let title: String
    private let detail: String?
    private let control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: SettingsWindowLayout.controlGap) {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(title)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
        .background {
            if let item = SettingsSearchIndex.item(on: page, titled: title) {
                SettingsSearchTarget(key: item.key)
                    .padding(.horizontal, -SettingsWindowLayout.iconGap)
            }
        }
    }
}

struct SettingsToggle: View {
    private let title: String
    private let detail: String?
    @Binding private var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityHint(detail ?? "")
        }
    }
}

/// The switch itself receives the keyboard focus and the accessible name after a search.
struct SettingsSwitch: NSViewRepresentable {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    func makeCoordinator() -> SettingsButton.Coordinator { .init() }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.target = context.coordinator
        control.action = #selector(SettingsButton.Coordinator.press)
        return control
    }

    func updateNSView(_ control: NSSwitch, context: Context) {
        control.setAccessibilityLabel(title)
        control.setAccessibilityHelp(detail)
        control.isEnabled = context.environment.isEnabled
        control.state = isOn ? .on : .off
        context.coordinator.action = { [weak control] in isOn = control?.state == .on }
    }
}

/// Keep the action and its accessibility label on the same native control.
struct SettingsButton: NSViewRepresentable {
    let title: String
    var label: String?
    var prominent = false
    var checked: Bool?
    var isCancel = false
    var isDefault = false
    var commandKey: String?
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: (() -> Void)?
        @objc func press() { action?() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        if checked != nil {
            return NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.press))
        }
        return NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.press))
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.title = title
        button.identifier = SettingsSearchIndex.item(on: context.environment.settingsSearchPage, titled: title)
            .map { .init($0.id) }
        if let checked { button.state = checked ? .on : .off }
        let key = isCancel ? "\u{1b}" : isDefault ? "\r" : commandKey ?? ""
        if button.keyEquivalent != key {
            button.keyEquivalentModifierMask = isCancel || isDefault ? [] : .command
            button.keyEquivalent = key
        }
        button.bezelColor = prominent ? .controlAccentColor : nil
        button.isEnabled = context.environment.isEnabled
        button.setAccessibilityLabel(label ?? title)
        context.coordinator.action = action
    }
}
