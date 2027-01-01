import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Document Every Text Writer Reads (FMT18)

/// A text book's content.md as every text writer reads it (FMT18): its
/// headings, paragraphs, lists, quotes, code, breaks, and tables, walked once
/// from the Markdown by `ExportDocumentWalker`.
///
/// Markdown is the base, and stays the base. Every text book becomes
/// content.md, the Markdown TextMouth reads it from, and every writer starts
/// from that Markdown through this model: HTML is the first writer made from
/// it, not a new base (the user's answer to Q21 of the formats research,
/// October 17, 2026: "I thought markdown was the base"), RTF and Word 97-2003
/// come next, and braille's BRF and PEF after them. No writer parses Markdown
/// itself.
///
/// What the model leaves out: content.md's own marker lines (the
/// `<!-- chapter: Title -->` line before each chapter, and the annotations
/// that place navigation headings) and any other raw HTML, none of which the
/// reader reads aloud either. What it keeps is the book's text as the reader
/// reads it, the user's hand edits included.
package struct ExportDocument: Equatable, Sendable {
    /// What the document says of its book besides its text.
    package var book: ExportBookDetails
    /// The book's title as a level-1 heading, for a book whose text has no
    /// level-1 heading of its own; nil when it has one, or has no title.
    /// Writers that open with a title (HTML, RTF, and Word) write it first.
    /// Its id is unique among the ids of the headings in `blocks`.
    package var titleHeading: ExportHeading?
    /// The book's text, block by block, in reading order.
    package var blocks: [ExportBlock]
    /// Where the book's chapters begin in `blocks`, in order: kept only when
    /// the writer asks for the book's structure
    /// (`ExportWalkOptions.keepsChapters`), and empty otherwise, as it is
    /// for a book with no chapter marker, which is one chapter. A writer
    /// that makes a file of each chapter (EPUB) reads it; every other
    /// writer ignores it.
    package var chapterStarts: [ExportChapterStart]

    /// The deepest nesting of lists and block quotes the model holds: a list
    /// or quote met deeper in content.md, which is untrusted, is not opened,
    /// and its blocks join the container that holds it. Every writer can
    /// therefore recurse through the blocks without bound checks of its own.
    package static let maximumNesting = 8

    /// A document of `blocks` for the book `book`, with `titleHeading`, and
    /// the chapters `chapterStarts` begin.
    package init(
        book: ExportBookDetails,
        titleHeading: ExportHeading? = nil,
        blocks: [ExportBlock],
        chapterStarts: [ExportChapterStart] = []
    ) {
        self.book = book
        self.titleHeading = titleHeading
        self.blocks = blocks
        self.chapterStarts = chapterStarts
    }

    /// Every heading in `blocks`, at any depth, in reading order: the
    /// headings a contents list links. `titleHeading` is not among them.
    package var headings: [ExportHeading] {
        ExportBlock.headings(in: blocks)
    }

    /// The runs that are pictures (`ExportRun.picture`), at any depth, in
    /// reading order: a picture shown twice is here twice.
    package var pictureRuns: [ExportRun] {
        ExportBlock.pictureRuns(in: blocks)
    }
}

// MARK: - Chapters and Pages

/// Where a chapter of an exported document begins (EPUB makes a file of each).
package struct ExportChapterStart: Equatable, Sendable {
    /// The index in the document's `blocks` of the chapter's first block.
    package var blockIndex: Int
    /// The chapter's title, as its marker in content.md gives it; empty for
    /// a chapter with none.
    package var title: String
}

/// The start of a page of the book (PG01), kept when the writer asks for it
/// (`ExportWalkOptions.keepsPageMarkers`): EPUB and HTML make a target of each
/// one, and braille writes its number (PG15).
package struct ExportPageBreak: Equatable, Sendable {
    /// The page's label as content.md gives it: "12", "xii", "A-3".
    package var label: String
    /// The page's id: "page_" and the page's number among the book's pages,
    /// unique in the document. Heading ids (`ExportHeadingIDs`) hold no
    /// underscore, so no page's id is a heading's.
    package var id: String
}

