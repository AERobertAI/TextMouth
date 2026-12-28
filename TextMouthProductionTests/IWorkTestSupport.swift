import XCTest
import ZIPFoundation
@testable import TextMouthParsers

// MARK: - Building Keynote, Numbers, and Pages Objects for the Tests

/// One field of a protobuf message a test builds.
enum IWorkField {
    /// A varint: an integer, a boolean, or an enumeration.
    case int(Int, UInt64)
    /// A length-delimited field: a string's bytes, a message's, or a buffer's.
    case bytes(Int, [UInt8])
    /// An 8-byte double.
    case double(Int, Double)

    /// A string field.
    static func string(_ number: Int, _ text: String) -> IWorkField {
        .bytes(number, Array(text.utf8))
    }

    /// A nested message.
    static func message(_ number: Int, _ fields: [IWorkField]) -> IWorkField {
        .bytes(number, IWorkFixture.message(fields))
    }

    /// A reference (`TSP.Reference`) to the object `identifier`.
    static func reference(_ number: Int, _ identifier: UInt64) -> IWorkField {
        .message(number, [.int(1, identifier)])
    }
}

/// One object of a document a test builds.
struct IWorkFixtureObject {
    var identifier: UInt64
    var type: Int
    var payload: [UInt8]

    /// The object `identifier`, of `type`, whose message has `fields`.
    init(_ identifier: UInt64, _ type: Int, _ fields: [IWorkField]) {
        self.identifier = identifier
        self.type = type
        payload = IWorkFixture.message(fields)
    }
}

/// Builds the bytes of Keynote, Numbers, and Pages documents in code, for
/// the tests of TextMouth's reader of them: protobuf messages, Snappy
/// blocks, `.iwa` files, and the objects the reader walks. It writes what
/// the reader reads and nothing else, as `Scripts/make-iwork-samples.py`
/// does for the samples.
enum IWorkFixture {

    // MARK: Bytes

