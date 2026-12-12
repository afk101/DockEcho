import SwiftUI
import XCTest
@testable import DockEcho

final class MouseSettingsTests: XCTestCase {
    @MainActor private func page(_ fixture: MouseFixture, scheme: ColorScheme,
                                 width: CGFloat) throws -> (NSPanel, [NSPopUpButton]) {
        let host = NSHostingView(rootView: MouseSettingsPage().defaultAppStorage(try fixture.reopenedDefaults())
            .environment(\.colorScheme, scheme).frame(width: width))
        XCTAssertEqual(host.fittingSize.width, width)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(panel.isVisible)
        func collect(_ node: NSView) -> [NSPopUpButton] {
            if let picker = node as? NSPopUpButton { return [picker] }
            return node.subviews.flatMap(collect)
        }
        let pickers = collect(host).sorted {
            $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
        }
        XCTAssertEqual(pickers.count, MouseGesture.allCases.count)
        for picker in pickers {
            let frame = picker.convert(picker.bounds, to: host)
            XCTAssertTrue(host.bounds.contains(frame))
            XCTAssertEqual(picker.itemTitles, MouseAction.allCases.map(\.title))
        }
        return (panel, pickers)
    }

    @MainActor private func choose(_ action: MouseAction, in popup: NSPopUpButton) throws {
        let index = popup.indexOfItem(withTitle: action.title)
        XCTAssertGreaterThanOrEqual(index, 0)
        guard index >= 0 else { return }
        // SwiftUI installs actions on the menu items, not on the pop-up button.
        let menu = try XCTUnwrap(popup.menu)
        _ = try XCTUnwrap(menu.item(at: index)?.action)
        menu.performActionForItem(at: index)
    }

    @MainActor func testAllPickersDriveNextGestureAndPersistWhenReopened() throws {
        let f = try MouseFixture()
        defer { f.close() }
        let view = f.makeView()
        let (light, controls) = try page(f, scheme: .light, width: 340)
        XCTAssertEqual(controls.compactMap(\.titleOfSelectedItem), MouseGesture.allCases.map { $0.defaultAction.title })
        let selected: [MouseAction] = [.originalScreen, .toggleMinimize, .maximize, .newWindow,
                                       .originalScreen, .reveal, .previousWindow, .nextWindow]
        for (action, popup) in zip(selected, controls) { try choose(action, in: popup) }
        XCTAssertEqual(MouseGesture.allCases.map { $0.action(in: f.defaults) }, selected)
        try f.left(view)
        try f.left(view, count: 2)
        try f.middle(view)
        try f.left(view, [.option])
        try f.left(view, [.command])
        try f.wheel(view, 1)
        try f.wheel(view, -1)
        XCTAssertEqual(f.requests, [.window(1, .maximize), .newWindow(f.item.url), .window(1, .focus),
                                    .reveal(f.item.url), .window(3, .focus), .window(1, .focus)])

        let (dark, reopened) = try page(f, scheme: .dark, width: 520)
        XCTAssertEqual(reopened.compactMap(\.titleOfSelectedItem), selected.map(\.title))
        XCTAssertGreaterThan(light.frame.height, dark.frame.height)
        for (gesture, popup) in zip(MouseGesture.allCases, reopened) {
            try choose(gesture.defaultAction, in: popup)
        }
        view.mouseShortcuts.defaults = try f.reopenedDefaults()
        try f.left(view)
        try f.middle(view)
        XCTAssertEqual(f.requests.count, 7)
        XCTAssertEqual(f.requests.last, .activate(f.item.url, onCopy: false))
        XCTAssertFalse(light.isVisible || dark.isVisible)
    }
}
