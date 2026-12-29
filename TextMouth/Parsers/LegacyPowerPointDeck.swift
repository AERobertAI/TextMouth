import Foundation
import TextMouthBase

// MARK: - The Presentation's Values

/// What a legacy PowerPoint presentation (.ppt, .pps, .pot: PowerPoint 97
/// to 2003) holds that a listener can hear: its slides in the order of the
/// show, each with its title, its text boxes, tables, and described
/// pictures in the author's order, and its speaker notes.
/// `LegacyPowerPointDeck.read(_:)` fills it from the file's bytes; the slide
/// reader shared with .pptx turns it into the book.
package struct LegacyPowerPointDeck: Equatable, Sendable {

    /// What a text is on its slide.
    package enum TextKind: Equatable, Sendable {
        /// The slide's title.
        case title
        /// A body placeholder: the slide's outline.
        case body
        /// A centred body placeholder: a title slide's subtitle.
        case centerBody
        /// The notes page's notes.
        case notes
        /// A text box or a shape with words in it.
        case other
    }

    /// One paragraph that holds words.
    package struct Paragraph: Equatable, Sendable {
        /// The words, with single spaces.
        package var text: String
        /// The indent level, 0 to 4.
        package var level = 0
        /// Whether the paragraph has a bullet, as the slide or else its
        /// master says; nil when neither does.
        package var hasBullet: Bool?
        /// The automatic number that replaces the bullet, if any.
        package var number: Int?
        /// The list's non-decimal label, if any.
        package var numberStyle: NumberedListParts.Style?
    }

    /// One thing on a slide, in the author's order.
    package enum Element: Equatable, Sendable {
        /// A text box's or a placeholder's paragraphs.
        case text(kind: TextKind, paragraphs: [Paragraph])
        /// A table: its rows from the top, each row's cells from the left.
        case table(rows: [[String]])
        /// The description (the alternative text) of a picture or of any
        /// other shape that holds no words of its own; for a picture without
        /// one, what `PictureMarkdown.words` says of it then.
        case picture(description: String)

        /// Whether this is a picture without a description (FR62).
        var isUndescribedPicture: Bool {
            if case .picture(let description) = self { return PictureMarkdown.isUnsaid(description) }
            return false
        }
    }

    /// One slide.
    package struct Slide: Equatable, Sendable {
        /// The number PowerPoint shows for the slide, hidden slides
        /// counted, as the .pptx reader counts.
        package var number: Int
        /// Whether the slide is hidden in the show.
        package var isHidden = false
        /// The title placeholder's words, or nil for a slide without them.
        package var title: String?
        /// Everything else on the slide, in order.
        package var elements: [Element] = []
        /// The speaker notes.
        package var notes: [Paragraph] = []
        /// Its footer, the date first; nil when it has none or none is read (DR16).
        var footer: MarginText?
    }

    /// The slides, in the order of the show.
    package var slides: [Slide] = []

    // MARK: Limits

    /// How deep groups of shapes are followed.
    package static let maximumGroupDepth = 32
}

// MARK: - Reading

extension LegacyPowerPointDeck {

    /// The presentation in the compound file `data`.
    ///
    /// The steps, from [MS-PPT] 2.1.1 and 2.1.2:
    /// 1. open the compound file and take its `PowerPoint Document` stream,
    ///    and its `Current User` stream, which names the newest edit;
    /// 2. follow the edits to the persist directory (`PPTPersistDirectory`),
    ///    which says where the document record and each slide are;
    /// 3. read the document record's slide list: one entry for each slide,
    ///    in the order of the show, followed by the texts of its title and
    ///    body placeholders;
    /// 4. read each slide's own record: whether it is hidden, its notes
    ///    page, and its drawing, whose shapes in order hold a text box of
    ///    their own or point into the slide list's texts.
    ///
    /// - Parameter checkCancellation: asked at the start and before each
    ///   slide; it throws to stop the reading.
    /// - Throws: `PasswordProtectedDocument` for an encrypted presentation,
    ///   `OLEDamage` for a file that is not a readable one, and
    ///   `SlideDeckError.tooManySlides` for one with more slides than any
    ///   slide reader takes (`SlideDeckLimits.maximumSlides`); what
    ///   `checkCancellation` throws.
    package static func read(
        _ data: Data, checkCancellation: () throws -> Void = { try ImportCancellation.throwIfCancelled() }
    ) throws -> LegacyPowerPointDeck {
        try checkCancellation()
        let (stream, directory, document) = try records(in: CompoundFile(data))
        let reader = LegacyPowerPointReader(stream: stream, directory: directory)
        return try reader.deck(of: document, checkCancellation: checkCancellation)
    }

