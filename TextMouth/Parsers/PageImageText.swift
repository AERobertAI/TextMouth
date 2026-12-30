import CoreGraphics
import Foundation
import TextMouthBase

// MARK: - One Page's Text

/// What text recognition read on one page of a book of pictures (FMT34),
/// with the title the page's chapter takes when the book has several pages.
package struct PageImagePageText: Equatable, Sendable {
    /// The title of the page's chapter in a book of several pages ("Page 3",
    /// or a ComicInfo.xml's name for it); a book of one page has no chapters.
    package var title: String
    /// The page's paragraphs, each the lines it holds in reading order;
    /// empty for a page on which no text was found.
    package var paragraphs: [[String]]
    /// The page's text as its book's content.md has it, which stands in place
    /// of `paragraphs` when these are clearly the poorer (`keep(_:)`).
    package private(set) var earlierText: String?

    /// Whether any text was found on the page, now or before.
    package var hasText: Bool { earlierText != nil || !paragraphs.isEmpty }

    /// Keeps `earlier`, the text the page has in its book's content.md, when
    /// this reading of the page is clearly the poorer
    /// (`PageImageText.lettersMissed(by:of:isUnread:)`).
    /// - Returns: how many letters fewer this reading found when `earlier` is
    ///   kept; nil when this reading stands.
    package mutating func keep(_ earlier: String, isUnread: Bool = false) -> Int? {
        let missed = PageImageText.lettersMissed(
            by: paragraphs.joined().joined(separator: "\n"), of: earlier, isUnread: isUnread
        )
        if missed != nil { earlierText = earlier }
        return missed
    }
}

// MARK: - Lines into Paragraphs, Pages into Markdown

