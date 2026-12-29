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

    /// Word and PowerPoint use the same OfficeArt record header. Walk
    /// the checked sequence without allocating a list of every sibling.
    private func records(in range: Range<Int>) -> PPTRecordSequence {
        PPTRecordStream(bytes: bytes).records(in: range)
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
            switch record.type {
            case Kind.drawing:
                readShapes(record.dataRange, depth: depth + 1)
            case Kind.shapeGroup:
                // The first shape of a group stands for the group itself.
                let group = records(in: record.dataRange).first { $0.type == Kind.shape }
                let identifier = group.flatMap { self.identifier(of: $0) }
                let first = inOrder.count
                readShapes(record.dataRange, depth: depth + 1)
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
        guard let file = records(in: range).first(where: {
            $0.type == Kind.file || (PictureMarkdown.includeNames && (0xF018...0xF117).contains($0.type))
        }) else { return "" }
        // An offset is unambiguous even when a producer supplies no UID.
        // Ordinary imports keep the name they have always written.
        if PictureMarkdown.includeNames { return "inline\(file.dataOffset - PPTRecordStream.headerLength)" } // l10n: no (record offset)
        let digest = (0..<16).compactMap { try? bytes.u8(file.dataOffset + 2 + $0) }
        guard digest.count == 16, digest.contains(where: { $0 != 0 }) else { return "" }
        return digest.map { String($0, radix: 16) }.joined(separator: "-")
    }

    /// The identifier of the shape `record`.
    private func identifier(of record: PPTRecord) -> Int? {
        records(in: record.dataRange).first { $0.type == Kind.identifier }.flatMap { try? bytes.u32($0.dataRange.lowerBound) }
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
    private mutating func readShape(_ record: PPTRecord) {
        let parts = records(in: record.dataRange)
        guard !parts.contains(where: { $0.type == Kind.textbox }) else { return }
        var shape = Properties()
        for part in parts where Kind.properties.contains(part.type) {
            readProperties(part.dataRange, count: part.instance, into: &shape)
        }
        // The identifier's record has the kind of shape for its instance.
        let isPicture = parts.contains { $0.type == Kind.identifier && $0.instance == Self.pictureFrame }
        let file = embeddedFile ?? shape.file.map { "blip\($0)" } ?? ""
        let said = shape.isHidden ? "" : PictureMarkdown.words(
            description: shape.description, picture: isPicture && !shape.isRule ? file : nil
        )
        guard !said.isEmpty else { return }
        inOrder.append(said)
        if let identifier = identifier(of: record) { words[identifier] = [said] }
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

/// Word 97 and PowerPoint 97 share OfficeArt pictures. Reuse the
/// presentation reader's checked record ranges for both. Never follow
/// a linked file or a chain of references to other records.
package struct OfficeArtPictures: BookPictureSource {
    private var inline: PPTRecordStream?
    private var table: PPTRecordStream?
    private var delayed: PPTRecordStream?
    private var files: [PPTRecord] = []

    /// Find the current document's drawing group. Keep the streams
    /// within a single document budget even if their sectors overlap.
    package init(at url: URL, slides: Bool = false) throws {
        let file = try CompoundFile(DocumentByteLimit.contents(of: url))
        let names = slides ? ["PowerPoint Document", "Current User", "Pictures"] : ["WordDocument", "0Table", "1Table", "Data"] // l10n: no (stream names)
        var left = Int(EPUBPictures.maximumPictureBytes)
        for name in names {
            guard let size = file.entry(named: name)?.size else { continue }
            guard size <= left else { throw DocumentTooLargeError(limit: EPUBPictures.maximumPictureBytes) }
            left -= size
        }
        let drawings: Range<Int>?
        let stream: PPTRecordStream
        if slides {
            let (records, _, document) = try LegacyPowerPointDeck.records(in: file)
            stream = records
            drawings = records.records(in: document.dataRange).first { $0.type == 0x040B }?.dataRange
            delayed = try file.stream(named: "Pictures").map { PPTRecordStream(bytes: OLEBytes($0)) } // l10n: no (stream name)
        } else {
            guard let data = try file.stream(named: "WordDocument") else { return } // l10n: no (stream name)
            let document = OLEBytes(data)
            guard try WordFileInformationBlock.layouts(of: document).contains(.modern) else { return }
            let fib = try WordFileInformationBlock.read(from: document, as: .modern)
            guard !fib.isEncrypted else { throw PasswordProtectedDocument() }
            inline = try file.stream(named: "Data").map { PPTRecordStream(bytes: OLEBytes($0)) } // l10n: no (stream name)
            guard let contents = try file.stream(named: fib.tableStreamName) else { return }
            stream = PPTRecordStream(bytes: OLEBytes(contents))
            drawings = try? fib.range(of: .drawings, in: stream.bytes)
            delayed = PPTRecordStream(bytes: document)
        }
        guard let drawings, let group = stream.records(in: drawings).first(where: { $0.type == 0xF000 }),
              let store = stream.records(in: group.dataRange).first(where: { $0.type == 0xF001 }) else { return }
        table = stream
        // The store's count is a twelve-bit record instance.
        files = Array(stream.records(in: store.dataRange).prefix(4_095))
    }

    /// The stored keys are local IDs, never URLs.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        EPUBPictures.hasScheme(source) ? nil : source
    }

    /// A floating shape numbers the files from one. A Word picture in
    /// the line points straight into the Data stream. An older edited
    /// text can still name the entry by its sixteen-byte identifier.
    package func bytes(atPath path: String) -> Data? {
        if path.hasPrefix("blip"), let number = Int(path.dropFirst(4)), number > 0, number <= files.count, let table {
            return picture(files[number - 1], in: table)
        }
        guard let inline else { return nil }
        let offset: Int
        if path.hasPrefix("inline"), let position = Int(path.dropFirst(6)) {
            offset = position
        } else {
            guard path.utf8.count <= 47 else { return nil }
            let parts = path.split(separator: "-")
            let id = parts.compactMap { UInt8($0, radix: 16) }
            guard parts.count == 16, id.count == 16, let uid = inline.bytes.bytes.firstRange(of: id) else { return nil }
            offset = uid.lowerBound - 10
        }
        guard let record = try? inline.record(at: offset, limit: inline.bytes.count) else { return nil }
        return picture(record, in: inline)
    }

    /// An OfficeArtFBSE has a 36-byte prefix, a counted name, then
    /// either the picture itself or its offset in the delay stream.
    private func picture(_ entry: PPTRecord, in stream: PPTRecordStream) -> Data? {
        guard entry.type == 0xF007 else { return raster(entry, in: stream) }
        let start = entry.dataOffset
        guard entry.length >= 36, let name = try? stream.bytes.u8(start + 33),
              let size = try? stream.bytes.u32(start + 20), size <= EPUBPictures.maximumPictureBytes,
              name <= entry.length - 36 else { return nil }
        let embedded = start + 36 + name
        if embedded < entry.nextOffset {
            guard size == entry.nextOffset - embedded,
                  let record = try? stream.record(at: embedded, limit: entry.nextOffset),
                  record.nextOffset == entry.nextOffset else { return nil }
            return raster(record, in: stream)
        }
        guard let delayed, let offset = try? stream.bytes.u32(start + 28),
              let record = try? delayed.record(at: offset, limit: delayed.bytes.count),
              record.nextOffset - offset == size else { return nil }
        return raster(record, in: delayed)
    }

    /// JPEG, PNG and TIFF have one or two UIDs followed by a tag
    /// ([MS-ODRAW] 2.2.27–30). Count metafiles as unreadable.
    private func raster(_ record: PPTRecord, in stream: PPTRecordStream) -> Data? {
        let header = record.instance.isMultiple(of: 2) ? 17 : 33
        guard [0xF01D, 0xF01E, 0xF029, 0xF02A].contains(record.type), record.length > header,
              let bytes = try? stream.bytes.slice(offset: record.dataOffset + header, length: record.length - header)
        else { return nil }
        return Data(bytes)
    }
}
