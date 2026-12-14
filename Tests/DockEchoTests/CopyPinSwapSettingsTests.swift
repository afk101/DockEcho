import SwiftUI
import XCTest
@testable import DockEcho

@MainActor
final class CopyPinSwapSettingsTests: XCTestCase {
    private typealias C = CopyPinSwapDefaults

    func testNativeToggleAndRangeAreIndependentAndSurviveReopening() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PinSetStore(defaults: defaults)
        store.setEnabled(true)
        store.create()
        store.rename(try XCTUnwrap(store.active?.id), to: String(repeating: "体验评审·", count: 20))
        let saved = defaults.data(forKey: PinSetDefaults.key)
        for reopened in [false, true] {
            let reader = try XCTUnwrap(UserDefaults(suiteName: suite))
            let width: CGFloat = reopened ? 320 : 511
            let view = NSHostingView(rootView: PinSetSettings(store: PinSetStore(defaults: reader))
                .frame(width: width).padding(SettingsWindowLayout.rowInset)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.settingsSearchPage, .displays)
                .transaction { $0.disablesAnimations = true }
                .environment(\.colorScheme, reopened ? .dark : .light))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            defer { panel.close() }
            panel.appearance = NSAppearance(named: reopened ? .darkAqua : .aqua)
            panel.contentView = view
            let ui = LaunchGroupUI(window: panel)
            ui.settle()
            func location(_ key: String) throws -> SettingsSearchLocation {
                let item = SettingsSearchItem(key: key, category: .displays, section: PinSetDefaults.title,
                                              title: C.title, aliases: C.aliases, parent: "pin-sets")
                return try XCTUnwrap(SettingsSearchLocation(item, in: view))
            }
            let toggle = try XCTUnwrap(try location(C.searchKey).control as? NSSwitch)
            let range = try XCTUnwrap(ui.controls(NSSegmentedControl.self).first)
            XCTAssertEqual(range.label(forSegment: 0), "前 9 位")
            XCTAssertEqual(range.label(forSegment: 1), "整组")
            XCTAssertEqual(try location(C.rangeKey).enabled, reopened)
            XCTAssertEqual(range.isEnabled, reopened)
            XCTAssertEqual(range.selectedSegment, reopened ? 1 : 0)
            XCTAssertEqual(toggle.state, reopened ? .on : .off)
            XCTAssertEqual(view.bounds.width, width + 2 * SettingsWindowLayout.rowInset)
            if !reopened {
                XCTAssertTrue(panel.makeFirstResponder(toggle))
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: " ",
                        charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
                }
                ui.settle()
                XCTAssertEqual(toggle.state, .on)
                XCTAssertTrue(range.isEnabled)
                XCTAssertTrue(try location(C.rangeKey).control === range)
                // 等原生开关绘制完成，避免截图保留按键前的滑块位置。
                RunLoop.main.run(until: Date().addingTimeInterval(0.35))
                try ui.capture("pin-swap-light")
                XCTAssertTrue(panel.makeFirstResponder(range))
                range.selectedSegment = 1
                XCTAssertTrue(range.sendAction(range.action, to: range.target))
                ui.settle()
            } else {
                try ui.capture("pin-swap-dark")
                toggle.performClick(nil)
                ui.settle()
                XCTAssertFalse(range.isEnabled)
            }
            XCTAssertTrue(reader.synchronize())
            XCTAssertEqual(reader.bool(forKey: C.enabled), !reopened)
            XCTAssertTrue(reader.bool(forKey: C.wholeSet))
            XCTAssertFalse(reader.bool(forKey: CopyPinDefaults.enabled))
            XCTAssertNil(reader.object(forKey: ShortcutConstants.pinModifiersKey))
            XCTAssertEqual(reader.data(forKey: PinSetDefaults.key), saved)
        }
    }
}
