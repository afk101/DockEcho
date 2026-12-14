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

/// 仅影响本机副本，不随底板预设或迁移文件改变。
enum RunningAppMark: String, CaseIterable {
    case original, hollowWhenHidden

    static let key = "runningAppMark"
    static let title = "运行标记"
    static let minimumRing: CGFloat = 4 // 1× 时仍留 2 像素的空心
    static let strokeFraction: CGFloat = 0.25

    var label: String { self == .original ? "原样" : "隐藏时空心" }

    static func load(defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .original
    }

    func save(defaults: UserDefaults) {
        if self == .original { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
    }
}
