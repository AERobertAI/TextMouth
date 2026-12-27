import Foundation

// MARK: - One Text

/// The text of one text box or placeholder of a legacy PowerPoint slide, as
/// its records hold it: what kind of text it is, its characters, and what
/// its style record says of each paragraph.
package struct PPTRawText: Equatable, Sendable {
    /// The number a TextHeaderAtom gives the text's kind ([MS-PPT] 2.13.33).
    package var typeNumber = PPTRawText.otherType
    /// The characters, as UTF-16 code units.
    package var units: [UInt16] = []
    /// The data of the text's StyleTextPropAtom in the stream, when it has one.
    package var styleRange: Range<Int>?
    /// Its matching StyleTextProp9Atom, in the document or on the shape.
    var style9Range: Range<Int>?
    /// The positions of the characters that stand for a field (a slide
    /// number, a date, a footer): a placeholder character, not text.
    package var fieldPositions: Set<Int> = []

    /// The kinds of text.
    package static let titleType = 0
    package static let bodyType = 1
    package static let notesType = 2
    package static let otherType = 4
    package static let centerBodyType = 5
    package static let centerTitleType = 6
    package static let halfBodyType = 7
    package static let quarterBodyType = 8

    /// What the text is on its slide.
    package var kind: LegacyPowerPointDeck.TextKind {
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
package enum PPTTextRecords {

    /// The most texts read from one run of records. A slide's entry in the
    /// document's list holds 8 at most ([MS-PPT] 2.4.14.5) and a text box
    /// one; a header with no text is 8 bytes in the file and 48 here.
    package static let maximumTexts = 1024

    /// The texts in `records`, in order. A TextHeaderAtom begins a text; the
    /// TextCharsAtom (UTF-16) or TextBytesAtom (one byte a character, the
    /// low byte of its code unit) after it holds the characters, a
    /// StyleTextPropAtom its paragraphs' styles, and a field record the
    /// position of a placeholder character.
    ///
    /// No more than `maximumTexts` texts are read, and a field's position is
    /// kept only when it is one of the text's characters, so what is kept
    /// is never more than a few times the records' own bytes.
    package static func texts(in records: some Sequence<PPTRecord>, of stream: PPTRecordStream) -> [PPTRawText] {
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
                // The record lies inside the stream, so its characters do.
                texts[texts.count - 1].units = (try? bytes.utf16Units(at: record.dataOffset, count: record.length / 2)) ?? []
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
    /// text's style record, when that record can be read, and a bullet the
    /// record does not speak of from `styles`, the slide's master's.
    package static func paragraphs(
        of text: PPTRawText, in stream: PPTRecordStream, styles masterStyles: PPTMasterStyles? = nil
    ) -> [LegacyPowerPointDeck.Paragraph] {
        var runs = text.styleRange ?? 0..<0
        let styles = paragraphStyles(in: &runs, of: stream.bytes, characterCount: text.units.count + 1)
        var numbering = text.style9Range.map { Numbering(runs: runs, extra: $0, implicit: text.styleRange == nil) }
        var counter = PPTXListCounter()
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
            // Both kinds of run apply at the paragraph's first character.
            while styleIndex < styles.count, styles[styleIndex].end <= start { styleIndex += 1 }
            let style = styleIndex < styles.count ? styles[styleIndex] : nil
            let level = style?.level ?? 0
            let hasBullet = style?.hasBullet ?? masterStyles?.hasBullet(type: text.typeNumber, level: level)
            let automatic = hasBullet == false ? nil : numbering?.bullet(at: start, in: stream.bytes)
            let bullet = automatic ?? (hasBullet == true ? .bulleted : .noBullet)
            let number = numbering == nil || (words.isEmpty && automatic != nil) ? nil : counter.number(of: bullet, atLevel: level)
            if !words.isEmpty {
                paragraphs.append(.init(text: words, level: level, hasBullet: hasBullet, number: number, numberStyle: bullet.numberStyle))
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
    private static func paragraphStyles(in range: inout Range<Int>, of bytes: OLEBytes, characterCount: Int) -> [ParagraphStyle] {
        var styles: [ParagraphStyle] = []
        var position = range.lowerBound
        var covered = 0
        do {
            while covered < characterCount, range.upperBound - position >= 10 {
                let count = try bytes.u32(position)
                let level = try bytes.u16(position + 4)
                let mask = try bytes.u32(position + 6)
                position += 10
                let hasBullet = try passParagraphFields(mask: mask, at: &position, of: bytes)
                guard position <= range.upperBound, count > 0 else { break }
                covered += count
                styles.append(ParagraphStyle(end: covered, level: min(level, 4), hasBullet: hasBullet))
            }
        } catch {
            // What was read before the damage stands.
        }
        // Character runs begin immediately after the last complete paragraph run.
        range = (covered == characterCount ? position : range.upperBound)..<range.upperBound
        return styles
    }

    /// Moves `position` past the fields a paragraph's `mask` announces
    /// ([MS-PPT] 2.9.19, TextPFException), and returns whether they say the
    /// paragraph has a bullet, or nil when they do not say.
    private static func passParagraphFields(mask: Int, at position: inout Int, of bytes: OLEBytes) throws -> Bool? {
        var hasBullet: Bool?
        if mask & bulletFlagsMask != 0 {
            let flags = try bytes.u16(position)
            if mask & 0x01 != 0 { hasBullet = flags & 0x01 != 0 }
            position += 2
        }
        for field in fixedFields where mask & field.mask != 0 { position += field.length }
        if mask & tabStopsMask != 0 { position += 2 + 4 * (try bytes.u16(position)) }
        for field in fieldsAfterTabStops where mask & field.mask != 0 { position += field.length }
        return hasBullet
    }

    // MARK: Automatic numbers

    /// Two forward cursors. Each group of character runs with the same pp9rt
    /// takes one extra style, even when the paragraph runs break elsewhere
    /// ([MS-PPT] 2.9.67). A group number wraps after 15.
    private struct Numbering {
        var runs: Range<Int>
        var extra: Range<Int>
        let implicit: Bool
        var end = 0
        var group: Int?
        var next = 0
        var current: PPTXBullet?

        /// Advance only as far as the first character of this paragraph.
        /// Broken extra formatting must not change the ordinary bullet.
        mutating func bullet(at start: Int, in bytes: OLEBytes) -> PPTXBullet? {
            do {
                // Without explicit character formatting, one group covers all the text.
                if implicit, end == 0 {
                    end = Int.max
                    current = try readStyle(in: bytes)
                }
                while end <= start {
                    var position = runs.lowerBound
                    guard runs.count >= 8 else { return nil }
                    let count = try bytes.u32(position)
                    let mask = try bytes.u32(position + 4)
                    position += 8
                    let flags = mask & 0x3EB7 == 0 ? 0 : try bytes.u16(position)
                    for field in characterFields where mask & field.mask != 0 { position += field.length }
                    guard count > 0, position <= runs.upperBound else { return nil }
                    runs = position..<runs.upperBound
                    end += count
                    let id = (flags >> 10) & 15
                    if group != id {
                        group = id
                        current = nil
                        repeat {
                            guard !extra.isEmpty else { current = nil; return nil }
                            current = try readStyle(in: bytes)
                            next += 1
                        } while (next - 1) % 16 != id
                    }
                }
                return current
            } catch {
                extra = 0..<0
                current = nil
                return nil
            }
        }

        /// Read one StyleTextProp9. Its paragraph mask announces a picture,
        /// an on/off flag and a scheme, in that order. A flag alone counts
        /// from one. Skip the character and language fields to the next style.
        mutating func readStyle(in bytes: OLEBytes) throws -> PPTXBullet? {
            var p = extra.lowerBound
            let mask = try bytes.u32(p)
            p += 4
            if mask & 0x0080_0000 != 0 { p += 2 }
            let hasFlag = mask & 0x0200_0000 != 0
            let hasScheme = mask & 0x0100_0000 != 0
            let enabled = hasFlag ? try bytes.i16(p) == 1 : hasScheme
            if hasFlag { p += 2 }
            let scheme = hasScheme ? try bytes.u16(p) : 3
            let first = hasScheme ? try bytes.i16(p + 2) : 1
            if hasScheme { p += 4 }
            let character = try bytes.u32(p)
            p += 4 + (character & 0x0010_0000 == 0 ? 0 : 4)
            let language = try bytes.u32(p)
            p += 4 + (language & 0x40 == 0 ? 0 : 2) + (language & 0x20 == 0 ? 0 : 4)
            guard p <= extra.upperBound, language & 0x207 == 0 else {
                throw OLEDamage(reason: "invalid extra text style")
            }
            extra = p..<extra.upperBound
            return enabled && first > 0 ? .numbered(scheme: String(scheme), startAt: first) : nil
        }
    }

    // MARK: Master Styles

    /// The bits of a character mask ([MS-PPT] 2.9.13 and 2.9.14) that
    /// announce a field, and the field's length: the style flags (any of
    /// whose bits announce them), the fonts, the size, the colour, the position.
    private static let characterFields: [(mask: Int, length: Int)] = [
        (0x0000_3EB7, 2), (0x0001_0000, 2), (0x0020_0000, 2), (0x0040_0000, 2), (0x0080_0000, 2),
        (0x0002_0000, 2), (0x0004_0000, 4), (0x0008_0000, 2),
    ]

    /// The levels a TextMasterStyleAtom ([MS-PPT] 2.9.35) speaks of bullets
    /// for: whether each has one. The atom's data is `range`, and `type` the
    /// kind of text it styles. A count of levels, then each level's paragraph
    /// and character fields; for the kinds past `otherType`, each level says
    /// its number first. A damaged atom is read as far as it fits.
    package static func masterBullets(in range: Range<Int>, type: Int, of bytes: OLEBytes) -> [Int: Bool] {
        var bullets: [Int: Bool] = [:]
        do {
            guard range.count >= 2 else { return bullets }
            var position = range.lowerBound + 2
            for index in 0..<min(try bytes.u16(range.lowerBound), PPTMasterStyles.levels) {
                var level = index
                if type > PPTRawText.otherType {
                    level = try bytes.u16(position)
                    position += 2
                }
                let mask = try bytes.u32(position)
                position += 4
                let hasBullet = try passParagraphFields(mask: mask, at: &position, of: bytes)
                let characterMask = try bytes.u32(position)
                position += 4
                for field in characterFields where characterMask & field.mask != 0 { position += field.length }
                guard position <= range.upperBound else { break }
                if let hasBullet { bullets[level] = hasBullet }
            }
        } catch {
            // What was read before the damage stands.
        }
        return bullets
    }
}

// MARK: - What a Master Says of Bullets

/// Whether paragraphs that say nothing of bullets themselves have one, by
/// their kind of text and their level: what a slide's main master says, and
/// past it what the document's environment says.
package struct PPTMasterStyles: Equatable, Sendable {
    /// For each kind of text, whether each level that says so has a bullet.
    package typealias Bullets = [Int: [Int: Bool]]

    package var master: Bullets = [:]
    package var document: Bullets = [:]

    package init(master: Bullets = [:], document: Bullets = [:]) {
        self.master = master
        self.document = document
    }

    /// The levels a master styles.
    fileprivate static let levels = 5

    /// Whether a paragraph of the kind `type` at `level` has a bullet, or nil
    /// when nothing says. A level that says nothing takes the level above it;
    /// a half or quarter body or a centred one, what none of its own says,
    /// from the body, and a centred title from the title.
    package func hasBullet(type: Int, level: Int) -> Bool? {
        var types = [type]
        switch type {
        case PPTRawText.centerBodyType, PPTRawText.halfBodyType, PPTRawText.quarterBodyType: types.append(PPTRawText.bodyType)
        case PPTRawText.centerTitleType: types.append(PPTRawText.titleType)
        default: break
        }
        // A file may give any number; PowerPoint has five levels.
        let deepest = min(max(level, 0), Self.levels - 1)
        for type in types {
            for styles in [master, document] {
                for level in stride(from: deepest, through: 0, by: -1) {
                    if let hasBullet = styles[type]?[level] { return hasBullet }
                }
            }
        }
        return nil
    }
}
