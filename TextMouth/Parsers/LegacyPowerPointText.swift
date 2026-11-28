import Foundation

// MARK: - One Text

/// The text of one text box or placeholder of a legacy PowerPoint slide, as
/// its records hold it: what kind of text it is, its characters, and what
/// its style record says of each paragraph.
struct PPTRawText: Equatable, Sendable {
    /// The number a TextHeaderAtom gives the text's kind ([MS-PPT] 2.13.33).
    var typeNumber = PPTRawText.otherType
    /// The characters, as UTF-16 code units.
    var units: [UInt16] = []
    /// The data of the text's StyleTextPropAtom in the stream, when it has one.
    var styleRange: Range<Int>?
    /// The positions of the characters that stand for a field (a slide
    /// number, a date, a footer): a placeholder character, not text.
    var fieldPositions: Set<Int> = []

    /// The kinds of text.
    static let titleType = 0
    static let bodyType = 1
    static let notesType = 2
    static let otherType = 4
    static let centerBodyType = 5
    static let centerTitleType = 6
    static let halfBodyType = 7
    static let quarterBodyType = 8

    /// What the text is on its slide.
    var kind: LegacyPowerPointDeck.TextKind {
        switch typeNumber {
        case Self.titleType, Self.centerTitleType: return .title
        case Self.bodyType, Self.halfBodyType, Self.quarterBodyType: return .body
        case Self.centerBodyType: return .centerBody
        case Self.notesType: return .notes
        default: return .other
        }
    }
}

// MARK: - Reading Text Records

/// Reads the text records of a legacy PowerPoint file: the run of records
/// after a slide's entry in the document's slide list, and the records in a
/// shape's text box.
enum PPTTextRecords {

    /// The most texts read from one run of records. A slide's entry in the
    /// document's list holds 8 at most ([MS-PPT] 2.4.14.5) and a text box
    /// one; a header with no text is 8 bytes in the file and 48 here.
    static let maximumTexts = 1024

    /// The texts in `records`, in order. A TextHeaderAtom begins a text; the
    /// TextCharsAtom (UTF-16) or TextBytesAtom (one byte a character, the
    /// low byte of its code unit) after it holds the characters, a
    /// StyleTextPropAtom its paragraphs' styles, and a field record the
    /// position of a placeholder character.
    ///
    /// No more than `maximumTexts` texts are read, and a field's position is
    /// kept only when it is one of the text's characters, so what is kept
    /// is never more than a few times the records' own bytes.
    static func texts(in records: some Sequence<PPTRecord>, of stream: PPTRecordStream) -> [PPTRawText] {
        var texts: [PPTRawText] = []
        for record in records {
            let bytes = stream.bytes
            switch record.type {
            case PPTRecordType.textHeaderAtom:
                guard texts.count < maximumTexts else { return texts }
                var text = PPTRawText()
                if record.length >= 4, let type = try? bytes.u32(record.dataOffset) { text.typeNumber = type }
                texts.append(text)
            case PPTRecordType.textCharsAtom where !texts.isEmpty:
                var units: [UInt16] = []
                units.reserveCapacity(record.length / 2)
                for index in 0..<record.length / 2 {
                    let offset = record.dataOffset + index * 2
                    units.append(UInt16(bytes.bytes[offset]) | UInt16(bytes.bytes[offset + 1]) << 8)
                }
                texts[texts.count - 1].units = units
            case PPTRecordType.textBytesAtom where !texts.isEmpty:
                texts[texts.count - 1].units = bytes.bytes[record.dataRange].map { UInt16($0) }
            case PPTRecordType.styleTextPropAtom where !texts.isEmpty:
                texts[texts.count - 1].styleRange = record.dataRange
            case let type where PPTRecordType.fieldAtoms.contains(type) && !texts.isEmpty && record.length >= 4:
                // A field's record comes after its text's characters.
                if let position = try? bytes.u32(record.dataOffset), position < texts[texts.count - 1].units.count {
                    texts[texts.count - 1].fieldPositions.insert(position)
                }
            default:
                break
            }
        }
        return texts
    }

    // MARK: Paragraphs

    /// The paragraph end and the line break inside a paragraph.
    private static let paragraphEnd: UInt16 = 0x000D
    private static let lineBreak: UInt16 = 0x000B

