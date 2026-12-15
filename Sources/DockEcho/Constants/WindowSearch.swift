import Foundation

enum WindowSearchDefaults {
    static let enabled = "windowSearchEnabled"
    static let frontOnly = "windowSearchFrontOnly"
    static let rankMatches = "windowSearchRankMatches"
    static let highlightMatches = "windowSearchHighlightMatches"
    static let moveHere = "windowSearchMoveHere"
    static let minimize = "windowSearchMinimize"
    static let location = "windowSearchLocation"
    static let locationTitle = "位置示意"
    static let locationHelp = "小框标出窗口在所属屏幕的位置，不抓屏。最小化或跨屏时不显示。"
    static let enabledByDefault = false
    static let frontOnlyByDefault = false
    static let rankByDefault = true
    static let rankTitle = "按匹配程度排序"
    static let rankHelp = "完全匹配的窗口排在最前，其次是开头匹配。选中一行后，新结果排在末尾。"
    static let highlightByDefault = true
    static let highlightTitle = "突出显示匹配文字"
    static let highlightHelp = "在应用名和窗口标题中标出搜到的字。"
    static let moveHereByDefault = false
    static let moveTitle = "⌥回车移至本屏"
    static let moveHelp = "按 Option 和回车，将另一屏的普通窗口移到打开搜索的屏幕。撤销沿用“通用”中的跨屏移动设置。"
    static let minimizeByDefault = false
    static let minimizeTitle = "允许最小化所选窗口"
    static let minimizeHelp = "点“最小化”或按 ⌃回车（Control + 回车）收起所选窗口，留在搜索框继续查找。"
    static let minimizeAction = "最小化所选窗口"
    static let minimizeButton = "最小化  ⌃↩"
    static let minimizeReadInterval: TimeInterval = 0.05
    static let minimizeSettle: TimeInterval = 0.6
    static let untitled = "无标题窗口"
    static let menuTitle = "搜索窗口…"
    static let localFilterKey = "1"
    static let minimizedFilterKey = "2"
    static let elementTimeout: Float = 0.2
    static let concurrentReads = 6
}

extension UserDefaults {
    var windowSearchEnabled: Bool {
        object(forKey: WindowSearchDefaults.enabled) as? Bool ?? WindowSearchDefaults.enabledByDefault
    }

    var windowSearchFrontOnly: Bool {
        object(forKey: WindowSearchDefaults.frontOnly) as? Bool ?? WindowSearchDefaults.frontOnlyByDefault
    }

    var windowSearchRankMatches: Bool {
        object(forKey: WindowSearchDefaults.rankMatches) as? Bool ?? WindowSearchDefaults.rankByDefault
    }

    var windowSearchHighlightMatches: Bool {
        object(forKey: WindowSearchDefaults.highlightMatches) as? Bool ?? WindowSearchDefaults.highlightByDefault
    }

    var windowSearchLocation: WindowSearchLocationMode {
        string(forKey: WindowSearchDefaults.location).flatMap(WindowSearchLocationMode.init(rawValue:)) ?? .off
    }

    var windowSearchMoveHere: Bool {
        object(forKey: WindowSearchDefaults.moveHere) as? Bool ?? WindowSearchDefaults.moveHereByDefault
    }

    var windowSearchMinimize: Bool {
        object(forKey: WindowSearchDefaults.minimize) as? Bool ?? WindowSearchDefaults.minimizeByDefault
    }
}

enum WindowSearchLayout {
    static let minimum = CGSize(width: 288, height: 162)
    static let width: CGFloat = 572
    static let compactWidth: CGFloat = 500
    static let header: CGFloat = 58
    static let footer: CGFloat = 36
    static let inset: CGFloat = 8
    static let row: CGFloat = 54
    static let rows: CGFloat = 6
    static let headingSize: CGFloat = 19
    static let icon: CGFloat = 32
    static let labelGap: CGFloat = 2
    static let cornerRadius: CGFloat = 8
    static let horizontalInset: CGFloat = 16
    static let highlightOpacity: CGFloat = 0.20
    static let matchOpacity: CGFloat = 0.75
}

enum WindowSearchLocationMode: String, CaseIterable {
    case off, duplicates, all

    var title: String {
        switch self {
        case .off: return "关闭"
        case .duplicates: return "仅同名"
        case .all: return "全部"
        }
    }
}

enum WindowSearchLocationLayout {
    static let size = CGSize(width: 42, height: 28)
    static let minimumRowWidth: CGFloat = 360
    static let stroke: CGFloat = 1.25
    static let radius: CGFloat = 3
    static let windowRadius: CGFloat = 1
    static let padding: CGFloat = 2.5
    static let minimumWindowSide: CGFloat = 3
    static let minimumScreenSide = 2 * padding + minimumWindowSide
    static let positions = [["左下方", "下方", "右下方"], ["左侧", "中央", "右侧"], ["左上方", "上方", "右上方"]]
}
