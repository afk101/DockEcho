import Foundation

/// Ranking never decides eligibility: keep the catalog's all-terms predicate.
struct WindowSearchQuery {
    enum Rank: Comparable { case exact, prefix, contains }

    let terms: [Substring]
    private let phrase: String

    init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace)
        phrase = terms.joined(separator: " ")
    }

    func rank(of result: WindowSearchResult) -> Rank {
        guard !terms.isEmpty else { return .contains }
        let whole = best(phrase, in: result)
        guard terms.count > 1, whole != .exact else { return whole }
        // Words may span fields. The weakest word limits the group, but a
        // contiguous phrase can still earn a better rank in either field.
        let weakest = terms.reduce(Rank.exact) { max($0, best($1, in: result)) }
        return min(whole, weakest)
    }

    private func best(_ term: some StringProtocol, in result: WindowSearchResult) -> Rank {
        min(rank(term, in: result.app.name), rank(term, in: result.window.title))
    }

    private func rank(_ term: some StringProtocol, in text: String) -> Rank {
        guard let hit = text.localizedStandardRange(of: term), hit.lowerBound == text.startIndex else {
            return .contains
        }
        return hit.upperBound == text.endIndex ? .exact : .prefix
    }
}
