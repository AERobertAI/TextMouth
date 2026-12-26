import Foundation
import TextMouthBase

// MARK: - The Descriptions of a Word 97-2003 Document's Pictures

/// What the pictures and shapes of a Word 97 to 2003 document are read as
/// (DR35): each one's description (`wzDescription`), which Word keeps among
/// the properties of its drawing records ([MS-ODRAW] 2.3.4).
///
/// A picture in the line is the character 0x01, whose run says where in the
/// `Data` stream its `PICF` and drawing record are ([MS-DOC] 2.9.192). A
/// floating one is the character 0x08; the table `PlcfSpaMom` names its
/// shape, whose record is in the drawing group data (`DggInfo`, [MS-DOC]
/// 2.9.171). Damage gives no words, never an error: a description is a help
/// to the listener and not the text. Word 6 and Word 95 keep none.
package struct WordPictures: Sendable {
    /// The `Data` stream, where the pictures in the line are.
    private let data: OLEBytes?
    /// The words of each floating anchor, by the character position of its 0x08.
    private let floating: [Int: [String]]
    /// The words of the pictures in the line read so far, by their place.
    private var inline: [Int: [String]] = [:]
    /// How much of the `Data` stream may still be read. Its pictures lie side by
    /// side, so all of them together are no longer than the stream; damage that
    /// names the same bytes again and again is read no further.
    private var unreadLength: Int

    /// A document with no pictures to read.
    package static let none = WordPictures(data: nil, floating: [:])

    private init(data: OLEBytes?, floating: [Int: [String]]) {
        self.data = data
        self.floating = floating
        unreadLength = data?.count ?? 0
    }

    /// The pictures of the document whose `Data` stream is `data`, whose
    /// floating shapes are anchored as `anchors` (`PlcfSpaMom`) says, and whose
    /// drawing records are `drawings` (`DggInfo`), both ranges of `table`.
    package init(data: OLEBytes?, anchors: Range<Int>?, drawings: Range<Int>?, table: OLEBytes) {
        var floating: [Int: [String]] = [:]
        if let anchors, let drawings {
            var shapes = ShapeCollector(bytes: table)
            shapes.readDrawingGroup(drawings)
            // A PLC of n + 1 positions and n `FSPA`s of 26 bytes, each
            // beginning with its shape's identifier.
            let count = max(0, anchors.count - 4) / 30
            for index in 0..<count {
                guard let position = try? table.u32(anchors.lowerBound + index * 4),
                      let shape = try? table.u32(anchors.lowerBound + (count + 1) * 4 + index * 26),
                      let words = shapes.words[shape] else { continue }
                floating[position] = words
            }
        }
        self.init(data: data, floating: floating)
    }

    /// What the floating shape anchored at `position` is read as.
    package func floatingWords(at position: Int) -> [String] {
        floating[position] ?? []
    }

    /// What the picture in the line whose `PICF` is at `offset` of the `Data`
    /// stream is read as.
    package mutating func inlineWords(at offset: Int) -> [String] {
        if let known = inline[offset] { return known }
        // `PICF`: its whole length, its header's length, and the mapping mode;
        // a linked picture (mode 0x66) has its file's name after the header.
        guard let data, let length = try? data.u32(offset), let header = try? data.u16(offset + 4),
              let mode = try? data.u16(offset + 6), data.contains(offset: offset, length: length),
              length <= unreadLength else { return [] }
        unreadLength -= length
        var start = offset + header
        if mode == 0x66 {
            guard let nameLength = try? data.u8(start) else { return [] }
            start += 1 + nameLength
        }
        var shapes = ShapeCollector(bytes: data)
        let content = start..<max(start, offset + length)
        shapes.embeddedFile = shapes.embeddedFile(in: content)
        shapes.readShapes(content)
        let words = PictureMarkdown.unrepeated(shapes.inOrder)
        inline[offset] = words
        return words
    }
}

// MARK: - The Drawing Records

/// Walks the drawing records of [MS-ODRAW] and gathers what each shape is
/// read as. A record is a version and instance (16 bits), a type, a length,
/// and that many bytes; a container (version 0xF) holds records.
private struct ShapeCollector {
    let bytes: OLEBytes
    /// What each shape that an anchor can name is read as, by its identifier;
    /// a group's holds its own words and then its shapes'.
    var words: [Int: [String]] = [:]
    /// What the shapes read are read as, in order.
    var inOrder: [String] = []
    /// The name of the picture's file, for a picture in the line, which holds
    /// that file itself; nil for the drawings of the document, whose files are
    /// in a list of the whole document.
    var embeddedFile: String?

