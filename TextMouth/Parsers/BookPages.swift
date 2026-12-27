import Foundation
import TextMouthBase

/// Where one page of a book begins (PG01): the page's label as its source
/// names it ("12", "xii", "A-3") and the place in the reading text where its
/// first word starts. A page is a navigation unit like a heading: it names a
/// place and adds no text, so it moves no saved position.
package struct PageBreak: Equatable, Hashable, Sendable, KeepsUnknownKeysBesideSynthesizedCoding {
    /// The page's label, never empty.
    package var label: String
    /// A braille page's alternate name from the printed book (FR68).
    package var printLabel: String?
    /// The chapter holding the page's first word. A parse leaves it 0 in
    /// `Chapter.pages`, as `Chapter.headings` carry 0; `DocumentContent.pages`
    /// holds each break with its chapter's index.
    package var chapterIndex: Int
    /// UTF-16 offset into the chapter's reading text, at the start of the
    /// page's first word.
    package var characterOffset: Int
    /// A later audio index can store another field on an individual page.
    /// Keep it beside the page when the chapter is written back (PG14).
    package var unknownKeys = UnknownKeys()

    /// The fields synthesized coding reads from the stored page.
    package static func isCodingKey(_ name: String) -> Bool {
        CodingKeys(stringValue: name) != nil
    }

    package init(label: String, chapterIndex: Int = 0, characterOffset: Int, printLabel: String? = nil) {
        self.label = label
        self.printLabel = printLabel
        self.chapterIndex = chapterIndex
        self.characterOffset = characterOffset
    }

    /// An audio chapter stores local breaks, as a text parse does, and
    /// every break must be reachable on the chapter's playback clock.
    func isValidAudioPage(in characterCount: Int) -> Bool {
        chapterIndex == 0 && (0..<characterCount).contains(characterOffset)
            && Self.isAudioPageLabel(label)
    }

    /// Both the recording's manifest and the index can be edited by
    /// hand. A blank label has no name to speak or type into Go to Page.
    static func isAudioPageLabel(_ label: String) -> Bool {
        label.count <= MarkdownPageMarker.maximumLabelLength && label.contains { !$0.isWhitespace }
    }

    /// Whether this page begins at or before a reading position. The last
    /// page satisfying this holds the position, by the same rule that finds a
    /// position's heading (`Heading.startsAtOrBefore`).
    package func startsAtOrBefore(chapterIndex: Int, characterOffset: Int) -> Bool {
        self.chapterIndex < chapterIndex
            || (self.chapterIndex == chapterIndex && self.characterOffset <= characterOffset)
    }

    /// Where a page that a marker places at `offset` (UTF-16, clamped to `text`)
    /// begins: the start of its first word (PG01).
    ///
    /// At whitespace, the place moves forward past the whitespace to the next
    /// Character that is not whitespace, or to the text's end. Inside a word it
    /// moves back to the word's start. At a word's first Character, or at the
    /// text's end, it stays. An EPUB page-break element often stands just
    /// before the space that begins its page ("end.<span/> The next"), and a
    /// page can begin inside a hyphenated word; either way the page begins, for
    /// a listener, at its first whole word, so the place a move by page lands
    /// on and the page shown agree.
    package static func firstWordStart(in text: String, at offset: Int) -> Int {
        let length = text.utf16Length
        let clamped = min(max(0, offset), length)
        guard clamped < length else { return length }

        var index = text.index(atUTF16Offset: clamped)
        guard text[index].isWhitespace else {
            // In a word or at its start: the reader's own snap decides.
            return text.snappedWordStart(at: clamped)
        }
        // On whitespace: step forward to the next word, or to the end.
        while index < text.endIndex, text[index].isWhitespace {
            index = text.index(after: index)
        }
        return text.utf16Offset(of: index)
    }
}