/// A place the book's contents point at that is no heading (B3): a heading
/// annotation of content.md, which a converted book carries for a contents
/// entry that names a styled paragraph, an anchor, or a deeper entry of a
/// Kindle book. Kept when the writer asks for it
/// (`ExportWalkOptions.keepsNavigationTargets`): EPUB makes an empty target of
/// it and a contents entry at its level.
package struct ExportNavigationTarget: Equatable, Sendable {
    /// The entry's level, 1 to 6.
    package var level: Int
    /// The entry's words.
    package var text: String
    /// The target's id, unique among the document's heading ids and targets'
    /// (`ExportHeadingIDs`).
    package var id: String
}

/// One entry of a book's contents as the model finds it: a heading, or a
/// target that is none (`ExportNavigationTarget`).
package struct ExportContentsItem: Equatable, Sendable {
    /// The entry's level, 1 to 6.
    package var level: Int
    /// The entry's words, as plain text.
    package var text: String
    /// The id of the heading or the target.
    package var id: String
    /// Whether it is a heading of the text, rather than a target.
    package var isHeading: Bool
}

// MARK: - The Book

/// What an exported document says of its book besides its text: the title,
/// author, language, and series that writers put in their metadata.
package struct ExportBookDetails: Equatable, Sendable {
    /// The book's title, as the library lists it.
    package var title: String
    /// Each author's name as supplied, for formats with repeated credits.
    package var authors: [String] = []
    /// Writers with a single field get every name. Never split a name on
    /// its punctuation when a caller supplies that field directly (B390).
    package var author: String? {
        get { authors.isEmpty ? nil : authors.joined(separator: ", ") }
        set { authors = newValue.map { [$0] } ?? [] }
    }
    /// The book's language as a language tag, such as "en" or "fr-CA", or
    /// nil when the book names none or names one that is not a tag
    /// (`languageTag(_:)`).
    package var language: String?
    /// Publication details belong to the book, independently of the
    /// day and program that made the export file.
    package var publisher: String?
    package var publicationDate: String?
    /// Keep a valid source ISBN apart from the generated file's own ID.
    package var isbn: String?
    package var sourceISBN: String? { isbn.flatMap(ISBN.displayValue).map { "urn:isbn:" + $0 } }
    /// Keep the library's boundaries for people, roles and subjects.
    package var named = NamedDetails()
    /// Omit a description the listener has cleared.
    package var bookDescription: String? { named.bookDescription?.nonBlank }
    /// Preserve names containing commas in both directions.
    package var narrators: [String] {
        get { named.narratorNames }
        set { named.setNarrators(newValue) }
    }

    /// EPUB can assign each name its role. A person in two roles keeps
    /// both, even when the name is identical to an author's.
    package var credits: [NamedDetails.Contributor] {
        var result = narrators.map { NamedDetails.Contributor($0, role: "nrt") }
        result += (named.translators ?? []).map { .init($0, role: "trl") }
        result += (named.editors ?? []).map { .init($0, role: "edt") }
        result += named.creditedContributors
        return result
    }

    /// Formats with no role field name each contributor once, and no author
    /// among them: one who reads the book too would be a second person there.
    package var contributorNames: [String] {
        NamedDetails.names(credits.map(\.name)).filter { !authors.contains($0) }
    }
    /// The book's identity in the library, which a writer that gives its
    /// file an identifier (EPUB) derives it from, so the same book exported
    /// twice has the same one; nil for details made without a book.
    package var identifier: UUID?
    /// The series the book belongs to, or nil when the library knows none
    /// (FU100). Only an EPUB has a place for it.
    package var series: String?
    /// The book's number in that series as the library shows it, such as
    /// "2.5", or nil without one.
    package var seriesNumber: String?
    /// Whether the book was made from a braille file, whose pages are mostly
    /// braille pages: a braille export does not call them print pages (PG15).
    package var isMadeFromBraille = false

    /// The details given, as they are: a test's, or a caller's that has
    /// already checked them.
    package init(
        title: String, author: String? = nil, language: String? = nil, identifier: UUID? = nil,
        series: String? = nil, seriesNumber: String? = nil
    ) {
        self.title = title
        self.authors = author.map { [$0] } ?? []
        self.language = language
        self.identifier = identifier
        self.series = series
        self.seriesNumber = seriesNumber
    }

    /// The longest language tag accepted, in characters.
    package static let maximumLanguageTagLength = 35

    /// `text` as a language tag, or nil when it is not one: trimmed, with an
    /// underscore read as a hyphen ("en_US" is "en-US"), at most
    /// `maximumLanguageTagLength` characters, and well-formed by the grammar
    /// of BCP 47 (RFC 5646, section 2.1) for a language of two or three
    /// letters: up to three three-letter extended language subtags, a script
    /// of four letters, a region of two letters or three digits, variants,
    /// extensions (a singleton other than "x" and one or more subtags of two
    /// to eight letters or digits), and a private use part ("x" and one or
    /// more subtags of one to eight). A book's language comes from its file,
    /// which is untrusted, goes into attributes and metadata, and is checked
    /// by EPUB's validator, so a tag that is not well-formed is left out
    /// rather than escaped: HTML, EPUB, and PEF all say none.
    package static func languageTag(_ text: String) -> String? {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
        guard !tag.isEmpty, tag.count <= maximumLanguageTagLength else { return nil }
        let subtags = tag.split(separator: "-", omittingEmptySubsequences: false)
        guard let primary = subtags.first, (2...3).contains(primary.count), primary.isASCIILetters else { return nil }

        var index = 1
        /// The subtag at `index`, when it has `lengths` characters and `kind`.
        func next(_ lengths: ClosedRange<Int>, _ kind: (Substring) -> Bool) -> Bool {
            guard index < subtags.count, lengths.contains(subtags[index].count), kind(subtags[index]) else {
                return false
            }
            index += 1
            return true
        }
        // Extended language subtags, then script and region.
        var extensions = 0
        while extensions < 3, next(3...3, \.isASCIILetters) { extensions += 1 }
        _ = next(4...4, \.isASCIILetters)
        if !next(2...2, \.isASCIILetters) {
            _ = next(3...3) { $0.utf8.allSatisfy(Ascii.isDigit) }
        }
        // Variants: five to eight letters or digits, or a digit and three.
        while next(5...8, \.isASCIIAlphanumerics) || next(4...4, { $0.isASCIIAlphanumerics && $0.first?.isNumber == true }) {}
        // Extensions: a singleton other than "x" and at least one subtag.
        while index < subtags.count, subtags[index].count == 1, subtags[index].lowercased() != "x" {
            guard subtags[index].isASCIIAlphanumerics else { return nil }
            index += 1
            guard next(2...8, \.isASCIIAlphanumerics) else { return nil }
            while next(2...8, \.isASCIIAlphanumerics) {}
        }
        // Private use: "x" and at least one subtag.
        if index < subtags.count, subtags[index].lowercased() == "x" {
            index += 1
            guard next(1...8, \.isASCIIAlphanumerics) else { return nil }
            while next(1...8, \.isASCIIAlphanumerics) {}
        }
        return index == subtags.count ? tag : nil
    }
}

