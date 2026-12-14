import SwiftUI

private enum SettingsSearchPage: EnvironmentKey {
    static let defaultValue: SettingsCategory? = nil
}

private enum SettingsSearchPrefix: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// Scope a shared form without registering a second set of hidden controls.
    var settingsSearchPrefix: String {
        get { self[SettingsSearchPrefix.self] }
        set { self[SettingsSearchPrefix.self] = newValue }
    }

    var settingsSearchPage: SettingsCategory? {
        get { self[SettingsSearchPage.self] }
        set { self[SettingsSearchPage.self] = newValue }
    }
}

extension View {
    /// Use on composite controls without a SettingsRow or a static label.
    func settingsSearchTarget(_ key: String) -> some View {
        background(SettingsSearchTarget(key: key).padding(.horizontal, -SettingsSearchStyle.inset))
    }
}

/// This zero-intrinsic-size background follows its actual control, even when
/// neighboring descriptions wrap. It neither supplies a label nor handles clicks.
struct SettingsSearchTarget: NSViewRepresentable {
    let key: String

    func makeNSView(context: Context) -> Marker {
        let view = Marker()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: Marker, context: Context) {
        view.identifier = .init(SettingsSearchStyle.prefix + context.environment.settingsSearchPrefix + key)
        view.enabled = context.environment.isEnabled
    }

    final class Marker: NSView {
        var enabled = true
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@MainActor
struct SettingsSearchLocation {
    let row: NSView
    let control: NSControl?
    let enabled: Bool

    /// Resolve a product ID only after the destination page is laid out. Inspect
    /// bounds and availability, not AX text, selected values, file or device names.
    init?(_ item: SettingsSearchItem, in detail: NSView) {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(detail)
        guard let anchor = views.first(where: { $0.identifier?.rawValue == item.id && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        row = anchor
        // Some pickers disable the control only, not the row that holds it.
        let controls = views.compactMap { $0 as? NSControl }.filter { control in
            guard !control.isHiddenOrHasHiddenAncestor, !(control is NSScroller),
                  (control as? NSTextField)?.isEditable != false else { return false }
            let frame = control.convert(control.bounds, to: anchor)
            return anchor.bounds.contains(NSPoint(x: frame.midX, y: frame.midY))
        }
        control = controls.first { $0.isEnabled }
        // A shortcut with no binding and an unavailable feature has no recorder.
        enabled = (anchor as? SettingsSearchTarget.Marker)?.enabled != false
            && (control != nil || (controls.isEmpty && !item.key.hasSuffix("-shortcut")))
    }

    func reveal() -> NSView {
        if enabled, let control, control.acceptsFirstResponder { row.window?.makeFirstResponder(control) }
        row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -SettingsWindowLayout.iconGap))
        let highlight = Highlight(frame: row.bounds)
        highlight.identifier = .init(SettingsSearchStyle.prefix + "highlight")
        highlight.setAccessibilityElement(false)
        highlight.autoresizingMask = [.width, .height]
        row.addSubview(highlight)
        DispatchQueue.main.asyncAfter(deadline: .now() + SettingsSearchStyle.highlightTime) { [weak highlight] in
            highlight?.removeFromSuperview()
        }
        return highlight
    }

    private final class Highlight: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            let line = SettingsSearchStyle.highlightStroke
            let radius = SettingsWindowLayout.iconRadius
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2),
                                    xRadius: radius, yRadius: radius)
            NSColor.controlAccentColor.withAlphaComponent(SettingsSearchStyle.highlightFill).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = line
            path.stroke()
        }
    }
}
