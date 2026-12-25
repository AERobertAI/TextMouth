import XCTest
import ZIPFoundation
@testable import TextMouthParsers

/// The reader of Keynote, Numbers, and Pages documents on files built to
/// hurt it. A book's file is untrusted input: every one of these must end
/// in a document or a clean refusal, quickly, whatever the file claims.
final class IWorkHostileFileTests: XCTestCase {

    // MARK: - Helpers

    /// The longest any one hostile read may take. A read takes a fraction
    /// of a second even in a debug build; the margin is for a busy machine.
    private let allowedSeconds = 5.0

    /// Reads the file at `url` as `format` and returns its Markdown, or nil
    /// when the reader refused it with an error it names; fails the test if
    /// the read took too long or threw any other error. Reaching the return
    /// at all is the test that nothing trapped.
    @discardableResult
    private func read(_ url: URL, as format: BookFormat, _ label: String, file: StaticString = #filePath, line: UInt = #line) -> String? {
        // On another thread, so that a read that hangs fails the test.
        guard let outcome = finishing(within: allowedSeconds, label, file: file, line: line, {
            try IWorkDocumentReader.extract(from: url, format: format).markdown
        }) else { return nil }
        do {
            return try outcome.get()
        } catch {
            let known = error is IWorkUnreadableError || error is DocumentTooLargeError || error is FileImportError
                || error is PasswordProtectedDocument
            XCTAssertTrue(known, "\(label) threw an error the reader does not name: \(error)", file: file, line: line)
            return nil
        }
    }

    /// Reads `objects` as a document of `kind` on another thread and
    /// returns its lines, or nil for a refusal; fails the test if the read
    /// took too long.
    @discardableResult
    private func lines(
        _ objects: [IWorkFixtureObject], expecting kind: IWorkKind, _ label: String, file: StaticString = #filePath, line: UInt = #line
    ) -> [String]? {
        guard let outcome = finishing(within: allowedSeconds, label, file: file, line: line, {
            try IWorkFixture.lines(objects, expecting: kind)
        }) else { return nil }
        return try? outcome.get()
    }

    /// The samples the hostile tests cut and change, with their formats.
    private let samples: [(path: String, format: BookFormat)] = [
        ("pages/allotment-minutes.pages", .iworkPages),
        ("keynote/tide-table-talk.key", .iworkKeynote),
        ("keynote/tide-table-talk-package.key", .iworkKeynote),
        ("numbers/plant-sale.numbers", .iworkNumbers),
        ("pages/Pages_5.pages", .iworkPages),
    ]

    /// A small deterministic random number generator, so the changes of one
    /// run are the changes of every run.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    /// The unpacked object bytes of each object file of the sample at
    /// `path`, by the entry's path: what a change is made to, so that the
    /// change reaches the reader of objects and not only the ZIP's checksum.
    private func unpackedObjectFiles(ofSample path: String) throws -> [(path: String, bytes: [UInt8])] {
        let archive = try Archive(url: formatSampleURL(path), accessMode: .read)
        var files: [(path: String, bytes: [UInt8])] = []
        for entry in archive.entries where entry.type == .file && entry.path.hasSuffix(".iwa") {
            let file = [UInt8](try ArchiveEntryReader.read(entry, in: archive).data)
            var unpacked: [UInt8] = []
            var position = 0
            // Each chunk: a 4-byte header and a Snappy block.
            while file.count - position >= 4 {
                let length = Int(IWorkWire.littleEndian(file[...], at: position + 1, count: 3))
                position += 4
                guard length <= file.count - position else { break }
                try IWorkSnappy.unpack(file[position..<(position + length)], onto: &unpacked, limit: 1 << 24)
                position += length
            }
            files.append((entry.path, unpacked))
        }
        return files
    }

    // MARK: - Cut and Changed Files