// MARK: - Blocks

/// One block of an exported document, in the order the book reads it.
package enum ExportBlock: Equatable, Sendable {
    /// A heading.
    case heading(ExportHeading)
    /// A paragraph: its runs, in order, never none.
    case paragraph([ExportRun])
    /// An ordered or unordered list.
    case list(ExportList)
    /// A block quote: the blocks it quotes.
    case blockQuote([ExportBlock])
    /// A block of code: its lines exactly as content.md has them, joined by
    /// line feeds, with none at the end.
    case codeBlock(String)
    /// A thematic break between two parts of the text.
    case thematicBreak
    /// A table.
    case table(ExportTable)
    /// The start of a page, between two blocks (PG01): only in a document
    /// walked with `ExportWalkOptions.keepsPageMarkers`. A page that starts
    /// inside a paragraph is a run of it instead (`ExportRun.pageBreak`).
    case pageBreak(ExportPageBreak)
    /// A place the contents point at, between two blocks (B3): only in a
    /// document walked with `ExportWalkOptions.keepsNavigationTargets`. One inside a
    /// paragraph is a run of it instead (`ExportRun.navigationTarget`).
    case navigationTarget(ExportNavigationTarget)

    /// The block's plain text, in reading order, as braille and any writer
    /// without styles read it:
    /// - a heading's or a paragraph's runs, joined;
    /// - a list's items' text (`ExportListItem.plainText`), each item's in
    ///   order with the lists inside it where they stand, apart by a line
    ///   feed, an item with no text left out;
    /// - a quote's blocks' text, apart by a blank line;
    /// - a code block's code, as it is;
    /// - nothing for a thematic break or the start of a page;
    /// - a table's rows, a row a line, its cells that have words apart by a
    ///   space, as the reader reads a row.
    ///
    /// No text is ever moved out of the order the book reads it in. A
    /// writer that sets a list inside an item apart, indenting it as braille
    /// and RTF do, walks the item's `blocks` instead.
    package var plainText: String {
        switch self {
        case .heading(let heading):
            return heading.plainText
        case .paragraph(let runs):
            return runs.plainText
        case .list(let list):
            return list.items.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n")
        case .blockQuote(let blocks):
            return blocks.map(\.plainText).joined(separator: "\n\n")
        case .codeBlock(let code):
            return code
        case .thematicBreak, .pageBreak, .navigationTarget:
            return ""
        case .table(let table):
            return table.rows.map { row in
                row.filter { !$0.isEmpty }.joined(separator: " ")
            }.joined(separator: "\n")
        }
    }

    /// Every heading in `blocks`, at any depth (inside quotes and list items
    /// too), in reading order.
    package static func headings(in blocks: [ExportBlock]) -> [ExportHeading] {
        blocks.flatMap { block -> [ExportHeading] in
            switch block {
            case .heading(let heading):
                return [heading]
            case .blockQuote(let quoted):
                return headings(in: quoted)
            case .list(let list):
                return list.items.flatMap { headings(in: $0.blocks) }
            case .paragraph, .codeBlock, .thematicBreak, .table, .pageBreak, .navigationTarget:
                return []
            }
        }
    }

    /// Every run of `blocks` that is a picture, at any depth, in reading
    /// order. Code holds none.
    package static func pictureRuns(in blocks: [ExportBlock]) -> [ExportRun] {
        blocks.flatMap { block -> [ExportRun] in
            switch block {
            case .heading(let heading):
                return heading.runs.filter { $0.picture != nil }
            case .paragraph(let runs):
                return runs.filter { $0.picture != nil }
            case .blockQuote(let quoted):
                return pictureRuns(in: quoted)
            case .list(let list):
                return list.items.flatMap { pictureRuns(in: $0.blocks) }
            case .table(let table):
                return table.pictureCells.flatMap(\.runs).filter { $0.picture != nil }
            case .codeBlock, .thematicBreak, .pageBreak, .navigationTarget:
                return []
            }
        }
    }

    /// Whether the block is a paragraph of pictures with no words
    /// (`holdsOnlyPictures` of its runs): something to see and nothing to
    /// read, which the contents pass over as they do the start of a page.
    package var holdsOnlyPictures: Bool {
        if case .paragraph(let runs) = self { return runs.holdsOnlyPictures }
        return false
    }

    /// Every start of a page in `blocks`, at any depth (as a block, inside a
    /// paragraph or heading as a run, or in a table's cell), in reading order.
    package static func pageBreaks(in blocks: [ExportBlock]) -> [ExportPageBreak] {
        blocks.flatMap { block -> [ExportPageBreak] in
            switch block {
            case .pageBreak(let page):
                return [page]
            case .heading(let heading):
                return heading.runs.compactMap(\.pageBreak)
            case .paragraph(let runs):
                return runs.compactMap(\.pageBreak)
            case .blockQuote(let quoted):
                return pageBreaks(in: quoted)
            case .list(let list):
                return list.items.flatMap { pageBreaks(in: $0.blocks) }
            case .table(let table):
                return table.cellPages.map(\.page)
            case .codeBlock, .thematicBreak, .navigationTarget:
                return []
            }
        }
    }

    /// Every entry of the contents in `blocks`, at any depth: headings, and
    /// the targets that are none (as blocks or inside a paragraph as runs),
    /// in reading order.
    package static func contentsItems(in blocks: [ExportBlock]) -> [ExportContentsItem] {
        /// The entry of the contents that `target` makes.
        func item(_ target: ExportNavigationTarget) -> ExportContentsItem {
            ExportContentsItem(level: target.level, text: target.text, id: target.id, isHeading: false)
        }
        return blocks.flatMap { block -> [ExportContentsItem] in
            switch block {
            case .heading(let heading):
                return [ExportContentsItem(level: heading.level, text: heading.plainText, id: heading.id, isHeading: true)]
            case .navigationTarget(let target):
                return [item(target)]
            case .paragraph(let runs):
                return runs.compactMap(\.navigationTarget).map(item)
            case .blockQuote(let quoted):
                return contentsItems(in: quoted)
            case .list(let list):
                return list.items.flatMap { contentsItems(in: $0.blocks) }
            case .codeBlock, .thematicBreak, .table, .pageBreak:
                return []
            }
        }
    }
}

