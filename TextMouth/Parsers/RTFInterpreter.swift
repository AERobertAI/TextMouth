import Foundation
import TextMouthBase

// MARK: - The Interpreter

/// Reads the tokens of a Rich Text Format document and says what the
/// document holds (FMT47): its paragraphs with their headings, emphasis,
/// lists, tables, and page breaks, and its title and author.
///
/// It is written from Microsoft's RTF 1.9.1 specification. The document is
/// untrusted input, so the group stack is the interpreter's own array (no
/// recursion on a depth the file controls), the depth is capped, the text
/// is held to a budget, and every number read from the file is checked.
/// A document that ends before its groups do still yields its text so far,
/// and says whether it broke off (`mayEndDocument(_:)`).
package struct RTFInterpreter {

    // MARK: Limits

    /// The deepest nesting of groups read. A real document nests a few
    /// dozen; more is a hostile file.
    package static let deepestNesting = 10_000

    /// The most fonts the font table keeps.
    private static let mostFonts = 100_000

    /// The longest list text or name kept (it is read only for its kind or
    /// its name).
    private static let longestName = 1_000

    /// How many tokens are read between two looks at whether the import was
    /// cancelled: a few thousand, so that the look costs nothing measurable
    /// and Cancel is heard within a few thousandths of a second even on a
    /// file of many megabytes.
    package static let tokensBetweenCancellationChecks = 4_096

    // MARK: State

    /// Asked every `tokensBetweenCancellationChecks` tokens; throws to stop
    /// the read. The import's own check unless a test gives another.
    private let checkCancellation: () throws -> Void
    /// The tokens being read.
    private var tokenizer: RTFTokenizer
    /// The state of the group being read, and of the groups around it.
    private var state = RTFGroupState()
    private var stack: [RTFGroupState] = []
    /// Whether the next token is the first of a new group (so a control
    /// word may name its destination), and whether `\*` came first.
    private var groupJustStarted = false
    private var starred = false
    /// Whether the document's outermost group has begun, and whether it has
    /// ended: nothing before the first brace or after the last is read.
    private var hasStarted = false
    private var isFinished = false

    /// The body being built.
    private var builder: RTFBlockBuilder
    /// The title and author read, and the text of the one being read.
    private var title = ""
    private var author = ""
    private var infoText = ""
    /// The field instruction being decoded. An oversized instruction has
    /// no address. Nested fields in the instruction itself are skipped.
    private var fieldInstruction: String?

    // MARK: Code pages and fonts

    /// The document's code page: `\ansi` (1252), `\mac`, `\pc`, `\pca`, or
    /// `\ansicpgN`, which wins over the first four.
    private var documentCodePage = RTFEncodings.windows1252
    private var hasExplicitCodePage = false
    /// The default font, `\deffN`.
    private var defaultFont = 0
    /// The code page of each font whose character set names one.
    private var fontCodePages: [Int: Int] = [:]
    /// The font whose entry the font table is reading.
    private var fontBeingRead: Int?
    /// Bytes of `\'hh` escapes and raw non-ASCII bytes waiting to be
    /// decoded together, so the two bytes of a double-byte character make
    /// one.
    private var byteRun: [UInt8] = []
    /// How many characters after a `\uN` are still to be skipped.
    private var pendingSkip = 0
    /// A high surrogate read as a `\uN` that waits for its low one.
    private var pendingHighSurrogate: UInt16?

    // MARK: Styles and lists

    private var styleSheet = RTFStyleSheet()
    private var listTable = RTFListTable()
    /// The style definition being read.
    private var styleNumber = 0
    private var styleIsParagraphStyle = true
    private var styleName = ""
    private var styleOutlineLevel: Int?
    private var styleBasedOn: Int?
    private var stylePageBreakBefore = false
    /// What the paragraph being read has shown as its list marker, if
    /// anything: the text of its `\listtext` or `\pntext`.
    private var listMarker: String?
    /// The text of the list marker being read.
    private var markerText = ""
    /// The right edges, `\cellxN`, of the cells of the row defined last,
    /// `\trowd`, which is no row of a table in a cell.
    private var cellEdges: [Int] = []
    /// How deep in tables the rows are whose definition says that they stand
    /// again at the top of each page, `\trhdr`: 1 for a row outside a cell.
    private var headerDepths: Set<Int> = []
    /// The paragraph properties at the last text, for the paragraph a
    /// document ends in the middle of.
    private var lastParagraphProperties = RTFParagraphProperties()
    /// Whether some paragraph is a heading by its style or outline level.
    private var hasNamedHeading = false

    // MARK: Pictures and shapes

    /// What one shape or picture says of itself.
    private struct ShapeDescription {
        var description = ""
        var isHidden = false
        var isPicture = false
        /// The tag from an ordinary import, or the data group's position
        /// when the listener asks for descriptions.
        var file = ""
        /// Whether it is a line drawn across the page, whatever draws it.
        var isRule = false
        /// Whether it has a text box, whose words are read instead.
        var holdsWords = false

        /// What it is read as (`PictureMarkdown.words`), empty for nothing.
        var words: String {
            isHidden || holdsWords ? "" : PictureMarkdown.words(description: description, picture: isPicture && !isRule ? file : nil)
        }
    }
    /// The shapes of the picture or drawing being read, in order.
    private var shapes: [ShapeDescription] = []
    /// How many text boxes waited when the drawing began: its own
    /// description is read before the words of the boxes it holds.
    private var shapeBoxIndex = 0
    /// What the body had spent when the last shape ended that is no picture
    /// without a description: it has one, or it is a text box, whose words are
    /// read. As long as the body has spent no more, that shape was right before.
    private var spentAtToldShape: Int64?
    /// The property of a shape being read.
    private var propertyName = ""
    private var propertyValue = ""
    /// The longest property value kept: a description is a sentence or two.
    private static let longestDescription = 16_384

    // MARK: Attachments

    /// Whether the document is the TXT.rtf of an .rtfd package, whose
    /// attachments are read at their places (DR17).
    private let readsAttachments: Bool
    /// The bytes of the name of the attachment being read, and whether a
    /// control word has ended it.
    private var attachmentName: [UInt8] = []
    private var attachmentNameEnded = false
    /// The longest name kept: a file's name is at most 255 bytes, and Cocoa
    /// puts a prefix before the name of a second file alike.
    private static let longestAttachmentName = 1_024

    // MARK: Headers, footers, and comments

    /// Whether they are read (DR15, DR16), as the caller asked.
    private let reading = MarginReading.current
    /// The headers and footers, where they are read.
    private var margins = RTFMargins()
    /// Who wrote the comment to come, and what the first words of the comment
    /// being read follow, until they come.
    private var commentAuthor = ""
    private var commentLead: String?

    // MARK: Notes

    /// Text that is read apart from the body.
    private enum SideText { case note, box, comment }

    /// What was in hand when a footnote, an endnote, a comment, or a shape's
    /// text box began, to take up again when it ends. Such text is built by a
    /// builder of its own, so its paragraphs, tables, and page breaks never
    /// touch the body's.
    private struct BodyInHand {
        var builder: RTFBlockBuilder
        var listMarker: String?
        var lastParagraphProperties: RTFParagraphProperties
        /// What is read while it waits.
        var sideText: SideText
        /// What may be the custom mark of a note the text stands in.
        var holdsNoteMark: Bool
        var heldNoteMark: [HeldText]
        /// The drawing around it, which a picture inside must not replace.
        var shapes: [ShapeDescription]
        var shapeBoxIndex: Int
    }
    /// What was set aside while a note, a comment, or a text box is read, the
    /// innermost last; empty when none is. A text box holds at most one note
    /// (the note of a reference in the box), a note at most one comment, and a
    /// comment nothing of its own, so the depth is three at most and a hostile
    /// file cannot nest builders.
    private var bodiesInHand: [BodyInHand] = []
    /// The blocks of the notes, and of the comments, finished so far, in the
    /// file's order.
    private var noteBlocks: [RTFBlock] = []
    private var commentBlocks: [RTFBlock] = []
    /// The blocks of the text boxes finished since the paragraph that holds
    /// their anchor began: they are written right after it (`writeBoxes`).
    private var pendingBoxBlocks: [RTFBlock] = []
    /// Whether a note, a comment, or a text box is being read (a text box
    /// inside any is read in place).
    private var isReadingSideText: Bool { !bodiesInHand.isEmpty }
    /// Whether a note or a comment is being read (a note inside one is skipped).
    private var isReadingNote: Bool { bodiesInHand.last.map { $0.sideText != .box } ?? false }

    // MARK: Entry point

    /// An interpreter for the document in `bytes`.
    /// - Parameters:
    ///   - includesPages: whether page breaks are placed.
    ///   - limit: the most text the document may make.
    ///   - readsAttachments: whether the document is the text of an .rtfd
    ///     package, whose attachments are read.
    ///   - checkCancellation: asked now and then while reading, and throws
    ///     to stop; by default it throws `ImportCancelled` when the import
    ///     running on this thread was cancelled (`ImportCancellation`).
    package init(
        bytes: [UInt8],
        includesPages: Bool,
        limit: Int64,
        readsAttachments: Bool = false,
        checkCancellation: @escaping () throws -> Void = { try ImportCancellation.throwIfCancelled() }
    ) {
        self.readsAttachments = readsAttachments
        self.checkCancellation = checkCancellation
        tokenizer = RTFTokenizer(bytes: bytes)
        builder = RTFBlockBuilder(includesPages: includesPages, limit: limit)
    }

    /// Reads the whole document.
    /// - Throws: `DocumentReadFailure.unreadable` for groups nested
    ///   past `deepestNesting`, `DocumentTooLargeError` for text past the
    ///   limit, and `ImportCancelled` when the import was cancelled: the
    ///   reader runs on the import's thread, so it asks as it goes.
    package mutating func read() throws -> RTFDocument {
        // A read that begins cancelled reads nothing.
        try checkCancellation()
        var tokensRead = 0
        var last: RTFToken?
        while !isFinished, let token = tokenizer.next() {
            tokensRead += 1
            if tokensRead % Self.tokensBetweenCancellationChecks == 0 { try checkCancellation() }
            try handle(token)
            if !isBlank(token) { last = token }
        }
        flushBytes()
        flushLoneSurrogate()
        // A note or a text box the document ended in the middle of is finished
        // as it stands, the innermost first.
        while isReadingSideText { try finishNote() }
        let kind = paragraphKind(of: lastParagraphProperties)
        if case .heading = kind { hasNamedHeading = true }
        var document = RTFDocument()
        document.blocks = try builder.finish(
            lastParagraph: kind, depth: min(lastParagraphProperties.tableDepth, RTFBlockBuilder.deepestTable)
        )
        // Text boxes anchored in the paragraph the document ended in
        document.blocks.append(contentsOf: pendingBoxBlocks)
        document.notes = noteBlocks + commentBlocks
        document.title = title
        document.author = author
        document.pageBreaks = builder.pageBreaks
        document.breaksOff = !isFinished && !Self.mayEndDocument(last)
        if !hasNamedHeading {
            // No heading is named by a style or an outline level: guess
            // them as textutil's reading does, from size and weight.
            document.blocks = RTFSizeHeadings.apply(to: document.blocks)
        }
        return document
    }

    /// Whether `token` is only blanks, or the byte that ends a DOS file.
    private func isBlank(_ token: RTFToken) -> Bool {
        guard case .text(let range) = token else { return false }
        return tokenizer.bytes[range].allSatisfy { $0 <= 0x20 }
    }

    /// Whether `token` may be the last of a whole document although its groups
    /// are still open: the end of a group, or of a paragraph or what holds it.
    /// Some programs leave out the last brace, or one before it. A file that
    /// broke off ends so only by chance: about 4 in a hundred cuts of the
    /// sample documents do, and up to 16 in a very short one (B505).
    private static func mayEndDocument(_ token: RTFToken?) -> Bool {
        switch token {
        case .groupEnd: true
        case .controlWord(let name, _): ["par", "pard", "sect", "page", "cell", "row"].contains(name)
        default: false
        }
    }

    // MARK: Tokens

    /// Reads one token.
    private mutating func handle(_ token: RTFToken) throws {
        // Nothing before the document's first brace is part of it.
        if !hasStarted {
            guard case .groupStart = token else { return }
            hasStarted = true
        }
        // A group's first token may name its destination.
        let isFirstOfGroup = groupJustStarted
        groupJustStarted = false

        switch token {
        case .hexByte(let byte):
            handleHexByte(byte)
            return
        case .text(let range):
            try handleText(range)
            return
        default:
            // Anything else ends the run of bytes that waits.
            flushBytes()
        }

        switch token {
        case .groupStart:
            flushLoneSurrogate()
            pendingSkip = 0
            try startGroup()
        case .groupEnd:
            flushLoneSurrogate()
            pendingSkip = 0
            try endGroup()
        case .controlSymbol(let symbol):
            if isFirstOfGroup, symbol == "*" {
                // The next word names an ignorable destination.
                groupJustStarted = true
                starred = true
                return
            }
            // A fallback is text or a hex byte: a control symbol means there is none.
            pendingSkip = 0
            try handleSymbol(symbol)
        case .controlWord(let name, let parameter):
            if isFirstOfGroup, let destination = destination(named: name, starred: starred) {
                starred = false
                beginDestination(destination)
                return
            }
            starred = false
            // A fallback is text or a hex byte: any other word (but the next
            // \u) means the writer left none, and the next text is not skipped.
            if name != "u" { pendingSkip = 0 }
            try handleWord(name, parameter)
        case .hexByte, .text:
            break
        }
        if isFirstOfGroup { starred = false }
    }

    // MARK: Groups

    /// A group begins: the state is saved, and a group in the style sheet
    /// begins a style.
    private mutating func startGroup() throws {
        guard stack.count < Self.deepestNesting else {
            throw DocumentReadFailure.unreadable(.rtf)
        }
        stack.append(state)
        groupJustStarted = true
        starred = false
        switch state.destination {
        case .styleSheet:
            // Each group of the style sheet is one style.
            state.destination = .styleEntry
            groupJustStarted = false
            styleNumber = 0
            styleIsParagraphStyle = true
            styleName = ""
            styleOutlineLevel = nil
            styleBasedOn = nil
            stylePageBreakBefore = false
        case .styleEntry:
            // A group inside a style (such as `\*\keycode`) is not read.
            state.destination = .skipped
            groupJustStarted = false
        case .skipped, .attachment, .shape:
            // A group inside a skipped one is skipped too, unless its first
            // word is a shape's text box (`destination(named:starred:)`).
            break
        default:
            break
        }
    }

    /// A group ends: whatever it was reading is finished, and the state
    /// before it is restored. The document's outermost group ending ends
    /// the document.
    /// - Throws: `DocumentTooLargeError`, when a note that ends takes the
    ///   text past the limit.
    private mutating func endGroup() throws {
        guard var parent = stack.popLast() else {
            isFinished = true
            return
        }
        if state.destination != parent.destination {
            // The instruction and result are siblings. Carry the address
            // only on their enclosing field, never into the following text.
            if state.destination == .fieldInstruction {
                if parent.link == nil, let fieldInstruction { parent.link = DocumentLink.address(inField: fieldInstruction) }
                fieldInstruction = nil
            }
            try finishDestination(state.destination, parent: parent.destination)
        }
        state = parent
        if stack.isEmpty { isFinished = true }
    }

    /// The destination `name` starts at the beginning of a group, or nil
    /// when the word is not a destination there. After `\*`, a word that is
    /// not known starts a skipped destination.
    private mutating func destination(named name: String, starred: Bool) -> RTFDestination? {
        if state.destination.isMargin { return marginDestination(named: name, starred: starred) }
        if state.destination == .fieldInstruction {
            // Keep the words of formatting groups, but never let another
            // destination (especially a nested field result) reach the body.
            return starred || RTFDestination.named(name) != nil ? .skipped : nil
        }
        // The words in a shape's text box (`\shptxt`, and `\dptxbxtext` of an
        // old drawing object) are text of the document, set in a frame: they
        // are read, right after the paragraph that holds the shape's anchor (in
        // place when the shape is in a note or another box). A shape in a
        // header or a footer is skipped, or read, with its text box.
        if state.destination == .shape, name == "shptxt" || name == "dptxbxtext" {
            if margins.isReading { return .margin }
            if !shapes.isEmpty { shapes[shapes.count - 1].holdsWords = true }
            return isReadingSideText ? .body : .box
        }
        // A drawing's copy for older readers says the same again.
        if state.destination == .shape, name == "shprslt" { return .skipped }
        // Each shape of a drawing begins with its own instructions, and its
        // properties, as a picture's, are a name and a value.
        if state.destination == .shape, name == "shpinst" { shapes.append(ShapeDescription()) }
        if state.destination == .shape || state.destination == .picture {
            if name == "sn" { return .propertyName }
            if name == "sv" { return .propertyValue }
        }
        // A Word wrapper and a floating shape both start before their
        // data. Remember the same \pict cursor the tokenizer indexes.
        if name == "pict", PictureMarkdown.includeNames, !shapes.isEmpty,
           state.destination == .picture ||
           (state.destination == .propertyValue && propertyName.trimmingCharacters(in: .whitespaces) == "pib") {
            shapes[shapes.count - 1].file = tokenizer.pictureKey
        }
        // A picture given as a property's value (a shape's own image) is data.
        if state.destination == .propertyValue, name == "pict" { return .skipped }
        if state.destination.isUnread { return nil }
        // A note is read where the body or a text box is read: not inside the
        // title, a list marker, or another note, and only when a person who
        // reads sees its reference: a note referred to in hidden or deleted
        // text is not read. (A reference in a text box is seen, so its note
        // is read, as a DOCX reader reads it.)
        if name == "footnote" {
            let inReadText = state.destination == .body || state.destination == .box
            return inReadText && !isReadingNote && !state.isUnreadRun ? .note : .skipped
        }
        if reading.readsComments, let comment = commentDestination(named: name) { return comment }
        if reading.readsHeadersAndFooters, state.destination == .body, !isReadingSideText,
           let place = RTFMargins.Place(destination: name) {
            margins.begin(at: place)
            return .margin
        }
        if state.destination == .info {
            // Only the title and the author are read of the info group.
            switch name {
            case "title": return .title
            case "author": return .author
            // A Unicode-bearing field is `{\upr{ANSI}{\*\ud{Unicode}}}`: the
            // `\upr` group is transparent, so its ANSI branch is read, as
            // textutil reads it, and the `\*\ud` branch, an unknown starred
            // destination, is skipped.
            case "upr": return nil
            default: return .skipped
            }
        }
        // A field's words are the document's, wherever they stand in it, but not its instruction.
        switch name {
        case "field": state.isInField = true
        case "fldrslt": (state.isInField, state.isInFieldResult) = (false, true)
        case "fldinst" where state.isInField: return .fieldInstruction
        default: break
        }
        // The look of a nested row, which holds the word that ends the row.
        if name == "nesttableprops" { return nil }
        if let known = RTFDestination.named(name) { return known }
        return starred ? .skipped : nil
    }

    /// The destination `name` starts in a header or footer that is read: a
    /// field, its code, or what it shows, or a drawing, for its text box.
    /// Nothing else there is read but its own words.
    private mutating func marginDestination(named name: String, starred: Bool) -> RTFDestination? {
        switch name {
        case "field" where state.destination != .marginField:
            margins.beginField()
            return .marginField
        case "fldinst" where state.destination == .marginField:
            return .marginFieldCode
        case "fldrslt" where state.destination == .marginField:
            margins.showField()
            return .margin
        default:
            guard let known = RTFDestination.named(name) else { return starred || name == "footnote" ? .skipped : nil }
            return known == .shape && state.destination == .margin ? .shape : .skipped
        }
    }

    /// The destination `name` starts when comments are read and it is one, or
    /// the name of its author; nil otherwise. One whose reference is not read
    /// is not read either, as a note is not. The reference itself is hidden,
    /// as Word 6 and 95 wrote every one, so whether a reader sees it is asked
    /// of the group around its own.
    private mutating func commentDestination(named name: String) -> RTFDestination? {
        guard state.destination.isBody, bodiesInHand.last?.sideText != .comment else { return nil }
        switch name {
        case "atnauthor":
            return .commentAuthor
        case "annotation":
            let isSeen = !state.isDeleted && stack.dropLast().last?.isHidden != true
            commentLead = isSeen ? MarginWording.comment(by: commentAuthor) : nil
            commentAuthor = ""
            return isSeen ? .comment : .skipped
        default:
            return nil
        }
    }

    /// The drawing or picture that began inside `parent` ends: what its
    /// shapes are read as is written. A picture in the line is read where it
    /// stands; a floating shape is read right after the paragraph that holds
    /// its anchor, as a text box is (in a note or a box, where it stands).
    private mutating func writeDescriptions(floating: Bool) throws {
        var words = PictureMarkdown.unrepeated(shapes.map(\.words))
        let isRule = shapes.contains(where: \.isRule)
        shapes = []
        guard !state.isUnreadRun else { return }
        if isRule { builder.noteLine() }
        // A drawing in the line is stored twice (a SHAPE field): as a shape
        // and, right after, as a picture of it, which has no need to say that
        // it has no description.
        if floating {
            spentAtToldShape = words.contains(where: PictureMarkdown.isUnsaid(_:)) ? nil : builder.spentBytes
        } else if state.isInFieldResult, spentAtToldShape == builder.spentBytes {
            words.removeAll(where: PictureMarkdown.isUnsaid(_:))
        }
        guard !words.isEmpty else { return }
        if floating && !isReadingSideText {
            pendingBoxBlocks.insert(contentsOf: words.map(Self.floatingBlock), at: min(shapeBoxIndex, pendingBoxBlocks.count))
        } else {
            lastParagraphProperties = state.paragraph
            // What both say of the drawing is read once, in the line.
            while let last = pendingBoxBlocks.last,
                  words.contains(where: { last == Self.floatingBlock($0) || (PictureMarkdown.isUnsaid($0) && Self.isUnsaid(last)) }) {
                pendingBoxBlocks.removeLast()
            }
            try beginWords()
            for words in words { try builder.appendPicture(words, link: state.link) }
        }
    }

    /// The paragraph of a floating shape read as `words`.
    private static func floatingBlock(_ words: String) -> RTFBlock {
        .paragraph(RTFParagraph(inlines: [.picture(words)]))
    }

    /// Whether `block` is the paragraph of a floating picture without a
    /// description.
    private static func isUnsaid(_ block: RTFBlock) -> Bool {
        guard case .paragraph(let paragraph) = block, paragraph.inlines.count == 1,
              case .picture(let words, _) = paragraph.inlines[0] else { return false }
        return PictureMarkdown.isUnsaid(words)
    }

    /// The group just begun is a destination of this kind.
    private mutating func beginDestination(_ destination: RTFDestination) {
        // A drawing or picture that stands in the text begins a new list of shapes.
        if (destination == .shape || destination == .picture), stack.last?.destination.isBody == true {
            var shape = ShapeDescription(isPicture: destination == .picture)
            // The inner group of a wrapped picture supplies the final key.
            if shape.isPicture, PictureMarkdown.includeNames { shape.file = tokenizer.pictureKey }
            shapes = [shape]
            shapeBoxIndex = pendingBoxBlocks.count
        }
        state.destination = destination
        switch destination {
        case .fieldInstruction:
            fieldInstruction = ""
        case .title, .author:
            infoText = ""
        case .propertyName:
            propertyName = ""
        case .propertyValue:
            propertyValue = ""
        case .listText:
            markerText = ""
        case .attachment:
            attachmentName = []
            attachmentNameEnded = false
        case .commentAuthor:
            commentAuthor = ""
        case .note:
            begin(.note)
        case .box:
            begin(.box)
        case .comment:
            begin(.comment)
        case .margin where stack.last?.destination == .shape:
            margins.beginPart()
        default:
            break
        }
    }

    /// A footnote, an endnote, a comment, or a shape's text box begins: the body is set
    /// aside, and the text is built apart, with no page breaks and all of what is left of the text
    /// budget. The note is its own context: it begins with no paragraph
    /// properties of the paragraph around its reference mark (no table, no
    /// list), and with that run's emphasis undone. (Its reference is read, or
    /// the note would not have begun, so the text of the note is read, though
    /// a comment's reference may be hidden.) Text
    /// before the note's first `\pard` may be the note's own custom mark, so it
    /// is held until that is known (`holdsNoteMark`).
    private mutating func begin(_ sideText: SideText) {
        bodiesInHand.append(BodyInHand(
            builder: builder, listMarker: listMarker, lastParagraphProperties: lastParagraphProperties, sideText: sideText,
            holdsNoteMark: holdsNoteMark, heldNoteMark: heldNoteMark, shapes: shapes, shapeBoxIndex: shapeBoxIndex
        ))
        builder = RTFBlockBuilder(includesPages: false, limit: builder.limit, budget: builder.remainingBudget)
        listMarker = nil
        spentAtToldShape = nil
        state.paragraph = RTFParagraphProperties()
        state.link = nil
        state.isBold = false
        state.isItalic = false
        if sideText == .comment { state.isHidden = false }
        // (A text box has no mark, nor a comment one of its own.)
        holdsNoteMark = sideText == .note
        heldNoteMark = []
    }

    // MARK: A note's custom mark

    /// The longest text before a note's first `\pard` that is taken for the
    /// note's own mark (a custom mark is a few characters: "*", "$", "(1)").
    /// Longer text is words, and is read.
    private static let longestNoteMark = 10

    /// Whether text read now may be a note's custom mark: no `\pard`, `\par`,
    /// or other structure has come in the note yet.
    private var holdsNoteMark = false

    /// The text held while `holdsNoteMark`, in the emphasis it was set in.
    private typealias HeldText = (text: String, bold: Bool, italic: Bool, size: Int, link: String?)
    private var heldNoteMark: [HeldText] = []

    /// Ends the wait for a custom mark. Text held before a `\pard` that is no
    /// longer than a mark is the mark, and is not read; any other text is
    /// written as the words it is. A note with no `\pard` at all keeps its text.
    /// - Parameter isParagraphStart: whether `\pard` is what ended the wait.
    private mutating func endNoteMarkWait(isParagraphStart: Bool) throws {
        guard holdsNoteMark else { return }
        holdsNoteMark = false
        let held = heldNoteMark
        heldNoteMark = []
        let length = held.reduce(0) { $0 + $1.text.count }
        if isParagraphStart && length <= Self.longestNoteMark { return }
        for piece in held {
            lastParagraphProperties = state.paragraph
            try builder.appendText(piece.text, bold: piece.bold, italic: piece.italic, size: piece.size, link: piece.link)
        }
    }

    /// Called before words of the document are written: a section's first
    /// words follow its headers and footers, and a comment's who wrote it.
    private mutating func beginWords() throws {
        if reading.readsHeadersAndFooters, !isReadingSideText, let texts = margins.changed() { builder.beginSection(margins: texts) }
        if let lead = commentLead {
            commentLead = nil
            try builder.appendText(lead + " ", bold: false, italic: false, size: state.fontSize)
        }
    }

    /// The note, comment, or text box being read ends (or the document does): its
    /// blocks join the notes or the comments, or wait for the end of the paragraph that holds the box's
    /// anchor; what it spent is charged to the body's budget, and the body is
    /// taken up again. Does nothing when none is being read.
    /// - Throws: `DocumentTooLargeError`.
    private mutating func finishNote() throws {
        guard let saved = bodiesInHand.popLast() else { return }
        try endNoteMarkWait(isParagraphStart: false)
        commentLead = nil
        // Whatever the note leaves open is closed as paragraphs of body text.
        let blocks = try builder.finish(lastParagraph: .body, depth: 0)
        let spent = builder.spentBytes
        builder = saved.builder
        listMarker = saved.listMarker
        lastParagraphProperties = saved.lastParagraphProperties
        holdsNoteMark = saved.holdsNoteMark
        heldNoteMark = saved.heldNoteMark
        shapes = saved.shapes
        shapeBoxIndex = saved.shapeBoxIndex
        try builder.spend(spent)
        switch saved.sideText {
        case .box: pendingBoxBlocks.append(contentsOf: blocks)
        case .note: noteBlocks.append(contentsOf: blocks)
        case .comment: commentBlocks.append(contentsOf: blocks)
        }
    }

    /// Writes the text boxes anchored in the paragraph or cell that has just
    /// ended, right after it, in its cell when it is in one.
    /// - Parameters:
    ///   - depth: how deep in tables that paragraph or cell is.
    ///   - afterCell: whether a `\cell` ended it, so the cell is the last one
    ///     of the row.
    private mutating func writeBoxes(depth: Int, afterCell: Bool = false) throws {
        guard !isReadingSideText, !pendingBoxBlocks.isEmpty else { return }
        try builder.appendBoxBlocks(pendingBoxBlocks, depth: depth, afterCell: afterCell)
        pendingBoxBlocks = []
    }

    /// The group that began `destination` (inside `parent`) ends.
    private mutating func finishDestination(_ destination: RTFDestination, parent: RTFDestination) throws {
        switch destination {
        case .title:
            title = infoText.trimmingCharacters(in: .whitespacesAndNewlines)
        case .author:
            author = infoText.trimmingCharacters(in: .whitespacesAndNewlines)
        case .listText:
            listMarker = markerText
        case .note, .box, .comment:
            try finishNote()
        case .margin:
            // Its text box, what a field in it shows, or the whole of it.
            if parent == .shape { margins.endPart() } else if parent == .body { margins.end() }
        case .marginField:
            margins.endField()
        case .listTable:
            listTable.finish()
        case .styleEntry:
            finishStyle()
        case .shape, .picture:
            if parent.isBody { try writeDescriptions(floating: destination == .shape) }
        case .propertyValue:
            readShapeProperty()
        case .attachment:
            // The one character after an attachment stands for it.
            pendingSkip = 1
            if readsAttachments, parent.isBody { try writeAttachment() }
        default:
            break
        }
    }

    /// The attachment just named is read where it stands (DR17): a picture as
    /// a picture without a description, which is all Cocoa's writer keeps of
    /// one, and any other file as a line that names it. Nothing of the
    /// package is opened, so a name can lead nowhere. Hidden and deleted text
    /// holds no attachment.
    private mutating func writeAttachment() throws {
        let bytes = attachmentName
        attachmentName = []
        guard !state.isUnreadRun else { return }
        // Cocoa writes a name as UTF-8 whatever the document's code page.
        let written = String(bytes: bytes, encoding: .utf8) ?? RTFEncodings.decode(bytes, codePage: documentCodePage)
        // Its last part alone, so that nothing read can name a file outside the package.
        let file = Self.readable(written.split(separator: "/").last.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.shownName(ofAttachment: file)
        guard !name.isEmpty else { return }
        lastParagraphProperties = state.paragraph
        try beginWords()
        if PictureMarkdown.isPictureFileExtension((name as NSString).pathExtension) {
            // The picture is known by the file's whole name, which tells it
            // from another of the same shown name, so that three of those are
            // not taken for one ornament shown three times.
            try builder.appendPicture(PictureMarkdown.words(description: nil, picture: file), link: state.link)
        } else {
            // Spaces keep the line apart from the words around it.
            try builder.appendText(
                " " + RTFAttachmentWording.named(name) + " ", bold: false, italic: false, size: state.fontSize
            )
        }
    }

    /// The name a listener hears for the attached file `file`: without the
    /// prefix Cocoa writes before the name of a second file alike
    /// ("1__#$!@%!#__Pasted Graphic.png").
    private static func shownName(ofAttachment file: String) -> String {
        file.replacingOccurrences(of: #"^\d*__#\$!@%!#__"#, with: "", options: .regularExpression)
    }

    /// The property just read, of the latest shape: its description, or that
    /// it is hidden, a picture, or a line across the page.
    private mutating func readShapeProperty() {
        guard !shapes.isEmpty else { return }
        let isOn = propertyValue.trimmingCharacters(in: .whitespaces) == "1"
        switch propertyName.trimmingCharacters(in: .whitespaces) {
        case "wzDescription": shapes[shapes.count - 1].description = propertyValue
        case "fHidden": shapes[shapes.count - 1].isHidden = isOn
        case "fHorizRule": shapes[shapes.count - 1].isRule = isOn
        // A shape with a picture of its own is that picture.
        case "pib": shapes[shapes.count - 1].isPicture = true
        default: break
        }
    }

    /// Records the style definition that was just read.
    private mutating func finishStyle() {
        guard styleIsParagraphStyle else { return }
        // The name ends at the first semicolon.
        let name = styleName.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        styleSheet.add(
            number: styleNumber,
            name: name,
            outlineLevel: styleOutlineLevel,
            basedOn: styleBasedOn,
            pageBreakBefore: stylePageBreakBefore
        )
    }

    // MARK: Text

    /// A run of text bytes. ASCII goes straight to the output; other bytes
    /// wait to be decoded together in the code page that applies.
    private mutating func handleText(_ range: Range<Int>) throws {
        if state.destination == .attachment {
            addToAttachmentName(tokenizer.bytes[range])
            return
        }
        guard !isIgnoringText else {
            flushBytes()
            return
        }
        var index = range.lowerBound
        // The fallback of a `\uN` is skipped.
        if pendingSkip > 0 {
            let skipped = min(pendingSkip, range.count)
            index += skipped
            pendingSkip -= skipped
        }
        // In a code page with two-byte characters, the second byte of a pair
        // can be an ASCII byte: while bytes wait, ASCII bytes wait with them,
        // and the whole run is decoded as a unit. (Single-byte pages end the
        // run at an ASCII byte, as each of their bytes is a character.)
        let keepsAsciiInRun = RTFEncodings.isMultibyte(codePage: currentCodePage)
        var ascii = String.UnicodeScalarView()
        for position in index..<range.upperBound {
            let byte = tokenizer.bytes[position]
            if byte < 0x80 {
                if !byteRun.isEmpty && keepsAsciiInRun {
                    byteRun.append(byte)
                    continue
                }
                if !byteRun.isEmpty {
                    try emit(String(ascii))
                    ascii = String.UnicodeScalarView()
                    flushBytes()
                }
                ascii.append(Unicode.Scalar(byte))
            } else {
                if !ascii.isEmpty {
                    try emit(String(ascii))
                    ascii = String.UnicodeScalarView()
                }
                flushLoneSurrogate()
                byteRun.append(byte)
            }
        }
        if !ascii.isEmpty {
            flushLoneSurrogate()
            try emit(String(ascii))
        }
        flushBytes()
    }

    /// `\'hh`: a byte that waits for the bytes around it.
    private mutating func handleHexByte(_ byte: UInt8?) {
        guard let byte else { return }
        if state.destination == .attachment {
            addToAttachmentName(CollectionOfOne(byte))
            return
        }
        guard !isIgnoringText else { return }
        if pendingSkip > 0 {
            pendingSkip -= 1
            return
        }
        flushLoneSurrogate()
        byteRun.append(byte)
    }

    /// Adds `bytes` to the name of the attachment being read, unless a
    /// control word has ended it.
    private mutating func addToAttachmentName(_ bytes: some Collection<UInt8>) {
        guard !attachmentNameEnded, attachmentName.count < Self.longestAttachmentName else { return }
        attachmentName.append(contentsOf: bytes.prefix(Self.longestAttachmentName - attachmentName.count))
    }

    /// Whether the text of this group is read by nothing.
    private var isIgnoringText: Bool {
        switch state.destination {
        case .skipped, .attachment, .shape, .picture, .fontTable, .styleSheet, .listTable, .info, .marginField: return true
        case .fieldInstruction: return fieldInstruction == nil
        default: return false
        }
    }

    /// Decodes the bytes that wait, in the code page of the font in force,
    /// and writes the result as text.
    private mutating func flushBytes() {
        guard !byteRun.isEmpty else { return }
        let text = RTFEncodings.decode(byteRun, codePage: currentCodePage)
        byteRun.removeAll(keepingCapacity: true)
        // The text cannot be too large to write by itself; the budget is
        // enforced by the next text, so a failure here is not lost.
        _ = try? emit(text)
    }

    /// The code page that applies to the bytes now: the font's, when its
    /// character set names one, and otherwise the document's.
    private var currentCodePage: Int {
        fontCodePages[state.font ?? defaultFont] ?? documentCodePage
    }

    /// Writes `text` where this group's text goes.
    private mutating func emit(_ text: String) throws {
        guard !text.isEmpty else { return }
        switch state.destination {
        case .body, .note, .box, .comment:
            guard !state.isUnreadRun else {
                // The words are not read, and a page that a `\pagebb` of their
                // paragraph began is not begun if they were all it held
                builder.noteUnreadWords(text)
                return
            }
            let words = RTFInterpreter.readable(text)
            if holdsNoteMark {
                heldNoteMark.append((words, state.isBold, state.isItalic, state.fontSize, state.link))
                return
            }
            lastParagraphProperties = state.paragraph
            if words.contains(where: { !$0.isWhitespace }) { try beginWords() }
            try builder.appendText(words, bold: state.isBold, italic: state.isItalic, size: state.fontSize, link: state.link)
        case .fieldInstruction:
            if let size = fieldInstruction?.utf8.count, text.utf8.count <= DocumentLink.longestAddress - size {
                fieldInstruction?.append(text)
            } else {
                fieldInstruction = nil
            }
        case .margin:
            if !state.isUnreadRun { margins.add(RTFInterpreter.readable(text)) }
        case .marginFieldCode:
            margins.addFieldCode(text)
        case .commentAuthor:
            if commentAuthor.count < Self.longestName { commentAuthor += text }
        case .listText:
            if markerText.count < Self.longestName { markerText += text }
        case .attachment:
            // The braces and backslashes of a name, written as symbols.
            addToAttachmentName(text.utf8)
        case .title, .author:
            if infoText.count < Self.longestName { infoText += text }
        case .styleEntry:
            if styleName.count < Self.longestName { styleName += text }
        case .propertyName:
            if propertyName.count < Self.longestName { propertyName += text }
        case .propertyValue:
            if propertyValue.utf8.count < Self.longestDescription { propertyValue += text }
        default:
            break
        }
    }

    /// `text` with the characters a reading should not hold made safe: each
    /// control character is a space (a tab, a form feed), so the words
    /// around it stay apart, and NUL, DEL, and the character that stands for
    /// a picture (U+FFFC) are nothing.
    private static func readable(_ text: String) -> String {
        let objectReplacement: UInt32 = 0xFFFC
        guard text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0.value == objectReplacement }) else {
            return text
        }
        var cleaned = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            // NUL, DEL, and the character that stands for a picture are not words.
            if scalar.value == 0 || scalar.value == 0x7F || scalar.value == objectReplacement {
                continue
            } else if scalar.value < 0x20 {
                cleaned.append(" ")
            } else {
                cleaned.append(scalar)
            }
        }
        return String(cleaned)
    }

    // MARK: Unicode

    /// `\uN` (a signed 16-bit number, with 65536 added when negative): a
    /// character, whose fallback the next `\ucN` characters are. Two in a
    /// row make a surrogate pair. A number out of range is the replacement
    /// character.
    private mutating func handleUnicode(_ parameter: Int?) throws {
        pendingSkip = state.unicodeSkip
        guard let parameter else { return }
        let value = parameter < 0 ? parameter + 65_536 : parameter
        guard (0...0xFFFF).contains(value) else {
            flushLoneSurrogate()
            try emit("\u{FFFD}")
            return
        }
        let unit = UInt16(value)
        switch unit {
        case 0xD800...0xDBFF:
            flushLoneSurrogate()
            pendingHighSurrogate = unit
        case 0xDC00...0xDFFF:
            if let high = pendingHighSurrogate {
                pendingHighSurrogate = nil
                let combined = 0x10000 + (UInt32(high) - 0xD800) * 0x400 + (UInt32(unit) - 0xDC00)
                try emit(Unicode.Scalar(combined).map { String($0) } ?? "\u{FFFD}")
            } else {
                try emit("\u{FFFD}")
            }
        case 0:
            flushLoneSurrogate()
        default:
            flushLoneSurrogate()
            try emit(Unicode.Scalar(unit).map { String($0) } ?? "\u{FFFD}")
        }
    }

    /// A high surrogate that no low one followed is the replacement
    /// character.
    private mutating func flushLoneSurrogate() {
        guard pendingHighSurrogate != nil else { return }
        pendingHighSurrogate = nil
        _ = try? emit("\u{FFFD}")
    }

    // MARK: Control symbols

    /// A control symbol: the characters it stands for.
    private mutating func handleSymbol(_ symbol: Character) throws {
        switch symbol {
        case "~": try emit(" ")        // a non-breaking space, read as a space
        case "_": try emit("-")        // a non-breaking hyphen
        case "\\", "{", "}": try emit(String(symbol))
        default: break                 // `\-`, `\|`, `\:`, `\*` and the rest read nothing
        }
    }

    // MARK: Control words

    /// The characters the control words for typographic characters stand for.
    private static let characters: [String: String] = [
        "emdash": "\u{2014}", "endash": "\u{2013}", "emspace": " ", "enspace": " ",
        "qmspace": " ", "bullet": "\u{2022}", "lquote": "\u{2018}", "rquote": "\u{2019}",
        "ldblquote": "\u{201C}", "rdblquote": "\u{201D}", "zwj": "\u{200D}", "zwnj": "\u{200C}",
        "tab": " "
    ]

    /// A control word, by where it stands.
    private mutating func handleWord(_ name: String, _ parameter: Int?) throws {
        switch state.destination {
        case .picture:
            // Keep ordinary imports unchanged. A tag need not be unique.
            if name == "bliptag", !PictureMarkdown.includeNames, let parameter, !shapes.isEmpty {
                shapes[shapes.count - 1].file = String(parameter)
            }
        case .attachment:
            // The first control word after the name ends it.
            attachmentNameEnded = true
        case .skipped, .shape, .styleSheet, .info:
            return
        case .fontTable:
            readFontWord(name, parameter)
        case .styleEntry:
            readStyleWord(name, parameter)
        case .listTable:
            listTable.read(name, parameter)
        case .margin where Self.isMarginBreak(name):
            margins.addBreak()
        case .margin where name == "chpgn":
            if !state.isUnreadRun { margins.addPageNumber() }
        case .body, .note, .box, .comment, .commentAuthor, .listText, .title, .author, .propertyName, .propertyValue,
             .margin, .marginField, .marginFieldCode, .fieldInstruction:
            if name == "tab", state.destination.isBody, !state.isUnreadRun,
               let bullet = builder.takeBulletMark(from: OwnDocumentReaders.bulletCharacters) {
                // A bullet and a tab begin a list item, as writers without
                // lists write one (and as textutil's reading finds them).
                listMarker = bullet
            } else if let text = Self.characters[name] {
                try emit(text)
            } else if name == "u" {
                try handleUnicode(parameter)
            } else if name == "uc" {
                // How many characters follow each \u applies wherever text is
                // read: a title or a list marker can hold \u too.
                state.unicodeSkip = max(parameter ?? 1, 0)
            } else if state.destination.isBody {
                try readBodyWord(name, parameter)
            } else if state.destination.isMargin || state.destination == .fieldInstruction, let word = BodyWord.byName[name] {
                formatCharacters(word, parameter)
            }
        }
    }

    /// Whether the word `name` parts what stands before it in a header or
    /// footer from what follows: the end of a line or a cell, or a tab, which
    /// sets words in the middle or at the right of the line.
    private static func isMarginBreak(_ name: String) -> Bool {
        switch name {
        case "par", "line", "lbr", "cell", "nestcell", "tab": return true
        // The tabs of Word 2007, set by the margin or the indent
        default: return name.hasPrefix("pmartab") || name.hasPrefix("pindtab")
        }
    }

    /// Words of the font table: a font's number and its character set.
    private mutating func readFontWord(_ name: String, _ parameter: Int?) {
        guard let parameter else { return }
        switch name {
        case "f":
            fontBeingRead = parameter
        case "fcharset":
            if let font = fontBeingRead, let codePage = RTFEncodings.codePage(forCharset: parameter),
               fontCodePages.count < Self.mostFonts {
                fontCodePages[font] = codePage
            }
        case "cpg":
            if let font = fontBeingRead, fontCodePages.count < Self.mostFonts {
                fontCodePages[font] = parameter
            }
        default:
            break
        }
    }

    /// Words of a style definition.
    private mutating func readStyleWord(_ name: String, _ parameter: Int?) {
        switch name {
        case "s":
            styleNumber = parameter ?? 0
        case "cs", "ts", "ds":
            // A character, table, or section style.
            styleIsParagraphStyle = false
        case "outlinelevel":
            styleOutlineLevel = parameter
        case "sbasedon":
            styleBasedOn = parameter
        case "pagebb":
            stylePageBreakBefore = true
        default:
            break
        }
    }

    /// The control words the body reads, found by name in one lookup: a
    /// document can hold millions of them, and a chain of string comparisons
    /// for each would be slow.
    private enum BodyWord: String, CaseIterable {
        case ansi, mac, pc, pca, ansicpg, deff
        case plain, b, i, v, deleted, mvf, f, fs, uc
        case line, lbr, par, pard, s, outlinelevel, ls, ilvl, intbl, itap
        case cell, row, nestcell, nestrow, trowd, trhdr, cellx
        case brdrt, brdrb, brdrnil, brdrnone
        case page, pagebb, sect, sectd, sbkpage, sbkeven, sbkodd, sbknone, sbkcol
        case facingp, titlepg

        /// Every body word, by its name.
        static let byName: [String: BodyWord] = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })
    }

    /// The formatting of characters: whatever else `word` is, it changes none.
    private mutating func formatCharacters(_ word: BodyWord, _ parameter: Int?) {
        switch word {
        case .plain: state.resetCharacterFormatting()
        case .b: state.isBold = parameter != 0
        case .i: state.isItalic = parameter != 0
        case .v: state.isHidden = parameter != 0
        // Deleted text, and text moved away (`\mvf`: it is read where it was
        // moved to)
        case .deleted, .mvf: state.isDeleted = parameter != 0
        case .f: state.font = parameter
        case .fs: state.fontSize = max(parameter ?? RTFGroupState.defaultFontSize, 1)
        case .uc: state.unicodeSkip = max(parameter ?? 1, 0)
        default: break
        }
    }

    /// Words of the body: formatting, paragraphs, tables, and pages.
    private mutating func readBodyWord(_ name: String, _ parameter: Int?) throws {
        guard let word = BodyWord.byName[name] else { return }
        switch word {
        // Code pages
        case .ansi, .mac, .pc, .pca:
            if !hasExplicitCodePage, let codePage = RTFEncodings.codePage(forDocumentWord: name) {
                documentCodePage = codePage
            }
        case .ansicpg:
            if let parameter {
                documentCodePage = parameter
                hasExplicitCodePage = true
            }
        case .deff:
            defaultFont = parameter ?? 0

        case .plain, .b, .i, .v, .deleted, .mvf, .f, .fs, .uc: formatCharacters(word, parameter)

        // Line and paragraph structure
        case .line, .lbr:
            if !state.isUnreadRun {
                try endNoteMarkWait(isParagraphStart: false)
                builder.appendLineBreak()
            }
        case .par:
            try endNoteMarkWait(isParagraphStart: false)
            try endParagraph()
        case .pard:
            try endNoteMarkWait(isParagraphStart: true)
            state.paragraph = RTFParagraphProperties()
        case .s: setStyle(parameter)
        case .outlinelevel: state.paragraph.outlineLevel = parameter
        case .ls: state.paragraph.listOverride = parameter
        case .ilvl: state.paragraph.listLevel = min(max(parameter ?? 0, 0), 8)
        case .intbl: state.paragraph.tableDepth = max(state.paragraph.tableDepth, 1)
        case .itap: state.paragraph.tableDepth = max(parameter ?? 1, 0)

        // The paragraph's border, whose sides may also be named to say that they have none
        case .brdrt, .brdrb: state.paragraph.hasLine = true
        case .brdrnil, .brdrnone: state.paragraph.hasLine = false

        // Tables. The words for a nested table's end say only that it is
        // nested; the paragraph says how deep.
        case .cell, .nestcell:
            try endNoteMarkWait(isParagraphStart: false)
            try endCell(depth: word == .cell ? 1 : max(state.paragraph.tableDepth, 2))
        case .trowd, .trhdr, .cellx:
            let depth = max(state.paragraph.tableDepth, 1)
            if word == .trowd { headerDepths.remove(depth) }
            if word == .trhdr { headerDepths.insert(depth) }
            // Nothing depends on how wide the cells of a table in a cell are
            guard depth == 1 else { break }
            if word == .trowd {
                cellEdges = []
            } else if word == .cellx, cellEdges.count <= Int(UInt16.max) { // No Markdown table has more columns
                cellEdges.append(parameter ?? 0)
            }
        case .row, .nestrow:
            try endNoteMarkWait(isParagraphStart: false)
            try endRow(depth: word == .row ? 1 : max(state.paragraph.tableDepth, 2))

        // Pages and sections
        case .page:
            // A page break inside hidden or deleted text begins no page.
            if !state.isUnreadRun { builder.addPageBreak() }
            try emit(" ")
        case .pagebb: builder.addParagraphPageBreak()
        case .sect:
            try endParagraph()
            // A section break in text nobody reads begins no page
            if !state.isUnreadRun { builder.beginSectionBreak() }
        case .sectd:
            builder.setSectionStartsPage(true)
            margins.hasTitlePage = false
        case .sbkpage, .sbkeven, .sbkodd: builder.setSectionStartsPage(true)
        case .sbknone, .sbkcol: builder.setSectionStartsPage(false)
        case .facingp: margins.hasLeftPages = true
        case .titlepg: margins.hasTitlePage = true
        }
    }

    // MARK: Paragraphs

    /// `\sN`: the paragraph's style, which may begin a page.
    private mutating func setStyle(_ parameter: Int?) {
        state.paragraph.style = parameter
        if let parameter, styleSheet.beginsPage(ofStyle: parameter) {
            builder.addParagraphPageBreak()
        }
    }

    /// What the paragraph with these properties, which ends, is: a heading by
    /// its outline level, or else its style; a list item when it has a list
    /// marker or a list; and otherwise body text. A paragraph in a list is
    /// counted, a heading too, but not one without words, which is dropped.
    private mutating func paragraphKind(of properties: RTFParagraphProperties) -> RTFBlockBuilder.Kind {
        guard builder.currentParagraphHasWords else { return .body }
        let list = properties.listOverride ?? 0
        let counted = list > 0 ? listTable.marker(ls: list, level: properties.listLevel) : nil
        let headingLevel: Int?
        if isReadingNote {
            // A note's own text is never a heading, whatever its style says.
            headingLevel = nil
        } else if let outline = properties.outlineLevel {
            headingLevel = RTFStyleSheet.headingLevel(forOutlineLevel: outline)
        } else if let style = properties.style {
            headingLevel = styleSheet.headingLevel(ofStyle: style)
        } else {
            headingLevel = nil
        }
        if let headingLevel { return .heading(headingLevel) }

        guard listMarker != nil || list > 0 else { return .body }
        // The number the file shows wins over the count of it.
        let shown = listMarker.flatMap(Self.number(inMarker:))
        switch counted {
        case .bullet?:
            return .listItem(level: properties.listLevel, numbered: false)
        case .number(let number)?:
            return .listItem(level: properties.listLevel, numbered: true, number: shown ?? number)
        case nil:
            // The table does not say: a marker with a letter or digit is a
            // number, and any other (a bullet) is not.
            let numbered = listMarker?.unicodeScalars.contains(where: PageBreakMarkup.isCounted) ?? false
            return .listItem(level: properties.listLevel, numbered: numbered, number: shown)
        }
    }

    /// The number of its item that the list marker `marker` shows, the last
    /// one in it ("3.", "1.3)"): nil where that is a letter or a Roman numeral.
    private static func number(inMarker marker: String) -> Int? {
        ListLevelFormat.number(marker.split { !$0.isLetter && !$0.isNumber }.last.map(String.init))
    }

    /// `\par`: the paragraph ends.
    private mutating func endParagraph() throws {
        let properties = state.paragraph
        let kind = paragraphKind(of: properties)
        if case .heading = kind { hasNamedHeading = true }
        let depth = min(properties.tableDepth, RTFBlockBuilder.deepestTable)
        if properties.hasLine { builder.noteLine() }
        try builder.finishParagraph(kind, depth: depth)
        try writeBoxes(depth: depth)
        listMarker = nil
    }

    /// `\cell`, `\nestcell`: the cell of the table `depth` deep ends. In a
    /// table too deep to be one, a paragraph of the cell around it ends.
    private mutating func endCell(depth: Int) throws {
        guard depth <= RTFBlockBuilder.deepestTable else { return try endParagraph() }
        // The cell's last paragraph is a paragraph of the table whatever
        // its properties say.
        try builder.endCell(lastParagraph: paragraphKind(of: state.paragraph), depth: depth)
        try writeBoxes(depth: depth, afterCell: true)
        listMarker = nil
    }

    /// `\row`, `\nestrow`: the row of the table `depth` deep ends.
    private mutating func endRow(depth: Int) throws {
        guard depth <= RTFBlockBuilder.deepestTable else { return }
        try builder.endRow(
            lastParagraph: paragraphKind(of: state.paragraph), depth: depth, edges: depth == 1 ? cellEdges : [],
            isHeader: headerDepths.contains(depth)
        )
        listMarker = nil
    }
}
