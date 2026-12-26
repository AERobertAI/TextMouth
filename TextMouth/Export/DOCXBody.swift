import Foundation
import TextMouthBase

// MARK: - The Text of a Word Document (FMT29)

/// Makes the text of a Word document, WordprocessingML, one block of the book
/// at a time, and keeps what its other parts must hold: the addresses of its
/// links and the numbering of its lists.
///
/// It is an iterator, and a struct that shares nothing, since the ZIP file
/// goes through the text twice (`ExportZIPFile.add(_:opening:pieces:closing:)`):
/// a copy starts from the beginning and makes the same text again.
///
/// Every string passes through `XMLEscaping`, so a character XML forbids is
/// left out.
package struct DOCXBody: IteratorProtocol {
    private typealias Look = WordProcessorLook

    /// The numbering of one ordered list, or of the part of one whose numbers
    /// run on: the level it stands at and the number it begins with.
    package struct Numbering: Equatable {
        /// How deep the list lies in others, from 0.
        package let level: Int
        /// The number of its first item.
        package let start: Int
    }

    /// The numbering definition of every bulleted list; an ordered list's is
    /// its place among `numberings` and `firstNumbering`.
    package static let bulletNumbering = 1
    /// The definition of the first of `numberings`.
    package static let firstNumbering = 2
    /// The most ordered lists that get a numbering of their own, and the
    /// highest number one may begin with. Word's documentation states no
    /// limit for either, so these are caution, not Word's: beyond them an
    /// item's number is written as text, as the RTF writer writes them all.
    private static let mostNumberings = 2_000
    private static let highestStart = 32_767
    /// The longest address of a link, in UTF-16 units; the words of a link with
    /// a longer one are written without it. Caution too: Microsoft's notes give
    /// this limit for other addresses in Office's files (a schema's location in
    /// Word, [MS-OI29500]) and say nothing of a link's.
    private static let longestAddress = 2_083

    /// The blocks of the book, and the title heading ahead of them if any.
    private var blocks: WordProcessorBlocks
    /// Whether the book's language is written from right to left; nil when it
    /// names none, and each paragraph takes its direction from its letters.
    private let isRightToLeft: Bool?
    /// The direction of the remaining runs in a long paragraph. Resolve
    /// neutral characters once using the text on both sides of a cut.
    private var directions = ExportTextDirection.Stretches(of: "", inRightToLeftParagraph: false)
    /// What was written last, nil for nothing yet.
    private var last: Last?

    /// What the text so far ends in. Word joins two tables that meet, and a
    /// document must end in a paragraph, so an empty one is written then.
    private enum Last {
        case paragraph, table
    }

    /// The address of each link, in the order they are met, each once.
    package private(set) var linkAddresses: [String] = []
    /// The place of each address in `linkAddresses`.
    private var linkPlaces: [String: Int] = [:]
    /// The numbering of each ordered list, in reading order.
    package private(set) var numberings: [Numbering] = []

    /// The text of `document`.
    package init(_ document: ExportDocument) {
        blocks = WordProcessorBlocks(document)
        isRightToLeft = document.book.knownLanguage.map(ExportTextDirection.isRightToLeft)
    }

    /// The next piece of markup, empty for a block with nothing to write.
    package mutating func next() -> String? {
        guard let piece = blocks.next() else {
            return last == .paragraph ? nil : emptyParagraph()
        }
        switch piece {
        case let .block(block, indent):
            return markup(of: block, indent: indent)
        case let .opening(text, isCode, indent):
            let style = isCode ? "HTMLPreformatted" : bodyStyle(at: indent) // l10n: no (a style's name in the file)
            let rtl = isRightToLeft ?? ExportTextDirection.opensFromTheRight(text)
            directions = .init(of: text, inRightToLeftParagraph: rtl)
            return opening(Paragraph(style: style, indent: indent.total), fromTheRight: rtl)
        case let .words(text, last):
            var words = ""
            for (part, rtl) in directions.take(text) {
                words += run(part, in: ExportRun(""), isFromTheRight: rtl)
            }
            return last ? words + "</w:p>\n" : words
        }
    }

    // MARK: Blocks

    /// The markup of `block`, set `indent` in.
    private mutating func markup(of block: ExportBlock, indent: Look.Indent) -> String {
        switch block {
        case .heading(let heading):
            // A heading of no visible words is a stop with nothing to say.
            guard XMLEscaping.hasVisibleText(heading.plainText) else { return "" }
            return paragraph(Paragraph(style: Self.style(of: heading), indent: indent.total), heading.runs)
        case .paragraph(let runs):
            return paragraph(Paragraph(style: bodyStyle(at: indent), indent: indent.total), runs)
        case .list(let list):
            return markup(of: list, indent: indent)
        case .blockQuote(let quoted):
            return quoted.reduce(into: "") { $0 += markup(of: $1, indent: indent.inQuote) }
        case .codeBlock(let code):
            return paragraph(Paragraph(style: "HTMLPreformatted", indent: indent.total), [ExportRun(code)]) // l10n: no (a style's name in the file)
        case .thematicBreak:
            // A paragraph with a line under it.
            return paragraph(Paragraph(hasLineUnder: true), [])
        case .table(let table):
            return markup(of: table, indent: indent)
        case .pageBreak, .navigationTarget:
            // A page's number would be read into the text; this writer's
            // document never keeps them.
            return ""
        }
    }

    /// The identifier of the style of `heading`'s level.
    private static func style(of heading: ExportHeading) -> String {
        "Heading\(Look.headingLevel(heading.level))" // l10n: no (a style's name in the file)
    }

    /// The style of an ordinary paragraph set `indent` in: a quote's inside a
    /// block quote, a list's inside an item, and none outside both.
    private func bodyStyle(at indent: Look.Indent) -> String? {
        if indent.quotes > 0 { return "Quote" } // l10n: no (a style's name in the file)
        return indent.list > 0 ? "ListParagraph" : nil
    }

    // MARK: Paragraphs

    /// What a paragraph is besides its words.
    private struct Paragraph {
        /// The identifier of its style, nil for the document's own.
        var style: String?
        /// The numbering definition and the level of a list's item.
        var numbering: (definition: Int, level: Int)?
        /// How far in it is set, in twips.
        var indent = 0
        /// Whether its first line hangs back by the width of an item's mark.
        var hangs = false
        /// Whether a line is drawn under it.
        var hasLineUnder = false
        /// Whether its words are bold, as a table's header cells are.
        var isBold = false
    }

    /// Opens one paragraph, whether its words follow at once or in pieces.
    private mutating func opening(_ shape: Paragraph, fromTheRight: Bool) -> String {
        last = .paragraph

        // The schema fixes the order of these.
        var properties = ""
        if let style = shape.style { properties += "<w:pStyle w:val=\"\(style)\"/>" }
        if let numbering = shape.numbering {
            properties += "<w:numPr><w:ilvl w:val=\"\(numbering.level)\"/><w:numId w:val=\"\(numbering.definition)\"/></w:numPr>"
        }
        if shape.hasLineUnder {
            properties += "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"4\" w:space=\"1\" w:color=\"auto\"/></w:pBdr>"
        }
        if fromTheRight { properties += "<w:bidi/>" }
        if shape.indent > 0 {
            properties += "<w:ind w:left=\"\(shape.indent)\"\(shape.hangs ? " w:hanging=\"\(Look.listStep)\"" : "")/>"
        }

        return "<w:p>" + (properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>")
    }

    /// A paragraph with an optional item mark before its styled runs.
    private mutating func paragraph(_ shape: Paragraph, prefix: String = "", _ runs: [ExportRun]) -> String {
        let text = runs.plainText
        let fromTheRight = isRightToLeft ?? ExportTextDirection.opensFromTheRight(text)
        var words = opening(shape, fromTheRight: fromTheRight)
        if !prefix.isEmpty { words += run(prefix + "\t", in: ExportRun(""), isFromTheRight: fromTheRight) }
        var stretches = ExportTextDirection.Stretches(of: text, inRightToLeftParagraph: fromTheRight)
        for group in runs.linkGroups {
            let place = group.link.flatMap { linkPlace($0) }
            var inner = ""
            for style in group.runs {
                for (text, isFromTheRight) in stretches.take(style.text) {
                    inner += run(text, in: style, isLink: place != nil, isBold: shape.isBold, isFromTheRight: isFromTheRight)
                }
            }
            words += place.map { "<w:hyperlink r:id=\"\(Self.linkIdentifier($0))\" w:history=\"1\">\(inner)</w:hyperlink>" } ?? inner
        }
        return words + "</w:p>\n"
    }

    /// A paragraph of nothing, which keeps a table from what follows it.
    private mutating func emptyParagraph() -> String {
        paragraph(Paragraph(), [])
    }

    // MARK: Runs

    /// The markup of `text`, a stretch of a paragraph that goes one way, in
    /// the style of `run`.
    private func run(
        _ text: String, in run: ExportRun, isLink: Bool = false, isBold: Bool = false, isFromTheRight: Bool
    ) -> String {
        // The schema fixes the order of these too. Each style has a second
        // property for the scripts Word calls complex.
        var properties = isLink ? "<w:rStyle w:val=\"Hyperlink\"/>" : ""
        if run.isCode { properties += Self.fonts(Look.codeFont) }
        if run.isStrong || isBold { properties += "<w:b/><w:bCs/>" }
        if run.isEmphasis { properties += "<w:i/><w:iCs/>" }
        if isFromTheRight { properties += "<w:rtl/>" }
        return "<w:r>" + (properties.isEmpty ? "" : "<w:rPr>\(properties)</w:rPr>") + Self.content(of: text) + "</w:r>"
    }

    /// The property that sets the typeface `name` for every script.
    package static func fonts(_ name: String) -> String {
        "<w:rFonts w:ascii=\"\(name)\" w:hAnsi=\"\(name)\" w:cs=\"\(name)\"/>"
    }

    /// `text` as a run holds it: its words, with a line break or a tab as an
    /// element of its own between them. A carriage return is a space.
    private static func content(of text: String) -> String {
        var result = ""
        var rest = text.unicodeScalars[...]
        while !rest.isEmpty {
            let words = rest.prefix { $0 != "\n" && $0 != "\t" }
            if !words.isEmpty {
                let escaped = XMLEscaping.text(String(words)).replacingOccurrences(of: "\r", with: " ")
                result += "<w:t xml:space=\"preserve\">\(escaped)</w:t>"
            }
            rest = rest[words.endIndex...]
            if let mark = rest.popFirst() { result += mark == "\n" ? "<w:br/>" : "<w:tab/>" }
        }
        return result
    }

    /// The place among the document's links of the one to `address`, which is
    /// added when it is new; nil for one that is not a URL (`EPUBLinkAddress`),
    /// which a relationship's target must be, or that is too long.
    private mutating func linkPlace(_ address: String) -> Int? {
        guard let url = EPUBLinkAddress.url(from: address), url.utf16.count <= Self.longestAddress else { return nil }
        if let place = linkPlaces[url] { return place }
        linkPlaces[url] = linkAddresses.count
        linkAddresses.append(url)
        return linkAddresses.count - 1
    }

    /// The identifier of the relationship that holds the link at `place`.
    package static func linkIdentifier(_ place: Int) -> String {
        "link\(place + 1)"
    }

    // MARK: Lists

    /// The markup of `list`: a numbered or bulleted paragraph for each item's
    /// first paragraph or heading, and paragraphs under it for the rest.
    /// The numbers and bullets are Word's own, so it can say "list" and
    /// number on when a person adds an item.
    private mutating func markup(of list: ExportList, indent: Look.Indent) -> String {
        let level = Look.listLevel(list)
        let itemIndent = indent.inItems(of: list)
        var result = ""
        // The numbering of the items so far, and the number it comes to next.
        var definition: Int? = list.isOrdered ? nil : Self.bulletNumbering
        var expected: Int?

        for (item, number) in zip(list.items, list.numbers) {
            if list.isOrdered, number != expected {
                definition = newNumbering(level: level, start: number)
            }
            expected = number + 1

            var shape = Paragraph(style: "ListParagraph", numbering: definition.map { ($0, level) })
            // The numbering's own indent serves outside a quote.
            if definition == nil || indent.quotes > 0 {
                shape.indent = itemIndent.total
                shape.hangs = true
            }
            let blocks = item.markedBlocks
            var opening: [ExportRun] = []
            switch blocks.first {
            case .paragraph(let runs): opening = runs
            case .heading(let heading):
                shape.style = Self.style(of: heading)
                opening = heading.runs
            default: break
            }
            result += paragraph(shape, prefix: definition == nil ? Look.mark(of: number, in: list) : "", opening)
            for block in blocks.dropFirst() {
                result += markup(of: block, indent: itemIndent)
            }
        }
        return result
    }

    /// The numbering definition of an ordered list, or the rest of one, that
    /// begins with `start` at `level`; nil when its numbers are to be text.
    private mutating func newNumbering(level: Int, start: Int) -> Int? {
        guard numberings.count < Self.mostNumberings, (0...Self.highestStart).contains(start) else { return nil }
        numberings.append(Numbering(level: level, start: start))
        return Self.firstNumbering + numberings.count - 1
    }

    // MARK: Tables

    /// `table` as Word's rows and cells, its header row marked as one, which
    /// is what a screen reader names a cell's column by; or, when it has more
    /// columns than Word accepts, a paragraph for each row with its cells
    /// apart by tabs.
    private mutating func markup(of table: ExportTable, indent: Look.Indent) -> String {
        let columns = table.columnCount
        guard columns > 0 else { return "" }
        if columns > Look.mostTableColumns {
            return table.rows.reduce(into: "") {
                $0 += paragraph(Paragraph(style: bodyStyle(at: indent), indent: indent.total), [ExportRun($1.joined(separator: "\t"))])
            }
        }

        var result = last == .table ? emptyParagraph() : ""
        // The columns share the width left of the indent.
        let width = max(1, (Look.textWidth - indent.total) / columns)
        result += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/>"
        if isRightToLeft == true { result += "<w:bidiVisual/>" }
        result += "<w:tblW w:w=\"\(width * columns)\" w:type=\"dxa\"/>"
        if indent.total > 0 { result += "<w:tblInd w:w=\"\(indent.total)\" w:type=\"dxa\"/>" }
        // Which parts of the table its style marks: the header row, or none.
        result += "<w:tblLook w:val=\"\(table.hasHeaderRow ? "0620" : "0600")\"/></w:tblPr>"
        result += "<w:tblGrid>" + String(repeating: "<w:gridCol w:w=\"\(width)\"/>", count: columns) + "</w:tblGrid>\n"
        for (place, row) in table.rows.enumerated() {
            let isHeader = table.hasHeaderRow && place == 0
            result += "<w:tr>" + (isHeader ? "<w:trPr><w:tblHeader/></w:trPr>" : "")
            for cell in ExportTable.cells(of: row, columns: columns) {
                result += "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/></w:tcPr>"
                    + paragraph(Paragraph(isBold: isHeader), [ExportRun(cell)]) + "</w:tc>"
            }
            result += "</w:tr>\n"
        }
        last = .table
        return result + "</w:tbl>\n"
    }
}
