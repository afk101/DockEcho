import Foundation

enum NotificationBadgeMode: String, Codable, CaseIterable {
    case number, dot, hidden

    static let defaultValue = Self.number
}

extension DockBadgeConstants {
    static let dotFraction: CGFloat = 0.28
    static let minimumDotDiameter: CGFloat = 6
    static let dotRingFraction: CGFloat = 0.1
}
