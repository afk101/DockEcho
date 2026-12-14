enum TrayPreviewDefaults {
    static let enabledKey = "fileTrayPreviewWithSpace"
    static let enabled = false
    static let selectionOnlyKey = "fileTrayPreviewSelectionOnly"
    static let selectionOnly = true
    static let refreshNanoseconds = UInt64(FolderFileLayout.refreshInterval * 1_000_000_000)
}
