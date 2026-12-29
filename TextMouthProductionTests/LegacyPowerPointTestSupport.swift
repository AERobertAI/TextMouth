import Foundation
@testable import TextMouthParsers

// MARK: - Building Legacy PowerPoint Presentations in Code

/// Writes a legacy PowerPoint presentation ([MS-PPT]) from a description of
/// its slides, so a test can make the files it reads and damage them at
/// places it knows. Only what the reader acts on is written: the Current
/// User stream, and in the PowerPoint Document stream each slide's and
/// notes page's record with its drawing, the document record with its slide
/// lists, the persist directory, and the edit that names it.
struct PPTDeckBuilder {

    /// One text: its kind, its characters, and its optional style runs.
    struct Text {
        /// The TextHeaderAtom's number (`PPTRawText.titleType` and the rest).
        var type: Int
        /// The characters; a paragraph ends at "\r".
        var string: String
        /// Whether the characters are written as UTF-16 (a TextCharsAtom)
        /// and not one byte each (a TextBytesAtom).
        var isWide = false
        /// The paragraph runs of a StyleTextPropAtom: how many characters,
        /// the indent level, and whether the run says it has a bullet.
        var runs: [(count: Int, level: Int, hasBullet: Bool?)] = []
        /// Character runs and their PowerPoint 2000 formatting group.
        var groups: [(count: Int, group: Int)] = []
        /// The extra styles of a text box or a slide-list placeholder.
        var styles9: [UInt8] = []
        /// The positions of field characters, each given by a field record.
        var fieldPositions: [Int] = []

        init(_ type: Int, _ string: String, isWide: Bool = false) {
            self.type = type
            self.string = string
            self.isWide = isWide
        }
    }

    /// One shape of a drawing.
    indirect enum Shape {
        /// A placeholder that points at the slide's list text `index`.
        case listText(index: Int, placeholder: Int? = nil)
        /// A shape with its own text, and a placeholder kind when it has one;
        /// `isHidden` writes the flags of a shape its author hid.
        case textbox(Text, placeholder: Int? = nil, isHidden: Bool = false)
        /// A picture with a description, or a plain shape with one.
        case described(String?, isPicture: Bool = true)
        /// A group of shapes, with the group's own description.
        case group([Shape], description: String? = nil)
        /// A table: a group marked as one, with a text shape for each cell
        /// placed by `left` and `top`, written in the order given, after
        /// `borderLines` shapes that have a place and no text box, as the
        /// lines PowerPoint draws between a table's cells have.
        case table(cells: [(left: Int, top: Int, text: String)], borderLines: Int = 0)
        /// Whole records written in the shape's place.
        case raw([UInt8])
    }

    /// One slide.
    struct Slide {
        /// The texts that follow the slide's entry in the document's list.
        var listTexts: [Text] = []
        var shapes: [Shape] = []
        var isHidden = false
        /// The shapes of the slide's notes page, or nil for no notes page.
        var notesShapes: [Shape]?
        /// Whether the slide's own record is written; without it only the
        /// list's texts can be read.
        var hasRecord = true
        /// Which of `masters` the slide takes its styles from.
        var master = 0
        /// What the slide shows as its footer, or nil when it does not say.
        var footer: Footer?
    }

    /// What a slide's footer is: the strings the file keeps, and whether each
    /// is shown. A date the program computes is kept nowhere.
    struct Footer {
        var date: String?
        var words: String?
        var showsDate = true
        var showsWords = true
        var datesItself = false

        /// The container of a slide's own footer (`instance` 0), or of every slide's (3).
        func records(instance: Int) -> [UInt8] {
            let flags = (showsDate ? (datesItself ? 0x0003 : 0x0005) : 0) | (showsWords ? 0x0020 : 0)
            let strings = [(date, 0), (words, 2)].flatMap { text, instance in
                text.map { PPTDeckBuilder.record(PPTRecordType.string, instance: instance, LegacyOfficeBytes.utf16($0)) } ?? []
            }
            let atom = PPTDeckBuilder.record(PPTRecordType.headersFootersAtom, LegacyOfficeBytes.u16(0) + LegacyOfficeBytes.u16(flags))
            return PPTDeckBuilder.container(PPTRecordType.headersFooters, instance: instance, atom + strings)
        }
    }

