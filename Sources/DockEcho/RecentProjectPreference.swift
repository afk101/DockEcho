import Foundation

extension UserDefaults {
    /// DockEcho's limit for the stable VS Code app. A stored zero means Off, not "unset".
    var vsCodeRecentProjectLimit: Int {
        get {
            guard let number = object(forKey: VSCodeRecentProjectLimit.key) as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let limit = number as? Int, VSCodeRecentProjectLimit.allowed.contains(limit)
            else { return VSCodeRecentProjectLimit.defaultValue }
            return limit
        }
        set {
            guard VSCodeRecentProjectLimit.allowed.contains(newValue) else { return }
            set(newValue, forKey: VSCodeRecentProjectLimit.key)
        }
    }
}