/// A book's pages in book order (PG01), with the lookups that turn a reading
/// position into "Page 12 of 300".
package struct BookPages: Equatable, Sendable {
    /// A book without pages.
    package static let none = BookPages(breaks: [])

    /// The pages, sorted by (chapter, offset, the order they were given), so
    /// pages at one place (blank pages) keep their order.
    package let breaks: [PageBreak]

    /// N of "Page 12 of N": the largest label that is a whole number (only
    /// ASCII digits, and an `Int` can hold it), so a book numbered i to xiv and
    /// then 1 to 300 says "of 300"; the number of pages when no label is one;
    /// 0 with no pages.
    package let total: Int

    package init(breaks: [PageBreak]) {
        // Sorting the indices, not the breaks, keeps the given order among
        // equal places without relying on the sort being stable.
        self.breaks = breaks.indices.sortedStably { lhs, rhs in
            (breaks[lhs].chapterIndex, breaks[lhs].characterOffset, lhs)
                < (breaks[rhs].chapterIndex, breaks[rhs].characterOffset, rhs)
        }.map { breaks[$0] }
        total = breaks.compactMap { Self.wholeNumber($0.label) }.max() ?? breaks.count
    }

    /// Whether the book has no pages.
    package var isEmpty: Bool { breaks.isEmpty }

    /// The number of pages.
    package var count: Int { breaks.count }

    /// The index in `breaks` of the page holding a place: the last break at or
    /// before it, found by binary search. Nil before the first page. Where
    /// several breaks share an offset, the last of them holds the place.
    package func index(ofPageAtChapter chapterIndex: Int, offset characterOffset: Int) -> Int? {
        // Find the first break that starts after the place; the one before it
        // (if any) holds the place.
        var low = 0
        var high = breaks.count
        while low < high {
            let middle = low + (high - low) / 2
            if breaks[middle].startsAtOrBefore(chapterIndex: chapterIndex, characterOffset: characterOffset) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The place described by pages.
    package func position(atChapter chapterIndex: Int, offset characterOffset: Int) -> PagePosition {
        PagePosition(pages: self, index: index(ofPageAtChapter: chapterIndex, offset: characterOffset))
    }

    /// The label as a whole number: nil unless it is not empty, holds only
    /// ASCII digits, and fits an `Int`. "+5", "-3", and Arabic-Indic digits
    /// are not whole numbers here.
    package static func wholeNumber(_ label: String) -> Int? {
        guard !label.isEmpty, label.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) })
        else { return nil }
        return Int(label)
    }
}

/// A reading position described by the book's pages (PG01), modelled on
/// `HeadingPosition`: which page holds the place, and how many pages the book
/// has.
package struct PagePosition: Equatable, Sendable {
    /// The page holding the position: the last page that starts at or before
    /// it. Nil before the first page, and in a book without pages.
    package let page: PageBreak?
    /// 1-based index of `page` among the book's pages, or nil when `page` is.
    package let number: Int?
    /// The number of pages in the book.
    package let count: Int
    /// The book's page total (`BookPages.total`), the N of "Page 12 of N".
    package let total: Int
    /// The first page's label, for "Before page i"; nil in a book without pages.
    package let firstLabel: String?

    /// Describe the page at `index` of `pages` (nil for a place before the
    /// first page), as found by `BookPages.index(ofPageAtChapter:offset:)`.
    package init(pages: BookPages, index: Int?) {
        // A stale or out-of-range index describes no page rather than trapping.
        let valid = index.flatMap { pages.breaks.indices.contains($0) ? $0 : nil }
        page = valid.map { pages.breaks[$0] }
        number = valid.map { $0 + 1 }
        count = pages.count
        total = pages.total
        firstLabel = pages.breaks.first?.label
    }

    /// The shared position label: "Page 12 of 300", "Before page i" before the
    /// first page, or an empty string for a book without pages (callers drop
    /// empty parts rather than speak them).
    package var label: String {
        // The total is written without digit grouping, as a page number is:
        // "Page 12 of 1200", so both numbers read alike.
        if let page {
            // Translators: Where the reader is in a book that has pages. %1$@ is the page's label (a number or a roman numeral, an identifier written without digit grouping); %2$@ is the number of pages, written without digit grouping.
            return InterfaceText.line("pagePosition.label.numberOfTotal", "Page \(page.label) of \(String(total))")
        }
        if let firstLabel {
            // Translators: Where the reader is before the first page of a book that has pages. %@ is the first page's label, an identifier.
            return InterfaceText.line("pagePosition.label.before", "Before page \(firstLabel)")
        }
        return ""
    }
}