    /// A sample cut off at many lengths ends in a refusal or a document.
    func testDocumentsTruncatedAtManyLengths() throws {
        for sample in samples {
            let whole = try Data(contentsOf: formatSampleURL(sample.path))
            let folder = try makeSandboxDirectory("IWorkTruncated")
            let step = max(whole.count / 60, 1)
            for length in stride(from: 0, to: whole.count, by: step) {
                let cut = folder.appendingPathComponent("cut-\(length).\(URL(fileURLWithPath: sample.path).pathExtension)")
                try whole.prefix(length).write(to: cut)
                read(cut, as: sample.format, "\(sample.path) cut at \(length)")
            }
        }
    }

    /// The object bytes of each sample, changed a byte at a time at places
    /// drawn from a seeded generator, are read without a trap or a hang:
    /// every changed length, type, reference, offset, and record lands
    /// somewhere in these runs.
    ///
    /// A change that made the reader trap would end the test host, so this
    /// test runs on GitHub's runner only, never on the development Mac.
    func testObjectBytesChangedAtRandomAreReadWithoutATrap() throws {
        try TestMachine.skipUnlessGitHubRunner("A byte change that found a trap in the reader would crash the test host")
        var generator = SeededGenerator(state: 0x1A2B_3C4D_5E6F_7081)
        for sample in samples.filter({ !$0.path.contains("package") }) {
            let files = try unpackedObjectFiles(ofSample: sample.path).filter { !$0.bytes.isEmpty }
            guard !files.isEmpty else {
                XCTFail("\(sample.path) holds no object file")
                continue
            }
            for round in 0..<400 {
                // One to three bytes of one object file are changed.
                let target = Int.random(in: 0..<files.count, using: &generator)
                let changes = Int.random(in: 1...3, using: &generator)
                let changed = files.enumerated().map { index, file -> (path: String, bytes: [UInt8]) in
                    guard index == target else { return file }
                    var bytes = file.bytes
                    for _ in 0..<changes {
                        let place = Int.random(in: 0..<bytes.count, using: &generator)
                        bytes.replaceSubrange(place..<(place + 1), with: [UInt8.random(in: 0...255, using: &generator)])
                    }
                    return (file.path, bytes)
                }

                guard let outcome = finishing(within: allowedSeconds, "\(sample.path), round \(round)", { () throws -> Int in
                    var store = IWorkObjectStore()
                    for file in changed {
                        // The app refuses a document with a broken object file. Here the file is left
                        // out and the rest is read, so that the walk also meets objects that are missing.
                        _ = try? store.add(iwa: IWorkFixture.chunk(IWorkFixture.snappyLiterals(file.bytes)))
                    }
                    var reader = IWorkContentReader(store: store, labels: IWorkFixture.labels)
                    return try reader.read(expecting: IWorkKind(sample.format) ?? .pages).blocks.count
                }) else { continue }
                // A document or damage: nothing else is thrown.
                if case .failure(let error) = outcome {
                    XCTAssertTrue(error is IWorkDamage, "\(sample.path), round \(round): \(error)")
                }
            }
        }
    }

    // MARK: - Random Bytes