    /// `value` as a base-128 varint.
    static func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        repeat {
            let byte = UInt8(value & 0x7F)
            value >>= 7
            bytes.append(value == 0 ? byte : byte | 0x80)
        } while value != 0
        return bytes
    }

    /// `value` as `count` little-endian bytes.
    static func littleEndian(_ value: UInt64, count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
    }

    /// The bytes of a message of `fields`, in order.
    static func message(_ fields: [IWorkField]) -> [UInt8] {
        var bytes: [UInt8] = []
        for field in fields {
            switch field {
            case .int(let number, let value):
                bytes += varint(UInt64(number) << 3) + varint(value)
            case .bytes(let number, let data):
                bytes += varint(UInt64(number) << 3 | 2) + varint(UInt64(data.count)) + data
            case .double(let number, let value):
                bytes += varint(UInt64(number) << 3 | 1) + littleEndian(value.bitPattern, count: 8)
            }
        }
        return bytes
    }

    /// `bytes` as one raw Snappy block of literals only, which every
    /// decoder reads.
    static func snappyLiterals(_ bytes: [UInt8]) -> [UInt8] {
        var block = varint(UInt64(bytes.count))
        var start = 0
        while start < bytes.count {
            // A literal of up to 60 bytes keeps its length in its tag.
            let count = min(bytes.count - start, 60)
            block.append(UInt8(count - 1) << 2)
            block += bytes[start..<(start + count)]
            start += count
        }
        return block
    }

    /// A chunk of an `.iwa` file: the 4-byte header and `block`.
    static func chunk(_ block: [UInt8]) -> [UInt8] {
        [0] + littleEndian(UInt64(block.count), count: 3) + block
    }

    /// The unpacked bytes of `objects`: each an `ArchiveInfo` behind its
    /// length, then its payload.
    static func archives(_ objects: [IWorkFixtureObject]) -> [UInt8] {
        var bytes: [UInt8] = []
        for object in objects {
            let info = message([
                .int(1, object.identifier),
                .message(2, [.int(1, UInt64(object.type)), .int(3, UInt64(object.payload.count))]),
            ])
            bytes += varint(UInt64(info.count)) + info + object.payload
        }
        return bytes
    }

    /// An `.iwa` file of `objects`, in chunks of `chunkSize` unpacked bytes.
    static func iwa(_ objects: [IWorkFixtureObject], chunkSize: Int = 65_536) -> [UInt8] {
        let bytes = archives(objects)
        var file: [UInt8] = []
        var start = 0
        while start < bytes.count {
            let end = min(start + chunkSize, bytes.count)
            file += chunk(snappyLiterals(Array(bytes[start..<end])))
            start = end
        }
        return file
    }

    // MARK: Reading

    /// The words tests read with: English, written out here so that a test
    /// names what it expects, and the United States' numbers and dates.
    static let labels = IWorkLabels(
        tableContinues: "The table continues.",
        sheetContinues: { "Read \($0) rows of the sheet." },
        trueValue: "true",
        falseValue: "false",
        locale: Locale(identifier: "en_US")
    )

    /// The store that holds `objects`.
    static func store(_ objects: [IWorkFixtureObject]) throws -> IWorkObjectStore {
        var store = IWorkObjectStore()
        try store.add(iwa: iwa(objects))
        return store
    }

    /// What a document of `objects` reads as, each block on a line: "H2:
    /// text" for a heading, "P: text" for a paragraph (a line break shown
    /// as " / "), "picture: words" for a picture, "picture without words" for
    /// one its author didn't describe, "slide 3: title" for a slide's
    /// beginning, "notes" for its notes', and "row: Boat: Tern, Oars: 4" for a
    /// row whose columns are named.
    static func lines(_ objects: [IWorkFixtureObject], expecting kind: IWorkKind) throws -> [String] {
        var reader = IWorkContentReader(store: try store(objects), labels: labels)
        return lines(try reader.read(expecting: kind).blocks)
    }

    /// `blocks`, each on a line, as `lines(_:expecting:)` writes them.
    static func lines(_ blocks: [IWorkBlock]) -> [String] {
        blocks.map { block in
            switch block {
            case .heading(let text, let level): return "H\(level): \(text)"
            case .paragraph(let text): return "P: \(text.replacingOccurrences(of: "\n", with: " / "))"
            case .row(let cells, let labels): return "row: \(zip(labels, cells).map(+).joined(separator: ", "))"
            case .slide(let number, let title): return title.isEmpty ? "slide \(number)" : "slide \(number): \(title)"
            case .speakerNotes: return "notes"
            case .picture(let words): return PictureMarkdown.isUnsaid(words) ? "picture without words" : "picture: \(words)"
            }
        }
    }

    // MARK: Texts

    /// An attribute table (`TSWP.ObjectAttributeTable`) in field `number`:
    /// each entry a character index and the object it names, or nil.
    static func attributes(_ number: Int, _ entries: [(Int, UInt64?)]) -> IWorkField {
        .message(number, entries.map { index, object in
            .message(1, [.int(1, UInt64(index))] + (object.map { [.reference(2, $0)] } ?? []))
        })
    }

    /// A text (`TSWP.StorageArchive`, type 2001) with its attribute tables.
    static func storage(
        _ identifier: UInt64,
        _ text: String,
        styles: [(Int, UInt64?)] = [],
        attachments: [(Int, UInt64?)] = [],
        deletions: [(Int, UInt64?)] = []
    ) -> IWorkFixtureObject {
        var fields: [IWorkField] = [.string(3, text)]
        if !styles.isEmpty { fields.append(attributes(5, styles)) }
        if !attachments.isEmpty { fields.append(attributes(9, attachments)) }
        if !deletions.isEmpty { fields.append(attributes(22, deletions)) }
        return IWorkFixtureObject(identifier, 2001, fields)
    }

    /// A paragraph style (type 2022): its style identifier, its parent, and
    /// its outline level, each left out when nil.
    static func paragraphStyle(
        _ identifier: UInt64, styleIdentifier: String? = nil, parent: UInt64? = nil, outline: UInt64? = nil
    ) -> IWorkFixtureObject {
        var base: [IWorkField] = [.string(1, "Style \(identifier)")]
        if let styleIdentifier { base.append(.string(2, styleIdentifier)) }
        if let parent { base.append(.reference(3, parent)) }
        var fields: [IWorkField] = [.message(1, base)]
        if let outline { fields.append(.message(12, [.int(27, outline)])) }
        return IWorkFixtureObject(identifier, 2022, fields)
    }

    /// A text box (`TSWP.ShapeInfoArchive`, type 2011) holding the text
    /// `storage`.
    static func shape(_ identifier: UInt64, storage: UInt64) -> IWorkFixtureObject {
        IWorkFixtureObject(identifier, 2011, [.reference(4, storage)])
    }

    /// A Pages document (type 10000) whose body is the text `body`.
    static func pagesDocument(body: UInt64, floating: UInt64? = nil) -> IWorkFixtureObject {
        IWorkFixtureObject(1, 10_000, [.reference(4, body)] + (floating.map { [.reference(3, $0)] } ?? []))
    }

    // MARK: Slides

    /// A placeholder (type 7) of `kind` holding the text `storage`.
    static func placeholder(_ identifier: UInt64, kind: UInt64, storage: UInt64) -> IWorkFixtureObject {
        IWorkFixtureObject(identifier, 7, [.message(1, [.reference(4, storage)]), .int(2, kind)])
    }

    /// A Keynote document whose show lists `nodes`, or keeps a tree under
    /// `root`.
    static func show(nodes: [UInt64], root: UInt64? = nil) -> [IWorkFixtureObject] {
        var tree: [IWorkField] = nodes.map { .reference(2, $0) }
        if let root { tree.append(.reference(1, root)) }
        return [IWorkFixtureObject(1, 1, [.reference(2, 2)]), IWorkFixtureObject(2, 2, [.message(3, tree)])]
    }

    /// One slide with its node: node `node`, slide `node * 100` (so that
    /// no two slides' objects share a number), a title
    /// placeholder holding `title` (owned unless `ownsTitle` is false), and
    /// the other drawables given.
    static func slide(
        node: UInt64, title: String, ownsTitle: Bool = true, skipped: Bool = false,
        drawables: [UInt64] = [], children: [UInt64] = [], note: UInt64? = nil
    ) -> [IWorkFixtureObject] {
        let slide = node * 100
        var fields: [IWorkField] = [.reference(5, slide + 1)]
        fields += (drawables + (ownsTitle ? [slide + 1] : [])).map { .reference(7, $0) }
        if let note { fields.append(.reference(27, note)) }
        return [
            IWorkFixtureObject(node, 4, children.map { .reference(1, $0) } + [.reference(2, slide), .int(4, skipped ? 1 : 0)]),
            IWorkFixtureObject(slide, 5, fields),
            placeholder(slide + 1, kind: 2, storage: slide + 2),
            storage(slide + 2, title),
        ]
    }

    // MARK: Tables

    /// A version 5 cell record of `type`: the header, and the fields given,
    /// in the mask's order.
    static func cell(
        _ type: UInt8,
        decimal: [UInt8]? = nil,
        double: Double? = nil,
        seconds: Double? = nil,
        string: UInt32? = nil,
        rich: UInt32? = nil,
        numberFormat: UInt32? = nil,
        currencyFormat: UInt32? = nil
    ) -> [UInt8] {
        var mask: UInt64 = 0
        var body: [UInt8] = []
        if let decimal { mask |= 0x1; body += decimal }
        if let double { mask |= 0x2; body += littleEndian(double.bitPattern, count: 8) }
        if let seconds { mask |= 0x4; body += littleEndian(seconds.bitPattern, count: 8) }
        if let string { mask |= 0x8; body += littleEndian(UInt64(string), count: 4) }
        if let rich { mask |= 0x10; body += littleEndian(UInt64(rich), count: 4) }
        if let numberFormat { mask |= 0x2000; body += littleEndian(UInt64(numberFormat), count: 4) }
        if let currencyFormat { mask |= 0x4000; body += littleEndian(UInt64(currencyFormat), count: 4) }
        return [5, type, 0, 0, 0, 0, 0, 0] + littleEndian(mask, count: 4) + body
    }

    /// The 16 bytes of the decimal128 number `coefficient` times ten to the
    /// `exponent`, negative when `negative`.
    static func decimal128(_ coefficient: UInt64, exponent: Int, negative: Bool = false) -> [UInt8] {
        let biased = UInt64(exponent + 6176)
        // The coefficient's low 64 bits, six bytes of zeros, then the
        // exponent's 14 bits from bit 113 on (seven in each of the last two
        // bytes) with the sign above them.
        return littleEndian(coefficient, count: 8) + [UInt8](repeating: 0, count: 6) + [
            UInt8(truncatingIfNeeded: (biased & 0x7F) << 1),
            UInt8(truncatingIfNeeded: biased >> 7) | (negative ? 0x80 : 0),
        ]
    }

    /// A row (`TST.TileRowInfo`) at `index` in its tile: `cells` maps a
    /// column to its record, written into the newer buffer and offsets (6,
    /// 7), or with `old` into the older (3, 4).
    static func row(_ index: Int, _ cells: [Int: [UInt8]], columns: Int, old: Bool = false, wide: Bool = false) -> IWorkField {
        var buffer: [UInt8] = []
        var offsets: [UInt8] = []
        for column in 0..<columns {
            guard let record = cells[column] else {
                offsets += [0xFF, 0xFF]
                continue
            }
            offsets += littleEndian(UInt64(buffer.count / (wide ? 4 : 1)), count: 2)
            buffer += record
        }
        var fields: [IWorkField] = [.int(1, UInt64(index)), .int(2, UInt64(cells.count))]
        fields += old ? [.bytes(3, buffer), .bytes(4, offsets)] : [.bytes(3, []), .bytes(6, buffer), .bytes(7, offsets)]
        if wide { fields.append(.int(8, 1)) }
        return .message(5, fields)
    }

    /// The objects of one table, numbered from `base`: the info (`base`),
    /// the model, the string list, the format list, the rich text list, the
    /// two header buckets, and a tile for each entry of `tiles` (a tile's
    /// number and its rows).
    static func table(
        base: UInt64,
        name: String = "Table",
        nameShown: Bool = false,
        columns: Int,
        rows: Int? = nil,
        tiles: [(number: Int, rows: [IWorkField])],
        tileSize: Int? = nil,
        strings: [UInt32: String] = [:],
        formats: [UInt32: [IWorkField]] = [:],
        richTexts: [UInt32: UInt64] = [:],
        hiddenRows: [Int] = [],
        hiddenColumns: [Int] = [],
        headerRows: Int = 0
    ) -> [IWorkFixtureObject] {
        /// A header bucket hiding `indexes`.
        func bucket(_ identifier: UInt64, _ indexes: [Int]) -> IWorkFixtureObject {
            IWorkFixtureObject(identifier, 6006, indexes.map { .message(2, [.int(1, UInt64($0)), .int(3, 1)]) })
        }
        /// A list of `kind` whose entries hold `field` each.
        func list(_ identifier: UInt64, kind: UInt64, _ entries: [(UInt32, IWorkField)]) -> IWorkFixtureObject {
            IWorkFixtureObject(identifier, 6005, [.int(1, kind)] + entries.map { key, field in
                .message(3, [.int(1, UInt64(key)), .int(2, 1), field])
            })
        }
        var objects: [IWorkFixtureObject] = []
        var tileEntries: [IWorkField] = []
        for (position, tile) in tiles.enumerated() {
            let identifier = base + 10 + UInt64(position)
            tileEntries.append(.message(1, [.int(1, UInt64(tile.number)), .reference(2, identifier)]))
            objects.append(IWorkFixtureObject(identifier, 6002, tile.rows))
        }
        if let tileSize { tileEntries.append(.int(2, UInt64(tileSize))) }
        let rowCount = rows ?? tiles.reduce(0) { $0 + $1.rows.count }
        let dataStore: [IWorkField] = [
            .message(1, [.reference(2, base + 5)]),
            .reference(2, base + 6),
            .message(3, tileEntries),
            .reference(4, base + 2),
            .reference(17, base + 4),
            .reference(22, base + 3),
        ]
        objects += [
            IWorkFixtureObject(base, 6000, [.reference(2, base + 1)]),
            IWorkFixtureObject(base + 1, 6001, [
                .message(4, dataStore), .int(6, UInt64(rowCount)), .int(7, UInt64(columns)),
                .string(8, name), .int(22, nameShown ? 1 : 0),
            ] + (headerRows > 0 ? [.int(9, UInt64(headerRows))] : [])),
            list(base + 2, kind: 1, strings.sorted { $0.key < $1.key }.map { ($0.key, .string(3, $0.value)) }),
            list(base + 3, kind: 2, formats.sorted { $0.key < $1.key }.map { ($0.key, .message(6, $0.value)) }),
            list(base + 4, kind: 8, richTexts.sorted { $0.key < $1.key }.map { ($0.key, .reference(9, $0.value)) }),
            bucket(base + 5, hiddenRows),
            bucket(base + 6, hiddenColumns),
        ]
        return objects
    }

    /// The objects of a table of the words in `rows`, the first `headerRows`
    /// of them its header, numbered from `base` as `table` numbers them. A
    /// cell without words has no record.
    static func table(base: UInt64, words rows: [[String]], headerRows: Int) -> [IWorkFixtureObject] {
        let words = Set(rows.joined()).subtracting([""]).sorted()
        let keys = Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, UInt32($0 + 1)) })
        let columns = rows.map(\.count).max() ?? 0
        let tile = rows.enumerated().map { index, row in
            let cells = row.enumerated().compactMap { column, word in keys[word].map { (column, cell(3, string: $0)) } }
            return self.row(index, Dictionary(uniqueKeysWithValues: cells), columns: columns)
        }
        return table(
            base: base, columns: columns, tiles: [(0, tile)], strings: Dictionary(uniqueKeysWithValues: keys.map { ($1, $0) }),
            headerRows: headerRows
        )
    }

    /// A Numbers document (type 1) of one sheet, named "Sheet", holding the
    /// drawables `drawables`.
    static func numbersDocument(drawables: [UInt64]) -> [IWorkFixtureObject] {
        [
            IWorkFixtureObject(1, 1, [.reference(1, 50)]),
            IWorkFixtureObject(50, 2, [.string(1, "Sheet")] + drawables.map { .reference(2, $0) }),
        ]
    }
}

// MARK: - Documents on Disk

extension XCTestCase {
    /// A ZIP of `entries` named `name`, in a folder of this test's own that
    /// is removed when the test ends.
    func makeIWorkFile(named name: String, entries: [TestZIPEntry]) throws -> URL {
        let zipped = try makeTemporaryZip(prefix: "IWorkFixture", orderedEntries: entries)
        let url = try makeSandboxDirectory("IWorkFixture").appendingPathComponent(name)
        try FileManager.default.moveItem(at: zipped, to: url)
        return url
    }

    /// A single-file document named `name` whose objects are `objects`, in
    /// one object file.
    func makeIWorkDocument(named name: String, objects: [IWorkFixtureObject]) throws -> URL {
        try makeIWorkFile(named: name, entries: [
            TestZIPEntry("Index/Document.iwa", Data(IWorkFixture.iwa(objects))),
        ])
    }
}
