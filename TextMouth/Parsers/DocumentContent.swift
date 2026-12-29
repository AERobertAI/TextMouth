import Foundation
import TextMouthBase

/// Represents a parsed document ready for reading
package struct DocumentContent {
    package var title: String
    package var author: String
    package var chapters: [Chapter]
    package let contentIndex: BookContentIndex
    /// For an audiobook with a transcript (FR05), the transcript's text,
    /// laid over `chapters`, which stay the audio's: what the reader shows
    /// while the book plays its audio. Nil for every other book.
    package var transcript: TranscriptText? = nil
    /// For a spreadsheet's text just written with its columns' names, or
    /// without them, over a text read the other way (FR58): where each place
    /// of that text stands in this one, which `PlaceRelocator` carries the
    /// book's places and an open reader's cursor by. Nil for every other
    /// text, and once a reader shows it. (The text of any other book that says
    /// its columns' names tells where they stand by itself, `saysColumnNames`.)
    package var tableCells: TableCellMap? = nil
    /// The book's pages in book order, each break with its chapter's index in
    /// `chapters` (PG01), and a page after a chapter's last word moved to the
    /// next chapter's first (`pageBreaks(of:)`). Built once, here, because the
    /// status row asks for them often; `chapters` is never changed after
    /// `init` (nothing assigns it), so the pages cannot go stale.
    package let pages: BookPages
    /// The same breaks with print names where a braille book gives them.
    package let printPages: BookPages?

    package init(
        title: String,
        author: String,
        chapters: [Chapter],
        contentIndex: BookContentIndex? = nil
    ) {
        self.title = title
        self.author = author
        self.chapters = chapters
        pages = BookPages(breaks: Self.pageBreaks(of: chapters))
        // The reader asks on every cursor move. Compute both sets of
        // names and totals just once, and only if a second name exists.
        if pages.breaks.contains(where: { $0.printLabel != nil }) {
            var printed = pages.breaks
            for index in printed.indices {
                if let label = printed[index].printLabel { printed[index].label = label }
            }
            printPages = BookPages(breaks: printed)
        } else {
            printPages = nil
        }
        self.contentIndex = contentIndex ?? BookContentIndex.build(
            fromChapters: chapters,
            format: .txt
        )
    }

    /// This text as a reader keeps it, without the map its places were
    /// carried by (`tableCells`), which holds the text a second time.
    package func withoutTableCells() -> DocumentContent {
        var content = self
        content.tableCells = nil
        return content
    }

    /// The pages `chapters` hold, each with its chapter's index. A page
    /// begins at its first word (PG01), so one that a marker puts after its
    /// chapter's last word, where a chapter's last page break often stands,
    /// begins at the first word of the next chapter that has words. The
    /// reader never rests at a chapter's very end, so it could not reach the
    /// page there: a move forward by page would land on the page before and
    /// find the same page again at every press. After the book's last word
    /// such a page stays where it is, a page without words, which a move by
    /// page passes over (`ReaderViewModel.nextPage()`).
    private static func pageBreaks(of chapters: [Chapter]) -> [PageBreak] {
        var breaks: [PageBreak] = []
        for (index, chapter) in chapters.enumerated() where !chapter.pages.isEmpty {
            let length = chapter.text.utf16Length
            // Looked for only when a page needs it.
            let next = chapter.pages.contains { $0.characterOffset >= length }
                ? firstWord(after: index, in: chapters)
                : nil
            for var page in chapter.pages {
                page.chapterIndex = index
                if page.characterOffset >= length, let next {
                    page.chapterIndex = next.chapterIndex
                    page.characterOffset = next.offset
                }
                breaks.append(page)
            }
        }
        return breaks
    }

    /// Where the first word after chapter `index` of `chapters` begins: in the
    /// next chapter that has words, or nil when none does.
    private static func firstWord(after index: Int, in chapters: [Chapter]) -> (chapterIndex: Int, offset: Int)? {
        guard let later = chapters[(index + 1)...].firstIndex(where: { chapter in chapter.text.contains { !$0.isWhitespace } })
        else { return nil }
        return (later, PageBreak.firstWordStart(in: chapters[later].text, at: 0))
    }

    // MARK: - The Words a Page Holds

    /// Whether the page at `index` of `pages` holds a word of its own: a
    /// character that is not white space, which is a word here as it is to
    /// `firstWord(after:in:)` and to speech
    /// (`ReaderViewModel.hasSpeakableText(_:)`), from where the page begins
    /// up to where the next page begins, or to the book's end after the last
    /// page, and outside the ranges `excluded` gives for each chapter the
    /// page spans, in UTF-16 offsets of that chapter's text. False for an
    /// index of no page.
    ///
    /// With nothing excluded, a page without a word of its own is a blank
    /// page, which begins where the page after it does, or a last page that
    /// begins after the book's last word, and Go to Page says it "has no
    /// words" (PG03). With the ranges a book's skipped sections take out, a
    /// page without one has every word in a skipped section, which speech
    /// passes over.
    package func pageHoldsWord(at index: Int, outside excluded: (_ chapterIndex: Int) -> [Range<Int>] = { _ in [] }) -> Bool {
        guard pages.breaks.indices.contains(index) else { return false }
        let page = pages.breaks[index]
        // The page ends where the next page begins, or at the book's end.
        let next = pages.breaks.indices.contains(index + 1) ? pages.breaks[index + 1] : nil
        let lastChapter = min(next?.chapterIndex ?? chapters.count - 1, chapters.count - 1)
        guard chapters.indices.contains(page.chapterIndex), page.chapterIndex <= lastChapter else { return false }
        for chapterIndex in page.chapterIndex...lastChapter {
            // The part of this chapter that belongs to the page.
            let text = chapters[chapterIndex].text
            let length = text.utf16Length
            let start = chapterIndex == page.chapterIndex ? min(max(page.characterOffset, 0), length) : 0
            var end = length
            if let next, next.chapterIndex == chapterIndex {
                end = min(max(next.characterOffset, start), length)
            }
            guard start < end else { continue }
            if Self.holdsWord(text, in: start..<end, outside: excluded(chapterIndex)) { return true }
        }
        return false
    }

    /// Whether `text` holds a character that is not white space in the
    /// UTF-16 range `span`, outside each of the ranges `excluded`, which may
    /// come in any order and overlap.
    private static func holdsWord(_ text: String, in span: Range<Int>, outside excluded: [Range<Int>]) -> Bool {
        // Each stretch of the span before an excluded range, in order, then
        // the stretch after the last of them.
        var start = span.lowerBound
        for range in excluded.sortedStably(by: { $0.lowerBound < $1.lowerBound }) {
            // A range that ends before what is left of the span changes
            // nothing; one that starts at or after the span's end, and every
            // range after it, changes nothing either.
            guard range.upperBound > start else { continue }
            guard range.lowerBound < span.upperBound else { break }
            if range.lowerBound > start, holdsWord(text, in: start..<range.lowerBound) { return true }
            start = range.upperBound
            guard start < span.upperBound else { return false }
        }
        return holdsWord(text, in: start..<span.upperBound)
    }

    /// Whether `text` holds a character that is not white space in the
    /// UTF-16 range `span`.
    private static func holdsWord(_ text: String, in span: Range<Int>) -> Bool {
        guard !span.isEmpty else { return false }
        let lower = text.index(atUTF16Offset: span.lowerBound)
        let upper = text.index(atUTF16Offset: span.upperBound)
        return text[lower..<upper].contains { !$0.isWhitespace }
    }

    package var totalWordCount: Int {
        contentIndex.totalWordCount
    }

    /// Whether the text says a column's name before a table's cell anywhere
    /// (`Chapter.columnNames`, FR25).
    package var saysColumnNames: Bool {
        chapters.contains { !$0.columnNames.isEmpty }
    }

    package var allHeadings: [Heading] {
        contentIndex.allHeadings
    }

    /// Returns the total character count across all chapters
    package var totalCharacterCount: Int {
        contentIndex.totalCharacterCount
    }

    /// Cumulative character offset for the start of each chapter.
    /// Returns 0 for chapter 0 or invalid indices.
    package func chapterStartOffset(_ chapterIndex: Int) -> Int {
        guard chapterIndex > 0 else { return 0 }
        return contentIndex.chapterStartOffset(chapterIndex)
    }

    /// Global character offset for a position in (chapter, localOffset)
    package func globalOffset(chapterIndex: Int, localOffset: Int) -> Int {
        chapterStartOffset(chapterIndex) + localOffset
    }

    /// Estimated reading time in seconds at a given WPM
    package func estimatedReadingTime(wpm: Double) -> TimeInterval {
        guard wpm > 0 else { return 0 }
        return Double(totalWordCount) / wpm * 60.0
    }

    /// Estimated time to read from a given global character offset to the end
    package func estimatedTimeRemaining(fromGlobalOffset offset: Int, wpm: Double) -> TimeInterval {
        guard wpm > 0, totalCharacterCount > 0 else { return 0 }
        let remainingFraction = Double(max(totalCharacterCount - offset, 0)) / Double(totalCharacterCount)
        return estimatedReadingTime(wpm: wpm) * remainingFraction
    }

    /// Percentage through the book for a given global offset
    package func percentComplete(globalOffset: Int) -> Double {
        guard totalCharacterCount > 0 else { return 0 }
        return min(Double(globalOffset) / Double(totalCharacterCount) * 100.0, 100.0)
    }

    /// Reverse of `globalOffset(chapterIndex:localOffset:)` — given a
    /// global character offset, find which chapter contains it and the
    /// position within that chapter. Used by jump-to-percent and
    /// jump-to-time to translate a target into a (chapter, offset)
    /// pair the navigation system can act on.
    /// Clamps out-of-range inputs: a negative target returns
    /// (0, 0); a target past the end returns the last chapter's last
    /// position. An empty document returns (0, 0).
    package func location(forGlobalOffset globalOffset: Int) -> (chapterIndex: Int, localOffset: Int) {
        contentIndex.location(forGlobalOffset: globalOffset)
    }
}

