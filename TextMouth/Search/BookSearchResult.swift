import Foundation
import TextMouthParsers

// MARK: - One Match

/// One match found by book search: where it is, and what its result row
/// shows and speaks.
package struct BookSearchResult: Identifiable, Equatable, Sendable {
    /// Stable across searches and view refreshes, so a result row and its
    /// "Search Results" rotor entry keep their identity while results update.
    package var id: String {
        let place = "\(chapterIndex):\(characterOffset):\(matchedText.utf16Length)"
        return isTimeMatch ? "time:" + place : place
    }
    /// A sentence can itself be exactly the clock reading typed. Keep its
    /// two rows distinct even when their text, place and length all agree.
    package var isTimeMatch = false
    /// Content unit (chapter) holding the match.
    package let chapterIndex: Int
    /// UTF-16 offset of the match within its content unit.
    package let characterOffset: Int
    /// The text that matched, as it appears in the book, or the beginning of
    /// a long match (`BookTextSearch.keptText(of:)`).
    package let matchedText: String
    /// The match with up to 30 characters of context on each side.
    package let contextSnippet: String
    /// UTF-16 offset of the match from the start of the book.
    package let globalOffset: Int
    /// Heading containing the match, or nil when there is none to name.
    package var locationTitle: String?
    /// Seconds from the start of the book at which the match is heard, for a
    /// match in a transcript; nil for a text book's.
    package var time: TimeInterval?

    /// The matching context, then where it is: the rotor entry, and the
    /// start of the row's spoken label.
    package var contextAndLocation: String {
        BookSearchWording.contextAndLocation(contextSnippet, location: locationTitle)
    }

    /// For a timed result, `contextAndLocation` and the time it is heard,
    /// spoken: the row's label and the rotor entry. Nil for an untimed one.
    package var timedLabel: String? {
        time.map { BookSearchWording.timedLabel(contextAndLocation, spokenTime: TimeFormatting.spoken($0)) }
    }
}
