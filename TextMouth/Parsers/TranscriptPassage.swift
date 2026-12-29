import Foundation
import TextMouthBase

// MARK: - What a Recording Leaves Out

/// A passage of a narrated book that its recording leaves out (FR113): a
/// dedication, a footnote, a row of a table, or a paragraph of a document
/// that nobody read. The transcript keeps it apart from its sentences
/// (`Transcript.passages`), since no audio reads it.
///
/// Its place is a moment between two phrases of the recording. A stretch of
/// a file can play twice in a book, so the place names the chapter and the
/// clip, as a printed page's does (`AudioSegment.Page`), and the time there.
package struct TranscriptPassage: Codable, Hashable, Sendable {
    /// The passage's words, on one line, with single spaces between them.
    package var text: String {
        // Both Clean Up and Edit Text can move another copy of the same
        // signs to this offset. Only the original bytes own the marks.
        didSet { if equations != nil, !text.utf8.elementsEqual(oldValue.utf8) { equations = nil } }
    }
    /// The audiobook's chapter in which it is read, counted from 0.
    package var chapter: Int
    /// The chapter's clip that has played up to it, counted from 0; the clip
    /// after it, not begun yet, for a passage before all that is recorded.
    package var clip: Int
    /// When it is read, in milliseconds from the start of the clip's file.
    package var atMilliseconds: Int
    /// What it is.
    package var kind: Kind
    /// Older transcripts carry only the signs.
    package var equations: [EquationMark]?

    /// What a passage is, which a file says by its number.
    package enum Kind: Int, Codable, Sendable {
        /// Words that are read aloud wherever the recording leaves them out.
        case text = 1
        /// A heading, and the recording reads on right under it. A narrator
        /// often says such a heading in other words than the page has, so it
        /// is read with the book's text and not between two clips.
        case heading = 2
        /// Words before the book's first heading, such as those of a title
        /// page. They are read aloud too, and a jump to that heading, which
        /// begins the audiobook with them, goes past them.
        case front = 3

        /// Reads a kind that only a later TextMouth knows as words to read.
        package init(from decoder: Decoder) throws {
            self = try Self(rawValue: decoder.singleValueContainer().decode(Int.self)) ?? .text
        }
    }
}

/// Which words a place means, where its time isn't enough: all the passages
/// between two phrases, and the sentence after them, share one moment of the
/// recording, and a reader's cursor counts only its time.
package struct TranscriptPassagePlace: Hashable, Sendable {
    /// Which of its chapter's sentences and passages it is in
    /// (`BookContentTranscriptChapterIndex.sentences`), counted from 0.
    package var entry: Int
    /// How far into those words, in UTF-16 units; all of them once the
    /// chapter's last passage has been read.
    package var offset: Int

    package init(entry: Int, offset: Int) {
        self.entry = entry
        self.offset = offset
    }
}

/// A `TranscriptPassagePlace` as the record of a place keeps it. It counts
/// only beside the place it was saved with, and only where the same words
/// still stand at that moment (`TranscriptText.place(of:at:inChapter:)`). An
/// earlier TextMouth goes by the place alone, and may move it and keep this.
package struct TranscriptPassageMark: Codable, Hashable, Sendable {
    /// The chapter of the place it was saved with.
    package var chapter: Int
    /// A reader's audio cursor in that chapter: the place's own offset.
    package var cursor: Int
    /// Which of the chapter's sentences and passages it names, as
    /// `TranscriptPassagePlace.entry` counts them.
    package var entry: Int
    /// How far into its words, in UTF-16 units.
    package var offset: Int
    /// The digest of its words, kind, boundary and recording. The words
    /// themselves are never copied out of the book.
    package var words: String

    package init(chapter: Int, cursor: Int, entry: Int, offset: Int, words: String) {
        self.chapter = chapter
        self.cursor = cursor
        self.entry = entry
        self.offset = offset
        self.words = words
    }

    /// Whether it was saved with the place `cursor` in chapter `chapter`.
    package func belongs(toChapter chapter: Int, cursor: Int) -> Bool {
        (self.chapter, self.cursor) == (chapter, cursor)
    }
}

/// Passages in a row, sharing one moment, that a listener's voice reads
/// between two stretches of their chapter's recording (FR113).
package struct TranscriptPassageTurn: Equatable, Sendable {
    /// Which of the chapter's sentences and passages they are.
    package let entries: ClosedRange<Int>
    /// When the recording gives way to them, in seconds into the chapter.
    package let time: TimeInterval
    /// Whether the cursor asked about is at them already. If not, the
    /// recording plays up to them.
    package let isNow: Bool
}

// MARK: - Placing the Passages

extension TranscriptPassage {
    /// A paragraph that nobody reads, and where it stands in the text.
    typealias Unread = (place: EPUBNarration.Place, paragraph: EPUBNarratedDocument.UnreadParagraph)

    /// One phrase of the recording, and where the audiobook plays it.
    struct Heard {
        /// Where the element it reads stands in the text; nil when the book
        /// holds no such element.
        var place: EPUBNarration.Place?
        /// Whether that element holds words.
        var readsWords: Bool
        /// The stretch of its file, as the book times it.
        var stretch: DAISYPlaybackSequence.Clip
        /// The chapter that plays it, and which of the chapter's clips.
        var chapter: Int
        var clip: Int