package struct Chapter {
    package var title: String
    package var text: String
    package var headings: [Heading]
    /// The pages that begin in this chapter, in reading order, as the parse
    /// found their markers (PG01). Their `chapterIndex` is 0, as the chapter's
    /// headings' is; `DocumentContent.pages` holds the book's, with each
    /// chapter's index.
    package var pages: [PageBreak]
    /// The pictures whose words stand in this chapter's text, in reading
    /// order, as the parse found them: each picture's alternative text, and
    /// who wrote it (`PictureLine`). A picture that reads as nothing is not
    /// among them.
    package var pictures: [PictureLine]
    /// Where the text says a column's name before a table's cell (FR25), its
    /// colon and space included, in UTF-16 units and in reading order. Empty
    /// for a text read without them. A spreadsheet's names (FR58) are not
    /// here: its rows are kept both ways instead (`TableCellMap`).
    package var columnNames: [Range<Int>]

    /// Character ranges for each heading within this chapter's text
    package var headingRanges: [(heading: Heading, range: Range<String.Index>)]

    /// Whether the book gives this chapter anything to read. A note that a
    /// picture has no description (FR62) is TextMouth's own, and doesn't count.
    package var holdsText: Bool {
        var start = text.startIndex
        for note in pictures.noteRanges {
            let end = max(start, text.index(atUTF16Offset: note.lowerBound))
            if text[start..<end].contains(where: { !$0.isWhitespace }) { return true }
            start = max(end, text.index(atUTF16Offset: note.upperBound))
        }
        return text[start...].contains { !$0.isWhitespace }
    }

    /// The number of words in `text`, as `wordCount(of:)` counts them.
    package var wordCount: Int {
        Self.wordCount(of: text)
    }

    /// The number of words in `text`, which its reading time and a skip by
    /// time are worked out from: each run of Characters that are not white
    /// space is one, except in the scripts that put none between their
    /// words, where a run holds many (`WordTally`, B95). The Characters are
    /// stepped by `String.forEachCharacter(_:)`, without building a
    /// substring per word or reading every Character whole (PERF21: 64 ms
    /// per MB of reading text before).
    package static func wordCount(of text: String) -> Int {
        var tally = WordTally()
        text.forEachCharacter { first, isWhitespace in tally.add(first, isWhitespace: isWhitespace) }
        return tally.count
    }

    package init(
        title: String = "",
        text: String = "",
        headings: [Heading] = [],
        headingRanges: [(heading: Heading, range: Range<String.Index>)] = [],
        pages: [PageBreak] = [],
        pictures: [PictureLine] = [],
        columnNames: [Range<Int>] = []
    ) {
        self.title = title
        self.text = text
        self.headings = headings
        self.headingRanges = headingRanges
        self.pages = pages
        self.pictures = pictures
        self.columnNames = columnNames
    }
}

