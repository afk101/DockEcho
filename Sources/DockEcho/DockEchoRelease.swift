import Foundation

enum DockEchoRelease: Equatable {
    case available(String)
    case upToDate
    case notPublished
    case unavailable

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? ReleaseConstants.fallbackVersion
    }

    /// GitHub redirects /releases/latest to a release tag or to the empty releases page.
    /// Only request the headers when the user asks. Never download an installer.
    static func check() async -> DockEchoRelease {
        var request = URLRequest(url: ReleaseConstants.latestURL, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: ReleaseConstants.timeout)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return .unavailable }
        return result(status: http.statusCode, url: http.url, current: currentVersion)
    }

    static func result(status: Int, url: URL?, current: String) -> DockEchoRelease {
        guard status == 200, let url else { return .unavailable }
        if url == ReleaseConstants.releasesURL { return .notPublished }
        let tag = url.lastPathComponent
        // Only accept the vX.Y.Z tags produced by scripts/release.sh from our repository.
        let version = String(tag.dropFirst())
        guard tag.hasPrefix("v"), version.range(of: ReleaseConstants.versionPattern, options: .regularExpression) != nil,
              url == ReleaseConstants.releasesURL.appendingPathComponent("tag").appendingPathComponent(tag)
        else { return .unavailable }
        return version.compare(current, options: .numeric) == .orderedDescending ? .available(tag) : .upToDate
    }
}
