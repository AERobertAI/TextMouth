import Foundation
import TextMouthBase

// MARK: - Writing the HTML

/// Writes the HTML document of a Rich Text Format document that was read
/// (FMT47), in the form `OwnDocumentReaders` describes, every text escaped,
/// and, when pages are wanted, with empty page-break spans
/// (`PageBreakMarkup`).
package enum RTFHTMLWriter {

    /// The HTML document of `document`.
    /// - Parameter includesPages: whether page-break spans are written. They
    ///   are not written for a document with more breaks than
    ///   `PageBreakMarkup.maximumPages` allows, nor for one that holds no
    ///   letter or digit.
    /// - Parameter firstPageNumber: the number of the page that begins at
    ///   the start of the body: 1 for a document, whose pages are counted,
    ///   and the first slide's own number for a slide deck, whose pages are
    ///   its slides (`SlideBookWriter`) and whose first slide read may not
    ///   be its first.
    package static func html(of document: RTFDocument, includesPages: Bool, firstPageNumber: Int = 1) -> String {
        var output = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n" // l10n: no (generated markup, not interface text)
        if !document.title.isEmpty {
            output += "<title>\(XMLEscaping.text(document.title))</title>\n"
        }
        if !document.author.isEmpty {
            output += "<meta name=\"author\" content=\"\(XMLEscaping.attribute(document.author))\">\n" // l10n: no (generated markup, not interface text)
        }
        output += "</head>\n<body>\n"

        // The first page begins at the start of the body of a document with
        // words; the later pages' spans are already among the paragraphs'
        // content.
        let writesPages = includesPages && document.pageBreaks < PageBreakMarkup.maximumPages
        // The notes follow the body and begin no page of their own.
        let allBlocks = document.blocks + document.notes
        if writesPages, hasLetterOrDigit(allBlocks) {
            output += PageBreakMarkup.pageBreakSpan(firstPageNumber)
        }
        var writer = BlockWriter(writesPages: writesPages)
        for block in allBlocks {
            writer.write(block, to: &output)
        }
        writer.closeLists(in: &output)
        output += "</body>\n</html>\n"
        return output
    }

    // MARK: Pages

    /// Whether any paragraph of `blocks` holds a letter or a digit, as
    /// `PageBreakMarkup` counts them.
    private static func hasLetterOrDigit(_ blocks: [RTFBlock]) -> Bool {
        paragraphs(of: blocks).contains { paragraph in
            paragraph.plainText.unicodeScalars.contains(where: PageBreakMarkup.isCounted)
        }
    }

    /// Every paragraph of `blocks`, tables' cells included, in order.
    package static func paragraphs(of blocks: [RTFBlock]) -> [RTFParagraph] {
        blocks.flatMap { block -> [RTFParagraph] in
            switch block {
            case .paragraph(let paragraph), .heading(let paragraph, _), .listItem(let paragraph, _, _):
                return [paragraph]
            case .table(let table):
                return table.rows.flatMap { $0.flatMap(paragraphs(of:)) }
            case .line:
                return []
            }
        }
    }

    // MARK: Blocks

    /// Writes blocks one after another, keeping track of the lists open
    /// between them: consecutive list items share their lists.
    private struct BlockWriter {
        /// Whether page-break spans are written.
        let writesPages: Bool
        /// A list that is open: whether it is an `ol`, and the number its
        /// next item has when it counts on.
        private struct OpenList {
            let numbered: Bool
            let style: NumberedListParts.Style?
            var next: Int

            /// The tags that close the list and the item open in it.
            var closing: String { numbered ? "</li>\n</ol>\n" : "</li>\n</ul>\n" }
        }

        /// The lists open now, outermost first. Each has an item open.
        private var openLists: [OpenList] = []
        /// The pictures alone in their paragraphs since the last item, as
        /// HTML. They are part of that item when another follows, so that the
        /// numbers go on after them, and otherwise stand after the list.
        private var picturesAfterItem = ""

        init(writesPages: Bool) {
            self.writesPages = writesPages
        }

        /// Writes `block`, first closing the lists it does not continue.
        mutating func write(_ block: RTFBlock, to output: inout String) {
            if case .listItem(let paragraph, let level, let numbered) = block {
                writeListItem(paragraph, level: level, numbered: numbered, to: &output)
                return
            }
            if case .paragraph(let paragraph) = block {
                write(paragraph, to: &output)
                output += "\n"
                return
            }
            closeLists(in: &output)
            switch block {
            case .heading(let paragraph, let level):
                // A heading is already emphasized: its words carry none.
                let tag = "h\(min(max(level, 1), 6))"
                output += "<\(tag)>\(inline(paragraph, emphasis: false))</\(tag)>\n"
            case .table(let table):
                write(table, to: &output)
            case .line:
                output += "<hr>\n"
            case .paragraph, .listItem:
                break
            }
        }

        /// Writes a paragraph that is no item of a list, which ends the lists
        /// open unless it holds pictures alone.
        private mutating func write(_ paragraph: RTFParagraph, to output: inout String) {
            let html = "<p>\(inline(paragraph, emphasis: true))</p>"
            if !openLists.isEmpty, paragraph.isPicturesAlone {
                picturesAfterItem += html
            } else {
                closeLists(in: &output)
                output += html
            }
        }

        /// Writes a list item at `level`, opening, closing, or continuing
        /// lists so that the item is at that depth. A list cannot start
        /// deeper than one level below the open one, so a document that
        /// begins at level 3 gets a list at level 0. A numbered item whose
        /// own number is not the next of the open list begins a new one.
        private mutating func writeListItem(_ paragraph: RTFParagraph, level: Int, numbered: Bool, to output: inout String) {
            output += picturesAfterItem
            picturesAfterItem = ""
            let depth = min(max(level, 0), openLists.count)
            // Close the lists deeper than the item's.
            while openLists.count > depth + 1 {
                output += openLists.removeLast().closing
            }
            let open = openLists.count > depth ? openLists[depth] : nil
            if let open, open.numbered == numbered, open.style == paragraph.numberStyle,
               !numbered || (paragraph.listNumber ?? open.next) == open.next {
                // The next item of the same list.
                output += "</li>\n"
                openLists[depth].next += 1
            } else {
                // The first list at this depth, or another in place of one
                // of the other kind or with another count.
                if let open {
                    openLists.removeLast()
                    output += open.closing
                }
                let start = paragraph.listNumber ?? 1
                openLists.append(OpenList(numbered: numbered, style: paragraph.numberStyle, next: start + 1))
                output += numbered ? NumberedListParts.opening(style: paragraph.numberStyle, start: start) + "\n" : "<ul>\n"
            }
            output += "<li>\(inline(paragraph, emphasis: true))"
        }

        /// Closes every list open, and writes the pictures that stand after it.
        mutating func closeLists(in output: inout String) {
            while let list = openLists.popLast() {
                output += list.closing
            }
            output += picturesAfterItem
            picturesAfterItem = ""
        }

        /// Writes a table, whose cells hold what the body does. Only an
        /// extraction that names the columns (FR25) is told of its header, and
        /// of how many columns a cell covers. The cells that it covers are
        /// written too, which only `HTMLToMarkdownConverter.documentTable` knows.
        private func write(_ table: RTFTable, to output: inout String) {
            let headerRows = TableExtraction.current?.namesColumns == true ? table.headerRows : 0
            output += "<table>\n"
            if headerRows > 0 { output += "<thead>\n" }
            for (index, row) in table.rows.enumerated() {
                output += "<tr>"
                let widths = headerRows > 0 ? table.widths[index] : nil
                for (place, cell) in row.enumerated() {
                    output += (widths?[place].map { "<td colspan=\"\($0)\">" } ?? "<td>") + html(ofCell: cell) + "</td>"
                }
                output += "</tr>\n"
                if index + 1 == headerRows { output += "</thead>\n" }
            }
            output += "</table>\n"
        }

        /// The HTML inside one cell, with a writer of its own: a list cannot
        /// go on out of its cell into the next.
        private func html(ofCell blocks: [RTFBlock]) -> String {
            var cellWriter = BlockWriter(writesPages: writesPages)
            var markup = ""
            for block in blocks {
                if case .paragraph(let paragraph) = block {
                    cellWriter.write(paragraph, to: &markup)
                } else {
                    cellWriter.write(block, to: &markup)
                }
            }
            cellWriter.closeLists(in: &markup)
            return markup
        }

        /// The inline HTML of `paragraph`: its words escaped, bold as
        /// `strong` and italic as `em` when `emphasis` is true, line breaks
        /// as `br`, and the page breaks as spans when pages are written.
        private func inline(_ paragraph: RTFParagraph, emphasis: Bool) -> String {
            var html = ""
            // A change of emphasis doesn't end the link. A break does:
            // the shared converter can mark a label on one line only.
            var openLink: String?
            func changeLink(to address: String?) {
                guard address != openLink else { return }
                if openLink != nil { html += "</a>" }
                if let address { html += "<a href=\"\(XMLEscaping.attribute(address))\">" }
                openLink = address
            }
            // The last character written, so that a picture's words and the
            // words beside it stay apart, and whether a picture was last.
            var last: Unicode.Scalar?
            var followsPicture = false
            for part in paragraph.inlines {
                switch part {
                case .text(let words, let bold, let italic, _, let link):
                    if followsPicture, let first = words.first, first.isLetter || first.isNumber { html += " " }
                    changeLink(to: link)
                    followsPicture = false
                    last = words.unicodeScalars.last ?? last
                    let escaped = XMLEscaping.text(words)
                    // White space alone carries no emphasis: it would add a
                    // mark that holds nothing.
                    let hasWords = words.unicodeScalars.contains { !$0.properties.isWhitespace }
                    guard emphasis, hasWords, bold || italic else {
                        html += escaped
                        continue
                    }
                    var marked = escaped
                    if italic { marked = "<em>\(marked)</em>" }
                    if bold { marked = "<strong>\(marked)</strong>" }
                    html += marked
                case .lineBreak:
                    changeLink(to: nil)
                    html += "<br>"
                    last = nil
                    followsPicture = false
                case .picture(let words, let link):
                    // The note at one without a description brings its own spaces.
                    let isDescribed = !PictureMarkdown.isUnsaid(words)
                    if isDescribed, let last, !last.properties.isWhitespace { html += " " }
                    changeLink(to: link)
                    html += PictureMarkdown.element(words)
                    if isDescribed { last = words.unicodeScalars.last }
                    followsPicture = isDescribed
                case .columnName(let label):
                    html += ColumnNameMark.element(label)
                case .pageBreak(let number):
                    if writesPages {
                        changeLink(to: nil)
                        html += PageBreakMarkup.pageBreakSpan(number)
                    }
                }
            }
            changeLink(to: nil)
            return html
        }
    }
}
