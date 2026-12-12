import Foundation

enum DockEchoRelease: Equatable {
    case available(String)
    case upToDate
    case notPublished
    case unavailable

    static var currentVersion: String {
        // A command-line host such as XCTest has its own, unrelated version.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return ReleaseConstants.fallbackVersion }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? ReleaseConstants.fallbackVersion
    }

    /// GitHub redirects /releases/latest to a release tag or to the empty releases page.
    /// Only request the headers when the user asks. Never download an installer.
    static func check(current: String = currentVersion,
                      load: (URLRequest) async throws -> URLResponse = loadHeaders) async -> DockEchoRelease {
        guard let http = try? await load(headerRequest(ReleaseConstants.latestURL)) as? HTTPURLResponse
        else { return .unavailable }
        return result(status: http.statusCode, url: http.url, current: current)
    }

    private static func loadHeaders(_ request: URLRequest) async throws -> URLResponse {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = ReleaseConstants.timeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request, delegate: ReleaseRedirectPolicy()).1
    }

    private static func headerRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: ReleaseConstants.timeout)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        return request
    }

    var pageURL: URL? {
        guard case let .available(tag) = self, tag.hasPrefix("v"),
              String(tag.dropFirst()).range(of: ReleaseConstants.versionPattern, options: .regularExpression) != nil
        else { return nil }
        // Only accept the vX.Y.Z tags produced by scripts/release.sh from our repository.
        return ReleaseConstants.releasesURL.appendingPathComponent("tag").appendingPathComponent(tag)
    }

    private static func trusted(_ url: URL) -> Bool {
        url == ReleaseConstants.releasesURL || url == Self.available(url.lastPathComponent).pageURL
    }

    static func redirect(to url: URL?) -> URLRequest? {
        guard let url, trusted(url) else { return nil }
        return headerRequest(url)
    }

    static func result(status: Int, url: URL?, current: String) -> DockEchoRelease {
        guard status == 200, let url, trusted(url) else { return .unavailable }
        if url == ReleaseConstants.releasesURL { return .notPublished }
        let tag = url.lastPathComponent
        let version = String(tag.dropFirst())
        return version.compare(current, options: .numeric) == .orderedDescending ? .available(tag) : .upToDate
    }
}

private final class ReleaseRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Reject unrelated destinations before a request is made, and keep every hop HEAD-only.
        completionHandler(DockEchoRelease.redirect(to: request.url))
    }
}