    /// The record types: the group of drawings, one drawing, a group of
    /// shapes, a shape, the shape's identifier, its properties (and the two
    /// further tables of them), and the mark of a shape with text of its own.
    private enum Kind {
        static let drawingGroup = 0xF000, drawing = 0xF002, shapeGroup = 0xF003, shape = 0xF004
        static let identifier = 0xF00A, textbox = 0xF00D, file = 0xF007
        static let properties: Set<Int> = [0xF00B, 0xF121, 0xF122]
    }
    /// The properties read: the description, the picture's number in the
    /// document's list of files, and the group of yes-or-no properties that
    /// says whether a shape is hidden, or is a line drawn across the page.
    private static let descriptionProperty = 0x381
    private static let fileProperty = 0x104
    private static let flagsProperty = 0x3BF
    /// The kind of shape that is a picture's frame (`msosptPictureFrame`).
    private static let pictureFrame = 75
    /// The properties before the description that hold an array (`IMsoArray`):
    /// a freeform's points and what goes with them, a fill's colors, a line's dashes.
    private static let arrayProperties: Set<Int> = [0x145, 0x146, 0x151, 0x152, 0x155, 0x156, 0x157, 0x197, 0x1CF]
    /// The deepest nesting of groups followed.
    private static let deepestGroup = 64
    /// How deep the shapes lie that an anchor names: in the group of all shapes,
    /// in the drawing. The members of their groups have no anchor of their own.
    private static let anchoredDepth = 2
    /// The most characters of one description read.
    private static let longestDescription = 16_384

    /// One record: its type, and where its content lies.
    private struct Record {
        var kind: Int
        var content: Range<Int>
    }

    /// The records that fill `range`, up to the first that does not fit.
    private func records(in range: Range<Int>) -> [Record] {
        var found: [Record] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound, let kind = try? bytes.u16(offset + 2), let length = try? bytes.u32(offset + 4),
              length <= range.upperBound - offset - 8, bytes.contains(offset: offset + 8, length: length) {
            found.append(Record(kind: kind, content: offset + 8..<offset + 8 + length))
            offset += 8 + length
        }
        return found
    }

    /// Reads `DggInfo`: the drawing group's record, then for each drawing a
    /// byte that says which story it is, and its record.
    mutating func readDrawingGroup(_ range: Range<Int>) {
        var offset = range.lowerBound
        var isDrawing = false
        while offset + (isDrawing ? 9 : 8) <= range.upperBound {
            let start = offset + (isDrawing ? 1 : 0)
            guard let length = try? bytes.u32(start + 4), length <= range.upperBound - start - 8 else { return }
            if isDrawing { readShapes(start..<start + 8 + length) }
            offset = start + 8 + length
            isDrawing = true
        }
    }

    /// Reads the shapes among the records of `range`.
    mutating func readShapes(_ range: Range<Int>, depth: Int = 0) {
        guard depth < Self.deepestGroup else { return }
        for record in records(in: range) {
            switch record.kind {
            case Kind.drawing:
                readShapes(record.content, depth: depth + 1)
            case Kind.shapeGroup:
                // The first shape of a group stands for the group itself.
                let group = records(in: record.content).first { $0.kind == Kind.shape }
                let identifier = group.flatMap { self.identifier(of: $0) }
                let first = inOrder.count
                readShapes(record.content, depth: depth + 1)
                if let identifier, depth <= Self.anchoredDepth {
                    words[identifier] = PictureMarkdown.unrepeated(Array(inOrder[first...]))
                }
            case Kind.shape:
                readShape(record)
            default:
                break
            }
        }
    }

    /// The name of the picture file that the records in `range` hold
    /// (`OfficeArtFBSE`): the digest the file gives it, in hexadecimal digits;
    /// empty when there is none.
    func embeddedFile(in range: Range<Int>) -> String {
        guard let file = records(in: range).first(where: { $0.kind == Kind.file }) else { return "" }
        let digest = (0..<16).compactMap { try? bytes.u8(file.content.lowerBound + 2 + $0) }
        guard digest.count == 16, digest.contains(where: { $0 != 0 }) else { return "" }
        return digest.map { String($0, radix: 16) }.joined(separator: "-")
    }