package struct Heading: Identifiable, Hashable {
    /// Stable ID derived from content and position so SwiftUI/VoiceOver rotors
    /// don't see headings as new elements on every recompute.
    package var id: String
    package var level: Int  // 1-6
    package var text: String
    package var chapterIndex: Int
    package var characterOffset: Int  // offset within the chapter text

    package init(level: Int, text: String, chapterIndex: Int = 0, characterOffset: Int = 0) {
        self.level = level
        self.text = text
        self.chapterIndex = chapterIndex
        self.characterOffset = characterOffset
        self.id = "\(chapterIndex)-\(characterOffset)-\(level)-\(text)"
    }

    /// Whether this heading begins at or before a reading position. The last
    /// heading satisfying this contains the position; that single rule decides
    /// the current heading for the headings panel, the reader header, Where
    /// Am I, bookmark labels, and navigation announcements alike.
    package func startsAtOrBefore(chapterIndex: Int, characterOffset: Int) -> Bool {
        self.chapterIndex < chapterIndex
            || (self.chapterIndex == chapterIndex && self.characterOffset <= characterOffset)
    }
}

extension String {
    /// This string, or nil when it holds only whitespace, so a blank title is
    /// left out of labels instead of being shown or spoken as an empty phrase.
    package var nonBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}

