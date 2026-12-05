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
}
