import Foundation

enum RunningExclusionDefaults {
    static let enabled = false
    static let invalidIDCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).inverted
}
