import Foundation
import TextMouthParsers

// MARK: - What a Search Reads

/// The parts of an open book that a search reads. All are immutable value
/// copies, so a search can run off the main actor while the reader changes.
struct BookSearchCorpus: Sendable {
    /// Text of each content unit (chapter), searched in reading order.
    let chapterTexts: [String]
    /// Title of each content unit, which names a match's location in a book
    /// without headings.
    let chapterTitles: [String]
    /// Every heading in the book, used to name where each match is.
    let headings: [Heading]
    /// The book's title, so a content title that merely repeats it is not
    /// offered as a match's location.
    let bookTitle: String
    /// What gives each match the time it is heard, when the book is a
    /// transcribed audiobook (the app's `BookSearchTiming`, over its
    /// transcript); nil for a text book.
    var timing: (any BookSearchTimes)? = nil
}
