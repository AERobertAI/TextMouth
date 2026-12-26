import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// The Word reader's reading of Word 6 and Word 95 documents (`WordDocumentLegacyTests` asks what it reads)
/// held against hostile files: LibreOffice's crash, hang, and fuzzer files from its `ww6` tests, real samples
/// cut short, every offset and count of the FIB pointed past the end or set to the largest, bytes flipped
/// with a fixed seed, a style sheet that loops or chains thousands deep, and documents of many paragraphs and
/// notes whose reading must grow in step with their size. Every read must throw or read at once; none may
/// trap, hang, or take time that grows faster than the document.
final class WordDocumentLegacyHostileTests: XCTestCase {

    typealias Builder = WordLegacyDocumentBuilder
    typealias Paragraph = Builder.Paragraph
    typealias Run = Builder.Run

    /// The longest any one read of a small hostile document may take.
    private let limit: TimeInterval = 1.0

    // MARK: - Helpers

    /// A generator that gives the same numbers every run.
    private struct SeededGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
    }

    /// The `WordDocument` stream of the compound file `data`.
    private func stream(of data: Data) throws -> [UInt8] {
        try [UInt8](XCTUnwrap(CompoundFile(data).stream(named: "WordDocument")))
    }

    /// A compound file holding only `stream` as its `WordDocument`.
    private func file(holding stream: [UInt8]) -> Data {
        var builder = CompoundFileBuilder()
        builder.streams = [("WordDocument", stream)]
        return builder.build().data
    }

    /// A document's compound file, built once: the builder lays the stream out in one run, so a damaged copy
    /// of the same length is written over it, and a test of thousands of copies builds no file for each.
    private struct Container {
        private let file: Data
        private let streamRange: Range<Int>

        /// Reject an empty read or a changed layout before either mutation loop
        /// can replace bytes outside the file or choose a byte modulo zero.
        init?(of stream: [UInt8]) {
            guard !stream.isEmpty else { return nil }
            var builder = CompoundFileBuilder()
            builder.streams = [("WordDocument", stream)]
            let (data, layout) = builder.build()
            guard let first = layout.startSectors["WordDocument"] else { return nil }
            // A stream under 4,096 bytes lies in the mini stream, whose sectors of 64 bytes begin the file.
            let start = stream.count < 4096 ? layout.offset(ofSector: 0) + first * 64 : layout.offset(ofSector: first)
            let range = start..<start + stream.count
            guard range.lowerBound >= data.startIndex, range.upperBound <= data.endIndex,
                  data[range].elementsEqual(stream) else { return nil }
            file = data
            streamRange = range
        }

        /// The file with `damaged`, as long as the document's own stream, in its place.
        func holding(_ damaged: [UInt8]) -> Data {
            XCTAssertEqual(damaged.count, streamRange.count)
            var copy = file
            copy.replaceSubrange(streamRange, with: damaged)
            return copy
        }
    }

    /// Reads `data` and returns how long it took; a thrown error is an acceptable outcome, a trap or a hang is not.
    @discardableResult
    private func read(_ data: Data, includesPages: Bool = true) -> TimeInterval {
        let start = Date()
        _ = try? WordDocumentReader.html(from: data, includesPages: includesPages)
        return Date().timeIntervalSince(start)
    }

    /// The real documents of the old layout, as streams, by name.
    private func realStreams() throws -> [(name: String, stream: [UInt8])] {
        try [
            "doc6/poi-Word6.doc", "doc6/poi-Word6_sections2.doc", "doc6/libreoffice-tdf59896.doc", "doc6/poi-Bug60936.doc", "doc6/libreoffice-ooo17498-1.doc",
            "doc6/poi-word95err.doc", "doc/poi-Bug51944.doc", "doc/libreoffice-tdf150197_anlv2ListFormat.doc",
        ].map { (name: $0, stream: try stream(of: Data(contentsOf: formatSampleURL($0)))) }
    }

    /// Documents built in code that use what the samples lack: notes, sections, numbering, Fast Save, two-byte units.
    private func builtStreams() -> [(name: String, stream: [UInt8])] {
        var rich = Builder()
        rich.paragraphs = [
            Paragraph("Title", style: 1), Paragraph(runs: [Run("Body"), Run("\u{02}", sprms: Builder.sprm(117, [1]))]),
            Paragraph("Numbered", sprms: Builder.numbering()), Paragraph("Cell", sprms: Builder.inTable, mark: 0x07),
            Paragraph("", sprms: Builder.inTable + Builder.rowEnd, mark: 0x07), Paragraph("end", mark: 0x0C),
        ]
        rich.footnotes = ["\u{02}A note."]
        rich.sections = [Builder.Section(end: 4, breakKind: nil), Builder.Section(end: 30, breakKind: 2)]
        rich.fontCharacterSets = [0, 204]
        var fast = rich
        fast.isFastSaved = true
        var wide = rich
        wide.twoByteCharacters = true
        return [("rich", rich), ("fast", fast), ("wide", wide)].map { (name: $0.0, stream: $0.1.buildStream().bytes) }
    }

    // MARK: - The Hostile Files

    func testEveryHostileAndRealSampleReadsOrThrowsAtOnce() throws {
        let folder = try formatSampleURL("doc6")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
        XCTAssertGreaterThanOrEqual(names.count, 12)
        XCTAssertTrue(names.contains("libreoffice-ww6-crash-2.doc") && names.contains("libreoffice-ww6-crash-6.doc"))
        var slow: [String] = []
        for name in names {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            for pages in [true, false] where read(data, includesPages: pages) > limit { slow.append(name) }
        }
        XCTAssertEqual(slow, [], "samples that took over \(limit) seconds")
    }

    func testTheHostileSamplesThatReadAreWordsOrTheyAreRefusedInTheListenersWords() throws {
        let folder = try formatSampleURL("doc6")
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).filter({ $0.contains("crash") || $0.contains("hang") || $0.contains("ofz") }) {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            do {
                let html = try WordDocumentReader.html(from: data, includesPages: true)
                // Whatever it read is a document, never text outside the markup.
                if let html { XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"), name) }
            } catch is TextutilConverter.Failure {
                // "This document could not be read": the sentence a listener can act on.
            } catch is PasswordProtectedDocument {
            } catch is DocumentTooLargeError {
            } catch is FileImportError {
            } catch {
                XCTFail("\(name): unexpected error \(type(of: error))")
            }
        }
    }

    // MARK: - Damage

    func testRealAndBuiltDocumentsCutShortAtManyLengthsReadOrThrowAtOnce() throws {
        for (name, stream) in try realStreams() + builtStreams() {
            var lengths = Set(stride(from: 0, to: min(stream.count, 0x200), by: 7))
            lengths.formUnion(stride(from: 0, to: stream.count, by: max(1, stream.count / 60)))
            for length in lengths.sorted() {
                XCTAssertLessThan(read(file(holding: Array(stream.prefix(length)))), limit, "\(name) cut at \(length)")
            }
        }
    }

    func testEveryFieldOfTheFibPointedPastTheEndOrSetToTheLargestReadsOrThrowsAtOnce() throws {
        for (name, stream) in try realStreams() + builtStreams() {
            let container = try XCTUnwrap(Container(of: stream), "No contiguous WordDocument bytes in \(name)")
            XCTAssertEqual(container.holding(stream), file(holding: stream), name)
            XCTAssertLessThan(read(file(holding: stream)), limit, "\(name) as it is")
            for offset in stride(from: 0x18, to: min(0x170, stream.count - 4), by: 4) {
                for value in [0xFFFF_FFFF, 0x7FFF_FFFF, 0x8000_0000, stream.count, stream.count - 1, 0] as [Int] {
                    let field = (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
                    // Many a field is 0 already: that is the document as it is, read above.
                    if stream[offset..<offset + 4].elementsEqual(field) { continue }
                    var damaged = stream
                    damaged.replaceSubrange(offset..<offset + 4, with: field)
                    XCTAssertLessThan(read(container.holding(damaged)), limit, "\(name): field at \(String(offset, radix: 16)) = \(value)")
                }
            }
        }
    }

    func testTheCountsOfPagesOfFormattingAtTheLargestReadAtOnce() throws {
        // `cpnBteChp` and `cpnBtePap` (0x18E and 0x190) say how many pages of formatting follow the last the bin table lists.
        for (name, stream) in try realStreams() + builtStreams() where stream.count > 0x192 {
            for offset in [0x18E, 0x190] {
                for value in [0xFFFF, 0x7FFF, 0x1000, 1, 0] {
                    var damaged = stream
                    damaged.replaceSubrange(offset..<offset + 2, with: [UInt8(value & 0xFF), UInt8(value >> 8)])
                    XCTAssertLessThan(read(file(holding: damaged)), limit, "\(name): count at \(String(offset, radix: 16)) = \(value)")
                }
            }
        }
    }

    func testRandomByteFlipsOfRealAndBuiltDocumentsReadOrThrowAtOnce() throws {
        var generator = SeededGenerator(state: 0x6F66_6669_6365)
        for (name, stream) in try realStreams() + builtStreams() {
            let container = try XCTUnwrap(Container(of: stream), "No contiguous WordDocument bytes in \(name)")
            for round in 0..<120 {
                var damaged = stream
                for _ in 0..<(1 + round % 4) {
                    damaged[Int(generator.next() % UInt64(damaged.count))] = UInt8(truncatingIfNeeded: generator.next())
                }
                XCTAssertLessThan(read(container.holding(damaged)), limit, "\(name), round \(round)")
            }
        }
    }

    func testEveryPageOfPropertiesFilledWithTheLargestNumbersReadsOrThrowsAtOnce() throws {
        // The runs of every formatted page set to 0xFF: counts, offsets, and sizes at their largest.
        for (name, stream) in builtStreams() {
            for page in 2..<min(stream.count / 512, 12) {
                var damaged = stream
                damaged.replaceSubrange(page * 512..<(page + 1) * 512, with: [UInt8](repeating: 0xFF, count: 512))
                XCTAssertLessThan(read(file(holding: damaged)), limit, "\(name), page \(page)")
            }
        }
    }

    // MARK: - Styles

    func testAStyleSheetThatLoopsOrChainsThousandsDeepReadsAtOnce() throws {
        var builder = Builder()
        // 3000 styles, each based on the next, the last on the first of them: a loop as long as the sheet.
        let first = builder.styles.count
        for index in 0..<3000 {
            builder.styles.append(Builder.Style(sti: 100, basedOn: first + (index + 1) % 3000, name: "s\(index)"))
        }
        builder.paragraphs = (0..<50).map { Paragraph("paragraph \($0)", style: first + $0 * 50) }
        let data = builder.build()
        XCTAssertLessThan(read(data), limit)
        XCTAssertNotNil(try WordDocumentReader.html(from: data, includesPages: true))
    }

    // MARK: - Growth

    /// Asserts that reading the document `make(4n)` takes less than ten times as long as `make(n)`: a linear
    /// reader takes four times as long, a quadratic one sixteen. The fastest read of each counts, of three or, when that
    /// is too slow, of ten. The two are read by turns, or a machine that is slow for a moment could slow the longer alone.
    private func assertLinear(_ small: Int, _ what: String, _ make: (Int) -> Data, file: StaticString = #filePath, line: UInt = #line) {
        let little = make(small)
        let large = make(small * 4)
        var shortTime = TimeInterval.infinity
        var longTime = TimeInterval.infinity
        var most: TimeInterval { 10 * max(shortTime, 0.005) + 0.05 }
        for turn in 1...10 where turn <= 3 || longTime >= most {
            shortTime = min(shortTime, read(little, includesPages: false))
            longTime = min(longTime, read(large, includesPages: false))
        }
        XCTAssertLessThan(longTime, most, "\(what): \(small) took \(shortTime) s, \(small * 4) took \(longTime) s", file: file, line: line)
        XCTAssertLessThan(longTime, 5.0, what, file: file, line: line)
    }

    func testManyParagraphsAndRunsGrowInStep() {
        assertLinear(1000, "paragraphs") { count in
            var builder = Builder()
            builder.paragraphs = (0..<count).map { index in
                Paragraph(runs: [Run("word "), Run("bold ", sprms: Builder.bold()), Run("\(index)")], style: index % 4)
            }
            return builder.build()
        }
    }

    func testAStyleChainWalkedByEveryParagraphGrowsInStep() {
        assertLinear(400, "a chain of styles") { length in
            var builder = Builder()
            let first = builder.styles.count
            for index in 0..<length {
                builder.styles.append(Builder.Style(sti: 100, basedOn: index == 0 ? 0 : first + index - 1, name: "s\(index)",
                                                   characterSprms: index % 2 == 0 ? Builder.bold() : []))
            }
            builder.paragraphs = (0..<length).map { Paragraph("paragraph \($0)", style: first + $0) }
            return builder.build()
        }
    }

    func testRunsInManyFontsAndSymbolsGrowInStep() {
        // Every run names a font of fifty (the code page of each stretch is found from them), and a symbol follows it.
        assertLinear(300, "runs with fonts and symbols") { count in
            var builder = Builder()
            builder.fontCharacterSets = (0..<50).map { [0, 204, 161, 2][$0 % 4] }
            builder.fontNames = (0..<50).map { $0 % 4 == 3 ? "Symbol" : "Font\($0)" }
            builder.paragraphs = (0..<count).map { index in
                Paragraph(runs: [
                    Run("word ", sprms: Builder.sprm(93, [UInt8(index % 50), 0])),
                    Run("(", sprms: Builder.sprm(74, [3, 3, 0, 0x61])),
                    Run("\u{E9} text"),
                ])
            }
            return builder.build()
        }
    }

    func testManyNotesGrowInStep() {
        assertLinear(150, "footnotes") { count in
            var builder = Builder()
            builder.paragraphs = (0..<count).map { _ in Paragraph(runs: [Run("text"), Run("\u{02}", sprms: Builder.sprm(117, [1]))]) }
            builder.footnotes = (0..<count).map { "\u{02}Note \($0)." }
            return builder.build()
        }
    }

    func testManyPiecesOfAFastSavedDocumentGrowInStep() {
        // Every character a run of its own: as many runs as characters, each placed through the piece table.
        assertLinear(300, "runs in a fast-saved document") { count in
            var builder = Builder()
            builder.isFastSaved = true
            builder.paragraphs = [Paragraph(runs: (0..<count).map { Run("x", sprms: $0 % 2 == 0 ? Builder.bold() : []) })]
            return builder.build()
        }
    }

    // MARK: - Cancellation

    func testACancelledReadStopsInBothLayouts() throws {
        var old = Builder()
        old.paragraphs = [Paragraph("old")]
        var modern = WordDocumentBuilder()
        modern.paragraphs = [WordDocumentBuilder.Paragraph("modern")]
        for data in [old.build(), modern.build()] {
            let cancellation = ImportCancellation()
            cancellation.cancel()
            XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
                try WordDocumentReader.html(from: data, includesPages: false)
            }) { XCTAssertEqual($0 as? ImportCancelled, ImportCancelled()) }
            // Not cancelled, the same document reads.
            XCTAssertNotNil(try ImportCancellation.$current.withValue(ImportCancellation()) {
                try WordDocumentReader.html(from: data, includesPages: false)
            })
        }
    }
}
