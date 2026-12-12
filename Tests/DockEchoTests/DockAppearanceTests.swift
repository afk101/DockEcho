import AppKit
import XCTest
@testable import DockEcho

final class DockAppearanceTests: XCTestCase {
    func testRestartResetAndInvalidSizesDoNotAffectDisplayOverrides() throws {
        let name = "DockEcho.DockAppearanceTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let display = DisplayPreferences(orientation: .left, tileSize: 42)
        display.save(for: "A", defaults: defaults)
        let custom = DockAppearance(theme: .dark, opacity: 0.65, cornerRadius: 18, showsWindowCounts: true)
        custom.save(defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertEqual(DockAppearance.load(defaults: reopened), custom)
        DockAppearance(opacity: 2, cornerRadius: -1).save(defaults: reopened)
        XCTAssertEqual(DockAppearance.load(defaults: defaults), DockAppearance())
        DockAppearance().save(defaults: defaults)
        XCTAssertNil(reopened.object(forKey: DisplayPreferenceConstants.appearanceKey))
        XCTAssertEqual(DisplayPreferences.load(for: "A", defaults: reopened), display)
    }

    @MainActor func testThemeAndOpacityAffectOnlyShelfAndAccessibilityWins() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let window = DockWindow()
        let root = try XCTUnwrap(window.contentView as? DockRootView)
        let shelf = try XCTUnwrap(root.subviews.compactMap { $0 as? NSVisualEffectView }.first)
        let item = DockItem(id: "sample", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                            name: "示例", isRunning: true, kind: .app)
        let system = DockSettings(tileSize: 48, magnification: true, largeSize: 96)
        func render(_ style: DockStyle) {
            window.update(items: [item], settings: system, on: screen, style: style)
            root.layoutSubtreeIfNeeded()
        }
        render(DockStyle())
        XCTAssertNil(root.appearance)
        XCTAssertEqual(shelf.material, .hudWindow)
        XCTAssertEqual(shelf.layer?.cornerRadius, root.icons.metrics.cornerRadius)
        XCTAssertEqual(root.icons.metrics.maxScale, 2)
        var style = DockStyle(appearance: DockAppearance(theme: .light, opacity: 0.35, cornerRadius: 8))
        render(style)
        XCTAssertEqual(root.effectiveAppearance.name, .aqua)
        XCTAssertEqual(shelf.alphaValue, 0.35, accuracy: 0.001)
        XCTAssertEqual(shelf.layer?.cornerRadius, 8)
        XCTAssertEqual(root.icons.alphaValue, 1)
        XCTAssertEqual(window.alphaValue, 1)
        style.appearance.theme = .dark
        style.appearance.cornerRadius = 36
        style.reduceTransparency = true
        style.reduceMotion = true
        render(style)
        XCTAssertEqual(root.effectiveAppearance.name, .darkAqua)
        XCTAssertEqual(shelf.alphaValue, 1)
        XCTAssertEqual(shelf.subviews.last?.layer?.backgroundColor?.alpha, 1)
        XCTAssertEqual(shelf.layer?.cornerRadius, root.icons.metrics.shelfThickness / 2)
        XCTAssertEqual(root.icons.metrics.maxScale, 1)
        XCTAssertFalse(root.icons.metrics.settings.launchAnimation)
        render(DockStyle())
        XCTAssertNil(root.appearance)
        XCTAssertEqual(root.icons.metrics.maxScale, 2)
        XCTAssertFalse(window.isVisible)
    }
}
