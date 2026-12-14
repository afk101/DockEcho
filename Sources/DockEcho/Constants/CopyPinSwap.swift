enum CopyPinSwapDefaults {
    static let enabled = "copyPinSwapEnabled"
    static let wholeSet = "copyPinSwapWholeSet"
    static let firstSlots = ShortcutConstants.pinCodes.count
    static let menuTitle = "交换位置"
    static let shared = "共用此组的屏幕同步"
    static let limited = "仅列前 \(firstSlots) 位，可在设置中选整组"
    static let failed = "未能交换位置，请核对工具集后重试。"
    static let title = "允许右键交换位置"
    static let searchKey = "copy-pin-swap"
    static let aliases = "副本 固定应用 互换位置 调整顺序 排序"
    static let rangeTitle = "交换目标范围"
    static let rangeKey = "copy-pin-swap-range"
    static let rangeAliases = "前 9 位 整组 槽位 编号 失效"
    static let firstLabel = "前 \(firstSlots) 位"
    static let allLabel = "整组"
}
