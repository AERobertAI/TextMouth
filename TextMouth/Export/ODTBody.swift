import Foundation
import TextMouthBase

// MARK: - The Text of an OpenDocument Text (FMT29)

/// Makes the text of an OpenDocument text, one block of the book at a time,
/// and keeps the automatic styles it turned out to need, which the file
/// declares ahead of the text.
///
/// It is an iterator, and a struct that shares nothing, since the ZIP file
/// goes through the text twice (`ExportZIPFile.add(_:opening:pieces:closing:)`):
/// a copy starts from the beginning and makes the same text again.
///
/// Every string passes through `XMLEscaping`, so a character XML forbids is
/// left out.
package struct ODTBody: IteratorProtocol {
    private typealias Look = WordProcessorLook

    /// The blocks of the book, and the title heading ahead of them if any.
    private var blocks: WordProcessorBlocks
    /// Whether a paragraph takes its direction from its letters: the book
    /// names no language, whose direction would be the document's own.
    private let guessesDirection: Bool
    /// Whether to write the next space as an element, even at the
    /// boundary between two pieces of a long paragraph.
    private var afterSpace = true
    /// How many tables there are so far.
    private var tableCount = 0
    /// The lists that are open where the text has come to, the outermost first.
    private var openLists: [OpenList] = []

    /// The automatic styles the text uses, each once, in the order they are met.
    private var styles: [AutomaticStyle] = []
    /// The name of each of `styles`.
    private var styleNames: [AutomaticStyle: String] = [:]

    /// The text of `document`.
    package init(_ document: ExportDocument) {
        blocks = WordProcessorBlocks(document)
        guessesDirection = document.book.knownLanguage == nil
    }

    /// The next piece of markup, empty for a block with nothing to write.
    package mutating func next() -> String? {
        guard let piece = blocks.next() else { return nil }
        switch piece {
        case let .block(block, indent):
            return markup(of: block, indent: indent)
        case let .opening(text, isCode, indent):
            let style = isCode ? ParagraphStyle.code : bodyStyle(at: indent)
            afterSpace = true
            return opening("p", "", style: style, indent: indent, text)
        case let .words(text, last):
            let words = Self.content(of: text, isAfterSpace: &afterSpace)
            return last ? words + "</text:p>\n" : words
        }
    }

    // MARK: Blocks

    /// The markup of `block`, set `indent` in.
    private mutating func markup(of block: ExportBlock, indent: Look.Indent) -> String {
        switch block {
        case .heading(let heading):
            // A heading of no visible words is a stop with nothing to say.
            guard XMLEscaping.hasVisibleText(heading.plainText) else { return "" }
            let level = Look.headingLevel(heading.level)
            return paragraph("h", " text:outline-level=\"\(level)\"", style: .heading(level), indent: indent, heading.runs)
        case .paragraph(let runs):
            return paragraph(style: bodyStyle(at: indent), indent: indent, runs)
        case .list(let list):
            return markup(of: list, indent: indent)
        case .blockQuote(let quoted):
            return quoted.reduce(into: "") { $0 += markup(of: $1, indent: indent.inQuote) }
        case .codeBlock(let code):
            return paragraph(style: .code, indent: indent, [ExportRun(code)])
        case .thematicBreak:
            return paragraph(style: .line, indent: Look.Indent(), [])
        case .table(let table):
            return markup(of: table, indent: indent)
        case .pageBreak, .navigationTarget:
            // A page's number would be read into the text; this writer's
            // document never keeps them.
            return ""
        }
    }

    /// The style of an ordinary paragraph set `indent` in.
    private func bodyStyle(at indent: Look.Indent) -> ParagraphStyle {
        if indent.quotes > 0 { return .quote }
        return indent.list > 0 ? .listParagraph : .body
    }

    // MARK: Paragraphs

    /// The document's own paragraph styles, which `styles.xml` holds under
    /// the names OpenDocument's word processors give theirs.
    package enum ParagraphStyle: Hashable {
        case body, listParagraph, quote, code, line, cell, headerCell
        case heading(Int)

        /// The style's name, whose spaces the file writes as `_20_`.
        package var name: String {
            switch self {
            case .body: "Text body" // l10n: no (a style's name in the file)
            case .listParagraph: "List Paragraph" // l10n: no (a style's name in the file)
            case .quote: "Quotations" // l10n: no (a style's name in the file)
            case .code: "Preformatted Text" // l10n: no (a style's name in the file)
            case .line: "Horizontal Line" // l10n: no (a style's name in the file)
            case .cell: "Table Contents" // l10n: no (a style's name in the file)
            case .headerCell: "Table Heading" // l10n: no (a style's name in the file)
            case .heading(let level): "Heading \(level)" // l10n: no (a style's name in the file)
            }
        }

        /// The name as an attribute refers to it.
        package var identifier: String {
            name.replacingOccurrences(of: " ", with: "_20_")
        }
    }

    /// Opens one paragraph or heading. Its whole text determines the
    /// direction even when the words will be written in pieces.
    private mutating func opening(
        _ element: String, _ attributes: String, style: ParagraphStyle, indent: Look.Indent, _ text: @autoclosure () -> String
    ) -> String {
        // A list sets its paragraphs in by itself, but for a quote's; the
        // quote style, by one quote.
        let ownIndent = style == .quote ? Look.quoteStep : 0
        let margin = indent.quotes > 0 ? indent.total : 0
        let fromTheRight = guessesDirection && ExportTextDirection.opensFromTheRight(text())
        let name = margin == ownIndent && !fromTheRight
            ? style.identifier
            : self.name(of: .paragraph(style, margin: margin, isFromTheRight: fromTheRight))

        return "<text:\(element) text:style-name=\"\(name)\"\(attributes)>"
    }

    /// A paragraph of runs or a heading with its outline level.
    private mutating func paragraph(
        _ element: String = "p",
        _ attributes: String = "",
        style: ParagraphStyle,
        indent: Look.Indent,
        _ runs: [ExportRun]
    ) -> String {
        var words = opening(element, attributes, style: style, indent: indent, runs.plainText)
        // White space at the start of a paragraph is dropped, as after a space.
        var isAfterSpace = true
        for group in runs.linkGroups {
            let inner = group.runs.reduce(into: "") { $0 += span($1, isAfterSpace: &isAfterSpace) }
            if let address = group.link.flatMap(EPUBLinkAddress.url) {
                words += "<text:a xlink:type=\"simple\" xlink:href=\"\(XMLEscaping.attribute(address))\">\(inner)</text:a>"
            } else {
                words += inner
            }
        }
        return words + "</text:\(element)>\n"
    }

    /// The markup of `run`, a stretch of a paragraph in one style.
    private mutating func span(_ run: ExportRun, isAfterSpace: inout Bool) -> String {
        let words = Self.content(of: run.text, isAfterSpace: &isAfterSpace)
        guard !words.isEmpty, run.isStrong || run.isEmphasis || run.isCode else { return words }
        let name = name(of: .text(isBold: run.isStrong, isItalic: run.isEmphasis, isCode: run.isCode))
        return "<text:span text:style-name=\"\(name)\">\(words)</text:span>" // l10n: no (XML)
    }

    /// `text` as a paragraph holds it. OpenDocument reads several spaces as
    /// one, and none where a paragraph begins, so every space after another
    /// (`isAfterSpace`), a line break, and a tab are elements of their own.
    private static func content(of text: String, isAfterSpace: inout Bool) -> String {
        var result = String.UnicodeScalarView()
        var spaces = 0
        /// Appending a collection to a scalar view can copy its entire
        /// prefix for each tab or line break. As in XMLEscaping, append
        /// individual scalars so a long code block takes linear time.
        func writeElement(_ markup: String) {
            for scalar in markup.unicodeScalars { result.append(scalar) }
        }
        /// Writes the spaces counted.
        func writeSpaces() {
            guard spaces > 0 else { return }
            writeElement(spaces == 1 ? "<text:s/>" : "<text:s text:c=\"\(spaces)\"/>")
            spaces = 0
        }
        for scalar in XMLEscaping.text(text).unicodeScalars {
            switch scalar {
            case " ", "\r":
                if isAfterSpace { spaces += 1 } else { result.append(" ") }
                isAfterSpace = true
            case "\n", "\t":
                writeSpaces()
                writeElement(scalar == "\n" ? "<text:line-break/>" : "<text:tab/>")
                isAfterSpace = true
            default:
                writeSpaces()
                result.append(scalar)
                isAfterSpace = false
            }
        }
        writeSpaces()
        return String(result)
    }

    // MARK: Lists

    /// A list the text is inside of.
    private struct OpenList {
        /// The name of its style.
        let style: String
        /// The element the text is in: an item, or, in a list that a table
        /// interrupted, its header, whose paragraphs have no number.
        var element = "list-item"
        /// Whether a table interrupted it since its last item began.
        var wasInterrupted = false
    }

    /// The markup of `list`. Its numbers and bullets are the word processor's
    /// own; one that isn't the next number is given to its item.
    private mutating func markup(of list: ExportList, indent: Look.Indent) -> String {
        let style = name(of: .list(isOrdered: list.isOrdered, margin: indent.quotes))
        openLists.append(OpenList(style: style))
        let place = openLists.count - 1
        let itemIndent = indent.inItems(of: list)
        var result = "<text:list text:style-name=\"\(style)\">\n" // l10n: no (XML)
        var expected = 1

        for (item, number) in zip(list.items, list.numbers) {
            let needsNumber = list.isOrdered && (number != expected || openLists[place].wasInterrupted)
            openLists[place] = OpenList(style: style)
            result += "<text:list-item\(needsNumber ? " text:start-value=\"\(number)\"" : "")>"
            for block in item.markedBlocks {
                result += markup(of: block, indent: itemIndent)
            }
            result += "</text:\(openLists[place].element)>\n"
            expected = number + 1
        }
        openLists.removeLast()
        return result + "</text:list>\n"
    }

    // MARK: Tables

    /// `table` as rows and cells, its header row marked as one; or, when it
    /// has more columns than a word processor accepts, a paragraph for each
    /// row with its cells apart by tabs.
    ///
    /// An item of a list can't hold a table: every open list is ended before
    /// it and taken up again after it, where the item goes on without a
    /// number of its own.
    private mutating func markup(of table: ExportTable, indent: Look.Indent) -> String {
        let columns = table.columnCount
        guard columns > 0 else { return "" }
        if columns > Look.mostTableColumns {
            return table.rows.reduce(into: "") {
                $0 += paragraph(style: bodyStyle(at: indent), indent: indent, [ExportRun($1.joined(separator: "\t"))])
            }
        }

        var result = openLists.reversed().map { "</text:\($0.element)></text:list>\n" }.joined()
        tableCount += 1
        result += "<table:table table:name=\"Table\(tableCount)\" table:style-name=\"\(name(of: .table(margin: indent.total)))\">" // l10n: no (XML)
            + "<table:table-column table:number-columns-repeated=\"\(columns)\"/>\n" // l10n: no (XML)
        for (place, row) in table.rows.enumerated() {
            let isHeader = table.hasHeaderRow && place == 0
            let cells = ExportTable.cells(of: row, columns: columns).map { cell in
                "<table:table-cell table:style-name=\"\(name(of: .cell))\" office:value-type=\"string\">" // l10n: no (XML)
                    + paragraph(style: isHeader ? .headerCell : .cell, indent: Look.Indent(), [ExportRun(cell)])
                    + "</table:table-cell>"
            }
            let markup = "<table:table-row>\(cells.joined())</table:table-row>\n"
            result += isHeader ? "<table:table-header-rows>\(markup)</table:table-header-rows>\n" : markup
        }
        result += "</table:table>\n"

        for place in openLists.indices {
            openLists[place].element = "list-header"
            openLists[place].wasInterrupted = true
            result += "<text:list text:style-name=\"\(openLists[place].style)\" text:continue-numbering=\"true\"><text:list-header>" // l10n: no (XML)
        }
        return result
    }

    // MARK: Automatic Styles

    /// A style made for this text alone.
    private enum AutomaticStyle: Hashable {
        /// A paragraph of a style of the document's own, set in, or written
        /// from right to left.
        case paragraph(ParagraphStyle, margin: Int, isFromTheRight: Bool)
        /// Words in a style.
        case text(isBold: Bool, isItalic: Bool, isCode: Bool)
        /// The marks of a list that lies in quotes setting it `margin` in.
        case list(isOrdered: Bool, margin: Int)
        /// A table set in, and the cell of every table.
        case table(margin: Int)
        case cell
    }

    /// The name of `style`, which is added when it is new.
    private mutating func name(of style: AutomaticStyle) -> String {
        if let name = styleNames[style] { return name }
        let letter = switch style {
        case .paragraph: "P"
        case .text: "T"
        case .list: "L"
        case .table: "Table" // l10n: no (a style's name in the file)
        case .cell: "Cell" // l10n: no (a style's name in the file)
        }
        styles.append(style)
        let name = letter + "\(styles.count)"
        styleNames[style] = name
        return name
    }

    /// The declarations of the automatic styles the text used.
    package var automaticStyles: String {
        styles.map { style in
            let name = styleNames[style] ?? ""
            switch style {
            case .paragraph(let parent, let margin, let isFromTheRight):
                return "<style:style style:name=\"\(name)\" style:family=\"paragraph\" style:parent-style-name=\"\(parent.identifier)\">" // l10n: no (XML)
                    + "<style:paragraph-properties fo:margin-left=\"\(Self.points(margin))\"\(isFromTheRight ? " style:writing-mode=\"rl-tb\"" : "")/>"
                    + "</style:style>\n"
            case .text(let isBold, let isItalic, let isCode):
                let properties = (isBold ? Self.bold : "") + (isItalic ? Self.eachScript("fo:font-style", "italic") : "")
                    + (isCode ? Self.eachScript("style:font-name", Look.codeFont) : "")
                return "<style:style style:name=\"\(name)\" style:family=\"text\"><style:text-properties\(properties)/></style:style>\n" // l10n: no (XML)
            case .list(let isOrdered, let margin):
                return Self.listStyle(name, isOrdered: isOrdered, margin: margin)
            case .table(let margin):
                return "<style:style style:name=\"\(name)\" style:family=\"table\">" // l10n: no (XML)
                    + "<style:table-properties fo:margin-left=\"\(Self.points(margin))\" table:align=\"margins\"/></style:style>\n"
            case .cell:
                return "<style:style style:name=\"\(name)\" style:family=\"table-cell\">" // l10n: no (XML)
                    + "<style:table-cell-properties fo:padding=\"3pt\" fo:border=\"0.5pt solid #000000\"/></style:style>\n"
            }
        }.joined()
    }

    /// A list's style: the mark and the indent of each level a list may have.
    private static func listStyle(_ name: String, isOrdered: Bool, margin: Int) -> String {
        let levels = (0...ExportDocument.maximumNesting).map { level in
            let element = isOrdered ? "text:list-level-style-number" : "text:list-level-style-bullet"
            let mark = isOrdered ? "style:num-format=\"1\" style:num-suffix=\".\"" : "text:bullet-char=\"\u{2022}\""
            let edge = points(margin + Look.listStep * (level + 1))
            return "<\(element) text:level=\"\(level + 1)\" \(mark)>"
                + "<style:list-level-properties text:list-level-position-and-space-mode=\"label-alignment\">" // l10n: no (XML)
                + "<style:list-level-label-alignment text:label-followed-by=\"listtab\" text:list-tab-stop-position=\"\(edge)\"" // l10n: no (XML)
                + " fo:text-indent=\"\(points(-Look.listStep))\" fo:margin-left=\"\(edge)\"/></style:list-level-properties></\(element)>"
        }
        return "<text:list-style style:name=\"\(name)\">\(levels.joined())</text:list-style>\n" // l10n: no (XML)
    }

    // MARK: Properties

    /// The property that makes words bold.
    package static let bold = eachScript("fo:font-weight", "bold")

    /// The property `name` set to `value` for each of the three kinds of
    /// script OpenDocument sets apart: `fo:font-weight`,
    /// `style:font-weight-asian`, and `style:font-weight-complex`.
    package static func eachScript(_ name: String, _ value: String) -> String {
        let own = "style:" + name.drop { $0 != ":" }.dropFirst()
        return " \(name)=\"\(value)\" \(own)-asian=\"\(value)\" \(own)-complex=\"\(value)\""
    }

    /// `twips` as a length in points.
    package static func points(_ twips: Int) -> String {
        "\(Double(twips) / 20)pt"
    }
}