    /// What a master says of one kind of text: for each level from the
    /// first, whether it has a bullet, or nil for a level that does not say.
    struct MasterStyle {
        var type: Int
        var levels: [Bool?]
    }

    /// One master: a main master with its text styles, or a title master,
    /// which has none of its own and follows the main master `follows`.
    struct Master {
        var styles: [MasterStyle] = []
        var follows: Int?
    }

    var slides: [Slide] = []
    /// An optional OfficeArt drawing group, with its file store.
    var drawingGroup: [UInt8] = []
    /// The masters, the first of which a slide follows unless it says otherwise.
    var masters: [Master] = []
    /// The text styles of the document's environment, which the masters leave unsaid.
    var documentStyles: [MasterStyle] = []
    /// The number of the first slide, in the DocumentAtom.
    var firstSlideNumber = 1
    /// The footer of every slide that does not say its own.
    var usualFooter: Footer?
    /// Whether the Current User stream is written.
    var hasCurrentUser = true
    /// Whether the Current User stream says the presentation is encrypted.
    var hasEncryptedToken = false
    /// Whether the edit has the extra field that names an encryption record.
    var hasEncryptedEdit = false
    /// Stale copies of slides, by position: each is written first and listed
    /// by an older edit's directory, which the newest edit's copy overrides.
    var staleSlides: [Int: Slide] = [:]
    /// The positions of the slides that only the older edit's directory lists.
    var slidesOnlyInOlderEdit: Set<Int> = []

    // MARK: Records

    /// One record: version and instance, number, data length, data.
    static func record(_ type: Int, version: Int = 0, instance: Int = 0, _ data: [UInt8] = []) -> [UInt8] {
        joinedBytes(LegacyOfficeBytes.u16(version | instance << 4), LegacyOfficeBytes.u16(type), LegacyOfficeBytes.u32(data.count), data)
    }

    /// A container of records.
    static func container(_ type: Int, instance: Int = 0, _ children: [UInt8]) -> [UInt8] {
        record(type, version: 0xF, instance: instance, children)
    }

    /// The text records of `text`: its header, its characters, its style
    /// runs, and its field records.
    static func textRecords(_ text: Text) -> [UInt8] {
        var records = record(PPTRecordType.textHeaderAtom, LegacyOfficeBytes.u32(text.type))
        if text.isWide {
            records += record(PPTRecordType.textCharsAtom, LegacyOfficeBytes.utf16(text.string))
        } else {
            records += record(PPTRecordType.textBytesAtom, text.string.utf16.map { UInt8(truncatingIfNeeded: $0) })
        }
        if !text.runs.isEmpty {
            var data: [UInt8] = []
            for run in text.runs {
                // A count, a level, then a mask: bit 0 announces the bullet
                // flags, and bit 11 an alignment, written so that a field
                // follows the flags.
                data += LegacyOfficeBytes.u32(run.count) + LegacyOfficeBytes.u16(run.level)
                if let hasBullet = run.hasBullet {
                    data += LegacyOfficeBytes.u32(0x0000_0801) + LegacyOfficeBytes.u16(hasBullet ? 1 : 0) + LegacyOfficeBytes.u16(0)
                } else {
                    data += LegacyOfficeBytes.u32(0x0000_0800) + LegacyOfficeBytes.u16(0)
                }
            }
            if text.groups.isEmpty {
                // One character run for the whole text, with no properties.
                data += LegacyOfficeBytes.u32(text.string.utf16.count + 1) + LegacyOfficeBytes.u32(0)
            } else {
                for run in text.groups {
                    // Font style and size, to exercise skipping a field after the group.
                    data += LegacyOfficeBytes.u32(run.count) + LegacyOfficeBytes.u32(0x0002_0400)
                    data += LegacyOfficeBytes.u16(run.group << 10) + LegacyOfficeBytes.u16(18)
                }
            }
            records += record(PPTRecordType.styleTextPropAtom, data)
        }
        for position in text.fieldPositions {
            // A slide number field at that character.
            records += record(0x0FD8, LegacyOfficeBytes.u32(position))
        }
        return records
    }

