import Foundation

// MARK: - What a Document Reads As

/// One block of what a Keynote, Numbers, or Pages document reads as, in
/// reading order.
package enum IWorkBlock: Equatable {
    /// A heading at `level`, 1 to 6: a slide's title, a sheet's or a table's
    /// name, a heading of a Pages document.
    case heading(String, level: Int)
    /// A paragraph; a line feed in it is a line break.
    case paragraph(String)
    /// A row of a table whose columns are named (FR25): the words of its
    /// cells, and what is said before each, empty where nothing is.
    case row(cells: [String], labels: [String])
    /// The beginning of a presentation's slide `number`, whose title is
    /// empty when it has none. What follows is what the slide holds.
    case slide(number: Int, title: String)
    /// What follows, up to the next slide, is the slide's speaker's notes.
    case speakerNotes
    /// A picture, by the words its description is read as.
    case picture(String)

    /// How many bytes (UTF-8) of text the block holds. The names in a row
    /// are held to a limit of their own (`TableExtraction.takesNames`).
    package var textBytes: Int {
        switch self {
        case .row(let cells, _): return cells.reduce(0) { $0 + $1.utf8.count + SheetBookWriter.cellSeparator.utf8.count }
        case .heading(let text, _), .paragraph(let text), .slide(_, let text), .picture(let text): return text.utf8.count
        case .speakerNotes: return 0
        }
    }
}

/// The words the reader adds to a document's own, and how it writes
/// numbers and dates. The app gives its interface's words
/// (`IWorkWording.labels`); the reader itself names no interface text, so
/// that tests give their own. Its functions capture nothing, so one set of
/// labels may be shared between threads.
package struct IWorkLabels: Sendable {
    /// The sentence after the last row read of a Pages or Keynote table
    /// with more rows.
    package var tableContinues: String
    /// The sentence after the last row read of a Numbers table with more
    /// rows, given how many rows were read: a Numbers table is a sheet,
    /// and ends as every spreadsheet reader's cut sheet does.
    package var sheetContinues: @Sendable (Int) -> String
    /// A checkbox cell that is ticked, and one that is not.
    package var trueValue: String
    package var falseValue: String
    /// The language numbers, dates, and durations are written in.
    package var locale: Locale
}

// MARK: - Texts