    /// Gives `bytes` to every byte-level reader: the Snappy decoder, the
    /// varint and field readers and every way a message is asked for a
    /// field, the object file's chunks and objects, a cell's record with
    /// the writers of its number, date, and duration, and, when the bytes
    /// made objects, the walk of each of the three apps. Reaching the end
    /// is the test: nothing here may trap, whatever the bytes are.
    /// - Returns: a count of what was read, so that nothing is optimized away.
    private func readEveryWay(_ bytes: [UInt8]) -> Int {
        var read = 0
        // As a slice that does not begin at index 0, which is how the readers meet their bytes.
        let slice = ([0xAA] + bytes)[1...]

        // Snappy, held to 64 KiB so that a block of copies stays small.
        var output: [UInt8] = [1, 2, 3]
        if (try? IWorkSnappy.unpack(slice, onto: &output, limit: 1 << 16)) != nil { read += output.count }

        // A varint at every one of the first places.
        for start in slice.indices.prefix(12) {
            var position = start
            if let value = try? IWorkWire.varint(in: slice, at: &position) { read &+= Int(truncatingIfNeeded: value) }
        }

        // A message, asked for its fields in every way, and its messages three deep.
        var messages = [IWorkMessage(slice)]
        for _ in 0..<3 {
            var nested: [IWorkMessage] = []
            for message in messages.prefix(40) {
                read += message.fields.count
                for number in 1...9 {
                    read &+= Int(truncatingIfNeeded: message.integer(number) ?? 0)
                    read += message.flag(number) ? 1 : 0
                    read += message.bytes(number)?.count ?? 0
                    read += message.string(number)?.count ?? 0
                    read += message.strings(number).count
                    read += message.references(number).count
                    read &+= Int(truncatingIfNeeded: message.reference(number) ?? 0)
                    nested += message.messages(number, limit: 8)
                }
            }
            messages = nested
        }

        // An object file: the bytes as they are, and as the unpacked bytes of one chunk.
        var store = IWorkObjectStore()
        _ = try? store.add(iwa: bytes)
        _ = try? store.add(iwa: IWorkFixture.chunk(IWorkFixture.snappyLiterals(bytes)))
        read += store.objects.count
        if !store.objects.isEmpty {
            for kind in [IWorkKind.pages, .keynote, .numbers] {
                var reader = IWorkContentReader(store: store, labels: IWorkFixture.labels)
                read += (try? reader.read(expecting: kind).blocks.count) ?? 0
            }
        }

        // A cell's record, and the writers of what it holds, with the bytes as a format too.
        var formatter = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        if let record = IWorkCellRecord(slice) {
            if let number = record.number {
                read += formatter.number(number, exactly: record.exactNumber, format: IWorkMessage(slice)).count
            }
            if let seconds = record.seconds { read += formatter.date(secondsSince2001: seconds).count }
            if let double = record.double { read += formatter.duration(seconds: double).count }
        }
        if let decimal = IWorkCellRecord.decimal(slice.prefix(16)) {
            read += formatter.number(decimal.value, exactly: decimal.exact, format: nil).count
        }
        return read
    }

