import Foundation
import cmark_gfm
import cmark_gfm_extensions
import TextMouthBase

// MARK: - A Markdown Text as cmark Parses It

/// A Markdown text parsed by cmark (swift-cmark's cmark-gfm), read from
/// cmark's own tree.
///
/// Both walks of content.md read through this type: the reader's
/// (`MarkdownDocParser`) and the exporter's (`ExportDocumentWalker`). Until
/// November 15, 2026 they walked the tree swift-markdown builds on top of
/// cmark's, which cost 12% to 30% of a text import and 0.46 MB of the app.
/// The parse here is the one swift-markdown made, option for option, so the
/// tree is the same tree; `MarkdownWalkCorpusTests` holds the records that
/// prove every text reads as it did.
package enum MarkdownTree {
    /// The options swift-markdown 0.9.0 parsed with (`MarkupParser.parseString`
    /// with no `ParseOptions`), kept exactly:
    /// - table spans, so a cell of `^` or an empty cell after `||` joins the
    ///   cell above or before it;
    /// - source positions, which change nothing a walk reads;
    /// - smart punctuation (`smartPunctuation`), which `read` adds.
    private static let options = CMARK_OPT_TABLE_SPANS | CMARK_OPT_SOURCEPOS

    /// Smart punctuation: straight quotes are curled, and `--`, `---`, and
    /// `...` become dashes and an ellipsis.
    private static let smartPunctuation = CMARK_OPT_SMART

    /// The GitHub extensions swift-markdown attached, in its order. Autolinks
    /// and the tag filter were never attached, so a bare address is plain
    /// text, as it always was.
    private static let extensions = ["table", "strikethrough", "tasklist"]

    /// Parses `markdown` and hands the tree's root, a document, to `body`.
    /// The tree lives only until `body` returns: no `MarkdownNode` may be
    /// kept past it.
    ///
    /// cmark builds a tree and frees it in loops, so only a walk's own
    /// recursion deepens the stack with the tree's depth.
    /// - Parameter smartPunctuation: Whether quotes, dashes, and dots are
    ///   read as smart punctuation. Every walk of the app reads with it, as
    ///   TextMouth always has; only a check of how another program would read
    ///   a Markdown file turns it off.
    package static func read<Result>(
        _ markdown: String,
        smartPunctuation: Bool = true,
        _ body: (MarkdownNode) throws -> Result
    ) rethrows -> Result {
        // Registering twice is harmless: cmark does it once, under its own lock.
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(smartPunctuation ? options | Self.smartPunctuation : options) else {
            preconditionFailure("cmark could not make a parser: out of memory")
        }
        for name in extensions {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        // The text's UTF-8 bytes and their count, as swift-markdown fed them:
        // a NUL in the text is fed with the rest (cmark reads it as U+FFFD).
        cmark_parser_feed(parser, markdown, markdown.utf8.count)
        let root = cmark_parser_finish(parser)
        // The tree stands on its own once the parser has finished it.
        cmark_parser_free(parser)
        guard let root else {
            preconditionFailure("cmark gave no document: out of memory")
        }
        defer { cmark_node_free(root) }
        return try body(MarkdownNode(root))
    }

    /// `read(_:smartPunctuation:_:)` for a text that is untrusted: it hands
    /// the tree to `body` only when the text nests no deeper than `limits`
    /// allow, which keeps `body`, a walk that calls itself once for each
    /// level of the tree, from overflowing its stack. It is the limit the
    /// reader holds, in the two layers the reader has (see `MarkdownNesting`),
    /// for a walk that does not count its own levels as the reader's does
    /// (`PlainTextExtractor.enterLevel`); the export walk is one:
    /// - the text's block quotes and lists are counted before anything is
    ///   parsed, and refused past `deepestNesting`;
    /// - the tree's own depth, which inline nesting (emphasis, links, images)
    ///   can also make, is measured with cmark's iterator
    ///   (`MarkdownNode.levels(stopAbove:)`), which does not recurse, and
    ///   refused past `MarkdownNesting.deepestTree(under:)`. cmark has built
    ///   the whole tree by then (it builds and frees in loops, so a deep tree
    ///   costs memory and time, not stack), but no walk has begun.
    ///
    /// - Parameters:
    ///   - limits: The limits in force; the caller reads `MarkupGuard.limits`
    ///     before it leaves its task for a thread.
    ///   - level: The level of the tree the text is read inside, the document
    ///     at 1: the level of the HTML block whose rest the text is, which the
    ///     reader counts on top of (`PlainTextExtractor.readHTMLBlock`), so
    ///     that the text's own document, which is not a level of the walk,
    ///     adds none.
    /// - Throws: `MarkupRefusal.nestedTooDeeply` when the text nests past a
    ///   layer's limit, and whatever `body` throws.
    package static func read<Result>(
        _ markdown: String,
        within limits: MarkupGuard.Limits,
        insideLevel level: Int = 1,
        _ body: (MarkdownNode) throws -> Result
    ) throws -> Result {
        guard !MarkdownNesting.isDeeper(markdown, than: limits.deepestNesting) else {
            throw MarkupRefusal.nestedTooDeeply(limit: limits.deepestNesting)
        }
        // The text's levels, less its document, and the levels above it, are
        // the tree the walk reads: at most `deepestTree`.
        let deepestTree = MarkdownNesting.deepestTree(under: limits) - (level - 1)
        return try read(markdown) { document in
            guard document.levels(stopAbove: deepestTree) <= deepestTree else {
                throw MarkupRefusal.nestedTooDeeply(limit: limits.deepestNesting)
            }
            return try body(document)
        }
    }
}

// MARK: - A Node of the Tree

/// One node of a tree `MarkdownTree.read` parsed: a block or an inline of the
/// Markdown, with what the walks read from it. It is a view of cmark's node,
/// valid only inside the `read` that gave it.
package struct MarkdownNode {
    /// What a node is. The names are swift-markdown's where it had one, so
    /// the walks read as they did.
    package enum Kind: String, NamedCase {
        case document, blockQuote, list, listItem, codeBlock, htmlBlock, paragraph, heading, thematicBreak
        /// A table, its header row (always its first child), a body row, and a cell of either.
        case table, tableHeader, tableRow, tableCell
        case text, softBreak, lineBreak, inlineCode, inlineHTML
        case emphasis, strong, strikethrough, link, image
        /// swift-cmark's inline attributes, `^[text](attributes)`: a container of its text.
        case inlineAttributes
        /// A node cmark makes only when asked through its API, never from a
        /// text (a custom block or inline), or a kind added to cmark later.
        case other
    }

    /// cmark's node.
    private let pointer: UnsafeMutablePointer<cmark_node>

    /// A view of `pointer`, a node of a living tree.
    fileprivate init(_ pointer: UnsafeMutablePointer<cmark_node>) {
        self.pointer = pointer
    }

    /// What the node is. cmark's own kinds are told by number. Those of its
    /// extensions (the table's parts and strikethrough) get their numbers when
    /// the extensions are registered, so they are told by name, as
    /// swift-markdown told every kind. A task-list item is a list item.
    package var kind: Kind {
        switch cmark_node_get_type(pointer) {
        case CMARK_NODE_TEXT: return .text
        case CMARK_NODE_PARAGRAPH: return .paragraph
        case CMARK_NODE_SOFTBREAK: return .softBreak
        case CMARK_NODE_LINEBREAK: return .lineBreak
        case CMARK_NODE_EMPH: return .emphasis
        case CMARK_NODE_STRONG: return .strong
        case CMARK_NODE_HEADING: return .heading
        case CMARK_NODE_HTML_INLINE: return .inlineHTML
        case CMARK_NODE_HTML_BLOCK: return .htmlBlock
        case CMARK_NODE_CODE: return .inlineCode
        case CMARK_NODE_CODE_BLOCK: return .codeBlock
        case CMARK_NODE_LINK: return .link
        case CMARK_NODE_IMAGE: return .image
        case CMARK_NODE_LIST: return .list
        case CMARK_NODE_ITEM: return .listItem
        case CMARK_NODE_BLOCK_QUOTE: return .blockQuote
        case CMARK_NODE_THEMATIC_BREAK: return .thematicBreak
        case CMARK_NODE_DOCUMENT: return .document
        case CMARK_NODE_ATTRIBUTE: return .inlineAttributes
        case CMARK_NODE_CUSTOM_BLOCK, CMARK_NODE_CUSTOM_INLINE, CMARK_NODE_FOOTNOTE_DEFINITION,
             CMARK_NODE_FOOTNOTE_REFERENCE, CMARK_NODE_NONE:
            return .other
        default:
            return Self.extensionKinds[String(cString: cmark_node_get_type_string(pointer))] ?? .other
        }
    }

    /// The kinds cmark's extensions add, by the names cmark gives them.
    private static let extensionKinds: [String: Kind] = [
        "table": .table, "table_header": .tableHeader, "table_row": .tableRow, "table_cell": .tableCell,
        "strikethrough": .strikethrough,
    ]

    /// The node's first child, or nil for a node without children.
    package var firstChild: MarkdownNode? {
        cmark_node_first_child(pointer).map(MarkdownNode.init)
    }

    /// The node after this one under the same parent, or nil for the last.
    package var next: MarkdownNode? {
        cmark_node_next(pointer).map(MarkdownNode.init)
    }

    /// The node's children, in order.
    package var children: Children {
        Children(upcoming: firstChild)
    }

    /// A node's children, one after another: each is asked of the one before,
    /// so nothing is built to list them.
    package struct Children: Sequence, IteratorProtocol {
        /// The child `next()` gives next.
        fileprivate var upcoming: MarkdownNode?

        package mutating func next() -> MarkdownNode? {
            defer { upcoming = upcoming?.next }
            return upcoming
        }
    }

    /// The UTF-8 bytes of the node's text, without the NUL that ends them: a
    /// text's characters, an inline code's or a code block's code, or raw
    /// HTML as the Markdown has it. No bytes for any other node. The bytes
    /// are cmark's, valid as long as the tree is.
    package var literalBytes: UnsafeRawBufferPointer {
        guard let text = cmark_node_get_literal(pointer) else { return UnsafeRawBufferPointer(start: nil, count: 0) }
        return UnsafeRawBufferPointer(start: text, count: strlen(text))
    }

    /// The node's text as a string (`literalBytes`).
    package var literal: String {
        String(decoding: literalBytes, as: UTF8.self)
    }

    // MARK: A Wrapped Line's End

    /// Whether this soft break, a line's end inside a paragraph, is read as
    /// a space: it is, but not where a wrapped line of Chinese or Japanese
    /// goes on (`lineTakesSpace(before:)`, B159). Every walk asks here, so the
    /// reading text, a heading's label, and an exported book agree.
    package var isReadAsSpace: Bool {
        lineText(.back).lineTakesSpace(before: lineText(.onward))
    }

    /// Whether two lines under this node run together: a line ends there that
    /// is not read as a space (`isReadAsSpace`). Found with cmark's iterator, as
    /// `levels(stopAbove:)` counts, so on any stack.
    package var runsLinesTogether: Bool {
        guard let iterator = cmark_iter_new(pointer) else { return false }
        defer { cmark_iter_free(iterator) }
        while true {
            let event = cmark_iter_next(iterator)
            guard event != CMARK_EVENT_DONE, let node = cmark_iter_get_node(iterator) else { return false }
            if cmark_node_get_type(node) == CMARK_NODE_SOFTBREAK, !MarkdownNode(node).isReadAsSpace { return true }
        }
    }

    /// The two ways along a line of text.
    private enum Direction {
        case back, onward

        /// The node beside `node` this way, under the same parent.
        func neighbor(of node: UnsafeMutablePointer<cmark_node>) -> UnsafeMutablePointer<cmark_node>? {
            self == .back ? cmark_node_previous(node) : cmark_node_next(node)
        }

        /// The child of `node` met first this way.
        func firstChild(of node: UnsafeMutablePointer<cmark_node>) -> UnsafeMutablePointer<cmark_node>? {
            self == .back ? cmark_node_last_child(node) : cmark_node_first_child(node)
        }
    }

    /// The characters nearest this break in the line before it or after it,
    /// as many as `lineTakesSpace(before:)` looks at: through emphasis and
    /// links, and past the markers and tags between words. A picture ends
    /// the look, since its description is no part of the sentence, and so
    /// does a `<br>`, whose words stand apart. No line is looked at but by
    /// the breaks at its two ends, so a text of any shape costs no more than
    /// its length.
    private func lineText(_ direction: Direction) -> String {
        // The bytes of so many characters, and of one more that is cut.
        let length = WordScript.wrappedLineLength * 4 + 3
        var text = ""
        var next = leaf(direction)
        while let node = next, text.unicodeScalars.count < WordScript.wrappedLineLength {
            switch node.kind {
            case .text, .inlineCode:
                let bytes = node.literalBytes
                text = direction == .back
                    ? String(decoding: bytes.suffix(length), as: UTF8.self) + text
                    : text + String(decoding: bytes.prefix(length), as: UTF8.self)
            case .inlineHTML where !node.literal.lowercased().hasPrefix("<br"):
                break
            default:
                return text
            }
            next = node.leaf(direction)
        }
        return text
    }

    /// The nearest node this way that is no emphasis or link itself, inside
    /// one or beside it; nil at the end of the paragraph, heading, or cell.
    private func leaf(_ direction: Direction) -> MarkdownNode? {
        var place = pointer
        while direction.neighbor(of: place) == nil {
            guard let parent = cmark_node_parent(place), MarkdownNode(parent).isStyle else { return nil }
            place = parent
        }
        guard var found = direction.neighbor(of: place) else { return nil }
        while MarkdownNode(found).isStyle, let child = direction.firstChild(of: found) { found = child }
        return MarkdownNode(found)
    }

    /// Whether the node only styles or links the words it holds.
    private var isStyle: Bool {
        switch kind {
        case .emphasis, .strong, .strikethrough, .link, .inlineAttributes: true
        default: false
        }
    }

    // MARK: What a Block Says of Itself

    /// A heading's level, 1 to 6; 0 for any other node.
    package var headingLevel: Int {
        Int(cmark_node_get_heading_level(pointer))
    }

    /// Whether a list item is a task: its text began with `[ ]` or `[x]`,
    /// which cmark keeps as the item's checkbox and out of its words. Every
    /// walk reads a task as the list item it is.
    package var isTaskListItem: Bool {
        kind == .listItem && strcmp(cmark_node_get_type_string(pointer), "tasklist") == 0
    }

    /// Whether a task's box is checked (`[x]`); false for any other node.
    package var isCheckedTask: Bool {
        isTaskListItem && cmark_gfm_extensions_get_tasklist_item_checked(pointer)
    }

    /// How many columns and rows a table cell takes, 1 and 1 for a plain
    /// cell. A cell that another cell's span covers (a filler, which cmark
    /// keeps in the tree, empty) has 0 for the side it is covered on. 1 and
    /// 1 for any other node, and for a count cmark could not give.
    package var tableCellSpan: (columns: Int, rows: Int) {
        guard kind == .tableCell else { return (1, 1) }
        /// cmark's count, which is `UINT_MAX` on error.
        func count(_ value: UInt32) -> Int { value == UInt32.max ? 1 : Int(value) }
        return (
            count(cmark_gfm_extensions_get_table_cell_colspan(pointer)),
            count(cmark_gfm_extensions_get_table_cell_rowspan(pointer))
        )
    }

    /// Whether a list numbers its items.
    package var isOrderedList: Bool {
        cmark_node_get_list_type(pointer) == CMARK_ORDERED_LIST
    }

    /// The number an ordered list starts at; 0 for any other node.
    package var listStart: Int {
        Int(cmark_node_get_list_start(pointer))
    }

    /// How many levels the tree under this node has, this node at level 1, a
    /// leaf (a text, say) one level below its container. Counted as the
    /// reader's walk counts its levels (`MarkdownDocParser`), which are those
    /// of the tree swift-markdown built: there a table held a head and a
    /// body, and the body held the rows, so a body row, and everything in it,
    /// is one level deeper than cmark has it (the reader's own count is
    /// `PlainTextExtractor.readTable`; each says it of the other, and
    /// `MarkdownDepthLimitTests` pins them together).
    ///
    /// The count is made by cmark's iterator, which keeps its place in the
    /// tree and does not call itself, so a tree of any depth is measured on
    /// any stack, and it stops as soon as a level passes `limit`, so a tree
    /// is never walked for more than the limit allows. The count is exact up
    /// to `limit` and more than `limit` beyond it.
    /// - Parameter limit: The depth the caller refuses past.
    package func levels(stopAbove limit: Int) -> Int {
        guard let iterator = cmark_iter_new(pointer) else { return 0 }
        defer { cmark_iter_free(iterator) }
        // The containers entered and not left, outermost first. The iterator
        // gives a leaf no exit, so a node is dropped when the next one met is
        // not inside it, which also drops each container left.
        var open: [UnsafeMutablePointer<cmark_node>] = []
        // How many of those are body rows, which count one more level each.
        var bodyRows = 0
        var deepest = 0
        while true {
            let event = cmark_iter_next(iterator)
            guard event != CMARK_EVENT_DONE, let node = cmark_iter_get_node(iterator) else { break }
            guard event == CMARK_EVENT_ENTER else { continue }
            let parent = cmark_node_parent(node)
            while let top = open.last, top != parent {
                if MarkdownNode(top).isBodyRow { bodyRows -= 1 }
                open.removeLast()
            }
            let isBodyRow = MarkdownNode(node).isBodyRow
            if isBodyRow { bodyRows += 1 }
            deepest = max(deepest, open.count + 1 + bodyRows)
            if deepest > limit { return deepest }
            open.append(node)
        }
        return deepest
    }

    /// The lines of each indented block of code under this node, counted from
    /// 0, in order: what cmark takes for code because of its indentation
    /// alone, not a fenced block. Found with cmark's iterator, as
    /// `levels(stopAbove:)` counts, so on any stack.
    package var indentedCodeLines: [Range<Int>] {
        guard let iterator = cmark_iter_new(pointer) else { return [] }
        defer { cmark_iter_free(iterator) }
        var blocks: [Range<Int>] = []
        // cmark gives a fence's length, offset, and character with its answer.
        var (length, offset, character) = (Int32(0), Int32(0), CChar(0))
        while true {
            let event = cmark_iter_next(iterator)
            guard event != CMARK_EVENT_DONE, let node = cmark_iter_get_node(iterator) else { break }
            guard event == CMARK_EVENT_ENTER, cmark_node_get_type(node) == CMARK_NODE_CODE_BLOCK,
                  cmark_node_get_fenced(node, &length, &offset, &character) == 0 else { continue }
            let first = Int(cmark_node_get_start_line(node)) - 1
            blocks.append(first..<max(first + 1, Int(cmark_node_get_end_line(node))))
        }
        return blocks
    }

    /// The node's level in its tree, the root at 1: how many nodes there are
    /// from the root down to it, itself included.
    package var level: Int {
        var level = 1
        var ancestor = cmark_node_parent(pointer)
        while let above = ancestor {
            level += 1
            ancestor = cmark_node_parent(above)
        }
        return level
    }

    /// Whether the node is a row of a table's body, not its header row.
    private var isBodyRow: Bool {
        kind == .tableRow
    }

    /// A link's address or an image's source, or nil when it has none.
    package var destination: String? {
        guard let address = cmark_node_get_url(pointer), address.pointee != 0 else { return nil }
        return String(cString: address)
    }
}