/// How a picture's recognized lines become the paragraphs of its page, and
/// a book's pages its content.md (FMT34).
///
/// Vision gives lines, not paragraphs. A letter's address, date, greeting,
/// and paragraphs are told apart by the space between them, and a book
/// page's paragraphs by their indented first lines, so a new paragraph
/// begins where either is seen (`paragraphs(of:)`). Each line is written as
/// a line of Markdown. A soft break reads as a space except where a wrapped
/// line of Chinese or Japanese goes on (`MarkdownNode.isReadAsSpace`).
/// A blank line keeps the paragraphs apart.
package enum PageImageText {
    /// How far apart two rows must be, measured from the foot of one to the
    /// top of the next, in the page's usual line height, for the second to
    /// begin a paragraph: lines of a paragraph are about a fifth of a line
    /// apart, and a blank line puts more than one line between them.
    package static let paragraphGap: CGFloat = 0.75

    /// How much further right than its paragraph's lines a line must begin,
    /// as a share of the picture's width, to begin a paragraph of its own
    /// when the line before it ends a sentence: a book's first-line indent is
    /// a few letters wide, more than the drift of a photographed page's
    /// margin from one line to the next.
    package static let paragraphIndent: CGFloat = 0.02

    /// The paragraphs of `lines`, given in reading order: each a run of
    /// lines, trimmed, with empty lines left out. A line begins a new
    /// paragraph when it stands below the line before it by more than
    /// `paragraphGap` of the page's usual line height, or when it begins
    /// more than `paragraphIndent` further right than its paragraph's lines
    /// and the line before it ends a sentence. A line on the same row as the
    /// one before it (`RecognizedTextLine.isOnRow(of:)`) always joins it. A
    /// page that leans in the picture is measured as if it were level.
    package static func paragraphs(of lines: [RecognizedTextLine]) -> [[String]] {
        let kept = RecognizedTextLine.levelled(trimmed(lines))
        guard let first = kept.first else { return [] }
        let lineHeight = medianHeight(of: kept)

        var paragraphs: [[String]] = [[first.text]]
        var previous = first
        // The left edge of the paragraph being read: its leftmost line that
        // is not beside another on its row.
        var paragraphLeft = first.normalizedBounds.minX
        for line in kept.dropFirst() {
            let above = previous.normalizedBounds
            let bounds = line.normalizedBounds
            let onSameRow = line.isOnRow(of: previous)
            let gap = above.minY - bounds.maxY
            let afterGap = !onSameRow && gap > paragraphGap * lineHeight
            let indented = !onSameRow && bounds.minX - paragraphLeft > paragraphIndent && mayEndParagraph(previous.text)
            if afterGap || indented {
                paragraphs.append([line.text])
                paragraphLeft = bounds.minX
            } else {
                paragraphs[paragraphs.count - 1].append(line.text)
                if !onSameRow { paragraphLeft = min(paragraphLeft, bounds.minX) }
            }
            previous = line
        }
        return paragraphs
    }

    /// `lines` with the white space around their text left out, and those
    /// with no more than that.
    static func trimmed(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        lines.compactMap { line in
            var line = line
            line.text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.text.isEmpty ? nil : line
        }
    }

    /// The middle of the lines' heights: the page's usual line height, which
    /// a heading or a footnote among them does not move far.
    private static func medianHeight(of lines: [RecognizedTextLine]) -> CGFloat {
        let heights = lines.map(\.normalizedBounds.height).sortedStably()
        return heights[heights.count / 2]
    }

    /// Whether `line` ends as a paragraph may, for the indent rule: it ends a
    /// sentence, or ends in a colon or a closing quotation mark, whatever
    /// stands before that (Japanese puts no 。 before 」).
    private static func mayEndParagraph(_ line: String) -> Bool {
        guard let last = line.last else { return false }
        let isClosingQuote = last.isClosingMark && last.unicodeScalars.first?.properties.isQuotationMark == true
        return isClosingQuote || last == ":" || last == "：" || line.endsSentence
    }

    // MARK: - A Page Read Again

    /// How many letters fewer `text`, a new reading of a page, has than
    /// `earlier`, the text the page has in its book's content.md, when they
    /// are more than a twentieth and the page is to keep what it has; nil when
    /// the new reading stands. The one rule for a page of a book of pictures
    /// and of a scanned PDF (B225).
    ///
    /// Text recognition may fail for a while, and Vision has lost lines of a
    /// page without a word: from four to sixteen of its 24 to 38, the long
    /// ones, in one app and at every try (B56). Otherwise it finds the same
    /// letters each time, and the rows it lost are read as well since, so a
    /// page has no fewer than before, but for a few that another macOS or iOS
    /// may see in a drawing. A page of Japanese that was read as Latin letters
    /// has fewer of its own, and is none the poorer (B224).
    /// - Parameter isUnread: Whether recognition stopped on the page this time
    ///   (B252). It then keeps any letter it has: a PDF page's own text can
    ///   hide that a few words of its picture are missing.
    package static func lettersMissed(by text: String, of earlier: String, isUnread: Bool = false) -> Int? {
        let before = letters(in: earlier), missed = before - letters(in: text)
        if isUnread { return before > 0 ? max(missed, 0) : nil }
        guard 20 * missed > before, !PageScripts.othersAre(in: text) || PageScripts.othersAre(in: earlier) else { return nil }
        return missed
    }

    /// How many letters and digits `text` has.
    static func letters(in text: String) -> Int { text.count(where: { $0.isLetter || $0.isNumber }) }

    // MARK: - The Book's Markdown

    /// The content.md of a book of `pages`, in order.
    ///
    /// A book of one page is one chapter, titled by the book: its page's
    /// marker, then its paragraphs. A book of several pages has a chapter for
    /// each page on which text was found, titled by the page; a page without
    /// text has no chapter, and its marker follows the text of the page
    /// before it, or, before the first page with text, precedes that page's
    /// own, so every page can still be gone to by number, as a PDF's pages
    /// without text keep their markers.
    ///
    /// Each line is written for the cache reader to read back exactly as
    /// recognized, with only the backslashes it needs, as a transcript's text
    /// is (`MarkdownLiteral.minimallyEscaped` with smart punctuation, and
    /// `guardingLineStart`), so that a page corrected in Edit Text reads
    /// plainly there.
    /// - Parameter includesPages: whether page markers are written (PG06);
    ///   false writes the text as it is read without pages.
    package static func markdown(of pages: [PageImagePageText], includesPages: Bool) -> String {
        /// Writes the marker of page `number` (from 1) into `markdown`.
        func writeMarker(_ number: Int, into markdown: inout String) {
            guard includesPages else { return }
            let marker = MarkdownPageMarker(label: String(number), ordinal: number)
            MarkdownMarkerWriter.write(marker.markdown, inline: false, into: &markdown)
        }
        /// Writes `page`'s paragraphs, or the text it keeps, after what `markdown` holds.
        func writeText(of page: PageImagePageText, into markdown: inout String) {
            MarkdownMarkerWriter.ensureBlankLine(&markdown)
            markdown += page.earlierText ?? page.paragraphs.map { lines in
                lines.map { MarkdownLiteral.guardingLineStart(MarkdownLiteral.minimallyEscaped($0, smartPunctuation: true)) }
                    .joined(separator: "\n")
            }.joined(separator: "\n\n")
        }

        if pages.count == 1, let page = pages.first {
            var markdown = ""
            writeMarker(1, into: &markdown)
            writeText(of: page, into: &markdown)
            return markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var chapters: [String] = []
        // The pages without text before the first page with some.
        var markersBeforeText: [Int] = []
        for (index, page) in pages.enumerated() {
            let number = index + 1
            guard page.hasText else {
                if chapters.isEmpty {
                    markersBeforeText.append(number)
                } else {
                    writeMarker(number, into: &chapters[chapters.count - 1])
                }
                continue
            }
            var body = ""
            for waiting in markersBeforeText + [number] {
                writeMarker(waiting, into: &body)
            }
            markersBeforeText = []
            writeText(of: page, into: &body)
            chapters.append("\(ContentMarkdown.chapterMarker(title: page.title))\n\(body)")
        }
        // A marker written as a block ends in a blank line of its own, which
        // the blank line between chapters makes enough.
        return chapters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\n\n")
    }

    /// The text of each page in `markdown`, a content.md that `markdown(of:includesPages:)`
    /// or a PDF's reader (`PDFTextParser`) wrote with its pages: what stands
    /// under each page's marker, as it is written there, and empty for a page
    /// without text. For recognition comparisons, omit the captions the
    /// listener asked for after the earlier recognition.
    package static func pageTexts(in markdown: String, includingPictures: Bool = true) -> [String] {
        pageLines(in: markdown, includingPictures: includingPictures).map {
            $0.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// A PDF marker and each page body end with one blank line. Remove
    /// just those separators so a retained page keeps the extra newline
    /// before an outline heading, exactly as a fresh reading writes it.
    static func pdfPageTexts(in markdown: String) -> [String] {
        pageLines(in: markdown, includingPictures: false).map { lines in
            let body = lines.dropFirst(lines.first == "" ? 1 : 0)
            return body.dropLast(body.last == "" ? 1 : 0).joined(separator: "\n")
        }
    }

    /// The lines between successive markers, including their blank lines.
    private static func pageLines(in markdown: String, includingPictures: Bool) -> [[Substring]] {
        let chapters = ContentMarkdown.splitChapters(markdown).map(\.content)
        var pages: [[Substring]] = []
        // A book of one page has no chapters.
        for text in chapters.isEmpty ? [markdown] : chapters {
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if MarkdownPageMarker.decode(String(line)) != nil {
                    pages.append([])
                } else if let index = pages.indices.last {
                    // Undo exactly the blank line and picture that
                    // namingPictures inserts after the page marker.
                    if !includingPictures, pages[index].count == 1, pages[index].first?.isEmpty == true,
                       PictureMarkdown.isPagePicture(line) {
                        pages[index].removeLast()
                    } else {
                        pages[index].append(line)
                    }
                }
            }
        }
        return pages
    }
}

/// Books whose pictures have positions on pages rather than names in
/// their text. Preserve every line the first reading found, including
/// pages without chapters of their own.
package protocol PagePictureSource: BookPictureSource {
    /// The number of page markers that correspond to this file.
    var pageCount: Int { get }

    /// The picture keys in reading order on one page, numbered from one.
    func names(onPage number: Int, hasText: Bool) -> [String]
}

extension PagePictureSource {
    /// A reference is local to these pages. Never open an outside address.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        source.hasPrefix("#page-") ? source : nil
    }

    /// Insert references immediately under existing page markers, only
    /// on request. A different page count cannot be matched safely.
    package func namingPictures(in markdown: String) throws -> String {
        guard pageCount <= MarkdownPageMarker.maximumPagesPerBook else { throw PageImageError.tooManyPages(pageCount) }
        try DocumentByteLimit.check(byteCount: Int64(markdown.utf8.count))
        // Hold one position and two flags per current page. A long run
        // of blank lines must not allocate an array of substrings.
        var result = "", copied = markdown.startIndex, insertion = copied, start = copied
        var page = 0, count = 0
        var hasText = false, named = false

        /// Copy up to this page's marker only if a picture belongs here.
        func finishPage() throws {
            guard page > 0, !named else { return }
            try ImportCancellation.throwIfCancelled()
            let names = autoreleasepool { self.names(onPage: page, hasText: hasText) }
            guard !names.isEmpty else { return }
            count += names.count
            guard count <= PictureDescriptionRecord.maximumPictures else { throw CocoaError(.fileReadCorruptFile) }
            result += markdown[copied..<insertion]
            copied = insertion
            for name in names { result += "\n\n" + PictureMarkdown.image("", source: name) }
            try DocumentByteLimit.check(byteCount: Int64(result.utf8.count))
        }

        while start < markdown.endIndex {
            let end = markdown[start...].firstIndex(of: "\n") ?? markdown.endIndex
            let line = markdown[start..<end]
            start = end == markdown.endIndex ? end : markdown.index(after: end)
            if line.hasPrefix(MarkdownPageMarker.prefix), MarkdownPageMarker.decode(String(line)) != nil {
                try finishPage()
                page += 1
                guard page <= pageCount else { throw PageImageError.cannotDecode }
                insertion = end
                hasText = false
                named = false
            } else if ContentMarkdown.isChapterMarker(line) {
                // A one-page transcript can begin with a chapter title.
                if page == 0, !hasText { insertion = start }
            } else {
                if !hasText { hasText = line.contains { !$0.isWhitespace } }
                if !named { named = line.contains("](<#page-") }
            }
        }
        // An older single sheet has exactly one possible location. A
        // book with several sheets must have all its page markers.
        let unmarked = page == 0
        if unmarked, pageCount == 1, !named {
            copied = insertion
            result = String(markdown[..<insertion]) + MarkdownPageMarker(label: "1", ordinal: 1).markdown
            page = 1
        }
        guard page == pageCount else { throw PageImageError.cannotDecode }
        try finishPage()
        if count == 0 { return markdown }
        if unmarked { result += "\n\n" }
        result += markdown[copied...]
        try DocumentByteLimit.check(byteCount: Int64(result.utf8.count))
        return result
    }
}
