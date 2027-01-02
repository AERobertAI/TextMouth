import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - A Formatted Chapter (FR78)

/// One block of a formatted chapter: a paragraph, a heading, or a picture's
/// words, and where its text stands in the chapter's reading text.
struct FormattedBlock: Equatable, Sendable {
    /// What a block is, which decides its element.
    enum Kind: Equatable, Sendable {
        /// A paragraph: a `p`.
        case paragraph
        /// A heading of `level` 1 to 6: an `h1` to an `h6`.
        case heading(level: Int)
        /// A picture's words: a `figure`'s caption.
        case picture
        /// Code on lines of its own: a `pre` (`FormattedMarkdownWriter`).
        case code
        /// A table's cell with words in it: a `th` in the header row, a
        /// `td` in the body (`FormattedMarkdownWriter`).
        case cell(isHeader: Bool)
    }

    /// What the block is.
    var kind: Kind
    /// Where its text stands, in UTF-16 offsets of the chapter's reading
    /// text. The block's text in the page is exactly the reading text here.
    var range: Range<Int>
    /// Where speech begins to read it: at its text's start, or before it at
    /// the name of a cell's column (FR25), which the page has over the column
    /// and not in the cell, since VoiceOver says a table's headers itself. In
    /// a book's own page also at first words that it shows in another way, as
    /// a formula or a picture (`FormattedTextAlignment`).
    var spokenStart: Int

    /// A block of `kind` whose text stands at `range`, read from `spokenStart`
    /// on, or, with nil, from its text's start.
    init(kind: Kind, range: Range<Int>, spokenStart: Int? = nil) {
        self.kind = kind
        self.range = range
        self.spokenStart = spokenStart ?? range.lowerBound
    }

    /// The part of the reading text that is the block's to speech: its text,
    /// after its column's name where one is said.
    var spokenRange: Range<Int> { spokenStart..<range.upperBound }
}

/// A chapter, or a window of one, written as an HTML document, with the map
/// that pairs its blocks with the reading text. The map goes to TextMouth's
/// script after the load and never into the document.
struct FormattedChapter: Equatable, Sendable {
    /// The whole document.
    var html: String
    /// The blocks, in reading order; block `n`'s element has the id
    /// `FormattedChapterWriter.blockID(n)`.
    var blocks: [FormattedBlock]
    /// The part of the chapter written, in UTF-16 offsets.
    var range: Range<Int>
    /// The destinations of numbered Markdown marks. The script sends the
    /// number alone, so an address in the book can never choose a chapter.
    var notes: [Int: MarkdownStructure.Note] = [:]
    /// Where speech reads each picture that answers a press by itself, in a
    /// book's own document (`FormattedTextAlignment.Result.pictures`). To the
    /// script they are the blocks after the last one.
    var pictureStarts: [Int] = []

    /// The map as the script takes it: each block's start and length, flat.
    var scriptMap: [Int] {
        blocks.flatMap { [$0.range.lowerBound, $0.range.count] }
    }