        /// When it has been read, in milliseconds from the start of its
        /// file, if `next` plays after it. Two phrases of one clip may share
        /// a moment, and there the earlier one ends as the later begins.
        func end(before next: Heard?) -> Int {
            // An end of 0 is the file's, later than any time inside it.
            let end = stretch.endTime == 0 ? Transcript.maximumMilliseconds : Transcript.milliseconds(stretch.endTime)
            guard let next, (next.chapter, next.clip) == (chapter, clip),
                  next.stretch.startTime > stretch.startTime else { return end }
            return min(end, Transcript.milliseconds(next.stretch.startTime))
        }
    }

    /// The passages that `unread`, the paragraphs of a book that nobody
    /// reads in the order of the text, make in the audiobook that plays
    /// `heard`, in the order a listener comes to them.
    ///
    /// Each follows the first reading of the words before it in the text, or
    /// comes before the first words that are read when none are before it.
    /// Between two chapters it ends the earlier one, unless it stands under
    /// the heading that opens the later one, whose place `openings` gives by
    /// the later chapter's number. What stands before the first chapter's
    /// is front matter. For a DAISY document without recorded words, the
    /// SMIL group gives the number of phrases before it directly.
    static func passages(
        of unread: [Unread], among heard: [Heard], openings: [Int: EPUBNarration.Place] = [:],
        betweenPhrases: [Int: [EPUBNarratedDocument.UnreadParagraph]] = [:]
    ) -> [TranscriptPassage] {
        // The first reading of each element, with all of its clips in a row,
        // in the order of the text.
        var readings: [(place: EPUBNarration.Place, phrases: Range<Int>)] = []
        var placesRead: Set<EPUBNarration.Place> = []
        var start = 0
        while start < heard.count {
            let end = heard[start...].firstIndex { $0.place != heard[start].place } ?? heard.count
            if let place = heard[start].place, placesRead.insert(place).inserted { readings.append((place, start..<end)) }
            start = end
        }
        readings = readings.sortedStably { $0.place < $1.place }
        let recordedWords = readings.filter { heard[$0.phrases.lowerBound].readsWords }.map(\.place)
        let heads = headingsOverRecording(unread, recordedWords: recordedWords)
        var placed: [(boundary: Int, passage: TranscriptPassage)] = []

        /// Place one paragraph before phrase number `boundary`, or at
        /// the end. A separate text-only document precedes the next heading.
        func insert(
            _ paragraph: EPUBNarratedDocument.UnreadParagraph, before boundary: Int,
            place: EPUBNarration.Place?, heading: Bool
        ) {
            let later = boundary < heard.count ? heard[boundary] : nil
            let earlier = boundary > 0 ? heard[boundary - 1] : nil
            let opening = later.flatMap { $0.chapter == earlier?.chapter ? nil : openings[$0.chapter] }
            let precedesOpening = opening.map { start in place.map { $0 < start } ?? true }
            /// The passage, read at `time` in the clip that plays `phrase`.
            func passage(in phrase: Heard, at time: Int) -> TranscriptPassage {
                let isFront = earlier == nil && (precedesOpening ?? false)
                return TranscriptPassage(
                    text: paragraph.text.whitespaceCollapsed, chapter: phrase.chapter, clip: phrase.clip,
                    atMilliseconds: time, kind: heading ? .heading : isFront ? .front : .text, equations: paragraph.equations
                )
            }
            if let earlier, precedesOpening ?? true {
                placed.append((boundary, passage(in: earlier, at: earlier.end(before: later))))
            } else if let later {
                placed.append((boundary, passage(in: later, at: Transcript.milliseconds(later.stretch.startTime))))
            }
        }
        // Inferred boundaries need a named reading. Explicit SMIL groups
        // below need only the clips on either side.
        if let firstReading = readings.first {
            var next = 0
            for (index, (place, paragraph)) in unread.enumerated() {
                while next < readings.count, readings[next].place <= place { next += 1 }
                let boundary = next == 0 ? firstReading.phrases.lowerBound : readings[next - 1].phrases.upperBound
                insert(paragraph, before: boundary, place: place, heading: heads[index])
            }
        }
        for (boundary, paragraphs) in betweenPhrases where (0...heard.count).contains(boundary) {
            // Only a run of headings immediately above recorded words
            // belongs to the recording. Other headings are spoken aloud.
            let lastText = paragraphs.lastIndex { !$0.isHeading } ?? -1
            let readsNext = boundary < heard.count && heard[boundary].readsWords
            for (index, paragraph) in paragraphs.enumerated() {
                insert(paragraph, before: boundary, place: nil, heading: readsNext && index > lastText)
            }
        }
        return placed.sortedStably { $0.boundary < $1.boundary }.map(\.passage)
    }

    /// Which of `unread` are headings that the recording reads on under:
    /// `recordedWords`, the places of the elements it reads, both in the
    /// order of the text, go on right after them, or after more such
    /// headings.
    private static func headingsOverRecording(_ unread: [Unread], recordedWords: [EPUBNarration.Place]) -> [Bool] {
        var heads = Array(repeating: false, count: unread.count)
        // The first words recorded after the paragraph being looked at.
        var after = recordedWords.count
        for index in unread.indices.reversed() {
            while after > 0, recordedWords[after - 1] > unread[index].place { after -= 1 }
            guard unread[index].paragraph.isHeading, after < recordedWords.count else { continue }
            let next = index + 1
            heads[index] = next == unread.count || recordedWords[after] <= unread[next].place || heads[next]
        }
        return heads
    }
}
