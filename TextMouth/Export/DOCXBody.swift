import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Text of a Word Document (FMT29)

/// Makes the text of a Word document, WordprocessingML, one piece at a
/// time. Keeps the link addresses and list numbering for the other parts.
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
        /// Word assigns one abstract definition to each number style.
        package let style: NumberedListParts.Style?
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
        case let .heading(heading, indent):
            return paragraph(Paragraph(style: Self.style(of: heading), indent: indent.total), heading.runs)
        case let .paragraph(runs, indent):
            return paragraph(Paragraph(style: bodyStyle(at: indent), indent: indent.total), runs)
        case let .code(text, indent):
            return paragraph(Paragraph(style: Self.codeStyle, indent: indent.total), [ExportRun(text)])
        case .line:
            return paragraph(Paragraph(hasLineUnder: true), [])
        case let .list(list, _):
            listDefinitions.append(list.isOrdered ? nil : Self.bulletNumbering)
            return ""
        case let .item(item):
            return markup(of: item)
        case .endItem:
            return ""
        case .endList:
            // A list stays on this stack through all its nested items.
            listDefinitions.removeLast()
            return ""
        case let .row(row):
            return markup(of: row)
        case let .opening(text, isCode, indent):
            let style = isCode ? Self.codeStyle : bodyStyle(at: indent)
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

    /// Word's style for paragraphs of code.
    private static let codeStyle = "HTMLPreformatted" // l10n: no (a style's name in the file)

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

    /// Each open list keeps its place while another is nested inside it.
    /// A nil definition writes the mark as ordinary text.
    private var listDefinitions: [Int?] = []

    /// Write the first paragraph, or heading, of a list item. Word
    /// numbers each uninterrupted sequence with a single definition.
    private mutating func markup(of item: WordProcessorBlocks.Item) -> String {
        let level = Look.listLevel(item.list)
        let place = listDefinitions.count - 1
        if item.list.isOrdered, item.isFirst || item.restarts {
            listDefinitions[place] = newNumbering(level: level, start: item.number, style: item.list.style)
        }
        let definition = listDefinitions[place]
        let style = item.heading.map(Self.style) ?? "ListParagraph" // l10n: no (a style's name in the file)
        var shape = Paragraph(style: style, numbering: definition.map { ($0, level) })
        if definition == nil || item.indent.quotes > 0 {
            shape.indent = item.indent.total
            shape.hangs = true
        }
        let prefix = definition == nil ? Look.mark(of: item.number, in: item.list) : ""
        return paragraph(shape, prefix: prefix, item.runs)
    }

    /// The numbering definition of an ordered list, or the rest of one, that
    /// begins with `start` at `level`; nil when its numbers are to be text.
    private mutating func newNumbering(level: Int, start: Int, style: NumberedListParts.Style?) -> Int? {
        guard numberings.count < Self.mostNumberings, (0...Self.highestStart).contains(start) else { return nil }
        numberings.append(Numbering(level: level, start: start, style: style))
        return Self.firstNumbering + numberings.count - 1
    }

    // MARK: Tables

    /// A row in Word's table. The first opens the table and identifies
    /// the header a screen reader can use to name each cell's column.
    private mutating func markup(of row: WordProcessorBlocks.Row) -> String {
        let columns = row.cells.count
        let indent = row.indent.total
        let width = max(1, (Look.textWidth - indent) / columns)
        var result = ""
        if row.isFirst {
            // An empty paragraph keeps adjacent tables separate.
            if last == .table { result += emptyParagraph() }
            result += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/>"
            if isRightToLeft == true { result += "<w:bidiVisual/>" }
            result += "<w:tblW w:w=\"\(width * columns)\" w:type=\"dxa\"/>"
            if indent > 0 { result += "<w:tblInd w:w=\"\(indent)\" w:type=\"dxa\"/>" }
            result += "<w:tblLook w:val=\"\(row.isHeader ? "0620" : "0600")\"/></w:tblPr>"
            result += "<w:tblGrid>" + String(repeating: "<w:gridCol w:w=\"\(width)\"/>", count: columns) + "</w:tblGrid>\n"
        }
        result += "<w:tr>" + (row.isHeader ? "<w:trPr><w:tblHeader/></w:trPr>" : "")
        for cell in row.cells {
            result += "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/></w:tcPr>"
                + paragraph(Paragraph(isBold: row.isHeader), [ExportRun(cell)]) + "</w:tc>"
        }
        result += "</w:tr>\n"
        if row.isLast {
            last = .table
            result += "</w:tbl>\n"
        }
        return result
    }
}