    /// The block that holds `offset`, in its text or in the name said before
    /// it, or, for an offset between two blocks (the blank lines that part
    /// them), the one before it; the first block for an offset before every
    /// block; nil when there are no blocks.
    func blockIndex(at offset: Int) -> Int? {
        guard !blocks.isEmpty else { return nil }
        // The last block that starts at or before the offset, by halving.
        var low = 0
        var high = blocks.count
        while low < high {
            let middle = (low + high) / 2
            if blocks[middle].spokenStart <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return max(low - 1, 0)
    }
}

// MARK: - The Writer

/// Writes a chapter's reading text as an HTML document (FR78's generated
/// view), from `Chapter` alone, so it serves every text format, a book with a
/// password, and a chapter whose markup was refused.
///
/// - A blank line ends a block: two or more line feeds, with nothing between
///   them but spaces, tabs, and carriage returns. A block is a `p` whose
///   style keeps its white space (`white-space: pre-wrap`), so a single line
///   feed stays a character of the text.
/// - A block, or a whole line of one, is a heading when a `Heading` of the
///   chapter starts at its first character and its text is the heading's;
///   a picture's words (`PictureLine`) on lines of their own are a
///   `figure`'s caption.
/// - A page that begins in the text is a labelled page break, inside its
///   block or between two blocks. Its visible number is hidden from
///   assistive technology and stands outside the map.
/// - Every block has an id and `tabindex="-1"`, so the script can focus it.
/// - A window that does not begin its chapter starts with a Previous part
///   button, and one that does not end it ends with a Next part button
///   (FR78's phase 2). They are buttons of the page, outside the map, which
///   the script hears. One page at a time, they are Previous page and Next
///   page, and go on into the chapters before and after (FR95,
///   `Labels.partTitles(around:of:)`).
/// - Where the book names its language, each paragraph and heading declares
///   it (`lang`), so VoiceOver reads the book's words in that language's
///   voice, and each page break declares the interface language its words
///   are in. Nothing else claims a language: the web area's name is the
///   app's, and a picture's words may be the computer's, written in the
///   language the app had when it described them, which the chapter does
///   not keep.
///
/// The invariant, which a test holds on every book of `TestData/`: each
/// block's text in the document is the reading text at the block's offsets,
/// unit for unit. So the writer puts no white space between tags, and
/// escapes with `XMLEscaping.lengthKeepingHTML(_:)`.
enum FormattedChapterWriter {
    /// The words the document holds that are not the book's.
    struct Labels: Sendable {
        /// What VoiceOver calls the web area: "Book content".
        var contentName: String
        /// What VoiceOver calls a page break after its name: "page break".
        var pageBreak: String
        /// A page break's name from the page's label: "Page 12".
        var pageName: @Sendable (String) -> String
        /// The button before a window that does not begin its chapter:
        /// "Previous part".
        var previousPart: String
        /// The button after a window that does not end its chapter: "Next
        /// part".
        var nextPart: String
        /// The language the words are in, as a language tag: "en".
        var language: String
        /// Whether the first button also stands before a window that begins
        /// its chapter: it then goes to the chapter before (FR95).
        var goesOnBefore = false
        /// Whether the second button also stands after a window that ends
        /// its chapter: it then goes to the chapter after.
        var goesOnAfter = false

        /// The titles of the buttons before and after `window` of a chapter
        /// that is `whole`: nil at an end that needs none.
        func partTitles(around window: Range<Int>, of whole: Range<Int>) -> (previous: String?, next: String?) {
            (
                window.lowerBound > whole.lowerBound || goesOnBefore ? previousPart : nil,
                window.upperBound < whole.upperBound || goesOnAfter ? nextPart : nil
            )
        }

        /// The app's words, in the interface language.
        static var current: Labels {
            Labels(
                contentName: ReaderTextArea.accessibilityLabel,
                pageBreak: BookContentWording.pageBreak,
                pageName: { ReaderPageWording.arrived(at: $0) },
                previousPart: BookContentWording.previousPart,
                nextPart: BookContentWording.nextPart,
                language: InterfaceLanguage.current.language
            )
        }
    }

    /// The id of block `index`'s element.
    static func blockID(_ index: Int) -> String {
        "b\(index)" // l10n: no (an element id)
    }

    /// The id of the page break of the chapter's page `index`
    /// (`Chapter.pages`).
    static func pageID(_ index: Int) -> String {
        "pg\(index)" // l10n: no (an element id)
    }

    /// `chapter`, or the part of it in `range`, as a document.
    ///
    /// - Parameters:
    ///   - chapter: The chapter, with its headings, pages, and pictures.
    ///   - range: The window to write, in UTF-16 offsets of the chapter's
    ///     text, clamped to it; nil writes the whole chapter.
    ///   - language: The book's language, a well-formed language tag
    ///     (`ExportBookDetails.languageTag(_:)`), or nil when the book names
    ///     none.
    ///   - labels: The words that are not the book's.
    ///   - styleSheet: The document's style sheet.
    static func write(
        _ chapter: Chapter,
        range: Range<Int>? = nil,
        language: String? = nil,
        labels: Labels = .current,
        styleSheet: String = FormattedTextScript.styleSheet
    ) -> FormattedChapter {
        let frame = Frame(chapter, range: range, language: language, labels: labels)
        let blocks = blocks(of: frame.units, startingAt: frame.window.lowerBound, chapter: chapter)
        let breaks = pageBreaks(of: chapter, in: frame.window, blocks: blocks)

        var body = ""
        for (index, block) in blocks.enumerated() {
            // The breaks that fall before this block's first character.
            for page in breaks.before[index] ?? [] {
                body += frame.pageBreak(page)
            }
            // The breaks inside it, each with the offset it cuts the text at.
            let inner = (breaks.inside[index] ?? []).map {
                (offset: chapter.pages[$0].characterOffset, markup: frame.pageBreak($0))
            }
            body += markup(of: block, index: index, frame: frame, breaks: inner)
        }
        for page in breaks.before[blocks.count] ?? [] {
            body += frame.pageBreak(page)
        }
        return frame.document(body: body, blocks: blocks, styleSheet: styleSheet)
    }