/// A heading of an exported document.
package struct ExportHeading: Equatable, Sendable {
    /// Its level, 1 to 6, as content.md gives it.
    package var level: Int
    /// Its runs, in order.
    package var runs: [ExportRun]
    /// Its id: made from its text, unique among the ids of its document's
    /// headings, and a name XML accepts, of ASCII letters, digits, and
    /// hyphens, beginning with a letter (`ExportHeadingIDs`). Contents lists
    /// and links within the document point to it.
    package var id: String

    /// The heading's plain text: its runs, joined.
    package var plainText: String {
        runs.plainText
    }
}

/// An ordered or unordered list of an exported document.
package struct ExportList: Equatable, Sendable {
    /// Whether the items are numbered.
    package var isOrdered: Bool
    /// The number of the first item of an ordered list, as content.md gives
    /// it; 1 for an unordered list.
    package var start: Int
    /// How many lists hold this one: 0 for a list in no other list's item, 1
    /// for a list inside an item of such a list, and so on. Quotes do not
    /// count, and it is never more than `ExportDocument.maximumNesting`.
    package var depth: Int
    /// The items, in order.
    package var items: [ExportListItem]
    /// The style of a numbered list, nil for decimal numbers.
    package var style: NumberedListParts.Style?

    /// Each item's number, counted on from `start` and from each item that
    /// has a number of its own (wrapping, never trapping).
    package var numbers: [Int] {
        var next = start
        return items.map { item in
            let number = item.number ?? next
            next = number &+ 1
            return number
        }
    }

    /// Takes the items of `next` as more of this list's own when it is the
    /// next part of the same numbered list (`NumberedListParts`), and says so.
    /// Keep the last restart between joins so a book of consecutive
    /// footnotes visits each item once. A fresh list begins with nil.
    package mutating func join(_ next: ExportList, lastPart: inout Int?) -> Bool {
        let part = lastPart ?? items.lastIndex { $0.number != nil } ?? 0
        let count = items.indices.contains(part) ? items.count - part : 0
        guard isOrdered, next.isOrdered, style == next.style, count > 0, !next.items.isEmpty,
              NumberedListParts.goesOn(at: next.start, afterItems: count) else { return false }
        let following = (items[part].number ?? start) &+ count
        items += next.items
        if next.start != following { items[part + count].number = next.start }
        lastPart = items.suffix(next.items.count).lastIndex { $0.number != nil } ?? part
        return true
    }
}

