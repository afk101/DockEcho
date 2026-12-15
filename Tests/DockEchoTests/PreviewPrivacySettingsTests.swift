import SwiftUI
import XCTest
@testable import DockEcho

final class PreviewPrivacySettingsTests: XCTestCase {
    private typealias S = PrivacySample
    private let suite = "DockEcho.PreviewPrivacySettings." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    @MainActor private func render(_ privacy: PreviewPrivacy, width: CGFloat = 340, dark: Bool = false,
                                   choose: @escaping () -> URL? = { nil }) -> NSWindow {
        _ = NSApplication.shared
        let sample = buildFolder.appendingPathComponent("privacy-fixture/示例应用.app")
        let page = PreviewPrivacySettingsPage(privacy: privacy, chooseApp: choose, appURL: { $0 == S.app ? sample : nil })
            .frame(width: width).padding(20).background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
        let view = NSHostingView(rootView: page)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        return window
    }

    @MainActor private func controls<T: NSControl>(_ type: T.Type, in window: NSWindow) -> [T] {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        window.contentView?.layoutSubtreeIfNeeded()
        return window.contentView.map { descendants($0).compactMap { $0 as? T } } ?? []
    }

    @MainActor func testDisplaySwitchesPersistAcrossReorderAndDisconnect() throws {
        let subject = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        let window = render(subject)
        let switches = controls(NSSwitch.self, in: window)
        XCTAssertEqual(switches.map(\.state), [.off, .off, .off, .off, .off, .off])
        guard switches.count == 6 else { return }
        for index in [1, 3, 5] { switches[index].performClick(nil) }
        let reopened = PreviewPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { _ in S.screens.reversed() }
        let reordered = render(reopened, width: 480, dark: true)
        XCTAssertEqual(controls(NSSwitch.self, in: reordered).map(\.state), [.off, .on, .off, .on, .on, .off])
        XCTAssertEqual(reopened.rules.excludedDisplays, [S.right.id])
        let unplugged = PreviewPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { _ in [S.left] }
        let offline = render(unplugged)
        XCTAssertEqual(controls(NSSwitch.self, in: offline).map(\.state), [.off, .on, .off, .on, .off])
        XCTAssertEqual(unplugged.rules.excludedDisplays, [S.right.id])
        let button = try XCTUnwrap(controls(NSButton.self, in: offline).first { $0.title == "移除" })
        button.performClick(nil)
        XCTAssertTrue(unplugged.rules.excludedDisplays.isEmpty)
        XCTAssertEqual(try XCTUnwrap(UserDefaults(suiteName: suite)).stringArray(forKey: "excludedPreviewDisplayKeys"), [])
    }