    /// The current document record, shared with the picture reader.
    /// A fast save can leave old drawing groups elsewhere in the file.
    static func records(in file: CompoundFile) throws -> (PPTRecordStream, PPTPersistDirectory, PPTRecord) {
        guard let streamData = try file.stream(named: "PowerPoint Document") else { // l10n: no (a stream's name in the file)
            throw OLEDamage(reason: "the file has no PowerPoint Document stream")
        }
        let stream = PPTRecordStream(bytes: OLEBytes(streamData))
        let currentUser = try file.stream(named: "Current User").map { OLEBytes($0) } // l10n: no (a stream's name in the file)
        let directory = try PPTPersistDirectory.read(from: stream, currentUser: currentUser)
        guard let documentOffset = directory.offsets[directory.documentIdentifier],
              let document = stream.record(at: documentOffset, ofType: PPTRecordType.document) else {
            throw OLEDamage(reason: "the presentation has no document record")
        }
        return (stream, directory, document)
    }
}

// MARK: - The Reader

/// Reads a presentation's document record and slides into a
/// `LegacyPowerPointDeck`. The stream is untrusted: every record is held to
/// its container, groups are followed to a fixed depth, each slide's
/// record and each of the slide list's texts is read once, and the slides'
/// and notes pages' records together are held to the stream's length
/// (`PPTObjectClaims`), so what is read is never more than the file holds.
private struct LegacyPowerPointReader {
    let stream: PPTRecordStream
    let directory: PPTPersistDirectory
    /// Whether the slides' footers are read.
    private let readsFooters = MarginReading.current.readsHeadersAndFooters

    init(stream: PPTRecordStream, directory: PPTPersistDirectory) {
        self.stream = stream
        self.directory = directory
    }

    /// One entry of a slide list: a slide or a notes page.
    private struct ListEntry {
        /// The persist identifier of the slide's own record.
        let persistIdentifier: Int
        /// The slide's identifier, which a slide names its notes page by.
        let slideIdentifier: Int
        /// Where the records that follow the entry lie, up to the next
        /// entry or the list's end: the slide's placeholders' texts.
        var textRange: Range<Int>
    }

    /// The instances of the document's slide lists ([MS-PPT] 2.4.14.3).
    private static let slidesInstance = 0
    private static let mastersInstance = 1
    private static let notesInstance = 2

