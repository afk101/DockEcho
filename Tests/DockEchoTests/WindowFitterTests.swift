import AppKit
import XCTest
@testable import DockEcho

@MainActor
final class WindowFitterTests: XCTestCase {
    private enum Change: CaseIterable { case pid, process, bundle, exception, master, pressed, reservation }
    private enum Step: Equatable { case queued, windows, frame, position, size }
    private let id = "org.example.Editor"

    /// The real worker queue and main-thread gates run here. Only the AX operations
    /// are stand-ins; no AX messages are sent to an application.
    private func run(_ edge: DockOrientation = .left, change: Change? = nil, at step: Step? = nil,
                     initial: [String: Any] = [:], foreign: Bool = false,
                     acceptsPosition: Bool = true, snapped: Bool = true) throws -> [Step] {
        let suite = "DockEcho.WindowFitter." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (key, value) in initial { defaults.set(value, forKey: key) }
        let fitter = WindowFitter(defaults: defaults)
        let owner = WindowSearchApp(pid: 912341, bundleID: id, name: "编辑器")
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 700)
        let region = DockReservation(screenFrame: screen, visibleFrame: screen, orientation: edge, inset: 50)
        let height = try XCTUnwrap(NSScreen.screens.first?.frame.height)
        let frame = CGRect(x: -1000, y: height - 600, width: 1000, height: 600)
        fitter.ready = { true }
        fitter.frontmost = { owner }
        fitter.reservations = { [region] }
        var steps = [Step]()

        func record(_ event: Step) {
            if event != .queued { steps.append(event) }
            guard step == event, let change else { return }
            switch change {
            case .pid:
                fitter.frontmost = { WindowSearchApp(pid: owner.pid + 1, bundleID: owner.bundleID, name: owner.name) }
            case .process:
                fitter.frontmost = { WindowSearchApp(pid: owner.pid, bundleID: owner.bundleID, name: owner.name,
                                                      process: .current) }
            case .bundle:
                fitter.frontmost = { WindowSearchApp(pid: owner.pid, bundleID: "org.example.B", name: owner.name) }
            case .exception: defaults.set([owner.bundleID], forKey: FitExceptions.key)
            case .master: defaults.set(false, forKey: GeneralPreference.keepWindowsClearOfDock.key)
            case .pressed: fitter.ready = { false }
            case .reservation: fitter.reservations = { [] }
            }
        }
        fitter.access.windows = { pid in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(pid, owner.pid)
            DispatchQueue.main.sync { record(.windows) }
            return [AXUIElementCreateApplication(foreign ? pid + 1 : pid)]
        }
        fitter.access.frame = { _ in
            DispatchQueue.main.sync { record(.frame) }
            return snapped ? frame : frame.insetBy(dx: 10, dy: 10)
        }
        fitter.access.position = { _, origin in
            XCTAssertEqual(origin, CGPoint(x: -950, y: frame.minY))
            DispatchQueue.main.sync { record(.position) }
            return acceptsPosition
        }
        fitter.access.size = { _, size in
            XCTAssertEqual(size, edge == .bottom ? CGSize(width: 1000, height: 550) : CGSize(width: 950, height: 600))
            DispatchQueue.main.sync { record(.size) }
            return true
        }
        defer { fitter.access = WindowFitAccess() }
        fitter.tick()
        record(.queued)
        let deadline = Date().addingTimeInterval(2)
        while fitter.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertFalse(fitter.busy)
        return steps
    }

    func testExcludedDisabledOrUnreadableSkipsEvenTheWindowList() throws {
        XCTAssertEqual(try run(initial: [FitExceptions.key: [id]]), [])
        XCTAssertEqual(try run(initial: [FitExceptions.key: 1]), [])
        XCTAssertEqual(try run(initial: [GeneralPreference.keepWindowsClearOfDock.key: false]), [])
        XCTAssertEqual(try run(foreign: true), [.windows])
    }

    func testOtherAppsKeepTheirThreeEdgesRegardlessOfPreviewSettings() throws {
        let independent: [String: Any] = [FitExceptions.key: ["org.example.A"], PreviewPrivacyKeys.applications: [id],
                                           PreviewPrivacyKeys.presentation: true]
        XCTAssertEqual(try run(.bottom, initial: independent), [.windows, .frame, .size])
        XCTAssertEqual(try run(.left, initial: independent), [.windows, .frame, .position, .size])
        XCTAssertEqual(try run(.right, initial: independent), [.windows, .frame, .size])
        XCTAssertEqual(try run(snapped: false), [.windows, .frame])
        XCTAssertEqual(try run(acceptsPosition: false), [.windows, .frame, .position])
    }

    func testRevalidateBeforeEnumerationFrameMoveAndResize() throws {
        for change in Change.allCases {
            XCTAssertEqual(try run(change: change, at: .queued), [], "\(change)")
            XCTAssertEqual(try run(change: change, at: .windows), [.windows], "\(change)")
            XCTAssertEqual(try run(change: change, at: .frame), [.windows, .frame], "\(change)")
            XCTAssertEqual(try run(change: change, at: .position), [.windows, .frame, .position], "\(change)")
        }
        for edge in [DockOrientation.bottom, .right] {
            XCTAssertEqual(try run(edge, change: .exception, at: .frame), [.windows, .frame])
            XCTAssertEqual(try run(edge, change: .pid, at: .frame), [.windows, .frame])
        }
    }
}
