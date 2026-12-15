import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class NotificationBadgeViewTests: XCTestCase {
    private let suite = UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let app = DockItem(id: TrashMenuConstants.finderID, url: TrashMenuConstants.finderURL,
                               name: "访达", isRunning: true, kind: .app)

    override func tearDown() {
        MainActor.assumeIsolated { defaults.removePersistentDomain(forName: suite) }
    }

    private func icons(_ items: [DockItem]) -> IconsView {
        _ = NSApplication.shared
        let view = IconsView(frame: NSRect(x: 0, y: 0, width: 480, height: 160))
        view.defaults = defaults
        view.configure(items: items, settings: DockSettings(),
                       style: DockStyle(appearance: DockAppearance(showsWindowCounts: true)))
        return view
    }

    private func tiles(_ view: IconsView) throws -> [CALayer] {
        let layers = try XCTUnwrap(view.layer?.sublayers).filter { $0.contents != nil }
        XCTAssertEqual(layers.count, view.items.count)
        return layers
    }

    private func image(_ tile: CALayer) throws -> CGImage {
        try XCTUnwrap(tile.contents) as! CGImage
    }

    func testSameIDDoesNotLeakEvenWhenTheBundleAliasIsOverwritten() throws {
        let fixtures = ToolApplications()
        defer { fixtures.clean() }
        let peer = DockItem(id: app.id, url: try fixtures.make("另一个安装", identifier: app.id),
                            name: app.name, isRunning: true, kind: .app)
        let view = icons([app, peer])
        let layers = try tiles(view)
        let plain = try layers.map(image)
        for mode in [NotificationBadgeMode.number, .dot] {
            view.updateBadges([app.id: "42", peer.url.path: "42"], mode: mode)
            XCTAssertTrue(try image(layers[0]) === plain[0])
            XCTAssertFalse(try image(layers[1]) === plain[1])
            view.updateBadges([app.id: "42", app.url.path: "7", peer.url.path: "42"], mode: mode)
            XCTAssertFalse(try image(layers[0]) === plain[0])
            view.updateBadges([app.id: "42"], mode: mode)
            for i in layers.indices {
                let expected = try XCTUnwrap(IconCache.raster(for: view.items[i], points: 64,
                                                              scale: layers[i].contentsScale, badge: nil))
                XCTAssertTrue(try image(layers[i]) === expected)
            }
        }
    }

    func testSymbolUsesTheExactAppPathAndCannotMarkAFolder() throws {
        let folder = DockItem(id: "folder", url: app.url, name: "文件夹", isRunning: false, kind: .folder)
        let view = icons([app, folder])
        let layers = try tiles(view)
        let plain = try layers.map(image)
        view.updateBadges([app.id: "•", "/other.app": "•"], mode: .dot, includeSystemDots: true)
        XCTAssertTrue(try image(layers[0]) === plain[0])
        view.updateBadges([app.url.path: "•"], mode: .dot, includeSystemDots: true)
        XCTAssertFalse(try image(layers[0]) === plain[0])
        XCTAssertTrue(try image(layers[1]) === plain[1])
    }

    func testFinalStateOnlyChangesTheApplicationBitmap() throws {
        defaults.set(true, forKey: FileTrayConstants.enabledKey)
        let tray = try XCTUnwrap(DockModel.fileTrayItem(defaults: defaults))
        let view = icons([app, tray])
        let layers = try tiles(view)
        let tile = layers[0]
        let emptyTray = try image(layers[1])
        XCTAssertTrue(view.fileTray.tray.store.add([URL(fileURLWithPath: #filePath)]))
        let fullTray = try image(layers[1])
        XCTAssertFalse(fullTray === emptyTray)
        view.updateWindowCounts([app.id: 12])
        let count = try XCTUnwrap(tile.sublayers?.first)
        let first = [app.url.path: "99+"], next = [app.url.path: "1,234"]
        view.updateBadges(first)
        let number = try image(tile)
        view.updateBadges(next)
        XCTAssertFalse(try image(tile) === number)
        view.updateBadges(next, mode: .dot)
        let dot = try image(tile)
        // 另一块屏可能已经替换共享缓存，不能靠缓存命中掩盖重复绘制。
        _ = IconCache.raster(for: app, points: 64, scale: tile.contentsScale, badge: "8")
        view.updateBadges(first, mode: .dot)
        XCTAssertTrue(try image(tile) === dot)
        view.updateBadges(first, mode: .hidden)
        let plain = try image(tile)
        XCTAssertFalse(plain === dot)
        view.updateBadges([app.url.path: "0"], mode: .dot)
        view.updateBadges([:], mode: .number)
        XCTAssertTrue(try image(tile) === plain)
        XCTAssertTrue(try image(layers[1]) === fullTray)
        XCTAssertTrue(tile.sublayers?.first === count)
        XCTAssertEqual(try tiles(view), layers)
        XCTAssertTrue(tile.animationKeys()?.isEmpty ?? true)
    }
}
