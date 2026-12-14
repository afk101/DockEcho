import Foundation

enum RunningExclusionDefaults {
    static let enabled = false
    static let title = "隐藏指定运行项"
    static let addTitle = "添加应用…"
    static let addLabel = "添加要在本屏隐藏的运行应用"
    static let invalidIDCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).inverted
}
