import Foundation

/// V1 has no dictionaries, free text, user-defined keys or opaque Data payloads.
/// Each row is [field, value], except shortcuts: [field, code, modifiers, enabled].
enum PortableSetting: Identifiable, Equatable, Codable {
    case theme(DockAppearance.Theme), opacity(CGFloat), radius(CGFloat?), counts(Bool)
    case gesture(MouseGesture, MouseAction)
    case delay(TimeInterval), skipSingle(Bool), mode(PreviewMode), size(PreviewSize)
    case sort(PreviewSort), originalFirst(Bool), side(PairSide)
    case folderDelay(TimeInterval), folderSort(FolderSort), dragDelay(TimeInterval)
    case shortcut(ShortcutAction, ShortcutPreference)

    var id: String {
        switch self {
        case .theme: return TransferFormat.theme
        case .opacity: return TransferFormat.opacity
        case .radius: return TransferFormat.radius
        case .counts: return TransferFormat.counts
        case .gesture(let gesture, _): return gesture.rawValue
        case .delay: return PreviewDefaults.delay
        case .skipSingle: return PreviewDefaults.skipSingle
        case .mode: return PreviewDefaults.mode
        case .size: return PreviewDefaults.size
        case .sort: return PreviewDefaults.sort
        case .originalFirst: return PreviewDefaults.originalFirst
        case .side: return PreviewDefaults.pairSide
        case .folderDelay: return FolderPreviewDefaults.delay
        case .folderSort: return FolderPreviewDefaults.sort
        case .dragDelay: return DragWindowDefaults.delay
        case .shortcut(let action, _): return action.rawValue
        }
    }

    /// Read only the portable subset. Use fresh models so a preview sees changes from another writer.
    static func snapshot(_ defaults: UserDefaults) -> [Self] {
        let appearance = DockAppearance.load(defaults: defaults)
        var items: [Self] = [.theme(appearance.theme), .opacity(appearance.opacity),
                             .radius(appearance.cornerRadius), .counts(appearance.showsWindowCounts)]
        items += TransferFormat.gestures.map { .gesture($0, $0.action(in: defaults)) }
        let windows = PreviewPreferences(defaults: defaults)
        let folders = FolderPreviewPreferences(defaults: defaults)
        items += [.delay(windows.delay), .skipSingle(windows.skipSingle), .mode(windows.mode),
                  .size(windows.size), .sort(windows.sort), .originalFirst(windows.originalFirst),
                  .side(windows.pairSide), .folderDelay(folders.delay), .folderSort(folders.sort),
                  .dragDelay(defaults.dragWindowDelay)]
        for action in TransferFormat.shortcuts {
            guard let data = defaults.data(forKey: action.rawValue),
                  let choice = try? JSONDecoder().decode(ShortcutPreference.self, from: data),
                  choice.key.isValid else { continue }
            items.append(.shortcut(action, choice))
        }
        return items
    }

    func encode(to encoder: Encoder) throws {
        var row = encoder.unkeyedContainer()
        try row.encode(id)
        switch self {
        case .theme(let theme): try row.encode(theme)
        case .opacity(let value): try row.encode(value)
        case .radius(let value): try row.encode(value)
        case .counts(let value), .skipSingle(let value), .originalFirst(let value): try row.encode(value)
        case .gesture(_, let action): try row.encode(action.rawValue)
        case .delay(let value), .folderDelay(let value), .dragDelay(let value): try row.encode(value)
        case .mode(let mode): try row.encode(mode.rawValue)
        case .size(let size): try row.encode(size.rawValue)
        case .sort(let sort): try row.encode(sort.rawValue)
        case .side(let side): try row.encode(side.rawValue)
        case .folderSort(let sort): try row.encode(sort.rawValue)
        case .shortcut(_, let choice):
            try row.encode(choice.key.code)
            try row.encode(choice.key.modifiers)
            try row.encode(choice.enabled)
        }
    }

    init(from decoder: Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let field = try row.decode(String.self)
        func option<T: RawRepresentable>() throws -> T where T.RawValue: Decodable {
            guard let option = T(rawValue: try row.decode(T.RawValue.self)) else { throw TransferError.invalid }
            return option
        }
        func seconds(_ allowed: [TimeInterval]) throws -> TimeInterval {
            let value = try row.decode(TimeInterval.self)
            guard allowed.contains(value) else { throw TransferError.invalid }
            return value
        }
        switch field {
        case TransferFormat.theme: self = .theme(try option())
        case TransferFormat.opacity:
            let value = try row.decode(CGFloat.self)
            guard DisplayPreferenceConstants.opacity.contains(value) else { throw TransferError.invalid }
            self = .opacity(value)
        case TransferFormat.radius:
            let value = try row.decode(CGFloat?.self)
            if let value, !DisplayPreferenceConstants.cornerRadii.contains(value) { throw TransferError.invalid }
            self = .radius(value)
        case TransferFormat.counts: self = .counts(try row.decode(Bool.self))
        case PreviewDefaults.delay: self = .delay(try seconds(PreviewDefaults.delays))
        case PreviewDefaults.skipSingle: self = .skipSingle(try row.decode(Bool.self))
        case PreviewDefaults.mode: self = .mode(try option())
        case PreviewDefaults.size: self = .size(try option())
        case PreviewDefaults.sort: self = .sort(try option())
        case PreviewDefaults.originalFirst: self = .originalFirst(try row.decode(Bool.self))
        case PreviewDefaults.pairSide: self = .side(try option())
        case FolderPreviewDefaults.delay: self = .folderDelay(try seconds(FolderPreviewDefaults.delays))
        case FolderPreviewDefaults.sort: self = .folderSort(try option())
        case DragWindowDefaults.delay: self = .dragDelay(try seconds(DragWindowDefaults.delays))
        default:
            if let gesture = TransferFormat.gestures.first(where: { $0.rawValue == field }) {
                self = .gesture(gesture, try option())
            } else if let action = TransferFormat.shortcuts.first(where: { $0.rawValue == field }) {
                guard let key = try ShortcutKey(code: row.decode(UInt16.self), modifiers: row.decode(UInt32.self))
                else { throw TransferError.invalid }
                self = .shortcut(action, try ShortcutPreference(key: key, enabled: row.decode(Bool.self)))
            } else {
                throw TransferError.field
            }
        }
        guard row.isAtEnd else { throw TransferError.invalid }
    }
}