    // MARK: The Frame

    /// What every document of a chapter shares, whichever writer makes its
    /// blocks (this one, or `FormattedMarkdownWriter`): the window and its
    /// text, the two languages, the page breaks' markup, the escaping, and
    /// the document's ends.
    struct Frame {
        /// The chapter written.
        let chapter: Chapter
        /// The whole chapter, in UTF-16 offsets.
        let whole: Range<Int>
        /// The window written, clamped to the chapter.
        let window: Range<Int>
        /// The window's text, in UTF-16 units.
        let units: [UInt16]
        /// The words that are not the book's.
        let labels: Labels
        /// The book's language attribute (`lang(_:)`), or empty when the
        /// book names none: it goes on the book's own words.
        let bookLang: String
        /// The interface's language attribute, or empty when the book names
        /// no language: it goes on the app's words among the book's. With
        /// no language named, nothing claims one.
        let appLang: String
        /// Whether the book itself reads from right to left, from its
        /// declared language or, when none is named, from its first letter.
        let isBookRightToLeft: Bool
        /// Explicit direction attribute for the app's own chrome (part
        /// buttons, page breaks) when the interface direction differs from
        /// the book's document direction; empty when they match.
        let appDir: String

        /// The frame of `chapter`, or of the part of it in `range` (nil for
        /// the whole), for a book in `language` (nil when it names none).
        init(_ chapter: Chapter, range: Range<Int>?, language: String?, labels: Labels) {
            self.chapter = chapter
            whole = 0..<chapter.text.utf16Length
            window = (range ?? whole).clamped(to: whole)
            units = Array(chapter.text.utf16.dropFirst(window.lowerBound).prefix(window.count))
            self.labels = labels
            bookLang = language.map(FormattedChapterWriter.lang) ?? ""
            appLang = language == nil ? "" : FormattedChapterWriter.lang(labels.language)
            isBookRightToLeft = ExportTextDirection.isRightToLeft(language: language, chapterText: chapter.text)
            let isAppRightToLeft = ExportTextDirection.isRightToLeft(language: labels.language)
            appDir = isAppRightToLeft == isBookRightToLeft
                ? ""
                : (isAppRightToLeft ? " dir=\"rtl\"" : " dir=\"ltr\"") // l10n: no (markup)
        }

        /// The page break of the chapter's page `index`.
        func pageBreak(_ index: Int) -> String {
            pageBreakMarkup(index, of: chapter, labels: labels, lang: appLang, dir: appDir)
        }

        /// The reading text at `range`, in the chapter's offsets and inside
        /// the window, escaped for an element's content with every length
        /// kept. A range that cuts a surrogate pair, which no boundary a
        /// writer makes does, still keeps its length: the lone half decodes
        /// as one U+FFFD.
        func escaped(_ range: Range<Int>) -> String {
            XMLEscaping.lengthKeepingHTML(String(decoding: units[local(range)], as: UTF16.self))
        }

        /// The reading text at `range`, anywhere in the chapter, escaped
        /// alike: a column's name that a later part of its table repeats.
        func escapedAnywhere(_ range: Range<Int>) -> String {
            let units = chapter.text.utf16.dropFirst(range.lowerBound).prefix(range.count)
            return XMLEscaping.lengthKeepingHTML(String(decoding: Array(units), as: UTF16.self))
        }

        /// `range`, in the chapter's offsets and inside the window, in the
        /// offsets of `units`.
        func local(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound - window.lowerBound)..<(range.upperBound - window.lowerBound)
        }