    private var buildFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build")
    }

    private func sampleBundle() throws -> URL {
        let url = buildFolder.appendingPathComponent("privacy-fixture/示例应用.app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let properties = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": S.app]
        try PropertyListEncoder().encode(properties).write(to: contents.appendingPathComponent("Info.plist"))
        return url
    }

    @MainActor func testPickerReplyCannotCrossAnEntirePresentation() throws {
        let url = try sampleBundle()
        let subject = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        let window = render(subject) {
            subject.presentationProtected = true
            subject.presentationProtected = false
            return url
        }
        let add = try XCTUnwrap(controls(NSButton.self, in: window).first { $0.title == "添加应用…" })
        add.performClick(nil)
        XCTAssertTrue(subject.rules.excludedApps.isEmpty)
        XCTAssertNil(defaults.object(forKey: PreviewPrivacyKeys.applications))
    }

    @MainActor func testNativeAddAndRemoveUseOnlyTheSelectedBundleIdentifier() throws {
        let url = try sampleBundle()
        let subject = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        var selected: URL? = nil
        let window = render(subject) { selected }
        let add = try XCTUnwrap(controls(NSButton.self, in: window).first { $0.title == "添加应用…" })
        add.performClick(nil)
        XCTAssertNil(defaults.object(forKey: "excludedPreviewBundleIDs"))
        selected = url.appendingPathComponent("Contents/Info.plist")
        add.performClick(nil)
        XCTAssertNil(defaults.object(forKey: "excludedPreviewBundleIDs"))
        selected = url
        add.performClick(nil)
        add.performClick(nil)
        XCTAssertEqual(defaults.stringArray(forKey: "excludedPreviewBundleIDs"), [S.app])
        let picker = try XCTUnwrap(controls(NSPopUpButton.self, in: window).first)
        XCTAssertEqual(picker.itemTitles, ["常规", "仅图标和标题", "完全排除"])
        XCTAssertEqual(picker.titleOfSelectedItem, "完全排除")
        try XCTUnwrap(picker.menu).performActionForItem(at: 1)
        XCTAssertEqual(subject.appMode(for: S.app), .titlesOnly)
        XCTAssertTrue(subject.rules.excludedApps.isEmpty)
        add.performClick(nil)
        XCTAssertEqual(subject.restrictedApps, [S.app])
        XCTAssertEqual(subject.appMode(for: S.app), .titlesOnly)
        let reopened = PreviewPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { _ in S.screens }
        let reopenedPage = render(reopened)
        let restored = try XCTUnwrap(controls(NSPopUpButton.self, in: reopenedPage).first)
        XCTAssertEqual(restored.titleOfSelectedItem, "仅图标和标题")
        XCTAssertTrue(reopenedPage.makeFirstResponder(restored))
        try XCTUnwrap(restored.menu).performActionForItem(at: 0)
        XCTAssertTrue(controls(NSPopUpButton.self, in: reopenedPage).isEmpty)
        XCTAssertTrue(reopened.restrictedApps.isEmpty)
        XCTAssertEqual(defaults.stringArray(forKey: "excludedPreviewBundleIDs"), [])
        XCTAssertEqual(defaults.stringArray(forKey: "titleOnlyPreviewBundleIDs"), [])
        XCTAssertTrue(reopened.policy().allowsPanel(on: S.left.id, bundleID: S.app))
    }

    @MainActor func testStalePickerCannotRelaxAPrivacyRuleAfterPresentation() throws {
        let subject = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        subject.excludeApp(S.app, true)
        let window = render(subject)
        let menu = try XCTUnwrap(controls(NSPopUpButton.self, in: window).first?.menu)
        subject.presentationProtected = true
        subject.presentationProtected = false
        menu.performActionForItem(at: 0)
        XCTAssertEqual(subject.appMode(for: S.app), .excluded)
        XCTAssertTrue(controls(NSPopUpButton.self, in: window).isEmpty)
    }

    @MainActor func testLightAndDarkOffscreenViewsFitTheTwoWidths() throws {
        let subject = PreviewPrivacy(defaults: defaults) { _ in S.screens }
        subject.hideMirrors = true
        subject.excludeDisplay(S.left.id, true)
        subject.excludeDisplay("DF08F204-80D1-4C3D-82AA-313C4905F433", true)
        subject.excludeApp(S.app, true)
        subject.setAppMode(.titlesOnly, for: "org.example." + String(repeating: "LongApp", count: 12))
        var heights: [CGFloat] = []
        for (width, dark) in [(CGFloat(480), false), (CGFloat(340), true)] {
            let window = render(subject, width: width, dark: dark)
            let view = try XCTUnwrap(window.contentView)
            let controls = controls(NSControl.self, in: window)
            XCTAssertEqual(controls.compactMap { $0 as? NSButton }.count, 4)
            let modes = controls.compactMap { ($0 as? NSPopUpButton)?.titleOfSelectedItem }
            XCTAssertEqual(Set(modes), ["完全排除", "仅图标和标题"])
            XCTAssertEqual(controls.compactMap { $0 as? NSSwitch }.count, 6)
            for control in controls {
                XCTAssertTrue(view.bounds.contains(control.convert(control.bounds, to: view)))
            }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: buildFolder.appendingPathComponent(dark ? "privacy-dark.png" : "privacy-light.png"))
            heights.append(view.fittingSize.height)
            XCTAssertFalse(window.isVisible)
        }
        XCTAssertGreaterThan(heights[1], heights[0])
    }
}