    /// The paragraphs of `text` that hold words. A paragraph ends at a
    /// carriage return; a line break inside one reads as a space, a field's
    /// placeholder character is left out, and so is any other control
    /// character. Each paragraph takes its level and its bullet from the
    /// text's style record, when that record can be read.
    static func paragraphs(of text: PPTRawText, in stream: PPTRecordStream) -> [LegacyPowerPointDeck.Paragraph] {
        let styles = text.styleRange.map { paragraphStyles(in: $0, of: stream.bytes, characterCount: text.units.count + 1) } ?? []
        var paragraphs: [LegacyPowerPointDeck.Paragraph] = []
        var styleIndex = 0
        var start = 0
        // One pass over the characters, with a last empty step for the
        // paragraph that no carriage return ends.
        for end in 0...text.units.count where end == text.units.count || text.units[end] == paragraphEnd {
            var units: [UInt16] = []
            for position in start..<end where !text.fieldPositions.contains(position) {
                let unit = text.units[position]
                if unit == lineBreak || unit == 0x0009 || unit == 0x00A0 {
                    units.append(0x0020)
                } else if unit >= 0x0020 && unit != 0x007F {
                    units.append(unit)
                }
            }
            let words = String(decoding: units, as: UTF16.self)
                .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            if !words.isEmpty {
                // The style run that covers the paragraph's first character.
                while styleIndex < styles.count, styles[styleIndex].end <= start { styleIndex += 1 }
                let style = styleIndex < styles.count ? styles[styleIndex] : nil
                paragraphs.append(LegacyPowerPointDeck.Paragraph(text: words, level: style?.level ?? 0, hasBullet: style?.hasBullet))
            }
            start = end + 1
        }
        return paragraphs
    }

    // MARK: Paragraph Styles

    /// What a style record says of a run of paragraphs.
    private struct ParagraphStyle {
        /// The position after the run's last character.
        let end: Int
        /// The indent level, 0 to 4.
        let level: Int
        /// Whether the paragraphs have a bullet, when the run says.
        let hasBullet: Bool?
    }

    /// The bits of a paragraph run's mask ([MS-PPT] 2.9.20), and how many
    /// bytes the field each one announces takes, in the order of the fields.
    private static let bulletFlagsMask = 0x0000_000F
    private static let fixedFields: [(mask: Int, length: Int)] = [
        (0x0000_0080, 2), // bullet character
        (0x0000_0010, 2), // bullet font
        (0x0000_0040, 2), // bullet size
        (0x0000_0020, 4), // bullet colour
        (0x0000_0800, 2), // alignment
        (0x0000_1000, 2), // line spacing
        (0x0000_2000, 2), // space before
        (0x0000_4000, 2), // space after
        (0x0000_0100, 2), // left margin
        (0x0000_0400, 2), // indent
        (0x0000_8000, 2), // default tab size
    ]
    private static let tabStopsMask = 0x0010_0000
    private static let fieldsAfterTabStops: [(mask: Int, length: Int)] = [
        (0x0001_0000, 2), // font alignment
        (0x000E_0000, 2), // wrapping flags
        (0x0020_0000, 2), // text direction
    ]

    /// The paragraph runs at the start of a StyleTextPropAtom's data in
    /// `range`: each a count of characters, an indent level, a mask, and the
    /// fields the mask announces. The runs cover `characterCount` characters
    /// (the text's and one more). A record that does not fit is read as far
    /// as it fits: the paragraphs after that have no style.
    private static func paragraphStyles(in range: Range<Int>, of bytes: OLEBytes, characterCount: Int) -> [ParagraphStyle] {
        var styles: [ParagraphStyle] = []
        var position = range.lowerBound
        var covered = 0
        do {
            while covered < characterCount, range.upperBound - position >= 10 {
                let count = try bytes.u32(position)
                let level = try bytes.u16(position + 4)
                let mask = try bytes.u32(position + 6)
                position += 10
                var hasBullet: Bool?
                if mask & bulletFlagsMask != 0 {
                    let flags = try bytes.u16(position)
                    if mask & 0x01 != 0 { hasBullet = flags & 0x01 != 0 }
                    position += 2
                }
                for field in fixedFields where mask & field.mask != 0 { position += field.length }
                if mask & tabStopsMask != 0 { position += 2 + 4 * (try bytes.u16(position)) }
                for field in fieldsAfterTabStops where mask & field.mask != 0 { position += field.length }
                guard position <= range.upperBound, count > 0 else { break }
                covered += count
                styles.append(ParagraphStyle(end: covered, level: min(level, 4), hasBullet: hasBullet))
            }
        } catch {
            // What was read before the damage stands.
        }
        return styles
    }
}
