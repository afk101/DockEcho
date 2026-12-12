import Foundation

enum ProjectMenuPreference {
    static let pinningKey = "projectMenuPinning"
    static let pinsPrefix = "pinnedProjects."
    static let cursorID = "com.todesktop.230313mzl4w4u92"
    static let xcodeID = "com.apple.dt.Xcode"
    static let supportedIDs = [VSCodeHistoryLayout.bundleID, cursorID, xcodeID, TrashMenuConstants.finderID]
    static let workspaceExtension = "code-workspace"
    static let xcodeExtensions = ["xcodeproj", "xcworkspace"]
    static let packageManifest = "Package.swift"
}