    /// A TextMasterStyleAtom ([MS-PPT] 2.9.35): a count of levels, then each
    /// level's paragraph and character properties. Properties are written
    /// around the bullet flags, so that a reader must pass over each to find
    /// the next level; a kind of text past 4 writes each level's number first.
    static func masterStyle(_ style: MasterStyle) -> [UInt8] {
        var data = LegacyOfficeBytes.u16(style.levels.count)
        for (level, hasBullet) in style.levels.enumerated() {
            if style.type >= 5 { data += LegacyOfficeBytes.u16(level) }
            if let hasBullet {
                // Bullet flags and character, then an alignment and two tab stops.
                data += joinedBytes(
                    LegacyOfficeBytes.u32(0x0010_0881), LegacyOfficeBytes.u16(hasBullet ? 1 : 0),
                    LegacyOfficeBytes.u16(0x2022), LegacyOfficeBytes.u16(0), LegacyOfficeBytes.u16(2),
                    LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0)
                )
                // Bold, a font, a size, and a colour.
                data += joinedBytes(
                    LegacyOfficeBytes.u32(0x0007_0001), LegacyOfficeBytes.u16(1), LegacyOfficeBytes.u16(0),
                    LegacyOfficeBytes.u16(32), LegacyOfficeBytes.u32(0)
                )
            } else {
                data += LegacyOfficeBytes.u32(0x0000_0800) + LegacyOfficeBytes.u16(0) + LegacyOfficeBytes.u32(0)
            }
        }
        return record(0x0FA3, instance: style.type, data)
    }

    /// The identifier a slide or a title master names the master at `position` by.
    private static func masterIdentifier(_ position: Int) -> Int { 0x8000_0000 + position }

    /// The record of the master at `position`: a main master, or a title
    /// master, which is a slide record naming its main master.
    private static func masterRecord(_ master: Master) -> [UInt8] {
        guard let follows = master.follows else {
            return container(0x03F8, master.styles.flatMap { masterStyle($0) })
        }
        return container(PPTRecordType.slide, record(PPTRecordType.slideAtom, version: 2, joinedBytes(
            [UInt8](repeating: 0, count: 12), LegacyOfficeBytes.u32(masterIdentifier(follows)), LegacyOfficeBytes.u32(0), [0, 0, 0, 0]
        )))
    }

    /// A shape's property table: simple values, and strings kept after it.
    private static func properties(simple: [(id: Int, value: Int)], strings: [(id: Int, text: String)], type: Int) -> [UInt8] {
        var table: [UInt8] = []
        var data: [UInt8] = []
        for property in simple { table += LegacyOfficeBytes.u16(property.id) + LegacyOfficeBytes.u32(property.value) }
        for property in strings {
            // A string ends with a null; the complex flag is bit 15.
            let bytes = LegacyOfficeBytes.utf16(property.text) + [0, 0]
            table += LegacyOfficeBytes.u16(property.id | 0x8000) + LegacyOfficeBytes.u32(bytes.count)
            data += bytes
        }
        return record(type, version: 3, instance: simple.count + strings.count, table + data)
    }

    /// The shape record every shape begins with: an identifier and flags.
    private static func shapeRecord(type: Int = 1) -> [UInt8] {
        record(PPTRecordType.shape, version: 2, instance: type, LegacyOfficeBytes.u32(1024) + LegacyOfficeBytes.u32(0x0A00))
    }

    /// A placeholder's client data, with what the placeholder is for.
    private static func placeholderData(_ kind: Int?) -> [UInt8] {
        guard let kind else { return [] }
        return container(PPTRecordType.clientData, record(PPTRecordType.placeholderAtom, LegacyOfficeBytes.u32(0) + [UInt8(kind), 0, 0, 0]))
    }

    /// A PowerPoint 2000 tag around a shape's or the document's extra records.
    private static func tag9(_ records: [UInt8]) -> [UInt8] {
        let tag = record(0x0FBA, LegacyOfficeBytes.utf16("___PPT9"))
        return container(0x1388, container(0x138A, tag + record(0x138B, records)))
    }

    /// The records of `shape`.
    static func shapeRecords(_ shape: Shape) -> [UInt8] {
        switch shape {
        case .listText(let index, let placeholder):
            let textbox = container(PPTRecordType.clientTextbox, record(PPTRecordType.outlineTextRefAtom, LegacyOfficeBytes.u32(index)))
            return container(PPTRecordType.shapeContainer, shapeRecord() + placeholderData(placeholder) + textbox)
        case .textbox(let text, let placeholder, let isHidden):
            let textbox = container(PPTRecordType.clientTextbox, textRecords(text))
            let extra = text.styles9.isEmpty ? [] : container(0xF011, tag9(record(0x0FAC, text.styles9)))
            // 0x03BF holds the group flags: hidden, and the bit that says the flag is set here.
            let flags = isHidden ? properties(simple: [(0x03BF, 0x0002_0002)], strings: [], type: PPTRecordType.shapeProperties) : []
            return container(PPTRecordType.shapeContainer, joinedBytes(shapeRecord(type: 202), flags, placeholderData(placeholder), extra, textbox))
        case .described(let description, let isPicture):
            // 0x4104 is the picture's property with its flag for a picture
            // kept in the file; 0x0381 the description.
            let table = properties(
                simple: isPicture ? [(0x4104, 1)] : [(0x0181, 0x00FF_FFFF)],
                strings: description.map { [(0x0381, $0)] } ?? [], type: PPTRecordType.shapeProperties
            )
            return container(PPTRecordType.shapeContainer, shapeRecord(type: 75) + table)
        case .group(let shapes, let description):
            let words = description.map { properties(simple: [], strings: [(0x0381, $0)], type: PPTRecordType.shapeProperties) } ?? []
            let own = container(
                PPTRecordType.shapeContainer, record(0xF009, version: 1, [UInt8](repeating: 0, count: 16)) + shapeRecord(type: 0) + words
            )
            return container(PPTRecordType.groupContainer, own + shapes.flatMap { shapeRecords($0) })
        case .table(let cells, let borderLines):
            // The group's own shape says it is a table, in its third property set.
            let mark = properties(simple: [(0x039F, 0x0001_0001)], strings: [], type: PPTRecordType.tertiaryShapeProperties)
            var children = container(PPTRecordType.shapeContainer, record(0xF009, version: 1, [UInt8](repeating: 0, count: 16)) + shapeRecord(type: 0) + mark)
            for line in 0..<borderLines {
                let anchor = record(PPTRecordType.childAnchor, joinedBytes(
                    LegacyOfficeBytes.u32(100), LegacyOfficeBytes.u32(line * 60), LegacyOfficeBytes.u32(100), LegacyOfficeBytes.u32(line * 60 + 50)
                ))
                children += container(PPTRecordType.shapeContainer, shapeRecord(type: 20) + anchor)
            }
            for cell in cells {
                let anchor = record(PPTRecordType.childAnchor, joinedBytes(
                    LegacyOfficeBytes.u32(cell.left), LegacyOfficeBytes.u32(cell.top), LegacyOfficeBytes.u32(cell.left + 100), LegacyOfficeBytes.u32(cell.top + 50)
                ))
                let textbox = container(PPTRecordType.clientTextbox, textRecords(Text(PPTRawText.otherType, cell.text)))
                children += container(PPTRecordType.shapeContainer, shapeRecord() + anchor + textbox)
            }
            return container(PPTRecordType.groupContainer, children)
        case .raw(let bytes):
            return bytes
        }
    }

    /// A drawing record that holds `shapes` in one group, as a slide's does.
    static func drawing(_ shapes: [Shape]) -> [UInt8] {
        let patriarch = container(PPTRecordType.shapeContainer, record(0xF009, version: 1, [UInt8](repeating: 0, count: 16)) + shapeRecord(type: 0))
        let group = container(PPTRecordType.groupContainer, patriarch + shapes.flatMap { shapeRecords($0) })
        let drawingRecord = record(0xF008, instance: 1, [UInt8](repeating: 0, count: 8))
        return container(PPTRecordType.drawing, container(PPTRecordType.drawingContainer, drawingRecord + group))
    }

    /// The record of `slide`, whose notes page has the identifier `notesIdentifier` (0 for none).
    static func slideRecord(_ slide: Slide, notesIdentifier: Int) -> [UInt8] {
        // The layout (12 bytes), the master's identifier, the notes page's, then flags.
        var children = record(PPTRecordType.slideAtom, version: 2, joinedBytes(
            [UInt8](repeating: 0, count: 12), LegacyOfficeBytes.u32(masterIdentifier(slide.master)), LegacyOfficeBytes.u32(notesIdentifier), [0, 0, 0, 0]
        ))
        if slide.isHidden {
            // The timing, the sound, the effect, then the flags with bit 2 (hidden).
            children += record(PPTRecordType.slideShowSlideInfoAtom, [UInt8](repeating: 0, count: 10) + LegacyOfficeBytes.u16(0x0004) + [0, 0, 0, 0])
        }
        return container(PPTRecordType.slide, children + drawing(slide.shapes) + (slide.footer?.records(instance: 0) ?? []))
    }

    // MARK: The Stream

    /// Where the pieces of a built stream are, for tests that damage it.
    struct Layout {
        /// The offset of each slide's record, by position; nil for a slide without one.
        var slideOffsets: [Int?] = []
        /// The offset of the document record.
        var documentOffset = 0
        /// The offset of the newest edit.
        var editOffset = 0
        /// The offset of the newest persist directory.
        var directoryOffset = 0
    }

    /// A persist directory that lists `offsets` by identifier, one entry each.
    private static func directory(_ offsets: [(identifier: Int, offset: Int)]) -> [UInt8] {
        var data: [UInt8] = []
        for entry in offsets { data += LegacyOfficeBytes.u32(entry.identifier | 1 << 20) + LegacyOfficeBytes.u32(entry.offset) }
        return record(PPTRecordType.persistDirectoryAtom, data)
    }

    /// An edit that names the directory at `directoryOffset` and the edit before it.
    private func edit(directoryOffset: Int, previousEditOffset: Int) -> [UInt8] {
        // The last slide's identifier, the version, the edit before, the directory;
        // then the document's persist identifier, the next free one, the view.
        var data = joinedBytes(
            LegacyOfficeBytes.u32(0), [0, 0, 0, 3], LegacyOfficeBytes.u32(previousEditOffset), LegacyOfficeBytes.u32(directoryOffset),
            LegacyOfficeBytes.u32(1), LegacyOfficeBytes.u32(1000), [0, 0, 0, 0]
        )
        if hasEncryptedEdit { data += LegacyOfficeBytes.u32(999) }
        return Self.record(PPTRecordType.userEditAtom, data)
    }

    /// The persist identifier of the slide at `position`, and of its notes page.
    private func slideIdentifier(_ position: Int) -> Int { 2 + position }
    private func notesPersistIdentifier(_ position: Int) -> Int { 2 + slides.count + position }
    /// The identifier a slide names its notes page by.
    private func notesIdentifier(_ position: Int) -> Int { 0x300 + position }

    /// The PowerPoint Document stream, and where its pieces are.
    func stream() -> (bytes: [UInt8], layout: Layout) {
        var bytes: [UInt8] = []
        var layout = Layout()
        var previousEditOffset = 0

        // The older edit: the stale copies and the slides only it lists.
        var olderEntries: [(identifier: Int, offset: Int)] = []
        var olderOffsets: [Int: Int] = [:]
        for position in slides.indices where staleSlides[position] != nil || slidesOnlyInOlderEdit.contains(position) {
            let slide = staleSlides[position] ?? slides[position]
            olderEntries.append((slideIdentifier(position), bytes.count))
            olderOffsets[position] = bytes.count
            bytes += Self.slideRecord(slide, notesIdentifier: 0)
        }
        if !olderEntries.isEmpty {
            let directoryOffset = bytes.count
            bytes += Self.directory(olderEntries)
            previousEditOffset = bytes.count
            bytes += edit(directoryOffset: directoryOffset, previousEditOffset: 0)
        }

        // The newest edit: every other slide, the notes pages, the document.
        var entries: [(identifier: Int, offset: Int)] = []
        for (position, slide) in slides.enumerated() {
            if slidesOnlyInOlderEdit.contains(position) {
                layout.slideOffsets.append(olderOffsets[position])
                continue
            }
            guard slide.hasRecord else {
                layout.slideOffsets.append(nil)
                continue
            }
            layout.slideOffsets.append(bytes.count)
            entries.append((slideIdentifier(position), bytes.count))
            bytes += Self.slideRecord(slide, notesIdentifier: slide.notesShapes == nil ? 0 : notesIdentifier(position))
        }
        for (position, slide) in slides.enumerated() {
            guard let notesShapes = slide.notesShapes else { continue }
            entries.append((notesPersistIdentifier(position), bytes.count))
            bytes += Self.container(PPTRecordType.notes, Self.drawing(notesShapes))
        }

        // The masters, and the list that names them.
        var masterList: [UInt8] = []
        for (position, master) in masters.enumerated() {
            entries.append((500 + position, bytes.count))
            bytes += Self.masterRecord(master)
            masterList += Self.record(PPTRecordType.slidePersistAtom, joinedBytes(
                LegacyOfficeBytes.u32(500 + position), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0),
                LegacyOfficeBytes.u32(Self.masterIdentifier(position)), LegacyOfficeBytes.u32(0)
            ))
        }

        // The document record: its atom, then the lists of slides and notes.
        var slideList: [UInt8] = []
        var outline: [UInt8] = []
        var notesList: [UInt8] = []
        for (position, slide) in slides.enumerated() {
            // The persist identifier, flags, a count of texts, the slide's identifier, a reserved field.
            slideList += Self.record(PPTRecordType.slidePersistAtom, joinedBytes(
                LegacyOfficeBytes.u32(slideIdentifier(position)), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(slide.listTexts.count),
                LegacyOfficeBytes.u32(0x100 + position), LegacyOfficeBytes.u32(0)
            ))
            slideList += slide.listTexts.flatMap { Self.textRecords($0) }
            for (index, text) in slide.listTexts.enumerated() where !text.styles9.isEmpty {
                let header = LegacyOfficeBytes.u32(0x100 + position) + LegacyOfficeBytes.u32(text.type)
                outline += Self.record(0x0FAF, instance: index, header) + Self.record(0x0FAC, text.styles9)
            }
            if slide.notesShapes != nil {
                notesList += Self.record(PPTRecordType.slidePersistAtom, joinedBytes(
                    LegacyOfficeBytes.u32(notesPersistIdentifier(position)), LegacyOfficeBytes.u32(0), LegacyOfficeBytes.u32(0),
                    LegacyOfficeBytes.u32(notesIdentifier(position)), LegacyOfficeBytes.u32(0)
                ))
            }
        }
        // The DocumentAtom: sizes and zoom (24 bytes), two masters' identifiers, the first slide's number, the rest.
        let documentAtom = Self.record(
            PPTRecordType.documentAtom, version: 1,
            [UInt8](repeating: 0, count: 32) + LegacyOfficeBytes.u16(firstSlideNumber) + [0, 0, 0, 0, 0, 0]
        )
        layout.documentOffset = bytes.count
        entries.append((1, bytes.count))
        var documentChildren = documentAtom + drawingGroup + Self.container(PPTRecordType.slideListWithText, instance: 0, slideList)
        if !outline.isEmpty { documentChildren += Self.container(0x07D0, Self.tag9(Self.container(0x0FAE, outline))) }
        if !documentStyles.isEmpty { documentChildren += Self.container(0x03F2, documentStyles.flatMap { Self.masterStyle($0) }) }
        if !masterList.isEmpty { documentChildren += Self.container(PPTRecordType.slideListWithText, instance: 1, masterList) }
        if !notesList.isEmpty { documentChildren += Self.container(PPTRecordType.slideListWithText, instance: 2, notesList) }
        if let usualFooter { documentChildren += usualFooter.records(instance: 3) }
        bytes += Self.container(PPTRecordType.document, documentChildren)

        layout.directoryOffset = bytes.count
        bytes += Self.directory(entries)
        layout.editOffset = bytes.count
        bytes += edit(directoryOffset: layout.directoryOffset, previousEditOffset: previousEditOffset)
        return (bytes, layout)
    }

    /// The Current User stream for a document whose newest edit is at `editOffset`.
    func currentUser(editOffset: Int) -> [UInt8] {
        // The atom's size, the token, the edit's offset, then the user's name fields.
        let token = hasEncryptedToken ? 0xF3D1_C4DF : 0xE391_C05F
        let data = joinedBytes(
            LegacyOfficeBytes.u32(0x14), LegacyOfficeBytes.u32(token), LegacyOfficeBytes.u32(editOffset), [0, 0, 0xF4, 0x03, 3, 0, 0, 0]
        )
        return Self.record(0x0FF6, data)
    }

    /// The presentation as a compound file.
    func file() -> Data {
        let built = stream()
        return Self.file(document: built.bytes, currentUser: hasCurrentUser ? currentUser(editOffset: built.layout.editOffset) : nil)
    }

    /// A compound file that holds the document stream `document` and, when
    /// given, the Current User stream.
    static func file(document: [UInt8], currentUser: [UInt8]?) -> Data {
        var builder = CompoundFileBuilder()
        builder.streams = [("PowerPoint Document", document)]
        if let currentUser { builder.streams.append(("Current User", currentUser)) }
        return builder.build().data
    }
}