    /// The identifier of the shape `record`.
    private func identifier(of record: Record) -> Int? {
        records(in: record.content).first { $0.kind == Kind.identifier }.flatMap { try? bytes.u32($0.content.lowerBound) }
    }

    /// What the properties of one shape say.
    private struct Properties {
        var description = ""
        /// The number of the picture's file, in the document's list.
        var file: Int?
        var isHidden = false
        /// Whether it is a line drawn across the page, whatever draws it.
        var isRule = false
    }

    /// Reads one shape: its description, unless it is hidden, or has text of
    /// its own, which is read instead. A picture without one says so (FR62).
    private mutating func readShape(_ record: Record) {
        let parts = records(in: record.content)
        guard !parts.contains(where: { $0.kind == Kind.textbox }) else { return }
        var shape = Properties()
        for part in parts where Kind.properties.contains(part.kind) {
            readProperties(part.content, count: instance(before: part.content), into: &shape)
        }
        // The identifier's record has the kind of shape for its instance.
        let isPicture = parts.contains { $0.kind == Kind.identifier && instance(before: $0.content) == Self.pictureFrame }
        let file = embeddedFile ?? shape.file.map { "blip\($0)" } ?? ""
        let said = shape.isHidden ? "" : PictureMarkdown.words(
            description: shape.description, picture: isPicture && !shape.isRule ? file : nil
        )
        guard !said.isEmpty else { return }
        inOrder.append(said)
        if let identifier = identifier(of: record) { words[identifier] = [said] }
    }

    /// The instance of the record whose content is `content`: the number of
    /// properties of a property table.
    private func instance(before content: Range<Int>) -> Int {
        ((try? bytes.u16(content.lowerBound - 8)) ?? 0) >> 4
    }

    /// Reads a property table: `count` entries of an identifier and a value,
    /// then the data of the complex ones (the identifier's top bit; the value
    /// is then the data's length) in the same order.
    private func readProperties(_ range: Range<Int>, count: Int, into shape: inout Properties) {
        var complex = range.lowerBound + count * 6
        guard complex <= range.upperBound else { return }
        for index in 0..<count {
            let entry = range.lowerBound + index * 6
            guard let identifier = try? bytes.u16(entry), let value = try? bytes.u32(entry + 2) else { return }
            let property = identifier & 0x3FFF
            if identifier & 0x8000 != 0 {
                let length = value + (Self.arrayProperties.contains(property) ? uncountedHeader(at: complex, length: value) : 0)
                guard length <= range.upperBound - complex else { return }
                if property == Self.descriptionProperty {
                    shape.description = text(complex..<complex + length)
                }
                complex += length
            } else if property == Self.fileProperty {
                shape.file = value
            } else if property == Self.flagsProperty {
                // The bits "hidden" and "horizontal rule" count only when their
                // "use" bits are set: Word writes this property in a further
                // table too, for other bits.
                if value & 0x0002_0000 != 0 { shape.isHidden = value & 0x0000_0002 != 0 }
                if value & 0x0800_0000 != 0 { shape.isRule = value & 0x0000_0800 != 0 }
            }
        }
    }

    /// The length of the header of the array at `offset`, when the `length`
    /// stated for it is that of its elements alone, as some writers have it:
    /// how many there are, how many there is room for, and the size of one
    /// (0xFFF0 stands for 4).
    private func uncountedHeader(at offset: Int, length: Int) -> Int {
        guard length > 0, let count = try? bytes.u16(offset), let size = try? bytes.u16(offset + 4) else { return 0 }
        return count * (size == 0xFFF0 ? 4 : size) == length ? 6 : 0
    }

    /// The UTF-16 text of `range`, without its terminating null.
    private func text(_ range: Range<Int>) -> String {
        var units: [UInt16] = []
        for offset in stride(from: range.lowerBound, to: range.upperBound - 1, by: 2).prefix(Self.longestDescription) {
            guard let unit = try? bytes.u16(offset), unit != 0 else { break }
            units.append(UInt16(unit))
        }
        return String(decoding: units, as: UTF16.self)
    }
}