/// A reading position described by the book's headings — the same list the
/// headings panel shows. Internally a book is divided into content units
/// (EPUB spine documents, audio files, or one whole text file) whose count
/// rarely matches the headings a reader navigates, so every user-facing
/// location counts headings and never content units.
package struct HeadingPosition: Equatable {
    /// The heading containing the position: the last heading that starts at
    /// or before it. Nil when the position precedes the first heading.
    package let heading: Heading?
    /// 1-based number of `heading` within the book's heading list, or nil
    /// when the position precedes the first heading.
    package let number: Int?
    /// Total number of headings in the book.
    package let count: Int

    /// Locate a (content unit, character offset) position within `headings`.
    /// A linear scan keeps the result identical to the headings panel for any
    /// heading order; books hold at most a few thousand headings, so the cost
    /// is negligible even when the reader header re-renders during playback.
    package init(in headings: [Heading], chapterIndex: Int, characterOffset: Int) {
        self.init(
            headings: headings,
            containingIndex: headings.lastIndex {
                $0.startsAtOrBefore(chapterIndex: chapterIndex, characterOffset: characterOffset)
            }
        )
    }

    /// Build a position from the list index of its containing heading, as
    /// found by the initializer above or by `HeadingSweep`.
    fileprivate init(headings: [Heading], containingIndex: Int?) {
        heading = containingIndex.map { headings[$0] }
        number = containingIndex.map { $0 + 1 }
        count = headings.count
    }

    /// The shared position label: "Heading N of M", "Before heading 1 of M"
    /// when the position precedes the first heading, or an empty string for a
    /// book without headings (callers drop empty parts rather than speak them).
    package var label: String {
        guard count > 0 else { return "" }
        guard let number else {
            // Translators: Where the reader is when it precedes the first heading of a book. %lld is the number of headings in the book.
            return InterfaceText.line("headingPosition.label.before", "Before heading 1 of \(number: count)")
        }
        // Translators: Where the reader is: the heading it is in. %1$lld is that heading's place among the book's headings and %2$lld the number of headings.
        return InterfaceText.line("headingPosition.label.numberOfTotal", "Heading \(number: number) of \(number: count)")
    }

    /// The containing heading's text, or nil before the first heading or when
    /// that heading's text is blank.
    package var headingText: String? {
        heading?.text.nonBlank
    }

    /// Name for the position, or nil when nothing beyond `label` is worth
    /// saying. Normally this is the containing heading's text. Only a book with
    /// no headings at all falls back to its content unit's own title, and even
    /// then not when that title merely repeats the book title.
    package func title(contentTitle: String?, bookTitle: String) -> String? {
        guard count == 0 else { return headingText }
        guard let contentTitle = contentTitle?.nonBlank,
              !Self.isSameTitle(contentTitle, bookTitle)
        else { return nil }
        return contentTitle
    }

    /// Compare titles the way a listener hears them: ignoring letter case and
    /// surrounding whitespace.
    private static func isSameTitle(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}

/// Locates a series of positions within one heading list. When positions
/// arrive in reading order, as text matches do, each heading is
/// visited once in total instead of once per position. Every answer equals
/// `HeadingPosition(in:chapterIndex:characterOffset:)` for the same list,
/// whatever order the list is in; a position earlier than the previous one
/// simply restarts the sweep.
package struct HeadingSweep {
    private let headings: [Heading]
    /// List indices ordered by where each heading starts; ties keep list order.
    private let startOrder: [Int]
    /// How many leading entries of `startOrder` start at or before the last
    /// position located.
    private var passedCount = 0
    /// Greatest list index among those passed headings, which is exactly the
    /// index `HeadingPosition` would find with its backwards scan.
    private var containingIndex: Int?
    /// The previous position, to detect a move backwards.
    private var previousPosition: (Int, Int)?

    package init(headings: [Heading]) {
        self.headings = headings
        startOrder = headings.indices.sortedStably { lhs, rhs in
            (headings[lhs].chapterIndex, headings[lhs].characterOffset, lhs)
                < (headings[rhs].chapterIndex, headings[rhs].characterOffset, rhs)
        }
    }

    /// Locate the next position, advancing past every heading that starts at
    /// or before it.
    package mutating func position(chapterIndex: Int, characterOffset: Int) -> HeadingPosition {
        if let previousPosition, (chapterIndex, characterOffset) < previousPosition {
            passedCount = 0
            containingIndex = nil
        }
        previousPosition = (chapterIndex, characterOffset)

        while passedCount < startOrder.count {
            let index = startOrder[passedCount]
            guard headings[index].startsAtOrBefore(chapterIndex: chapterIndex, characterOffset: characterOffset)
            else { break }
            containingIndex = max(containingIndex ?? index, index)
            passedCount += 1
        }
        return HeadingPosition(headings: headings, containingIndex: containingIndex)
    }
}

// MARK: - Time Formatting Helper

package enum TimeFormatting {
    /// Format seconds to h:mm:ss or m:ss (for visual display), in the
    /// digits of the interface's region.
    package static func format(_ seconds: TimeInterval) -> String {
        guard let totalSeconds = wholeSeconds(seconds) else {
            // Translators: Shown in place of a time (hours, minutes and seconds) that is not a usable number, such as an enormous or missing length.
            return InterfaceText.line("timeFormatting.unknownLength", "Unknown")
        }
        return totalSeconds.interfaceClock()
    }

    /// Format seconds as spoken words for VoiceOver (e.g. "1 hour, 3 minutes, 45 seconds").
    /// Omits zero-valued fields so "0:54:35" becomes "54 minutes, 35 seconds".
    /// Each language joins the parts its own way (`Duration.interfaceWords(fractionDigits:)`),
    /// and the audio editor says a length in the same words, with its tenths.
    package static func spoken(_ seconds: TimeInterval) -> String {
        guard let totalSeconds = wholeSeconds(seconds) else {
            // Translators: Spoken in place of a length of time that is not a usable number, such as an enormous or missing length.
            return InterfaceText.line("timeFormatting.spoken", "Unknown duration")
        }
        return Duration.seconds(totalSeconds).interfaceWords()
    }

    /// External metadata and estimates can contain invalid or enormous values.
    /// Use a failable conversion so rendering a label never traps the app.
    private static func wholeSeconds(_ seconds: TimeInterval) -> Int? {
        guard seconds.isFinite else { return nil }
        return Int(exactly: max(seconds, 0).rounded(.towardZero))
    }
}

// MARK: - Stepping a String's Characters Quickly

extension String {
    /// Calls `body` once for each Character of the string, in order, with
    /// the Character's first scalar and whether the Character is white space
    /// (`Character.isWhitespace`).
    ///
    /// It steps over the UTF-8 bytes in a buffer, by their offsets, rather
    /// than reading every Character whole (PERF21: 64 ms per MB of reading
    /// text before; several times faster again over the buffer, the November
    /// 14, 2026 import speed-up, H12). An ASCII byte followed by another
    /// ASCII byte, or by the end, is a whole Character: no ASCII scalar
    /// extends or prepends a grapheme cluster, and the one pair that forms
    /// one, CR LF, is white space like each of its halves. Such a byte is
    /// judged on its own: it is white space when it is a space or one of tab,
    /// line feed, vertical tab, form feed, and carriage return, the ASCII
    /// scalars with the Unicode White_Space property. Every other Character
    /// is stepped over whole, and is white space when its first scalar is, as
    /// `Character.isWhitespace` decides. Each step starts on a Character
    /// boundary, so `body` is called once for each Character.
    @inline(__always)
    package func forEachCharacter(_ body: (_ first: Unicode.Scalar, _ isWhitespace: Bool) -> Void) {
        var storage = self
        storage.makeContiguousUTF8()
        // A second name for the same storage, read inside the closure that
        // holds `storage` (a string may not be read while it is lent out).
        let reader = storage
        storage.withUTF8 { bytes in
            let utf8 = reader.utf8
            var offset = 0
            while offset < bytes.count {
                let byte = bytes[offset]
                if byte < 0x80, offset + 1 == bytes.count || bytes[offset + 1] < 0x80 {
                    body(Unicode.Scalar(byte), byte == 0x20 || (0x09...0x0D).contains(byte))
                    // CR LF is one Character: step past both halves, so the
                    // next step starts on a boundary.
                    let pairsWithLineFeed = byte == 0x0D && offset + 1 < bytes.count && bytes[offset + 1] == 0x0A
                    offset += pairsWithLineFeed ? 2 : 1
                } else {
                    // A Character beyond ASCII, or an ASCII byte a mark follows.
                    let index = utf8.index(utf8.startIndex, offsetBy: offset)
                    let first = reader.unicodeScalars[index]
                    body(first, first.properties.isWhitespace)
                    offset = utf8.distance(from: utf8.startIndex, to: reader.index(after: index))
                }
            }
        }
    }
}