/// Reads the texts of a document (`TSWP.StorageArchive`) into paragraphs:
/// the part of the reader that needs only the objects, so that a table
/// reads its cells' rich texts with it.
package struct IWorkTexts {
    /// The document's objects.
    package let store: IWorkObjectStore
    /// The limits in force.
    package let limits: IWorkLimits

    /// One paragraph of a text: its words, where it starts (in UTF-16
    /// units, which the attribute tables count in), and the objects
    /// anchored in it.
    package struct Paragraph {
        package var text: String
        package var start: Int
        package var attachments: [UInt64] = []
    }

    /// The pairs of a character index and an object's identifier that the
    /// attribute table in field `number` of `storage` holds
    /// (`TSWP.ObjectAttributeTable`: entries in field 1, each an index in
    /// field 1 and a reference in field 2), in the table's order of
    /// indexes. An entry without a reference has a nil identifier.
    package func attributeEntries(_ number: Int, of storage: IWorkMessage) -> [(index: Int, object: UInt64?)] {
        (storage.message(number)?.messages(1) ?? [])
            .map { entry in (index: Int(clamping: entry.integer(1) ?? 0), object: entry.reference(2)) }
            .sortedStably { $0.index < $1.index }
    }

    /// The paragraphs of the text `storage`.
    ///
    /// - The characters are the strings of field 3, joined.
    /// - A line feed, a paragraph separator, a page break (U+0005), and a
    ///   section or column break end a paragraph; a line separator is a
    ///   line break inside one.
    /// - Each U+FFFC stands for an object the attachment table (field 9)
    ///   names at that index.
    /// - What a tracked change deleted (field 22) is left out, as the other
    ///   document readers leave it out.
    /// - Parameter words: for a header or footer, what an attachment reads as
    ///   where it stands (`IWorkMargins`); nil for one that is not read.
    package func paragraphs(of storage: IWorkMessage, showing words: ((UInt64) -> String?)? = nil) -> [Paragraph] {
        let units = Array(storage.strings(3).joined().utf16.prefix(limits.textUnits))
        guard !units.isEmpty else { return [] }

        var attachments: [Int: UInt64] = [:]
        for entry in attributeEntries(9, of: storage) {
            if let object = entry.object { attachments[entry.index] = object }
        }
        let deletedRanges = self.deletedRanges(of: storage, length: units.count)
        var nextDeletion = 0

        var paragraphs: [Paragraph] = []
        var current: [UInt16] = []
        var currentAttachments: [UInt64] = []
        var start = 0
        /// Ends the paragraph being gathered; the next starts at `next`.
        func endParagraph(next: Int) {
            // Most of a hostile text's paragraphs are empty: nothing to build.
            guard !current.isEmpty || !currentAttachments.isEmpty else {
                start = next
                return
            }
            let text = String(decoding: current, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || !currentAttachments.isEmpty {
                paragraphs.append(Paragraph(text: text, start: start, attachments: currentAttachments))
            }
            current.removeAll(keepingCapacity: true)
            currentAttachments.removeAll()
            start = next
        }

        for (index, unit) in units.enumerated() {
            // Past the deletions that ended before this unit.
            while nextDeletion < deletedRanges.count, deletedRanges[nextDeletion].upperBound <= index {
                nextDeletion += 1
            }
            if nextDeletion < deletedRanges.count, deletedRanges[nextDeletion].contains(index) { continue }
            switch unit {
            case 0x0A, 0x2029, 0x04, 0x05, 0x0C:
                endParagraph(next: index + 1)
            case 0x2028, 0x0B:
                current.append(0x0A)
            case 0xFFFC:
                if let object = attachments[index] {
                    if let words { current += (words(object) ?? "").utf16 } else { currentAttachments.append(object) }
                }
            case 0xFDD2 where words != nil, 0xFDD3 where words != nil:
                // The marks a header's page number stands between
                // (`MarginText`); anywhere else they stay as they are.
                break
            case 0x09:
                current.append(unit)
            case 0x00..<0x20, 0xFEFF:
                // Other control characters are no text.
                break
            default:
                current.append(unit)
            }
        }
        endParagraph(next: units.count)
        return paragraphs
    }

    /// The ranges of the text `storage`, `length` units long, that a tracked
    /// change deleted (field 22), in order. A deletion runs from an entry that
    /// names its change to the next entry.
    func deletedRanges(of storage: IWorkMessage, length: Int) -> [Range<Int>] {
        let deletions = attributeEntries(22, of: storage)
        return deletions.enumerated().compactMap { position, entry in
            let end = position + 1 < deletions.count ? deletions[position + 1].index : length
            return entry.object != nil && entry.index < end ? entry.index..<end : nil
        }
    }

    /// The words of the text `identifier` names, its paragraphs joined by
    /// `separator`, with nothing of what is anchored in it: a slide's
    /// title, a cell's rich text.
    package func plainText(ofStorage identifier: UInt64?, separator: String = " ") -> String {
        guard let storage = store.message(identifier, of: IWorkType.storage) else { return "" }
        return paragraphs(of: storage).map(\.text).filter { !$0.isEmpty }.joined(separator: separator)
    }
}

// MARK: - The Reader

/// Reads the text of a document's objects in reading order: a Pages
/// document's body with its headings, a Keynote presentation slide by
/// slide, and a Numbers spreadsheet a sheet and a table at a time
/// (research/IWORK-READING-2026-11-28.md).
///
/// The reader follows references by the field numbers it knows and checks
/// the type of every object it reaches; a field or an object it does not
/// know is passed over, so what a later release of the apps adds is not
/// read and breaks nothing. Nothing here traps on a damaged file: a
/// reference that leads nowhere reads as nothing.
package struct IWorkContentReader {
    /// The document's objects.
    package let store: IWorkObjectStore
    /// The added words and the language of numbers and dates.
    package let labels: IWorkLabels
    /// The limits in force when the reader was made.
    package let limits: IWorkLimits
    /// The reader of the document's texts.
    package let texts: IWorkTexts
    /// Called between blocks, so that a cancelled import stops reading.
    package let checkCancellation: () throws -> Void

    /// The blocks read so far.
    package private(set) var blocks: [IWorkBlock] = []
    /// The bytes of text (UTF-8) the blocks read so far hold, held to
    /// `IWorkLimits.outputBytes`.
    package private(set) var outputBytes = 0
    /// The drawables already read, so that none is read twice (a table
    /// anchored in the text and listed among a page's drawables) and a
    /// group that holds itself ends.
    private var readDrawables: Set<UInt64> = []
    /// The footnotes met in the text being read, read after it.
    private var pendingNotes: [UInt64] = []
    /// The headers, footers, and comments read beside a Pages document's text.
    private var margins: IWorkMargins
    /// Each paragraph style's heading level, once worked out; 0 for a
    /// style that is no heading's.
    private var headingLevels: [UInt64: Int] = [:]
    /// The writer of cells' numbers, dates, and durations.
    package var cellFormatter: IWorkCellFormatter
    /// The app that wrote the document, set by `read(expecting:)` before
    /// the walk: a cut Numbers table ends with the sheets' sentence, a
    /// Pages or Keynote one with the tables'.
    package var documentKind = IWorkKind.pages

    /// A reader of `store`'s objects.
    package init(store: IWorkObjectStore, labels: IWorkLabels, checkCancellation: @escaping () throws -> Void = {}) {
        self.store = store
        self.labels = labels
        self.checkCancellation = checkCancellation
        limits = IWorkLimits.current
        texts = IWorkTexts(store: store, limits: limits)
        margins = IWorkMargins(texts: texts)
        cellFormatter = IWorkCellFormatter(locale: labels.locale)
    }

    // MARK: Blocks

    /// Adds one block.
    /// - Throws: `IWorkDamage.tooLarge` past the limit on blocks, on the
    ///   text they hold, or on the work of following references, and what
    ///   `checkCancellation` throws.
    package mutating func append(_ block: IWorkBlock) throws {
        guard blocks.count < limits.blocks else { throw IWorkDamage.tooLarge }
        try checkWork()
        try checkRoom(forBytes: block.textBytes)
        outputBytes += block.textBytes
        // A check for each block would cost more than the reading.
        if blocks.count % 512 == 0 { try checkCancellation() }
        blocks.append(block)
    }

    /// Refuses the document once following its references has cost all it
    /// may (`IWorkObjectStore.workIsSpent`). From that moment the store
    /// finds no object, so what was read after it is not the document: the
    /// reading ends here rather than give a part as the whole.
    /// - Throws: `IWorkDamage.tooLarge`.
    package func checkWork() throws {
        if store.workIsSpent { throw IWorkDamage.tooLarge }
    }

    /// Refuses the document when `bytes` more bytes of text would take what
    /// it reads as past `IWorkLimits.outputBytes`.
    /// - Throws: `IWorkDamage.tooLarge`.
    package func checkRoom(forBytes bytes: Int) throws {
        guard bytes <= limits.outputBytes - outputBytes else { throw IWorkDamage.tooLarge }
    }

    // MARK: Text

    /// Adds the text `identifier` names: its paragraphs, each followed by
    /// what is anchored in it (a table, a text box, a picture's
    /// description), and, after the whole of a text read at `depth` 0, its
    /// footnotes.
    /// - Parameter headings: whether a paragraph in a heading style is a
    ///   heading. Only a Pages document's body has headings: Keynote uses
    ///   the same styles' outline levels for its bullets.
    package mutating func appendText(ofStorage identifier: UInt64?, headings: Bool, depth: Int) throws {
        guard depth <= limits.nesting, let storage = store.message(identifier, of: IWorkType.storage) else { return }
        // The style in force at each paragraph: the last entry at or before
        // its start that names one (an entry without a reference carries
        // on the style before it).
        let styles = headings ? texts.attributeEntries(5, of: storage) : []
        var nextStyle = 0
        var styleInForce: UInt64?
        if headings { margins.begin(body: storage) }
        if documentKind == .pages { margins.noteComments(on: storage) }

        for paragraph in texts.paragraphs(of: storage) {
            while nextStyle < styles.count, styles[nextStyle].index <= paragraph.start {
                styleInForce = styles[nextStyle].object ?? styleInForce
                nextStyle += 1
            }
            if headings {
                for line in margins.lines(before: paragraph) { try append(.paragraph(line)) }
            }
            if !paragraph.text.isEmpty {
                var level: Int?
                if let style = styleInForce { level = headingLevel(ofStyle: style) }
                if let level {
                    try append(.heading(SheetBookWriter.singleLine(paragraph.text), level: level))
                } else {
                    try append(.paragraph(paragraph.text))
                }
            }
            for attachment in paragraph.attachments {
                try appendAttachment(attachment, depth: depth + 1)
            }
        }
        if depth == 0 { try appendPendingNotes() }
    }

    /// Adds the comments met in the texts read so far.
    mutating func appendComments() throws {
        let collected = margins
        try collected.readComments { try append(.paragraph($0)) }
    }

    /// Adds the footnotes gathered while a text was read, in the order
    /// their marks stand in it, and forgets them.
    private mutating func appendPendingNotes() throws {
        let notes = pendingNotes
        pendingNotes = []
        for note in notes {
            // Read at depth 1, a footnote's text reads no notes after itself.
            try appendText(ofStorage: note, headings: false, depth: 1)
        }
        // A footnote inside a footnote is not read.
        pendingNotes = []
    }

    /// Adds what the attachment `identifier` stands for in a text: a
    /// drawable, read in place, or a footnote, read after the text. A page
    /// number, a footnote's mark, and the like are not read.
    private mutating func appendAttachment(_ identifier: UInt64, depth: Int) throws {
        guard let object = store.object(identifier) else { return }
        switch object.type {
        case IWorkType.drawableAttachment:
            try appendDrawable(object.message.reference(1), depth: depth, tableNameLevel: nil)
        case IWorkType.footnoteReference:
            if let storage = object.message.reference(2), pendingNotes.count < limits.drawables {
                pendingNotes.append(storage)
            }
        default:
            break
        }
    }

    // MARK: Headings

    /// The heading level, 1 to 6, of a paragraph in the style `identifier`
    /// names, or nil for a style that is no heading's.
    ///
    /// A style of a current document carries the identifier of the built-in
    /// style it began as, which ends in "paragraphstyle-" and the built-in
    /// name whatever the document's language and whatever the author named
    /// it: "Title" is level 1, "Subtitle" level 2, and "Heading N" level N,
    /// as in the Word and OpenDocument readers. A style without such an
    /// identifier takes its parent's. A document from before those
    /// identifiers says it by the style's outline level instead
    /// (`para_properties`, 12, `outline_level`, 27): 0 for "Heading 1" and
    /// "Title", up to 8, and 4294967295 for body text.
    private mutating func headingLevel(ofStyle identifier: UInt64) -> Int? {
        if let known = headingLevels[identifier] { return known > 0 ? known : nil }
        var level = 0
        var outline: UInt64?
        var current = identifier
        for _ in 0..<limits.nesting {
            guard let style = store.message(current, of: IWorkType.paragraphStyle) else { break }
            // `super` (1) is the style's `TSS.StyleArchive`: its
            // `style_identifier` (2) and its `parent` (3).
            let base = style.message(1)
            if let builtIn = base?.string(2).flatMap(Self.builtInStyleName) {
                // The built-in name decides, heading or not.
                level = Self.headingLevel(ofBuiltInStyle: builtIn)
                outline = nil
                break
            }
            if outline == nil { outline = style.message(12)?.integer(27) }
            guard let parent = base?.reference(3), parent != current else { break }
            current = parent
        }
        if let outline, outline < 9 { level = min(Int(outline) + 1, 6) }
        headingLevels[identifier] = level
        return level > 0 ? level : nil
    }

    /// The built-in style's name at the end of a style identifier
    /// ("text-12-paragraphstyle-Heading 2" gives "Heading 2"), or nil for
    /// an identifier of another form.
    package static func builtInStyleName(in styleIdentifier: String) -> String? {
        guard let marker = styleIdentifier.range(of: "paragraphstyle-", options: .backwards) else { return nil } // l10n: no (a name inside the file format)
        return String(styleIdentifier[marker.upperBound...])
    }

    /// The heading level of the built-in style `name`, 0 for one that is no
    /// heading's.
    package static func headingLevel(ofBuiltInStyle name: String) -> Int {
        let heading = "Heading" // l10n: no (a name inside the file format)
        switch name {
        case "Title": return 1 // l10n: no (a name inside the file format)
        case "Subtitle": return 2 // l10n: no (a name inside the file format)
        default:
            guard name.hasPrefix(heading) else { return 0 }
            // "Heading" alone is the first level's.
            let number = Int(name.dropFirst(heading.count).trimmingCharacters(in: .whitespaces)) ?? 1
            return min(max(number, 1), 6)
        }
    }

    // MARK: Drawables

    /// The identifier of the text a shape (`TSWP.ShapeInfoArchive`) holds:
    /// `owned_storage` (4), or the field older files used (2).
    package func storage(ofShape shape: IWorkMessage) -> UInt64? {
        shape.reference(4) ?? shape.reference(2)
    }

    /// Whether the drawable `identifier` names is a Keynote placeholder for
    /// the slide's number (`kind`, 2, is 1), which repeats on every slide
    /// and is not read.
    package func isSlideNumberPlaceholder(_ identifier: UInt64) -> Bool {
        store.message(identifier, of: IWorkType.placeholder)?.integer(2) == 1
    }

    /// Marks the drawable `identifier` names as read, so that it is not
    /// read again in its place among a slide's drawables.
    package mutating func markRead(_ identifier: UInt64) {
        readDrawables.insert(identifier)
    }

    /// Adds what the drawable `identifier` names reads as, once: a text
    /// box's or a placeholder's text, a group's drawables in order, a
    /// table's rows, and a picture's or a movie's description. A chart, a
    /// line, and a comment are not read.
    /// - Parameter tableNameLevel: the heading level a table's name is
    ///   given, or nil to write it as a paragraph.
    package mutating func appendDrawable(_ identifier: UInt64?, depth: Int, tableNameLevel: Int?) throws {
        guard let identifier, depth <= limits.nesting, let object = store.object(identifier),
              readDrawables.insert(identifier).inserted else { return }
        switch object.type {
        case IWorkType.shape:
            try appendText(ofStorage: storage(ofShape: object.message), headings: false, depth: depth + 1)
        case let type where IWorkType.placeholder.contains(type):
            // A placeholder wraps its shape in field 1.
            guard !isSlideNumberPlaceholder(identifier), let shape = object.message.message(1) else { return }
            try appendText(ofStorage: storage(ofShape: shape), headings: false, depth: depth + 1)
        case IWorkType.group:
            // `children` (2).
            for child in object.message.references(2).prefix(limits.drawables) {
                try appendDrawable(child, depth: depth + 1, tableNameLevel: tableNameLevel)
            }
        case IWorkType.table:
            try appendTable(object.message, nameLevel: tableNameLevel)
        case IWorkType.wrappedTable:
            // `TST.WPTableInfoArchive` wraps the table in field 1.
            if let table = object.message.message(1) {
                try appendTable(table, nameLevel: tableNameLevel)
            }
        case let type where IWorkType.media.contains(type):
            // `TSD.DrawableArchive` (1), `accessibility_description` (8). An
            // image without one says so (FR62), known by its `data` (11), a
            // `TSP.DataReference`; a movie without one is silent.
            let file = object.message.reference(11).map { "data\($0)" } ?? "" // l10n: no (the name of a picture in the stored text)
            let description = PictureMarkdown.words(
                description: object.message.message(1)?.string(8), picture: object.type == IWorkType.image ? file : nil
            )
            if !description.isEmpty { try append(.picture(description)) }
        default:
            break
        }
    }
}