        /// Whether the reading text at `range`, in the chapter's offsets
        /// and inside the window, has anything to see or hear
        /// (`isBlank(_:)`); a block without is left out.
        func showsSomething(in range: Range<Int>) -> Bool {
            units[local(range)].contains { !isBlank($0) }
        }

        /// The document whose body is `body`, between the part buttons the
        /// window's edges need, with `blocks` as its map.
        func document(body: String, blocks: [FormattedBlock], styleSheet: String) -> FormattedChapter {
            let rootDir = isBookRightToLeft ? " dir=\"rtl\"" : "" // l10n: no (markup)
            var html = "<!DOCTYPE html><html\(rootDir) aria-label=\"\(XMLEscaping.attribute(labels.contentName))\"><head>" // l10n: no (markup)
            html += "<meta charset=\"utf-8\"><meta name=\"viewport\" content=\"\(FormattedTextScript.viewport)\">" // l10n: no (markup)
            html += "<title>\(XMLEscaping.text(chapter.title))</title><style>\(styleSheet)</style></head><body>" // l10n: no (markup)
            let parts = labels.partTitles(around: window, of: whole)
            if let previous = parts.previous {
                html += partButton(FormattedTextScript.previousPartID, previous, lang: appLang, dir: appDir)
            }
            html += body
            if let next = parts.next {
                html += partButton(FormattedTextScript.nextPartID, next, lang: appLang, dir: appDir)
            }
            html += "</body></html>" // l10n: no (markup)
            return FormattedChapter(html: html, blocks: blocks, range: window)
        }
    }

    // MARK: Blocks

    /// The line feed, which parts blocks and lines.
    private static let lineFeed: UInt16 = 0x0A

    /// Whether `unit` shows nothing (`XMLEscaping.showsNothing`): white
    /// space of any width, the em and thin spaces too, or a mark that takes
    /// no room, such as the left-to-right and right-to-left marks of a
    /// Hebrew or Arabic book. A block of these alone is left out, as the
    /// blank lines are. Half of a surrogate pair is never blank: no white
    /// space lies past U+FFFF.
    static func isBlank(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return XMLEscaping.showsNothing(scalar)
    }