    /// Random bytes, and well-formed bytes with a few changed, cut, or
    /// repeated, are read by every byte-level reader without a trap or a
    /// hang: 6,000 inputs from a seeded generator, the same in every run.
    ///
    /// The well-formed seeds are a Snappy block with each kind of element,
    /// a message with each wire type, an object file with a table, and
    /// cell records of the newer and the older form, so that a change
    /// lands in a length, a tag, an offset, a mask, or a key.
    ///
    /// An input that made a reader trap would end the test host, so this
    /// test runs on GitHub's runner only, never on the development Mac.
    func testRandomAndChangedBytesNeverTrapTheByteReaders() throws {
        try TestMachine.skipUnlessGitHubRunner("A byte string that found a trap in a reader would crash the test host")
        let table = IWorkFixture.table(
            base: 500, columns: 3,
            tiles: [(0, [IWorkFixture.row(0, [
                0: IWorkFixture.cell(3, string: 1),
                1: IWorkFixture.cell(2, decimal: IWorkFixture.decimal128(125, exponent: -1), numberFormat: 1),
                2: IWorkFixture.cell(5, seconds: 800_000_000),
            ], columns: 3)])],
            strings: [1: "cell"], formats: [1: [.int(1, 257), .int(2, 2), .string(3, "EUR")]]
        )
        // A block: a literal, a long literal, and a copy of each kind.
        // Built step by step: the compiler of GitHub's Xcode cannot type-check a long sum of arrays.
        var snappy: [UInt8] = [78, 3 << 2]
        snappy += Array("abcd".utf8)
        snappy += [60 << 2, 61]
        snappy += [UInt8](repeating: 0x62, count: 62)
        snappy += [0b000_000_01, 4]
        snappy += [3 << 2 | 2, 8, 0]
        snappy += [3 << 2 | 3, 12, 0, 0, 0]
        let message = IWorkFixture.message([
            .int(1, 300), .string(2, "text"), .double(3, 2.5), .message(4, [.int(1, 7), .reference(2, 9)]),
            .bytes(5, [0x2D, 1, 2, 3, 4]), .int(6, UInt64.max),
        ])
        // An older record (version 3): a number, with a string's key and a double.
        var older: [UInt8] = [3, 0, 2, 0, 0x30, 0, 0, 0, 0, 0, 0, 0]
        older += IWorkFixture.littleEndian(1, count: 4)
        older += IWorkFixture.littleEndian(Double(2.5).bitPattern, count: 8)
        let newer = IWorkFixture.cell(
            10, decimal: IWorkFixture.decimal128(1250, exponent: -2), double: 1.5, seconds: 86_400, string: 1, rich: 2, currencyFormat: 3
        )
        let sheet = IWorkFixture.numbersDocument(drawables: [500]) + table
        let pages = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "One\nTwo\u{FFFC}", attachments: [(7, 100)])]
        let seeds: [[UInt8]] = [
            snappy,
            message,
            IWorkFixture.iwa(sheet),
            IWorkFixture.archives(sheet),
            IWorkFixture.archives(pages),
            newer,
            older,
            IWorkFixture.decimal128(UInt64.max, exponent: 90, negative: true),
        ]

        // One run for all the inputs, on a thread that a hang cannot keep the suite behind.
        let outcome = finishing(within: 120, "6,000 random and changed byte strings") { () -> Int in
            var generator = SeededGenerator(state: 0x0F1E_2D3C_4B5A_6978)
            var read = 0
            for round in 0..<6_000 {
                var bytes: [UInt8]
                if round % 3 == 0 {
                    // Random bytes of a random length, short ones most often.
                    let length = Int.random(in: 0...(round % 30 == 0 ? 600 : 48), using: &generator)
                    bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
                } else {
                    bytes = seeds[Int.random(in: 0..<seeds.count, using: &generator)]
                    for _ in 0..<Int.random(in: 1...4, using: &generator) where !bytes.isEmpty {
                        let place = Int.random(in: 0..<bytes.count, using: &generator)
                        switch Int.random(in: 0..<6, using: &generator) {
                        case 0:
                            // Cut short.
                            bytes.removeSubrange(place...)
                        case 1:
                            // A run of the bytes that end no varint.
                            bytes.insert(contentsOf: [UInt8](repeating: 0xFF, count: Int.random(in: 1...12, using: &generator)), at: place)
                        case 2:
                            // A part said twice.
                            bytes.insert(contentsOf: bytes[place..<min(place + 9, bytes.count)], at: place)
                        default:
                            bytes.replaceSubrange(place..<(place + 1), with: [UInt8.random(in: 0...255, using: &generator)])
                        }
                    }
                }
                read &+= self.readEveryWay(bytes)
            }
            return read
        }
        // The run ended, with something read: no reader trapped, and none hung.
        XCTAssertGreaterThan((try? outcome?.get()) ?? 0, 0)
    }

    // MARK: - Files That Lie About Their Size

    /// A chunk that announces far more than it holds, and a file of many
    /// chunks that each unpack to their limit, are refused by the limits
    /// before the memory is taken.
    func testChunksThatAnnounceMoreThanTheyHold() throws {
        // One chunk announcing 4 GB, holding nothing.
        let liar = IWorkFixture.chunk([0xFF, 0xFF, 0xFF, 0xFF, 0x0F])
        let lying = try makeIWorkFile(named: "liar.pages", entries: [TestZIPEntry("Index/Document.iwa", Data(liar))])
        XCTAssertNil(read(lying, as: .iworkPages, "a chunk announcing 4 GB"))

        // A block of one byte copied a million times over: 1 MB from 20 bytes.
        var bomb = IWorkFixture.varint(1 << 20) + [0, 0x61]
        var remaining = (1 << 20) - 1
        while remaining > 0 {
            let count = min(remaining, 64)
            bomb += [UInt8(count - 1) << 2 | 2, 1, 0]
            remaining -= count
        }
        let chunk = IWorkFixture.chunk(bomb)
        var limits = IWorkLimits.standard
        limits.totalBytes = 4 << 20
        let file = try makeIWorkFile(named: "bomb.pages", entries: [
            TestZIPEntry("Index/Document.iwa", Data((0..<16).flatMap { _ in chunk })),
        ])
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertThrowsError(try IWorkDocumentReader.extract(from: file, format: .iworkPages)) { error in
                XCTAssertEqual(error as? DocumentTooLargeError, DocumentTooLargeError(limit: 4 << 20))
            }
        }
    }

    // MARK: - Objects That Lead in Circles

    /// References that lead back to where they began end: a text box whose
    /// text holds itself, groups that hold each other, a table whose rich
    /// text names a text holding the table, and a show whose slides are
    /// one slide many times.
    func testReferencesThatLeadInCirclesEnd() throws {
        // A text anchoring a box whose text is the same text.
        let selfHolding: [IWorkFixtureObject] = [
            IWorkFixture.pagesDocument(body: 100),
            IWorkFixture.storage(100, "Round\u{FFFC}", attachments: [(5, 300)]),
            IWorkFixtureObject(300, 2003, [.reference(1, 310)]),
            IWorkFixture.shape(310, storage: 100),
        ]
        XCTAssertEqual(lines(selfHolding, expecting: .pages, "a text that holds itself")?.first, "P: Round")

        // Two groups that hold each other, and a footnote that is its own text.
        let groups: [IWorkFixtureObject] = [
            IWorkFixture.pagesDocument(body: 100),
            IWorkFixture.storage(100, "Groups\u{FFFC} and a note\u{FFFC}", attachments: [(6, 300), (18, 400)]),
            IWorkFixtureObject(300, 2003, [.reference(1, 320)]),
            IWorkFixtureObject(320, 3008, [.reference(2, 321)]),
            IWorkFixtureObject(321, 3008, [.reference(2, 320)]),
            IWorkFixtureObject(400, 2008, [.reference(2, 100)]),
        ]
        XCTAssertNotNil(lines(groups, expecting: .pages, "groups that hold each other"))

        // The same slide a thousand times is a thousand short pages, not a hang.
        var show: [IWorkFixtureObject] = [
            IWorkFixtureObject(1, 1, [.reference(2, 2)]),
            IWorkFixtureObject(2, 2, [.message(3, (0..<1_000).map { _ in IWorkField.reference(2, 11) })]),
            IWorkFixtureObject(11, 4, [.reference(2, 21)]),
            IWorkFixtureObject(21, 5, [.reference(7, 300)]),
            IWorkFixture.shape(300, storage: 301),
            IWorkFixture.storage(301, "Said once."),
        ]
        let pages = lines(show, expecting: .keynote, "one slide a thousand times")
        XCTAssertEqual(pages?.filter { $0.hasPrefix("slide ") }.count, 1_000)
        XCTAssertEqual(pages?.filter { $0 == "P: Said once." }.count, 1, "a drawable is read once")
        // A slide tree whose every node lists every node.
        show = [
            IWorkFixtureObject(1, 1, [.reference(2, 2)]),
            IWorkFixtureObject(2, 2, [.message(3, [.reference(1, 10)])]),
        ] + (10..<60).map { node in IWorkFixtureObject(UInt64(node), 4, (10..<60).map { IWorkField.reference(1, UInt64($0)) }) }
        XCTAssertNotNil(lines(show, expecting: .keynote, "a slide tree of circles"))
    }

    // MARK: - Objects Named Over and Over

    /// Asserts that reading `objects` under `limits` is refused as too
    /// large, and nothing else.
    private func assertTooLarge(
        _ objects: [IWorkFixtureObject], expecting kind: IWorkKind, under limits: IWorkLimits, _ label: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // The reading is done under the limits; its outcome is judged outside them.
        let outcome = IWorkLimits.$current.withValue(limits) {
            Result { try IWorkFixture.lines(objects, expecting: kind) }
        }
        XCTAssertThrowsError(try outcome.get(), label, file: file, line: line) { error in
            XCTAssertEqual(error as? IWorkDamage, .tooLarge, label, file: file, line: line)
        }
    }

    /// One footnote named by two hundred marks is read two hundred times,
    /// as the file says, and what all of it comes to is held to the limit
    /// on a document's text: a small file cannot ask for one long text
    /// until the memory is gone.
    func testOneTextNamedManyTimesIsHeldToTheOutputLimit() throws {
        let marks = 200
        let note = String(repeating: "word ", count: 20)
        let objects: [IWorkFixtureObject] = [
            IWorkFixture.pagesDocument(body: 100),
            IWorkFixture.storage(100, String(repeating: "\u{FFFC}", count: marks) + "End", attachments: (0..<marks).map { ($0, 400) }),
            IWorkFixtureObject(400, 2008, [.reference(2, 500)]),
            IWorkFixture.storage(500, note),
        ]
        // 200 notes of 99 bytes are nothing to the standard limit.
        XCTAssertEqual(lines(objects, expecting: .pages, "a footnote named 200 times")?.count, marks + 1)
        var limits = IWorkLimits.standard
        limits.outputBytes = 2_000
        assertTooLarge(objects, expecting: .pages, under: limits, "200 notes of 99 bytes, with room for 2,000 bytes")
        // Exactly what the document reads as is room enough.
        limits.outputBytes = marks * 99 + 3
        let exact = IWorkLimits.$current.withValue(limits) { try? IWorkFixture.lines(objects, expecting: .pages) }
        XCTAssertEqual(exact?.count, marks + 1)
    }

    /// A show whose five hundred slides are one slide with long notes is
    /// read while the work of following its references is within what its
    /// size allows, and refused past that: the limits on slides, on
    /// footnotes, and on drawables multiply, and the allowance is what
    /// holds their product.
    func testOneObjectNamedManyTimesIsHeldToTheWorkAllowed() throws {
        let notes = String(repeating: "A long aside. ", count: 300)
        let show: [IWorkFixtureObject] = [
            IWorkFixtureObject(1, 1, [.reference(2, 2)]),
            IWorkFixtureObject(2, 2, [.message(3, (0..<500).map { _ in IWorkField.reference(2, 11) })]),
            IWorkFixtureObject(11, 4, [.reference(2, 21)]),
            IWorkFixtureObject(21, 5, [.reference(27, 30)]),
            IWorkFixtureObject(30, 15, [.reference(1, 31)]),
            IWorkFixture.storage(31, notes),
        ]
        // About 2 MB of looking up: within the standard allowance.
        let pages = lines(show, expecting: .keynote, "one slide with notes, 500 times")
        XCTAssertEqual(pages?.filter { $0 == "notes" }.count, 500)
        // The same show with an allowance of about 130,000 bytes.
        var limits = IWorkLimits.standard
        limits.workFloor = 100_000
        limits.workFactor = 2
        assertTooLarge(show, expecting: .keynote, under: limits, "500 readings of 4,200 bytes of notes")
    }

    /// A row whose thousand cells all name one string of 5,000 bytes is
    /// measured before its cells are joined, and refused when the row is
    /// more than a document may read as.
    func testARowWhoseCellsAllNameOneLongString() throws {
        let long = String(repeating: "tide ", count: 1_000)
        // 2,000 offsets of zero: every column points at the row's one record.
        let rowInfo = IWorkField.message(5, [
            .int(1, 0), .bytes(6, IWorkFixture.cell(3, string: 1)), .bytes(7, [UInt8](repeating: 0, count: 4_000)),
        ])
        let objects = IWorkFixture.numbersDocument(drawables: [500])
            + IWorkFixture.table(base: 500, columns: 1_000, tiles: [(0, [rowInfo])], strings: [1: long])
        // 5 MB of one row is within the standard limit.
        XCTAssertEqual(lines(objects, expecting: .numbers, "a row of one long string")?.last?.utf8.count, 1_000 * 4_999 + 999 * 2 + 3)
        var limits = IWorkLimits.standard
        limits.outputBytes = 100_000
        assertTooLarge(objects, expecting: .numbers, under: limits, "a row of 5 MB, with room for 100,000 bytes")
    }

    // MARK: - Tables That Claim Too Much

    /// A table of 400 tiles, read with a limit of two rows, looks up the
    /// tiles those rows are in and no tile after them: the rows of a long
    /// table are never all in memory. The work allowed here is enough for
    /// the first tiles and far too little for all 400.
    func testATablePastItsRowLimitReadsNoFurtherTile() throws {
        let tiles = (0..<400).map { number in
            (number: number, rows: [IWorkFixture.row(0, [0: IWorkFixture.cell(3, string: 1)], columns: 1)])
        }
        let objects = IWorkFixture.numbersDocument(drawables: [500])
            + IWorkFixture.table(base: 500, columns: 1, tiles: tiles, tileSize: 1, strings: [1: "cell"])
        var limits = IWorkLimits.standard
        limits.rows = 2
        limits.workFactor = 0
        limits.workFloor = 16_000
        let read = IWorkLimits.$current.withValue(limits) { Result { try IWorkFixture.lines(objects, expecting: .numbers) } }
        XCTAssertEqual(try read.get(), ["H1: Sheet", "P: cell", "P: cell", "P: Read 2 rows of the sheet."])
        // With no limit on rows, the same allowance is spent long before the last tile.
        limits.rows = 100_000
        assertTooLarge(objects, expecting: .numbers, under: limits, "400 tiles with work for a few")
    }

    /// A tile's number listed three hundred times is one tile, read once:
    /// its rows are not three hundred times in the table.
    func testATileListedAgainIsReadOnce() throws {
        let tiles = (0..<300).map { _ in
            (number: 0, rows: [IWorkFixture.row(0, [0: IWorkFixture.cell(3, string: 1)], columns: 1)])
        }
        let objects = IWorkFixture.numbersDocument(drawables: [500])
            + IWorkFixture.table(base: 500, columns: 1, tiles: tiles, strings: [1: "cell"])
        XCTAssertEqual(lines(objects, expecting: .numbers, "one tile listed 300 times"), ["H1: Sheet", "P: cell"])
    }

    /// One tile that holds 600 rows, in a table that states no tile size
    /// (256 is assumed), gives all 600: an old document keeps every row of
    /// a table in one tile, so a tile is not cut at the size assumed.
    func testOneTileOfManyRowsGivesThemAll() throws {
        let rows = (0..<600).map { IWorkFixture.row($0, [0: IWorkFixture.cell(3, string: 1)], columns: 1) }
        let objects = IWorkFixture.numbersDocument(drawables: [500])
            + IWorkFixture.table(base: 500, columns: 1, tiles: [(0, rows)], strings: [1: "cell"])
        XCTAssertEqual(lines(objects, expecting: .numbers, "one tile of 600 rows")?.count, 601)
    }

    /// A table that claims a million columns and rows at the top of the
    /// index range reads the cells it holds and allocates nothing for the
    /// rest; a row whose offsets all point at one record reads it for
    /// each column the table has, and no further.
    func testTablesThatClaimMoreThanTheyHold() throws {
        // 2,000 offsets of two bytes each, all zero: every column points at the row's one record.
        let offsets = [UInt8](repeating: 0, count: 4_000)
        let rowInfo = IWorkField.message(5, [.int(1, 4_294_967_295), .bytes(6, IWorkFixture.cell(3, string: 1)), .bytes(7, offsets)])
        let table = IWorkFixture.table(
            base: 500, columns: 1_000_000, rows: 4_000_000_000,
            tiles: [(Int(Int32.max), [rowInfo]), (0, [IWorkFixture.row(0, [0: IWorkFixture.cell(3, string: 1)], columns: 1)])],
            tileSize: 1_000_000, strings: [1: "cell"]
        )
        let rows = lines(IWorkFixture.numbersDocument(drawables: [500]) + table, expecting: .numbers, "a table of claims")
        XCTAssertEqual(rows?.count, 3)
        XCTAssertEqual(rows?.dropFirst().first, "P: cell")
        // The row of 2,000 offsets is read to the limit on columns, 1,000.
        XCTAssertEqual(rows?.last?.components(separatedBy: ", ").count, 1_000)
    }

    /// A text of a million empty paragraphs, and one of a million anchors
    /// that name nothing, read as nothing, quickly.
    func testTextsOfManyEmptyParagraphsAndAnchors() throws {
        let empty = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, String(repeating: "\n", count: 1_000_000))]
        XCTAssertEqual(lines(empty, expecting: .pages, "a million empty paragraphs"), [])
        let anchors = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, String(repeating: "\u{FFFC}", count: 300_000) + "End")]
        XCTAssertEqual(lines(anchors, expecting: .pages, "anchors that name nothing"), ["P: End"])
    }
}
