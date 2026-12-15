import AppKit
import XCTest
@testable import DockEcho

final class NativeFullScreenTests: XCTestCase {
    private let a = CGRect(x: -1440, y: -80, width: 1440, height: 900)
    private let b = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    private var screens: [MoveDisplay] {
        [MoveDisplay(id: 1, key: "A", frame: a, visible: a), MoveDisplay(id: 2, key: "B", frame: b, visible: b)]
    }

    private func row(_ frame: CGRect, id: CGWindowID = 45) -> [String: Any] {
        [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid_t(201),
         kCGWindowLayer as String: 0, kCGWindowIsOnscreen as String: true, kCGWindowAlpha as String: 1.0,
         kCGWindowBounds as String: frame.dictionaryRepresentation]
    }

    func testSameAppOnBothScreensRequiresExactPositiveWindowEvidence() {
        let rows = [row(a), row(b, id: 46)]
        for flag: Bool? in [true, false, nil] {
            let result = NativeFullScreenWindow.confirmed(in: rows, on: screens) {
                $0.matches(owner: 201, window: 45, bounds: a, minimized: false, fullScreen: flag)
            }
            XCTAssertEqual(result, flag == true ? [1] : [])
        }
        XCTAssertEqual(NativeFullScreenWindow.confirmed(in: rows, on: screens.reversed()) { _ in true }, [1, 2])
        XCTAssertEqual(NativeFullScreenWindow.confirmed(in: rows, on: [screens[1]]) { $0.id == 45 }, [])
    }

    func testMismatchedOwnerIDFrameOrUncertainStateCannotHide() throws {
        let sample = try XCTUnwrap(NativeFullScreenWindow(row(a)))
        XCTAssertFalse(sample.matches(owner: 202, window: 45, bounds: a, minimized: false, fullScreen: true))
        XCTAssertFalse(sample.matches(owner: 201, window: 46, bounds: a, minimized: false, fullScreen: true))
        for bounds in [nil, b, a.offsetBy(dx: 1, dy: 0)] {
            XCTAssertFalse(sample.matches(owner: 201, window: 45, bounds: bounds, minimized: false, fullScreen: true))
        }
        for minimized: Bool? in [true, nil] {
            XCTAssertFalse(sample.matches(owner: 201, window: 45, bounds: a, minimized: minimized, fullScreen: true))
        }
    }

    func testOffSpaceTransparentSpanningAndTiledWindowsNeverTriggerAX() {
        var invalid = [row(a, id: 0), row(a.offsetBy(dx: 1, dy: 0)), row(a.union(b)),
                       row(a.divided(atDistance: a.width / 2, from: .minXEdge).slice), row(a.insetBy(dx: 0, dy: 25))]
        for (key, value): (CFString, Any) in [(kCGWindowOwnerPID, getpid()), (kCGWindowLayer, 1),
                                               (kCGWindowIsOnscreen, false), (kCGWindowAlpha, 0.0)] {
            var other = row(a)
            other[key as String] = value
            invalid.append(other)
            other[key as String] = nil
            invalid.append(other)
        }
        let fail: (NativeFullScreenWindow) -> Bool = { _ in XCTFail("不应查询此窗口"); return true }
        XCTAssertTrue(NativeFullScreenWindow.confirmed(in: invalid, on: screens, verify: fail).isEmpty)
        XCTAssertTrue(NativeFullScreenWindow.confirmed(in: [row(a)], on: [screens[0], screens[0]], verify: fail).isEmpty)
    }
}