    /// Whether `unit` is white space a blank line may hold between its two
    /// line feeds: a space, a tab, or a carriage return (a text with Windows
    /// line ends parts its paragraphs with "\r\n\r\n").
    private static func isLineSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0D
    }

    /// A heading or a picture whose text may become a block of its own.
    private struct Mark {
        /// Where its text stands, in the window's own offsets.
        var range: Range<Int>
        /// The block it becomes.
        var kind: FormattedBlock.Kind
    }

    /// The window's blocks: the runs of text that blank lines part (two or
    /// more line feeds with at most spaces, tabs, and carriage returns
    /// between them), each cut further where a heading or a picture has
    /// lines of its own. `units` is the window's text and `start` its offset
    /// in the chapter.
    private static func blocks(of units: [UInt16], startingAt start: Int, chapter: Chapter) -> [FormattedBlock] {
        let marks = marks(of: chapter, in: units, startingAt: start)
        var blocks: [FormattedBlock] = []
        var nextMark = 0
        // Adds `range` (window offsets) as a block, unless it shows nothing.
        func add(_ range: Range<Int>, _ kind: FormattedBlock.Kind) {
            guard units[range].contains(where: { !isBlank($0) }) else { return }
            blocks.append(FormattedBlock(kind: kind, range: (range.lowerBound + start)..<(range.upperBound + start)))
        }
        // Cuts the run `run` at each mark that has lines of its own in it.
        func addRun(_ run: Range<Int>) {
            var from = run.lowerBound
            while nextMark < marks.count, marks[nextMark].range.lowerBound < run.upperBound {
                let mark = marks[nextMark]
                nextMark += 1
                let range = mark.range
                // Its lines are its own when a line feed, or the run's edge,
                // stands on each side of it.
                guard range.lowerBound >= from, range.upperBound <= run.upperBound,
                      range.lowerBound == from || units[range.lowerBound - 1] == lineFeed,
                      range.upperBound == run.upperBound || units[range.upperBound] == lineFeed else { continue }
                if range.lowerBound > from {
                    // The text before it, less the line feed that parts them.
                    add(from..<(range.lowerBound - 1), .paragraph)
                }
                add(range, mark.kind)
                from = min(range.upperBound + 1, run.upperBound)
            }
            if from < run.upperBound {
                add(from..<run.upperBound, .paragraph)
            }
        }

        var runStart = 0
        var index = 0
        while index < units.count {
            guard units[index] == lineFeed else {
                index += 1
                continue
            }
            // From this line feed on, through line feeds and the white space
            // a blank line may hold: how many line feeds, and where the last
            // one ends.
            var end = index + 1
            var feeds = 1
            var lastFeedEnd = end
            while end < units.count, units[end] == lineFeed || isLineSpace(units[end]) {
                if units[end] == lineFeed {
                    feeds += 1
                    lastFeedEnd = end + 1
                }
                end += 1
            }
            if feeds >= 2 {
                // A blank line: the run before it ends, and the next begins
                // after its last line feed.
                if index > runStart { addRun(runStart..<index) }
                runStart = lastFeedEnd
                index = lastFeedEnd
            } else {
                // A single line feed is a character of its block.
                index += 1
            }
        }
        if runStart < units.count { addRun(runStart..<units.count) }
        return blocks
    }

    /// The chapter's headings and pictures that lie whole inside the window,
    /// in reading order, none overlapping the one before. A heading counts
    /// only where the text at its offset is its own text: some formats place
    /// a heading at a passage that does not spell it, and that passage stays
    /// a paragraph.
    private static func marks(of chapter: Chapter, in units: [UInt16], startingAt start: Int) -> [Mark] {
        var marks: [Mark] = []
        for heading in chapter.headings {
            let lower = heading.characterOffset - start
            let text = heading.text.utf16
            guard !text.isEmpty, lower >= 0, lower + text.count <= units.count,
                  units[lower..<(lower + text.count)].elementsEqual(text) else { continue }
            marks.append(Mark(range: lower..<(lower + text.count), kind: .heading(level: min(max(heading.level, 1), 6))))
        }
        for picture in chapter.pictures {
            let lower = picture.characterOffset - start
            guard picture.length > 0, lower >= 0, lower + picture.length <= units.count else { continue }
            marks.append(Mark(range: lower..<(lower + picture.length), kind: .picture))
        }
        marks.sort { $0.range.lowerBound < $1.range.lowerBound }
        var kept: [Mark] = []
        for mark in marks where mark.range.lowerBound >= (kept.last?.range.upperBound ?? 0) {
            kept.append(mark)
        }
        return kept
    }

    // MARK: Page Breaks

    /// Where the window's page breaks go: `inside[b]` are the pages (indexes
    /// into `Chapter.pages`) that begin after block `b`'s first character,
    /// and `before[b]` those that begin at it or in the blank lines before
    /// it, `before[blocks.count]` being those after the last block.
    static func pageBreaks(
        of chapter: Chapter,
        in window: Range<Int>,
        blocks: [FormattedBlock]
    ) -> (inside: [Int: [Int]], before: [Int: [Int]]) {
        var inside: [Int: [Int]] = [:]
        var before: [Int: [Int]] = [:]
        var block = 0
        let pages = chapter.pages.indices.sorted { chapter.pages[$0].characterOffset < chapter.pages[$1].characterOffset }
        for page in pages {
            let offset = chapter.pages[page].characterOffset
            guard offset >= window.lowerBound, offset <= window.upperBound else { continue }
            // The first block that ends after the page's start.
            while block < blocks.count, blocks[block].range.upperBound <= offset { block += 1 }
            if block < blocks.count, blocks[block].range.lowerBound < offset {
                inside[block, default: []].append(page)
            } else {
                before[block, default: []].append(page)
            }
        }
        return (inside, before)
    }

    /// The page break of the chapter's page `index`: a `span` VoiceOver reads
    /// as "Page 12, page break", holding the page's label for the eye in a
    /// child hidden from assistive technology, which the script's map skips.
    /// `lang` is its language attribute (`lang(_:)`), or empty.
    fileprivate static func pageBreakMarkup(_ index: Int, of chapter: Chapter, labels: Labels, lang: String, dir: String) -> String {
        let page = chapter.pages[index]
        let label = page.label
        // The script can switch just these labels, keeping the same element.
        let names = page.printLabel.map { printed in
            " data-braille=\"\(XMLEscaping.attribute(label))\" data-print=\"\(XMLEscaping.attribute(printed))\"" // l10n: no (markup)
                + " data-braille-name=\"\(XMLEscaping.attribute(labels.pageName(label)))\"" // l10n: no (markup)
                + " data-print-name=\"\(XMLEscaping.attribute(labels.pageName(printed)))\"" // l10n: no (markup)
        } ?? ""
        return "<span id=\"\(pageID(index))\"\(lang)\(dir) role=\"doc-pagebreak\"\(names)" // l10n: no (markup)
            + " aria-roledescription=\"\(XMLEscaping.attribute(labels.pageBreak))\"" // l10n: no (markup)
            + " aria-label=\"\(XMLEscaping.attribute(labels.pageName(label)))\">" // l10n: no (markup)
            + "<span aria-hidden=\"true\">\(XMLEscaping.text(label))</span></span>" // l10n: no (markup)
    }

    // MARK: Markup

    /// A part button: a `button` of the page with the id `id`, titled
    /// `title`, that submits nothing (`type="button"`); TextMouth's script
    /// hears its press. `lang` is its language attribute (`lang(_:)`), or
    /// empty, and `dir` isolates the interface direction when it differs from
    /// the document's.
    fileprivate static func partButton(_ id: String, _ title: String, lang: String, dir: String) -> String {
        "<button id=\"\(id)\" type=\"button\"\(lang)\(dir)>\(XMLEscaping.text(title))</button>" // l10n: no (markup)
    }

    /// Block `index`'s element, its text escaped so that every length is
    /// kept, with each of `breaks` (the page breaks inside the block,
    /// ascending by the chapter offset each cuts the text at) in its place.
    private static func markup(
        of block: FormattedBlock,
        index: Int,
        frame: Frame,
        breaks: [(offset: Int, markup: String)]
    ) -> String {
        // The block's text, in pieces parted by its page breaks; two breaks
        // at one offset have an empty piece between them.
        var text = ""
        var from = block.range.lowerBound
        for pageBreak in breaks {
            text += frame.escaped(from..<pageBreak.offset) + pageBreak.markup
            from = pageBreak.offset
        }
        text += frame.escaped(from..<block.range.upperBound)
        let tags = tags(of: block.kind, index: index, lang: frame.bookLang)
        return tags.open + text + tags.close
    }

    /// The tags of block `index`'s element, by its kind: its text goes
    /// between them. Every block has its id and `tabindex="-1"`, and takes
    /// its direction from its own words. `lang`, the book's language
    /// attribute (`lang(_:)`) or empty, goes on the book's own words, never
    /// on a picture's, which may be the computer's. `extra` is any further
    /// attributes of a plain element, each with the space before it (a
    /// cell's scope and spans).
    static func tags(
        of kind: FormattedBlock.Kind,
        index: Int,
        lang: String,
        extra: String = ""
    ) -> (open: String, close: String) {
        let attributes = "id=\"\(blockID(index))\" tabindex=\"-1\"" // l10n: no (markup)
        /// The tags of the plain element `name`.
        func element(_ name: String) -> (open: String, close: String) {
            ("<\(name) \(attributes)\(lang) dir=\"auto\"\(extra)>", "</\(name)>") // l10n: no (markup)
        }
        switch kind {
        case .paragraph:
            return element("p") // l10n: no (markup)
        case .heading(let level):
            return element("h\(level)") // l10n: no (markup)
        case .picture:
            return ("<figure \(attributes)><figcaption dir=\"auto\">", "</figcaption></figure>") // l10n: no (markup)
        case .code:
            // The code stands in a `code` of its own, so no line feed ever
            // follows the `pre` tag itself, where a parser would drop it.
            let pre = element("pre") // l10n: no (markup)
            return (pre.open + "<code>", "</code>" + pre.close) // l10n: no (markup)
        case .cell(let isHeader):
            return element(isHeader ? "th" : "td") // l10n: no (markup)
        }
    }

    /// The attribute that declares language `tag`, with the space before it:
    /// ` lang="fr"`.
    fileprivate static func lang(_ tag: String) -> String {
        " lang=\"\(XMLEscaping.attribute(tag))\"" // l10n: no (markup)
    }
}
