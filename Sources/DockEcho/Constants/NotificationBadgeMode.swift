enum NotificationBadgeMode: String, Codable, CaseIterable {
    case number, dot, hidden

    static let defaultValue = Self.number
}
