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

    /// A document with no pictures to read.
    package static let none = WordPictures(data: nil, floating: [:])

    private init(data: OLEBytes?, floating: [Int: [String]]) {
        self.data = data
        self.floating = floating
    }

    /// The pictures of the document whose `Data` stream is `data`, whose
    /// floating shapes are anchored as `anchors` (`PlcfSpaMom`) says, and whose
    /// drawing records are `drawings` (`DggInfo`), both ranges of `table`.
    package init(data: OLEBytes?, anchors: Range<Int>?, drawings: Range<Int>?, table: OLEBytes) {
        self.data = data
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
        self.floating = floating
    }

    /// What the floating shape anchored at `position` is read as.
    package func floatingWords(at position: Int) -> [String] {
        floating[position] ?? []
    }

    /// What the picture in the line whose `PICF` is at `offset` of the `Data`
    /// stream is read as.
    package func inlineWords(at offset: Int) -> [String] {
        // `PICF`: its whole length, its header's length, and the mapping mode;
        // a linked picture (mode 0x66) has its file's name after the header.
        guard let data, let length = try? data.u32(offset), let header = try? data.u16(offset + 4),
              let mode = try? data.u16(offset + 6), data.contains(offset: offset, length: length) else { return [] }
        var start = offset + header
        if mode == 0x66 {
            guard let nameLength = try? data.u8(start) else { return [] }
            start += 1 + nameLength
        }
        var shapes = ShapeCollector(bytes: data)
        shapes.readShapes(start..<max(start, offset + length))
        return PictureMarkdown.unrepeated(shapes.inOrder)
    }
}

// MARK: - The Drawing Records

/// Walks the drawing records of [MS-ODRAW] and gathers what each shape is
/// read as. A record is a version and instance (16 bits), a type, a length,
/// and that many bytes; a container (version 0xF) holds records.
private struct ShapeCollector {
    let bytes: OLEBytes
    /// What each shape is read as, by its identifier; a group's holds its own
    /// words and then its shapes'.
    var words: [Int: [String]] = [:]
    /// What the shapes read are read as, in order.
    var inOrder: [String] = []

    /// The record types: the group of drawings, one drawing, a group of
    /// shapes, a shape, the shape's identifier, its properties (and the two
    /// further tables of them), and the mark of a shape with text of its own.
    private enum Kind {
        static let drawingGroup = 0xF000, drawing = 0xF002, shapeGroup = 0xF003, shape = 0xF004
        static let identifier = 0xF00A, textbox = 0xF00D
        static let properties: Set<Int> = [0xF00B, 0xF121, 0xF122]
    }
    /// The properties read: the description, and the group of yes-or-no
    /// properties that says whether a shape is hidden.
    private static let descriptionProperty = 0x381
    private static let visibilityProperty = 0x3BF
    /// The deepest nesting of groups followed.
    private static let deepestGroup = 64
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
                if let identifier { words[identifier] = PictureMarkdown.unrepeated(Array(inOrder[first...])) }
            case Kind.shape:
                readShape(record)
            default:
                break
            }
        }
    }

    /// The identifier of the shape `record`.
    private func identifier(of record: Record) -> Int? {
        records(in: record.content).first { $0.kind == Kind.identifier }.flatMap { try? bytes.u32($0.content.lowerBound) }
    }

    /// Reads one shape: its description, unless it is hidden, or has text of
    /// its own, which is read instead.
    private mutating func readShape(_ record: Record) {
        let parts = records(in: record.content)
        guard !parts.contains(where: { $0.kind == Kind.textbox }) else { return }
        var description = ""
        var isHidden = false
        for part in parts where Kind.properties.contains(part.kind) {
            readProperties(part.content, count: instance(before: part.content), description: &description, isHidden: &isHidden)
        }
        let said = isHidden ? "" : PictureMarkdown.words(description: description)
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
    private func readProperties(_ range: Range<Int>, count: Int, description: inout String, isHidden: inout Bool) {
        var complex = range.lowerBound + count * 6
        guard complex <= range.upperBound else { return }
        for index in 0..<count {
            let entry = range.lowerBound + index * 6
            guard let identifier = try? bytes.u16(entry), let value = try? bytes.u32(entry + 2) else { return }
            let property = identifier & 0x3FFF
            if identifier & 0x8000 != 0 {
                guard value <= range.upperBound - complex else { return }
                if property == Self.descriptionProperty {
                    description = text(complex..<complex + value)
                }
                complex += value
            } else if property == Self.visibilityProperty {
                // The bit "hidden" counts only when its "use" bit is set.
                isHidden = value & 0x0002_0002 == 0x0002_0002
            }
        }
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
