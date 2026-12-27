import Foundation

// MARK: - When a Match Is Heard

/// When each match of a search is heard, for a transcribed audiobook: what
/// `BookSearchEngine` asks of a corpus's timing (`BookSearchCorpus.timing`).
/// The app's `BookSearchTiming` answers from the book's transcript, which
/// the search engine never names.
package protocol BookSearchTimes: Sendable {
    /// Seconds from the start of the book at which the match at
    /// `characterOffset` of chapter `chapterIndex` is heard.
    func time(chapterIndex: Int, characterOffset: Int) -> TimeInterval

    /// The sentence at a typed clock time, in the same UTF-16 coordinates
    /// as a text match. Nil for other queries or a transcript without speech.
    func sentence(atTimeIn query: String) -> (chapterIndex: Int, characterOffset: Int, globalOffset: Int, text: String)?
}
