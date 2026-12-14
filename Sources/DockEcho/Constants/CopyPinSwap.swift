enum CopyPinSwapDefaults {
    static let enabled = "copyPinSwapEnabled"
    static let wholeSet = "copyPinSwapWholeSet"
    static let firstSlots = ShortcutConstants.pinCodes.count
    static let menuTitle = "交换位置"
    static let shared = "共用此组的屏幕同步"
    static let limited = "仅列前 \(firstSlots) 位，可在设置中选整组"
    static let failed = "未能交换位置，请核对工具集后重试。"
}
