import Foundation

enum PreviewScope: String, CaseIterable {
    case all, local
    var title: String { self == .all ? "全部屏幕" : "仅本屏" }
}

enum PreviewMode: String, CaseIterable {
    case automatic, thumbnails, list
    var title: String {
        switch self {
        case .automatic: return "自动"
        case .thumbnails: return "缩略图"
        case .list: return "标题列表"
        }
    }
}

enum PreviewSize: Int, CaseIterable {
    case small = 160, medium = 220, large = 300
    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
}

enum PreviewSort: String, CaseIterable {
    case system, title
    var label: String { self == .system ? "系统顺序" : "窗口标题" }
}

enum PreviewMinimizeVisibility: String {
    case hover, always
}

enum PreviewRefreshRate: Int, CaseIterable {
    case once = 1, twice = 2

    var interval: TimeInterval { 1 / Double(rawValue) }
    var label: String { "\(rawValue) 次/秒" }
}

enum PairRatio: String, CaseIterable {
    case halves, currentTwoThirds

    var label: String { self == .halves ? "各占一半" : "当前窗口占约 ⅔" }
}

extension PairSide {
    var label: String { label(for: .halves) }

    func label(for ratio: PairRatio) -> String {
        switch self {
        case .left: return "左侧"
        case .right: return "右侧"
        case .top: return ratio == .halves ? "上半" : "上方"
        case .bottom: return ratio == .halves ? "下半" : "下方"
        }
    }

    func menuHelp(for ratio: PairRatio) -> String {
        let positions = "所选窗口在\(label(for: ratio))，当前窗口在\(opposite.label(for: ratio))"
        return positions + (ratio == .halves ? "。" : "，占约 ⅔。")
    }

    var menuTitle: String {
        switch self {
        case .left, .right: return PreviewDefaults.pairMenuTitle
        case .top: return "与当前窗口上下排列（所选在上）"
        case .bottom: return "与当前窗口上下排列（所选在下）"
        }
    }
}

enum PreviewDefaults {
    static let enabled = GeneralPreference.showWindowPreviews.key       // Keep the original menu preference.
    static let delay = "windowPreviewDelay"
    static let skipSingle = "windowPreviewSkipSingle"
    static let scope = "windowPreviewScope"
    static let scopeTitle = "范围"
    static let mode = "windowPreviewLayout"
    static let size = "windowPreviewSize"
    static let sort = "windowPreviewSort"
    static let minimizedLast = "windowPreviewMinimizedLast"
    static let minimizedLastTitle = "最小化窗口放在本组末尾"
    static let magnify = "windowPreviewMagnify"
    static let refreshZoom = "windowPreviewRefreshZoom"
    static let refreshZoomTitle = "低频刷新放大的预览"
    static let zoomRefreshRate = "windowPreviewZoomRefreshRate"
    static let zoomRateTitle = "刷新频率"
    static let defaultZoomRate = PreviewRefreshRate.once
    static let minimizeEnabled = "windowPreviewMinimizeEnabled"
    static let minimizeVisibility = "windowPreviewMinimizeVisibility"
    static let minimizeTitle = "最小化／还原按钮"
    static let showCrossDisplayActions = "windowPreviewShowCrossDisplayActions"
    static let crossDisplayActionsByDefault = true
    static let crossDisplaySection = "跨屏操作"
    static let crossDisplayActionsTitle = "显示跨屏窗口动作"
    static let clickTitle = "单击默认动作"
    static let moveHere = "移到本屏"
    static let switchInPlace = "在原屏切换"
    static let originalFirst = "windowPreviewOriginalFirst"
    static let undoTileTitle = "还原平铺前大小与位置"
    static let undoTileHelp = "仅还原这扇窗口上一次在本屏的平铺或填满。"
    static let tileSelectionLifetime: TimeInterval = 1
    static let tileStateAttributes = ["AXTiled", "AXIsTiled", "AXWindowTiled", "AXWindowTilingState"]
    static let pairEnabled = "windowPreviewPairEnabled"
    static let pairSide = "windowPreviewSelectedSide"
    static let pairRatio = "windowPreviewPairRatio"
    static let defaultPairSide = PairSide.right
    static let defaultPairRatio = PairRatio.halves
    static let pairMenuTitle = "与当前窗口并排"
    static let pairSideTitle = "所选窗口的位置"
    static let pairRatioTitle = "比例"
    static let pairRatioHelp = "选择 ⅔ 时，打开预览前正在使用的窗口更宽或更高。"
    static let pairBottomClearance: CGFloat = 1

    static let enabledByDefault = GeneralPreference.showWindowPreviews.defaultValue
    static let delaySeconds: TimeInterval = 0.3
    static let delays: [TimeInterval] = [0, 0.15, delaySeconds, 0.5, 0.8, 1]
    static let defaultScope = PreviewScope.all
    static let defaultMode = PreviewMode.automatic
    static let defaultSize = PreviewSize.medium
    static let defaultSort = PreviewSort.system
    // Opt-in flags default to false, as returned by UserDefaults.bool(forKey:).
}

extension PreviewPanelConstants {
    static let edge: CGFloat = 8
    static let padding: CGFloat = 10
    static let header: CGFloat = 32
    static let rowGap: CGFloat = 6
    static let groupGap: CGFloat = 16
    static let tileGap: CGFloat = 10
    static let scrollGutter: CGFloat = 16
    static let minimumWidth: CGFloat = 188
    static let listWidth: CGFloat = 360
    static let listHeight: CGFloat = 50
    static let maxAutomaticTiles = 8
    static let tileFooter: CGFloat = 42
    static let tileInset: CGFloat = 8
    static let tileRadius: CGFloat = 10
    static let imageRatio: CGFloat = 0.62
    static let iconSide: CGFloat = 30
    static let fallbackSide: CGFloat = 60
    static let buttonSide: CGFloat = 24
    static let buttonGap: CGFloat = 4
    static let actionRow: CGFloat = buttonSide + buttonGap
    static let actionPadding: CGFloat = 12
    static let minimizeCheckInterval: TimeInterval = 0.5
    static let titleHeight: CGFloat = 18
    static let captionSeparator = " · "
    static let captionOpacity: CGFloat = 0.78
    static let captionHeight: CGFloat = 16
}

enum PreviewZoomConstants {
    static let delay: TimeInterval = 0.35
    static let maxSide: CGFloat = 440
    static let minimumSide: CGFloat = 144
    static let margin: CGFloat = 6
}