/// One item of a list.
package struct ExportListItem: Equatable, Sendable {
    /// The number of an item of an ordered list that does not have the one
    /// after the item before it; nil for every other item.
    package var number: Int?
    /// The item's blocks, in order: its paragraphs, and any list inside it.
    package var blocks: [ExportBlock]

    /// The item's text in reading order: the plain text of each of its
    /// blocks, the lists inside it included where they stand, apart by a
    /// line feed, a block with no text left out. So the item "Alpha", a list
    /// inside it of "Xray" and "Yankee", and then "Bravo" reads "Alpha",
    /// "Xray", "Yankee", "Bravo", one a line. A writer that indents the list
    /// inside an item walks `blocks`, recursing into each `.list`.
    package var plainText: String {
        blocks.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A table of an exported document, its cells as plain text, but for those
/// that hold a picture or an equation.
package struct ExportTable: Equatable, Sendable {
    /// The rows, in order, each its cells' plain text: the header row first
    /// when there is one.
    package var rows: [[String]]
    /// Whether the first row is the table's header row.
    package var hasHeaderRow: Bool
    /// The pages that start inside a cell's words, in reading order (S3):
    /// only in a document walked with `ExportWalkOptions.keepsPageMarkers`.
    package var cellPages: [ExportCellPage]
    /// Cells needing their runs for a picture or equation. `rows` has
    /// their text, and `cellPages` their pages, as for any other cell.
    package var pictureCells: [ExportPictureCell]

    /// A table of `rows`, with the pages that start in its cells, and the
    /// cells that hold a picture.
    package init(
        rows: [[String]], hasHeaderRow: Bool, cellPages: [ExportCellPage] = [], pictureCells: [ExportPictureCell] = []
    ) {
        self.rows = rows
        self.hasHeaderRow = hasHeaderRow
        self.cellPages = cellPages
        self.pictureCells = pictureCells
    }
}

/// A table cell that holds a picture or an equation.
package struct ExportPictureCell: Equatable, Sendable {
    /// The cell's row, an index into `ExportTable.rows`.
    package var row: Int
    /// The cell's column.
    package var column: Int
    /// The cell's words, its pictures, and the pages that start in it.
    package var runs: [ExportRun]
}

/// The start of a page inside a table cell's words.
package struct ExportCellPage: Equatable, Sendable {
    /// The cell's row, an index into `ExportTable.rows`.
    package var row: Int
    /// The cell's column.
    package var column: Int
    /// How many Characters of the cell's text come before the page starts.
    package var offset: Int
    /// The page.
    package var page: ExportPageBreak
}

// MARK: - Runs

/// A stretch of a block's text in one style: plain, emphasis, strong, code,
/// part of a link, or a mix of them.
package struct ExportRun: Equatable, Sendable {
    /// The run's text. A line feed in it is a hard line break of
    /// content.md, which writers turn into their own line break; a soft
    /// break is already a space.
    package var text: String
    /// Whether the run is emphasis (Markdown's `*text*`).
    package var isEmphasis: Bool
    /// Whether the run is strong (Markdown's `**text**`).
    package var isStrong: Bool
    /// Whether the run is code (Markdown's `` `text` ``).
    package var isCode: Bool
    /// The address the run links to, when it is part of a link whose
    /// address may be a link (`isAllowedLinkAddress(_:)`); nil otherwise. The
    /// text of any other link is plain text.
    package var link: String?
    /// The start of a page at this place in the block's text, for a run that
    /// is only that: its text is empty. Only in a document walked with
    /// `ExportWalkOptions.keepsPageMarkers`. A run that starts a page is never
    /// joined with its neighbours.
    package var pageBreak: ExportPageBreak?
    /// A place the contents point at, at this place in the block's text, for
    /// a run that is only that: its text is empty (`ExportNavigationTarget`).
    package var navigationTarget: ExportNavigationTarget?
    /// The picture at this place in the block's text, for a run that is one:
    /// its text is the picture's alternative text on one line, empty for a
    /// picture that has none. Only in a document walked with
    /// `ExportWalkOptions.keepsPictures` and a finder that found the picture;
    /// any other picture is its alternative text, as plain text.
    package var picture: ExportPicture?
    /// The run's alternative presentation in HTML and EPUB. Its ordinary
    /// text is always the complete reading, including in print for braille.
    package var equation: Equation?

    /// Whether the run only marks a place in the text (a page start or a
    /// contents target) and holds no words.
    package var isPlace: Bool {
        pageBreak != nil || navigationTarget != nil
    }

    /// Whether the run is an element of its own, a place, picture or formula: it is
    /// kept though its text be empty, and never joined with its neighbours.
    package var standsAlone: Bool {
        isPlace || picture != nil || equation != nil
    }

    /// A run of `text` in the style given; plain by default. `pageBreak`
    /// makes the run the start of a page, and `navigationTarget` a place the
    /// contents point at; `text` is then empty. `picture` makes it a picture,
    /// whose alternative text is `text`.
    package init(
        _ text: String,
        isEmphasis: Bool = false,
        isStrong: Bool = false,
        isCode: Bool = false,
        link: String? = nil,
        pageBreak: ExportPageBreak? = nil,
        navigationTarget: ExportNavigationTarget? = nil,
        picture: ExportPicture? = nil
    ) {
        self.text = text
        self.isEmphasis = isEmphasis
        self.isStrong = isStrong
        self.isCode = isCode
        self.link = link
        self.pageBreak = pageBreak
        self.navigationTarget = navigationTarget
        self.picture = picture
    }

    /// Whether `other` has this run's style and link, so the two, side by
    /// side, are one run. A run that stands alone has no such neighbour: two
    /// pages that follow each other are two pages, and a picture is no part
    /// of the words around it.
    package func hasSameStyle(as other: ExportRun) -> Bool {
        !standsAlone && !other.standsAlone
            && isEmphasis == other.isEmphasis && isStrong == other.isStrong && isCode == other.isCode
            && link == other.link
    }

    /// Whether `address` may be a link: it has a scheme, the letters before
    /// its first colon, that is the web's or mail's
    /// (`DocumentLink.allowedSchemes`), compared without case, white space at
    /// either end ignored. A `javascript:`, `file:`, or relative address never is.
    package static func isAllowedLinkAddress(_ address: String) -> Bool {
        DocumentLink.hasAllowedScheme(address)
    }
}

/// Neighbouring runs that a writer writes together: the runs of one link,
/// or one run outside any link.
package struct ExportRunGroup: Equatable, Sendable {
    /// The address the runs link to, one that may be a link
    /// (`ExportRun.isAllowedLinkAddress(_:)`); nil for a run outside any.
    package var link: String?
    /// The runs, in order.
    package var runs: [ExportRun]
}

extension Array where Element == ExportRun {
    /// The runs' text, joined: a heading's or a paragraph's plain text.
    package var plainText: String {
        map(\.text).joined()
    }

    /// Whether the runs are pictures and nothing to read: at least one
    /// picture, none with alternative text, and no words beside them.
    package var holdsOnlyPictures: Bool {
        contains { $0.picture != nil } && !XMLEscaping.hasVisibleText(plainText)
    }

    /// The runs in the groups writers write them in: neighbouring runs that
    /// link to the same address, when that address may be a link, make one
    /// group with that link (HTML writes it as one `<a>`, RTF as one field);
    /// every other run is a group of its own with no link, even one whose
    /// address may not be a link, which the writers trust no caller to have
    /// left out.
    package var linkGroups: [ExportRunGroup] {
        var groups: [ExportRunGroup] = []
        for run in self {
            let link = run.link.flatMap { ExportRun.isAllowedLinkAddress($0) ? $0 : nil }
            if let link, let last = groups.last, last.link == link {
                groups[groups.count - 1].runs.append(run)
            } else {
                groups.append(ExportRunGroup(link: link, runs: [run]))
            }
        }
        return groups
    }
}
