import Foundation
import TextMouthParsers
import TextMouthSearch

// MARK: - When a Transcript's Match Is Heard

/// What a search of a transcribed audiobook needs to give each match the
/// time it is heard: the transcript the chapters' texts come from, and where
/// each audio chapter begins. The search engine reaches it as a
/// `BookSearchTimes`, so it needs nothing of the transcript's types.
struct BookSearchTiming: BookSearchTimes {
    /// The transcript whose chapter texts are searched, and whose index
    /// gives a place in a chapter's text its time.
    let transcript: TranscriptText
    /// Where each chapter begins, in seconds from the start of the book.
    let chapterStarts: [TimeInterval]

    /// Seconds from the start of the book at which the match at
    /// `characterOffset` of chapter `chapterIndex` is heard: the chapter's
    /// start (0 for a chapter outside `chapterStarts`) and the start of the
    /// sentence holding the match, which is also where a jump to it lands.
    func time(chapterIndex: Int, characterOffset: Int) -> TimeInterval {
        let start = chapterStarts.indices.contains(chapterIndex) ? chapterStarts[chapterIndex] : 0
        return start + transcript.chapterTime(atTextOffset: characterOffset, inChapter: chapterIndex)
    }

    /// The timing of `transcript` over an audiobook whose chapters are
    /// `audioChapters`. An audiobook's chapter text is spacing that counts
    /// time (`ReaderViewModel.audioCharsPerSecond` characters a second), so a
    /// chapter begins where the lengths of those before it add up.
    static func forTranscript(_ transcript: TranscriptText, audioChapters: [Chapter]) -> BookSearchTiming {
        var starts: [TimeInterval] = []
        var elapsed: TimeInterval = 0
        for chapter in audioChapters {
            starts.append(elapsed)
            elapsed += AudioBookParser.time(forCharacterOffset: chapter.text.utf16Length)
        }
        return BookSearchTiming(transcript: transcript, chapterStarts: starts)
    }
}
