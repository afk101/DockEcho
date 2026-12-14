import Foundation

enum WindowSearchDefaults {
    static let enabled = "windowSearchEnabled"
    static let frontOnly = "windowSearchFrontOnly"
    static let moveHere = "windowSearchMoveHere"
    static let enabledByDefault = false
    static let frontOnlyByDefault = false
    static let moveHereByDefault = false
    static let moveTitle = "⌥回车移至本屏"
    static let moveHelp = "按 Option 和回车，将另一屏的普通窗口移到打开搜索的屏幕。撤销沿用“通用”中的跨屏移动设置。"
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

    var windowSearchMoveHere: Bool {
        object(forKey: WindowSearchDefaults.moveHere) as? Bool ?? WindowSearchDefaults.moveHereByDefault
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
}

enum WindowSearchLocationMode: String, CaseIterable {
    case off, duplicates, all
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
