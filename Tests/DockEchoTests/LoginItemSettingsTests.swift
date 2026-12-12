import XCTest
@testable import DockEcho

final class LoginItemSettingsTests: XCTestCase {
    @MainActor func testServiceOwnsChoiceAcrossReopenAndExternalChanges() {
        var saved = LoginItemService.Status.disabled
        var calls: [Bool] = []
        let service = LoginItemService(status: { saved }, setEnabled: {
            calls.append($0)
            saved = $0 ? .enabled : .disabled
        }, openSettings: { false })
        let login = LoginItemSettings(service: service)
        XCTAssertEqual(login.status, .disabled)
        XCTAssertTrue(calls.isEmpty)
        login.setEnabled(true)
        login.setEnabled(true)
        XCTAssertNil(login.error)
        let reopened = LoginItemSettings(service: service)
        XCTAssertEqual(reopened.status, .enabled)
        reopened.setEnabled(false)
        XCTAssertEqual(LoginItemSettings(service: service).status, .disabled)
        saved = .requiresApproval
        login.refresh()
        XCTAssertEqual(login.status, .requiresApproval)
        saved = .enabled
        login.refresh()
        XCTAssertEqual(login.status, .enabled)
        XCTAssertEqual(calls, [true, false])
    }

    @MainActor func testApprovalIsNotSuccessAndCanBeRevoked() {
        var saved = LoginItemService.Status.disabled
        var opens = 0
        let login = LoginItemSettings(service: .init(status: { saved }, setEnabled: {
            saved = $0 ? .requiresApproval : .disabled
            if $0 { throw CocoaError(.fileWriteNoPermission) }
        }, openSettings: { opens += 1; return true }))
        login.setEnabled(true)
        XCTAssertEqual(login.status, .requiresApproval)
        XCTAssertNil(login.error)
        XCTAssertEqual(opens, 0)
        login.openSettings()
        XCTAssertEqual(opens, 1)
        login.setEnabled(false)
        XCTAssertEqual(login.status, .disabled)
    }

    @MainActor func testDenialUnchangedStatusAndUnavailableNeverFakeASuccess() {
        var saved = LoginItemService.Status.disabled
        var calls = 0
        let login = LoginItemSettings(service: .init(status: { saved }, setEnabled: { enabled in
            calls += 1
            if enabled { throw CocoaError(.fileWriteNoPermission) }
        }, openSettings: { true }))
        login.setEnabled(true)
        XCTAssertNotNil(login.error)
        XCTAssertEqual(login.status, .disabled)
        saved = .enabled
        login.setEnabled(false)
        XCTAssertEqual(login.status, .enabled)
        XCTAssertNotNil(login.error)
        saved = .unavailable
        login.setEnabled(true)
        XCTAssertEqual(login.status, .unavailable)
        XCTAssertEqual(calls, 2)
    }

    @MainActor func testLegacyEntryOnlyOpensOnClickAndHasAFallback() {
        var opened: [URL] = []
        let login = LoginItemSettings(service: .legacy { opened.append($0); return false })
        login.setEnabled(true)
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(login.status, .legacy)
        login.openSettings()
        XCTAssertEqual(opened, [LoginItemConstants.legacyURL, LoginItemConstants.usersPane])
        XCTAssertNotNil(login.error)
        opened = []
        let supported = LoginItemSettings(service: .legacy { opened.append($0); return true })
        supported.openSettings()
        XCTAssertEqual(opened, [LoginItemConstants.legacyURL])
        XCTAssertNil(supported.error)
    }
}
