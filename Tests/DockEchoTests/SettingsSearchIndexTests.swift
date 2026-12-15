import XCTest
@testable import DockEcho

final class SettingsSearchIndexTests: XCTestCase {
    func testSearchAnnouncementsUseStaticSourceNumbersInsteadOfAppNames() throws {
        for (index, option) in ProjectMenuPreference.recentOptions.enumerated() {
            let item = try XCTUnwrap(SettingsSearchIndex.item("recent-" + option.id))
            XCTAssertEqual(item.announcementTitle, "最近项目来源 \(index + 1)")
        }
        XCTAssertEqual(SettingsSearchIndex.item("login")?.announcementTitle, "登录时启动")
    }

    func testUniquePublicIDsAndReachableDependencies() {
        let rows = SettingsSearchIndex.items
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        XCTAssertEqual(Set(rows.map(\.label)).count, rows.count)
        XCTAssertEqual(Set(rows.compactMap(\.category)), Set(SettingsCategory.allCases))
        for row in rows {
            XCTAssertTrue(SettingsSearchIndex.results(for: row.title).contains { $0.id == row.id }, row.title)
            var visited = Set([row.key])
            var parent = row.parent
            while let key = parent {
                guard let entry = SettingsSearchIndex.item(key), visited.insert(entry.key).inserted else {
                    XCTFail("Missing or circular dependency: \(key)")
                    break
                }
                parent = entry.parent
            }
        }
    }

    func testDuplicateTitlesAndAllTermsStayWithinTheirScope() {
        let both = SettingsSearchIndex.results(for: "显示延迟")
        XCTAssertEqual(both.map(\.key), ["preview-delay", "folder-delay"])
        XCTAssertEqual(both.map(\.path), ["窗口预览", "文件与暂存 › 文件夹"])
        XCTAssertEqual(SettingsSearchIndex.results(for: "显示延迟", in: .files).map(\.key), ["folder-delay"])
        XCTAssertEqual(SettingsSearchIndex.results(for: "延迟　预览 显示").map(\.key), ["preview-delay"])
        XCTAssertEqual(SettingsSearchIndex.results(for: "文件夹  显示延迟").map(\.key), ["folder-delay"])
        XCTAssertTrue(SettingsSearchIndex.results(for: "显示延迟", in: .projects).isEmpty)
        XCTAssertTrue(SettingsSearchIndex.results(for: "  \n　\t").isEmpty)
        XCTAssertTrue(SettingsSearchIndex.results(for: "/Users/项目/工作区").isEmpty)
        XCTAssertEqual(SettingsSearchIndex.results(for: "ｖｓＣｏｄｅ").first?.title, "VS Code 正式版")
        XCTAssertEqual(SettingsSearchIndex.results(for: "选择显示器").first?.key, "screen")
        XCTAssertEqual(SettingsSearchIndex.results(for: "组名").prefix(2).map(\.key), ["group-name", "pin-name"])
        XCTAssertEqual(SettingsSearchIndex.results(for: "删除组").map(\.key), ["delete-group", "delete-pins"])
        XCTAssertEqual(SettingsSearchIndex.results(for: "组名 启动组").first?.key, "group-name")
        XCTAssertEqual(SettingsSearchIndex.results(for: "组名 工具集").first?.key, "pin-name")
    }

    func testCurrentFeatureAliasesAndFifthRoundContracts() {
        let examples = ["唤醒": "awake", "自动留边例外": "fit-exceptions", "强调色短线": "active-mark",
                        "最小化按钮": "minimize", "上下并排": "pair-side", "逐屏 隐藏 运行应用": "running-exclusions",
                        "右键固定应用": "copy-pin", "项目搜索": "quick-pick", "暂存 空格预览": "tray-preview",
                        "文件夹 副本常用目录": "shelf", "窗口搜索 移到本屏": "move-here",
                        "仅图标和标题": "exclude-app", "不显示所选应用的窗口": "exclude-app", "完全排除": "exclude-app",
                        "位置示意图": "window-location", "固定窗口快捷键": "window-pin-shortcut",
                        "pinned windows": "window-pin-shortcut", "启动组入口": "launch-group-dock-entry", "⌘f": "search"]
        for (query, key) in examples {
            XCTAssertEqual(SettingsSearchIndex.results(for: query).first?.id, "dockecho.settings." + key, query)
        }
        XCTAssertEqual(SettingsSearchIndex.item("window-pin-shortcut")?.category, .system)
        XCTAssertEqual(SettingsSearchIndex.item("launch-group-dock-entry")?.category, .projects)
    }
}
