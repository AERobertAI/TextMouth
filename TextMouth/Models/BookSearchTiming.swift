import Foundation
import TextMouthBase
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
    /// First words, in book milliseconds. Omitting silent chapters lets
    /// a time in a long pause find the preceding sentence in two searches.
    private let spokenChapters: [(index: Int, firstWord: Int)]

    /// Index only chapter starts, once when search opens. The transcript
    /// already has the ordered sentence times, even for a book of many hours.
    init(transcript: TranscriptText, chapterStarts: [TimeInterval]) {
        self.transcript = transcript
        self.chapterStarts = chapterStarts
        spokenChapters = transcript.chapters.indices.compactMap { index in
            guard chapterStarts.indices.contains(index),
                  let first = transcript.index.chapter(index)?.sentences.first else { return nil }
            return (index, Transcript.milliseconds(chapterStarts[index]).clampedPlus(first.startMilliseconds))
        }
    }

    /// Only a clock reading can ask for a time. A bare number is ordinary
    /// text. In a pause keep the last sentence that began by then, even
    /// across chapters. Before any speech, offer the first sentence.
    func sentence(atTimeIn query: String) -> (chapterIndex: Int, characterOffset: Int, globalOffset: Int, text: String)? {
        guard !spokenChapters.isEmpty, query.contains(":") || query.contains("："),
              case .seconds(let seconds) = TimeEntry.reading(query) else { return nil }
        let time = Transcript.milliseconds(seconds)
        let place = TranscriptText.lastIndex(in: spokenChapters) { $0.firstWord <= time } ?? 0
        let chapter = spokenChapters[place].index
        let local = time - Transcript.milliseconds(chapterStarts[chapter])
        let record = transcript.index.chapters[chapter]
        let position = TranscriptText.lastIndex(in: record.sentences) { $0.startMilliseconds <= local } ?? 0
        let sentence = record.sentences[position]
        // A sentence can start with a combining mark that joins the
        // preceding space. Keep its exact UTF-16 span, rejecting a range
        // that falls outside the chapter or splits a surrogate pair.
        let units = transcript.chapters[chapter].text.utf16
        let offset = sentence.characterOffset
        guard offset >= 0, sentence.characterCount > 0,
              let start = units.index(units.startIndex, offsetBy: offset, limitedBy: units.endIndex),
              let end = units.index(start, offsetBy: sentence.characterCount, limitedBy: units.endIndex),
              let words = String(units[start..<end]) else { return nil }
        return (chapter, offset, record.text.startCharacterOffset + offset, words)
    }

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
        BookSearchTiming(
            transcript: transcript,
            chapterStarts: chapterStarts(textLengths: audioChapters.map(\.text.utf16Length))
        )
    }

    /// Where each audio chapter begins, in seconds from the start of the
    /// book, given each chapter's text length in UTF-16 units: the one rule
    /// for the loaded book (`forTranscript`) and for a stored index, which
    /// records the same lengths (`LibrarySearchAudioPlaces`).
    static func chapterStarts(textLengths: [Int]) -> [TimeInterval] {
        var starts: [TimeInterval] = []
        var elapsed: TimeInterval = 0
        for length in textLengths {
            starts.append(elapsed)
            elapsed += AudioBookParser.time(forCharacterOffset: length)
        }
        return starts
    }
}
