import Foundation

/// Local bundle identifiers only. A missing key is an empty list; an unreadable
/// list must neither resume fitting an excluded app nor be overwritten by the UI.
struct FitExceptions: Equatable {
    static let key = "windowFittingExcludedBundleIDs"
    let bundleIDs: [String]

    init?(_ defaults: UserDefaults) {
        guard let ids = (defaults.object(forKey: Self.key) ?? []) as? [String],
              ids.allSatisfy(Self.valid) else { return nil }
        var seen = Set<String>()
        bundleIDs = ids.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func valid(_ id: String) -> Bool {
        !id.isEmpty && id == id.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func contains(_ id: String) -> Bool {
        bundleIDs.contains { $0.caseInsensitiveCompare(id) == .orderedSame }
    }

    /// Do not replace a newer list while a native application picker is open.
    func set(_ id: String, excluded: Bool, in defaults: UserDefaults) -> Bool {
        guard !defaults.presentationProtected, Self.valid(id), Self(defaults) == self,
              contains(id) != excluded else { return false }
        let updated = excluded ? bundleIDs + [id] : bundleIDs.filter { $0.caseInsensitiveCompare(id) != .orderedSame }
        defaults.set(updated, forKey: Self.key)
        return true
    }
}
