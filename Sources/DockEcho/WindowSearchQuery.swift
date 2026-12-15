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

    /// Match on the original UTF-16 buffer, not on a folded copy (ß ↔ SS).
    /// Paint whole composed characters, coalescing repeated and overlapping hits.
    func highlights(in text: String) -> IndexSet {
        let source = text as NSString
        var indices = IndexSet()
        for term in terms {
            let word = String(term)
            var hit = source.localizedStandardRange(of: word)
            while hit.location != NSNotFound, hit.length > 0 {
                let span = source.rangeOfComposedCharacterSequences(for: hit)
                indices.insert(integersIn: span.location..<NSMaxRange(span))
                // Advance one character from the start, so "ana" finds both hits in "banana".
                let next = NSMaxRange(source.rangeOfComposedCharacterSequence(at: hit.location))
                guard next < source.length else { break }
                hit = source.range(of: word, options: [.caseInsensitive, .diacriticInsensitive],
                                   range: NSRange(location: next, length: source.length - next), locale: .current)
            }
        }
        return indices
    }
}
