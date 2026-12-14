import Foundation

/// 与旧的外观数据分开保存，切换标记不用重建副本。
enum ActiveAppMark: String, CaseIterable {
    case dot, line, accentLine

    static let key = "activeAppMark"
    static let title = "前台应用"
    static let lengthFraction: CGFloat = 0.38

    var label: String {
        switch self {
        case .dot: return "跟随运行点"
        case .line: return "短线"
        case .accentLine: return "强调色短线"
        }
    }

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .dot
    }

    func save(defaults: UserDefaults) {
        if self == .dot { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
    }
}
