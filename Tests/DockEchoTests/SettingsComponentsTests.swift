import SwiftUI
import XCTest
@testable import DockEcho

final class SettingsComponentsTests: XCTestCase {
    @MainActor func testNarrowSettingsPageWrapsLongDescriptions() {
        _ = NSApplication.shared
        let width: CGFloat = 340
        func size(_ detail: String) -> CGSize {
            NSHostingView(rootView: SettingsGroup("窗口") {
                SettingsToggle("显示窗口预览", detail: detail, isOn: .constant(true))
                Divider()
                SettingsRow("默认操作") { Button("更改…") {} }
            }.frame(width: width)).fittingSize
        }
        let compact = size("指向图标时显示。")
        let wrapped = size("指向程序坞的应用图标时，按显示器分组显示所有窗口。仅需查看当前显示器的窗口时，可关闭其他分组。")
        XCTAssertEqual(wrapped.width, width)
        XCTAssertGreaterThan(wrapped.height, compact.height)
    }
}