    /// The whole presentation, from its document record.
    func deck(of document: PPTRecord, checkCancellation: () throws -> Void) throws -> LegacyPowerPointDeck {
        let children = stream.records(in: document.dataRange)
        let slideEntries = entries(ofListWithInstance: Self.slidesInstance, in: children)
        // The notes pages by the identifier a slide names them by, made once
        // (the first entry wins, as a search from the start would find it):
        // a search of the list for every slide was quadratic.
        let notesEntries = Dictionary(
            entries(ofListWithInstance: Self.notesInstance, in: children).map { ($0.slideIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var masters = PPTMasters(
            stream: stream, directory: directory,
            identifiers: Dictionary(
                entries(ofListWithInstance: Self.mastersInstance, in: children).map { ($0.slideIdentifier, $0.persistIdentifier) },
                uniquingKeysWith: { first, _ in first }
            ),
            document: children.first { $0.type == PPTRecordType.environment }
        )

        var deck = LegacyPowerPointDeck()
        // A slide's record is read once, however many entries name it, and
        // the records together are no longer than the stream.
        var claims = PPTObjectClaims(streamLength: stream.bytes.count)
        guard slideEntries.count <= SlideDeckLimits.maximumSlides else { throw SlideDeckError.tooManySlides }
        var outlines = outlineStyles(in: children, slides: Set(slideEntries.map(\.slideIdentifier)))
        let firstNumber = firstSlideNumber(in: children)
        // What a slide that says nothing of its footer shows.
        let usualFooter = footer(in: children, instance: Self.everySlidesFooterInstance)
        for (position, entry) in slideEntries.enumerated() {
            try checkCancellation()
            var slide = LegacyPowerPointDeck.Slide(number: position + firstNumber)
            slide.footer = usualFooter
            var listTexts = PPTTextRecords.texts(in: stream.records(in: entry.textRange), of: stream)
            // Consume each slide's extra records once, even for repeated IDs.
            if let styles = outlines.removeValue(forKey: entry.slideIdentifier) {
                for (index, style) in styles where index < listTexts.count && listTexts[index].typeNumber == style.type {
                    listTexts[index].style9Range = style.range
                }
            }
            if let offset = directory.offsets[entry.persistIdentifier],
               let record = stream.record(at: offset, ofType: PPTRecordType.slide), claims.claim(record) {
                read(record, listTexts: listTexts, notesEntries: notesEntries, masters: &masters, claims: &claims, into: &slide)
            } else {
                // No slide record: the list's own texts are all there is.
                slide.elements = listTexts.compactMap { element(of: $0) }
            }
            Self.liftTitle(of: &slide)
            deck.slides.append(slide)
        }
        return deck
    }

    /// A placeholder's extra formatting is in the document, keyed by slide,
    /// text index and kind ([MS-PPT] 2.9.60–62). Keep only the ranges for
    /// actual slides, at most six per slide.
    private func outlineStyles(
        in children: PPTRecordSequence, slides: Set<Int>
    ) -> [Int: [Int: (type: Int, range: Range<Int>)]] {
        guard let info = children.first(where: { $0.type == PPTRecordType.documentInfoList }),
              let outline = stream.extraStyles(in: info)?.first(where: { $0.type == PPTRecordType.outlineTextProps9 }) else { return [:] }
        var result: [Int: [Int: (type: Int, range: Range<Int>)]] = [:]
        var records = stream.records(in: outline.dataRange).makeIterator()
        while let header = records.next(), let style = records.next() {
            guard header.type == PPTRecordType.outlineTextPropsHeader9Atom, header.length == 8, header.instance <= 5,
                  style.type == PPTRecordType.styleTextProp9Atom,
                  let id = try? stream.bytes.u32(header.dataOffset), slides.contains(id),
                  let type = try? stream.bytes.u32(header.dataOffset + 4) else { continue }
            result[id, default: [:]][header.instance] = (type, style.dataRange)
        }
        return result
    }

    /// The number the deck begins at: in the DocumentAtom, after the sizes
    /// and zoom (24 bytes) and two masters' identifiers ([MS-PPT] 2.4.2).
    private func firstSlideNumber(in documentChildren: PPTRecordSequence) -> Int {
        let atom = documentChildren.first { $0.type == PPTRecordType.documentAtom && $0.length >= 34 }
        return SlideDeckLimits.firstNumber(atom.flatMap { try? stream.bytes.u16($0.dataOffset + 32) })
    }

    /// The entries of the document's slide list with instance `instance`:
    /// each SlidePersistAtom, with the place of the text records up to the
    /// next one. No more than one entry past `SlideDeckLimits.maximumSlides`
    /// is kept: a deck with more slides is refused, and the notes pages past
    /// that many belong to no slide that is read.
    private func entries(ofListWithInstance instance: Int, in documentChildren: PPTRecordSequence) -> [ListEntry] {
        var entries: [ListEntry] = []
        for list in documentChildren where list.type == PPTRecordType.slideListWithText && list.instance == instance {
            // The place in `entries` of the entry whose texts are being
            // passed over, when that entry was kept.
            var openEntry: Int?
            for record in stream.records(in: list.dataRange) where record.type == PPTRecordType.slidePersistAtom {
                // The texts of the entry before this one end where this one's header begins.
                if let openEntry {
                    entries[openEntry].textRange = entries[openEntry].textRange.lowerBound..<record.dataOffset - PPTRecordStream.headerLength
                }
                openEntry = nil
                // The atom: the persist identifier, flags, a count of
                // texts, and the slide's identifier.
                guard record.length >= 16, let persist = try? stream.bytes.u32(record.dataOffset),
                      let identifier = try? stream.bytes.u32(record.dataOffset + 12) else { continue }
                guard entries.count <= SlideDeckLimits.maximumSlides else { return entries }
                // Until the next entry is met, the texts run to the list's end.
                entries.append(ListEntry(
                    persistIdentifier: persist, slideIdentifier: identifier, textRange: record.nextOffset..<list.nextOffset
                ))
                openEntry = entries.count - 1
            }
        }
        return entries
    }

    // MARK: A Slide

    /// Reads a slide's own record into `slide`: whether it is hidden, its
    /// shapes, and the notes of its notes page. `claims` holds the records
    /// already read: a notes page is one slide's, and is read once.
    private func read(
        _ record: PPTRecord, listTexts: [PPTRawText], notesEntries: [Int: ListEntry], masters: inout PPTMasters,
        claims: inout PPTObjectClaims, into slide: inout LegacyPowerPointDeck.Slide
    ) {
        var shapes = PPTShapeReader(stream: stream, listTexts: listTexts)
        for child in stream.records(in: record.dataRange) {
            switch child.type {
            case PPTRecordType.slideShowSlideInfoAtom where child.length >= 12:
                // Bit 2 of the flags after the timing and the effect: hidden.
                if let flags = try? stream.bytes.u16(child.dataOffset + 10) { slide.isHidden = flags & 0x0004 != 0 }
            case PPTRecordType.slideAtom where child.length >= 20:
                // After the layout (12 bytes): the master's identifier, then the notes page's.
                if let master = try? stream.bytes.u32(child.dataOffset + 12) { shapes.styles = masters.styles(of: master, claims: &claims) }
                if let notesIdentifier = try? stream.bytes.u32(child.dataOffset + 16), notesIdentifier != 0 {
                    slide.notes = notes(withIdentifier: notesIdentifier, in: notesEntries, claims: &claims)
                }
            case PPTRecordType.drawing:
                slide.elements += shapes.elements(inDrawing: child)
            case PPTRecordType.headersFooters where child.instance == Self.slidesOwnFooterInstance && readsFooters:
                slide.footer = footer(in: child)
            default:
                break
            }
        }
    }

    // MARK: Footers

    /// The instances of the two records that say what a slide's footer is
    /// ([MS-PPT] 2.4.15): the document's for every slide, and a slide's own.
    private static let everySlidesFooterInstance = 3
    private static let slidesOwnFooterInstance = 0
    /// The flags of the atom that say what is shown: a date typed by the
    /// author (one the program computes is nowhere in the file), and the
    /// footer's words; and the instances of the strings that hold them.
    private static let shownStrings = [(flags: 0x0005, instance: 0), (flags: 0x0020, instance: 2)]

    /// The footer in the first record among `children` that says what every
    /// slide's is; nil when there is none, or footers are not read.
    private func footer(in children: PPTRecordSequence, instance: Int) -> MarginText? {
        guard readsFooters else { return nil }
        return children.first { $0.type == PPTRecordType.headersFooters && $0.instance == instance }.flatMap(footer(in:))
    }

    /// The footer the record `container` describes, the date first; nil for
    /// one that shows neither.
    private func footer(in container: PPTRecord) -> MarginText? {
        let children = stream.records(in: container.dataRange)
        guard let atom = children.first(where: { $0.type == PPTRecordType.headersFootersAtom && $0.length >= 4 }),
              let flags = try? stream.bytes.u16(atom.dataOffset + 2) else { return nil }
        let lines = Self.shownStrings.filter { flags & $0.flags == $0.flags }.compactMap { shown -> String? in
            guard let string = children.first(where: { $0.type == PPTRecordType.string && $0.instance == shown.instance }),
                  let units = try? stream.bytes.utf16Units(at: string.dataOffset, count: string.length / 2) else { return nil }
            return MarginText.cleaned(String(decoding: units, as: UTF16.self))
        }
        let footer = MarginText(.footer, lines: lines)
        return footer.hasWords ? footer : nil
    }

    /// The notes of the notes page whose identifier is `identifier`: the
    /// paragraphs of its notes texts. The page's picture of the slide and
    /// its page number are not notes.
    private func notes(
        withIdentifier identifier: Int, in notesEntries: [Int: ListEntry], claims: inout PPTObjectClaims
    ) -> [LegacyPowerPointDeck.Paragraph] {
        guard let entry = notesEntries[identifier],
              let offset = directory.offsets[entry.persistIdentifier],
              let record = stream.record(at: offset, ofType: PPTRecordType.notes), claims.claim(record) else { return [] }
        var shapes = PPTShapeReader(
            stream: stream, listTexts: PPTTextRecords.texts(in: stream.records(in: entry.textRange), of: stream)
        )
        var paragraphs: [LegacyPowerPointDeck.Paragraph] = []
        for child in stream.records(in: record.dataRange) where child.type == PPTRecordType.drawing {
            for case .text(kind: .notes, paragraphs: let found) in shapes.elements(inDrawing: child) { paragraphs += found }
        }
        return paragraphs
    }

    /// The element a slide list's text makes with no shape to hold it.
    private func element(of text: PPTRawText) -> LegacyPowerPointDeck.Element? {
        let paragraphs = PPTTextRecords.paragraphs(of: text, in: stream)
        return paragraphs.isEmpty ? nil : .text(kind: text.kind, paragraphs: paragraphs)
    }

    /// Moves the slide's first title text out of its elements and into its
    /// title, so the title is read first wherever the author's order has it.
    private static func liftTitle(of slide: inout LegacyPowerPointDeck.Slide) {
        for (index, element) in slide.elements.enumerated() {
            guard case .text(kind: .title, paragraphs: let paragraphs) = element else { continue }
            slide.title = paragraphs.map(\.text).joined(separator: " ")
            slide.elements.remove(at: index)
            return
        }
    }
}

// MARK: - The Records Already Read

/// Which slides' and notes pages' records were read, and how much of the
/// stream they may still take.
///
/// In a file PowerPoint wrote, every slide and notes page has a record of
/// its own, so their lengths together are less than the stream's. A hostile
/// file can give ten thousand slides records that lie inside one another
/// (each a header of its own, then a record that jumps to the same shapes):
/// each would read those shapes again, and a file of a megabyte would fill
/// the memory. So a record is read once, and only while the lengths of the
/// records read stay within the stream's; a slide refused here reads as one
/// without a record of its own.
private struct PPTObjectClaims {
    /// The offsets of the records read.
    private var offsets: Set<Int> = []
    /// How many bytes of records may still be read.
    private var bytesLeft: Int

    /// Claims for a stream of `streamLength` bytes.
    init(streamLength: Int) {
        bytesLeft = streamLength
    }

    /// Whether `record`, a slide's or a notes page's, may be read: it was
    /// not read before, and its length is within what is left. A record
    /// that may be read is counted as read.
    mutating func claim(_ record: PPTRecord) -> Bool {
        guard record.length <= bytesLeft, offsets.insert(record.dataOffset).inserted else { return false }
        bytesLeft -= record.length
        return true
    }
}

// MARK: - Masters

/// The bullets each master of a presentation gives, read when a slide first
/// names it, and once: a master's record is claimed as a slide's is, so
/// what is read of masters is never more than the file holds.
private struct PPTMasters {
    let stream: PPTRecordStream
    let directory: PPTPersistDirectory
    /// Each master's persist identifier, by the identifier a slide names it by.
    private let identifiers: [Int: Int]
    /// What the document's environment says, which every master leaves to it.
    private let documentBullets: PPTMasterStyles.Bullets
    /// The masters read, by the identifier a slide names them by.
    private var read: [Int: PPTMasterStyles] = [:]
    /// What each main master says, by its offset: title masters and slides
    /// share one.
    private var mainBullets: [Int: PPTMasterStyles.Bullets] = [:]

    /// The most title masters followed to a main master. A real one is one
    /// step from it; a damaged file may name a circle.
    private static let maximumSteps = 4

    init(stream: PPTRecordStream, directory: PPTPersistDirectory, identifiers: [Int: Int], document environment: PPTRecord?) {
        self.stream = stream
        self.directory = directory
        self.identifiers = identifiers
        documentBullets = environment.map { Self.bullets(in: $0, of: stream) } ?? [:]
    }

    /// The styles a slide that names the master `identifier` takes.
    mutating func styles(of identifier: Int, claims: inout PPTObjectClaims) -> PPTMasterStyles {
        if let styles = read[identifier] { return styles }
        var styles = PPTMasterStyles(document: documentBullets)
        var next = identifier
        for _ in 0..<Self.maximumSteps {
            guard let persist = identifiers[next], let offset = directory.offsets[persist] else { break }
            if let main = stream.record(at: offset, ofType: PPTRecordType.mainMaster) {
                if mainBullets[offset] == nil, claims.claim(main) { mainBullets[offset] = Self.bullets(in: main, of: stream) }
                styles.master = mainBullets[offset] ?? [:]
                break
            }
            // A title master is a slide, whose first record names its main master.
            guard let title = stream.record(at: offset, ofType: PPTRecordType.slide),
                  let atom = stream.records(in: title.dataRange).first(where: { _ in true }),
                  atom.type == PPTRecordType.slideAtom, atom.length >= 16,
                  let follows = try? stream.bytes.u32(atom.dataOffset + 12) else { break }
            next = follows
        }
        read[identifier] = styles
        return styles
    }

    /// What the text master style atoms among `container`'s records say, the
    /// first of each kind of text.
    private static func bullets(in container: PPTRecord, of stream: PPTRecordStream) -> PPTMasterStyles.Bullets {
        var bullets: PPTMasterStyles.Bullets = [:]
        for record in stream.records(in: container.dataRange)
        where record.type == PPTRecordType.textMasterStyleAtom && record.instance <= PPTRawText.quarterBodyType
            && bullets[record.instance] == nil {
            bullets[record.instance] = PPTTextRecords.masterBullets(in: record.dataRange, type: record.instance, of: stream.bytes)
        }
        return bullets
    }
}

// MARK: - Shapes

/// Reads the shapes of one slide's drawing ([MS-ODRAW] 2.2.13 and after) in
/// the order the file holds them, which is back to front and the order a
/// screen reader follows in PowerPoint.
private struct PPTShapeReader {
    let stream: PPTRecordStream
    /// The slide's placeholder texts from the document's slide list, which a
    /// shape points into by position.
    let listTexts: [PPTRawText]
    /// What the slide's master says of bullets; nil on a notes page, whose
    /// master is another and is not read.
    var styles: PPTMasterStyles?
    /// The positions already pointed at: each text is read once.
    private var listTextsUsed: Set<Int> = []

    init(stream: PPTRecordStream, listTexts: [PPTRawText]) {
        self.stream = stream
        self.listTexts = listTexts
    }

    /// The placeholders that repeat on every slide and are not read: the
    /// date, the slide number, the footer, and the header ([MS-PPT] 2.13.21).
    private static let furniturePlaceholders: Set<Int> = [0x07, 0x08, 0x09, 0x0A]

    /// The shape properties read ([MS-ODRAW] 2.3): the number of the picture
    /// a shape shows (`pib`), a shape's description, whether a group is a
    /// table, and the flags that hide a shape.
    private static let pictureProperty = 0x0104
    private static let descriptionProperty = 0x0381
    private static let tableProperty = 0x039F
    private static let groupFlagsProperty = 0x03BF
    /// In the group flags: the shape is hidden (bit 1), and the bit that
    /// says this shape sets that flag itself (bit 17).
    private static let hiddenFlags = 0x0002_0002

    /// What one shape holds.
    private struct Shape {
        var element: LegacyPowerPointDeck.Element?
        /// Whether the shape has a text box, with or without words in it: a
        /// table's cell has one, and the lines drawn between its cells have none.
        var hasTextbox = false
        /// The shape's left and top inside its group, when it says.
        var left: Int?
        var top: Int?
    }

    /// The elements of the drawing record `drawing`, in order.
    mutating func elements(inDrawing drawing: PPTRecord) -> [LegacyPowerPointDeck.Element] {
        var elements: [LegacyPowerPointDeck.Element] = []
        for container in stream.records(in: drawing.dataRange) where container.type == PPTRecordType.drawingContainer {
            for child in stream.records(in: container.dataRange) {
                elements += self.elements(in: child, depth: 0)
            }
        }
        return elements
    }

    /// The elements of a group of shapes or of one shape.
    private mutating func elements(in record: PPTRecord, depth: Int) -> [LegacyPowerPointDeck.Element] {
        switch record.type {
        case PPTRecordType.shapeContainer:
            return shape(in: record).element.map { [$0] } ?? []
        case PPTRecordType.groupContainer where depth < LegacyPowerPointDeck.maximumGroupDepth:
            let children = stream.records(in: record.dataRange)
            // A group's first shape is the group itself; a table is a group
            // whose first shape says so, with a shape for each cell.
            if let first = children.first, first.type == PPTRecordType.shapeContainer, isTable(first) {
                return table(of: children.dropFirst()).map { [$0] } ?? []
            }
            var elements: [LegacyPowerPointDeck.Element] = []
            var isDescribed = false
            for (index, child) in children.enumerated() {
                elements += self.elements(in: child, depth: depth + 1)
                // What the group's own shape says holds for the pictures in it.
                if index == 0 { isDescribed = !elements.isEmpty }
            }
            return isDescribed ? elements.filter { !$0.isUndescribedPicture } : elements
        default:
            return []
        }
    }

    /// The table whose cells are the shapes `cells`: the cells are put in
    /// rows by their top edge and in each row by their left edge. A cell
    /// reads as its paragraphs joined by spaces. An empty cell keeps its
    /// place, so the cells after it stay in their columns; the empty cells
    /// that end a row are dropped, and so is a row with no words at all. A
    /// shape without a text box is one of the table's border lines, not a cell.
    private mutating func table(of cells: some Sequence<PPTRecord>) -> LegacyPowerPointDeck.Element? {
        var placed: [(top: Int, left: Int, order: Int, text: String)] = []
        for (order, record) in cells.enumerated() where record.type == PPTRecordType.shapeContainer {
            let shape = self.shape(in: record)
            guard shape.hasTextbox else { continue }
            var text = ""
            if case .text(kind: _, paragraphs: let paragraphs) = shape.element { text = paragraphs.map(\.text).joined(separator: " ") }
            // A cell without a place keeps the file's order, after the others.
            placed.append((shape.top ?? Int.max, shape.left ?? Int.max, order, text))
        }
        placed.sortStably { ($0.top, $0.left, $0.order) < ($1.top, $1.left, $1.order) }
        var rows: [[String]] = []
        var rowTop: Int?
        for cell in placed {
            if cell.top != rowTop || rows.isEmpty {
                rows.append([])
                rowTop = cell.top
            }
            rows[rows.count - 1].append(cell.text)
        }
        rows = rows.map { row in Array(row[..<(row.lastIndex { !$0.isEmpty }.map { $0 + 1 } ?? 0)]) }.filter { !$0.isEmpty }
        return rows.isEmpty ? nil : .table(rows: rows)
    }

    /// Whether the shape record `record`, a group's own, marks its group as
    /// a table: bit 0 of the table property, which PowerPoint keeps in the
    /// shape's third set of properties.
    private func isTable(_ record: PPTRecord) -> Bool {
        stream.records(in: record.dataRange).contains { child in
            (child.type == PPTRecordType.tertiaryShapeProperties || child.type == PPTRecordType.shapeProperties)
                && (properties(of: child)[Self.tableProperty].map { $0.value & 0x01 != 0 } ?? false)
        }
    }

    /// What the shape record `record` holds: its text, or without words its
    /// description, or that it is a picture without one (FR62), and where it
    /// is in its group.
    private mutating func shape(in record: PPTRecord) -> Shape {
        var shape = Shape()
        var text: PPTRawText?
        var style9: Range<Int>?
        var description: String?
        var picture: String?
        // A shape left out: a placeholder that repeats on every slide, or a
        // shape its author hid, which the .pptx reader leaves out too.
        var isLeftOut = false
        for child in stream.records(in: record.dataRange) {
            switch child.type {
            case PPTRecordType.childAnchor where child.length >= 8:
                // Left, top, right, bottom, in the group's own coordinates.
                shape.left = (try? stream.bytes.u32(child.dataOffset)).map { Int(Int32(truncatingIfNeeded: $0)) }
                shape.top = (try? stream.bytes.u32(child.dataOffset + 4)).map { Int(Int32(truncatingIfNeeded: $0)) }
            case PPTRecordType.shapeProperties:
                let properties = self.properties(of: child)
                description = properties[Self.descriptionProperty]?.text ?? description
                // The number tells an ornament that many slides show; 0 is no picture.
                if let number = properties[Self.pictureProperty]?.value, number > 0 { picture = "blip\(number)" } // l10n: no (the name of a picture in the stored text)
                if let flags = properties[Self.groupFlagsProperty]?.value, flags & Self.hiddenFlags == Self.hiddenFlags { isLeftOut = true }
            case PPTRecordType.clientData:
                style9 = stream.extraStyles(in: child)?.first { $0.type == PPTRecordType.styleTextProp9Atom }?.dataRange ?? style9
                // A placeholder's atom: its position, then what it is for.
                for atom in stream.records(in: child.dataRange) where atom.type == PPTRecordType.placeholderAtom && atom.length >= 5 {
                    if let kind = try? stream.bytes.u8(atom.dataOffset + 4), Self.furniturePlaceholders.contains(kind) { isLeftOut = true }
                }
            case PPTRecordType.clientTextbox:
                shape.hasTextbox = true
                text = self.text(inTextbox: child) ?? text
            default:
                break
            }
        }
        guard !isLeftOut else { return shape }
        if let style9 { text?.style9Range = style9 }
        // A shape with words is read by them; one without, by its description.
        let paragraphs = text.map { PPTTextRecords.paragraphs(of: $0, in: stream, styles: styles) } ?? []
        if let text, !paragraphs.isEmpty {
            shape.element = .text(kind: text.kind, paragraphs: paragraphs)
        } else {
            let words = PictureMarkdown.words(description: description, picture: picture)
            if !words.isEmpty { shape.element = .picture(description: words) }
        }
        return shape
    }

    /// The text of a shape's text box: its own text records, or the slide
    /// list's text it points at, which is then not read again.
    private mutating func text(inTextbox textbox: PPTRecord) -> PPTRawText? {
        let records = stream.records(in: textbox.dataRange)
        if let reference = records.first(where: { $0.type == PPTRecordType.outlineTextRefAtom }), reference.length >= 4,
           let index = try? stream.bytes.u32(reference.dataOffset) {
            guard index < listTexts.count, listTextsUsed.insert(index).inserted else { return nil }
            return listTexts[index]
        }
        return PPTTextRecords.texts(in: records, of: stream).first
    }

    /// One shape property: its number's value, and for a property with data
    /// after the table (a string), that data as text.
    private struct Property {
        let value: Int
        let text: String?
    }

    /// The properties in the record `record`: a table of 6-byte entries (as
    /// many as the record's instance says), each a property's number with
    /// two flag bits and a value, then the data of the entries flagged as
    /// complex, in the table's order, each as long as its entry's value.
    private func properties(of record: PPTRecord) -> [Int: Property] {
        var properties: [Int: Property] = [:]
        let bytes = stream.bytes
        let count = min(record.instance, record.length / 6)
        var dataOffset = record.dataOffset + count * 6
        for index in 0..<count {
            let entry = record.dataOffset + index * 6
            guard let identifier = try? bytes.u16(entry), let value = try? bytes.u32(entry + 2) else { break }
            var text: String?
            if identifier & 0x8000 != 0 {
                // Complex: `value` bytes of data, a UTF-16 string for the
                // properties read here. Data that runs past the record ends the table.
                guard value <= record.nextOffset - dataOffset else { break }
                if identifier & 0x3FFF == Self.descriptionProperty {
                    let units = (try? bytes.utf16Units(at: dataOffset, count: value / 2)) ?? []
                    text = String(decoding: units.filter { $0 != 0 }, as: UTF16.self)
                }
                dataOffset += value
            }
            properties[identifier & 0x3FFF] = Property(value: value, text: text)
        }
        return properties
    }
}
