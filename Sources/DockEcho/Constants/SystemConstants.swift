import Foundation

enum ReleaseConstants {
    static let releasesURL = URL(string: "https://github.com/afk101/DockEcho/releases")!
    static let latestURL = releasesURL.appendingPathComponent("latest")
    static let timeout: TimeInterval = 12
    static let versionPattern = #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#
    static let fallbackVersion = "1.2.2"
}
