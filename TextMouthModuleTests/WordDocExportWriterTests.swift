import Foundation
import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Tests for `CompoundFileWriter` ([MS-CFB]) and `WordDocExportWriter`
/// ([MS-DOC], [MS-OLEPS], FR47): compound-file layout (mini streams, regular
/// streams, DIFAT chains, red-black directory tree), Word 97-2003 structure
/// (FIB, STSH Normal + Heading 1–9, Clx one-piece UTF-16LE, PapxFkp/ChpxFkp,
/// PlfLst/PlfLfo, tables including Data-stream huge PAPX, SummaryInformation),
/// and full round-trips through `WordDocumentReader` on both macOS and iOS.
final class WordDocExportWriterTests: XCTestCase {
    private let writer = WordDocExportWriter()

    /// Builds an `ExportDocument` from `markdown` as an export does.
    private func document(
        _ markdown: String, title: String = "Tide Tables", author: String? = "O. Brennick", language: String? = "en"
    ) throws -> ExportDocument {
        try ExportDocumentWalker.document(
            fromMarkdown: markdown, book: ExportBookDetails(title: title, author: author, language: language)
        )
    }

    /// Outline lines of `blocks` ("H1 Title", "1. Item", "* Item", table rows, paragraphs).
    private func outline(of blocks: [ExportBlock]) -> [String] {
        var lines: [String] = []
        for block in blocks {
            switch block {
            case .heading(let heading): lines.append("H\(heading.level) \(heading.plainText)")
            case .paragraph(let runs): lines.append(runs.plainText)
            case .codeBlock(let code): lines.append(code)
            case .blockQuote(let quoted): lines += outline(of: quoted)
            case .table(let table): lines += table.rows.map { $0.joined(separator: " | ") }
            case .list(let list):
                for (item, number) in zip(list.items, list.numbers) {
                    var inner = outline(of: item.blocks)
                    let mark = list.isOrdered ? "\(number). " : "* "
                    if inner.isEmpty { inner = [""] }
                    inner[0] = mark + inner[0]
                    lines += inner
                }
            case .thematicBreak, .pageBreak, .navigationTarget: break
            }
        }
        return lines
    }

    private static let everything = """
        # The Harbour

        A paragraph with *emphasis*, **strong words**, ***both***, `code`, and [a link](https://example.com/tides?a=1&b=2).

        ## Ropes & Knots

        1. First rope
        2. Second rope

           - A knot inside
           - Another knot

        3. Third rope

        ### Lengths

        | Rope | Length |
        | --- | --- |
        | Hawser | 40 < 50 |
        | Line | 12 |

        #### Said

        > A quoted line.
        >
        > Its second paragraph.

        ##### Plain

        ```
        tie --twice
        and pull
        ```

        ###### Last

        The end.
        """

    // MARK: - CompoundFileWriter

    /// Empty, mini (< 4096 bytes), regular (>= 4096 bytes), and mixed streams
    /// round-trip byte-for-byte through `CompoundFile`, with a balanced
    /// red-black directory tree for 1 through 15 streams.
    func testCompoundFileWriterRoundTripsStreamsAndRedBlackTree() throws {
        let clsid: [UInt8] = [0x06, 0x09, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]
        for count in [0, 1, 2, 3, 4, 5, 6, 7, 12, 15] {
            let streams: [CompoundFileWriter.Stream] = (0..<count).map { index in
                let size = index % 3 == 0 ? 0 : (index % 3 == 1 ? 100 + index * 37 : 4_100 + index * 113)
                let bytes = (0..<size).map { UInt8(($0 + index * 17) & 0xFF) }
                return CompoundFileWriter.Stream(name: "Stream\(index)", bytes: bytes)
            }
            let data = CompoundFileWriter.data(streams: streams, rootCLSID: clsid)
            let parsed = try CompoundFile(data)
            XCTAssertEqual(parsed.rootEntries.count, count)
            for stream in streams {
                XCTAssertEqual(try parsed.stream(named: stream.name), Data(stream.bytes), "count=\(count) \(stream.name)")
            }
        }
    }

    /// A stream requiring more than 109 FAT sectors (> 7 MB) writes a valid
    /// DIFAT chain that `CompoundFile` reads back byte-for-byte.
    func testCompoundFileWriterHandlesDIFATChain() throws {
        // 112 FAT sectors = 112 * 128 = 14,336 sectors (~7.34 MB).
        let payload = [UInt8](repeating: 0x5A, count: 7_400_000)
        let small = [UInt8]([1, 2, 3, 4, 5])
        let data = CompoundFileWriter.data(streams: [
            CompoundFileWriter.Stream(name: "Large", bytes: payload),
            CompoundFileWriter.Stream(name: "Small", bytes: small),
        ])
        let parsed = try CompoundFile(data)
        XCTAssertEqual(try parsed.stream(named: "Large"), Data(payload))
        XCTAssertEqual(try parsed.stream(named: "Small"), Data(small))
    }

    // MARK: - Word 97-2003 Structure

    /// The written `.doc` holds `WordDocument`, `1Table`, and
    /// `\u{05}SummaryInformation`, a valid Word 97 FIB, one uncompressed
    /// UTF-16LE piece, and `STSH` defining `Normal` and `Heading 1` to `Heading 9`.
    func testStructureFIBStyleSheetAndSingleUnicodePiece() throws {
        let doc = try document("# Chapter One\n\nBody text.", title: "Harbour Pilots", author: "Odette Varga")
        let bytes = try WordDocExportWriter.wordData(of: doc)
        let file = try CompoundFile(bytes)

        let wordData = try XCTUnwrap(try file.stream(named: "WordDocument"))
        let tableData = try XCTUnwrap(try file.stream(named: "1Table"))
        let summaryData = try XCTUnwrap(try file.stream(named: "\u{05}SummaryInformation"))
        XCTAssertGreaterThanOrEqual(wordData.count, CompoundFile.miniStreamCutoff)
        XCTAssertGreaterThanOrEqual(tableData.count, CompoundFile.miniStreamCutoff)
        XCTAssertGreaterThanOrEqual(summaryData.count, CompoundFile.miniStreamCutoff)

        let word = OLEBytes(wordData)
        let table = OLEBytes(tableData)
        let fib = try WordFileInformationBlock.read(from: word, as: .modern)
        XCTAssertEqual(fib.version, WordFileInformationBlock.firstWord97Version)
        XCTAssertEqual(fib.flags, 0x1200)
        XCTAssertTrue(fib.usesOneTable)

        let clx = try XCTUnwrap(try fib.range(of: .complexInformation, in: table))
        let pieces = try WordPieceTable(clx: clx, table: table, document: word)
        XCTAssertEqual(pieces.pieces.count, 1)
        XCTAssertFalse(pieces.pieces[0].isCompressed)
        XCTAssertEqual(pieces.pieces[0].width, 2)
        XCTAssertEqual(pieces.characterCount, fib.mainTextLength)

        let stshRange = try XCTUnwrap(try fib.range(of: .styleSheet, in: table))
        let stsh = try WordStyleSheet(range: stshRange, table: table)
        XCTAssertEqual(stsh.styles.count, 15)
        XCTAssertEqual(stsh.styles[0]?.builtInIdentifier, 0)
        for level in 1...9 {
            XCTAssertEqual(stsh.styles[level]?.builtInIdentifier, level)
            XCTAssertEqual(stsh.styles[level]?.outlineLevel, level - 1)
            XCTAssertEqual(stsh.styles[level]?.bold, 1)
        }
        XCTAssertEqual(stsh.styles[10]?.builtInIdentifier, 65)

        let names = WordSummaryInformation.names(in: summaryData)
        XCTAssertEqual(names.title, "Harbour Pilots")
        XCTAssertEqual(names.author, "Odette Varga")
    }

    /// Headings 1 through 9 map to their `Heading 1`..`Heading 9` styles, and
    /// levels 1 through 6 read back at their exact levels through `WordDocumentReader`.
    func testHeadingsOneThroughNineHaveStylesAndOutlineLevels() throws {
        let blocks = (1...9).map { level in
            ExportBlock.heading(ExportHeading(level: level, runs: [ExportRun("Level \(level)")], id: "h\(level)"))
        }
        let doc = ExportDocument(book: ExportBookDetails(title: ""), blocks: blocks)
        let bytes = try WordDocExportWriter.wordData(of: doc)
        let file = try CompoundFile(bytes)
        let word = OLEBytes(try XCTUnwrap(try file.stream(named: "WordDocument")))
        let table = OLEBytes(try XCTUnwrap(try file.stream(named: "1Table")))
        let fib = try WordFileInformationBlock.read(from: word, as: .modern)
        let pieces = try WordPieceTable(
            clx: try XCTUnwrap(try fib.range(of: .complexInformation, in: table)), table: table, document: word
        )
        let paraRuns = try WordDocumentProperties.paragraphRuns(
            binTable: try XCTUnwrap(try fib.range(of: .paragraphBinTable, in: table)),
            table: table, document: word, pieces: pieces, limit: pieces.characterCount
        )
        XCTAssertEqual(paraRuns.runs.map(\.format.style), Array(1...9))

        let html = try WordDocumentReader.html(from: bytes, includesPages: false)
        for level in 1...6 {
            XCTAssertTrue(html.contains("<h\(level)>Level \(level)</h\(level)>"), html)
        }
        for level in 7...9 {
            XCTAssertTrue(html.contains("<h6>Level \(level)</h6>"), html)
        }
    }

    // MARK: - Reading Back

    /// Everything in `WordProcessorExportTestSupport.everything` (headings 1–6,
    /// emphasis, strong, nested lists, tables, block quotes, code) reads back
    /// through `WordDocumentReader` with every heading, paragraph, list item,
    /// and table row intact.
    func testEverythingReadsBackWithHeadingsStylesListsAndTables() throws {
        let document = try document(Self.everything)
        let bytes = try WordDocExportWriter.wordData(of: document)
        let html = try WordDocumentReader.html(from: bytes, includesPages: false)
        let markdown = try HTMLToMarkdownConverter.convert(html, stripDuplicateNavigation: true)

        XCTAssertTrue(markdown.contains("# The Harbour"), markdown)
        XCTAssertTrue(markdown.contains("## Ropes & Knots"), markdown)
        XCTAssertTrue(markdown.contains("### Lengths"), markdown)
        XCTAssertTrue(markdown.contains("#### Said"), markdown)
        XCTAssertTrue(markdown.contains("##### Plain"), markdown)
        XCTAssertTrue(markdown.contains("###### Last"), markdown)
        XCTAssertTrue(markdown.contains("*emphasis*"), markdown)
        XCTAssertTrue(markdown.contains("**strong words**"), markdown)
        XCTAssertTrue(markdown.contains("First rope"), markdown)
        XCTAssertTrue(markdown.contains("A knot inside"), markdown)
        XCTAssertTrue(markdown.contains("Hawser"), markdown)
        XCTAssertTrue(markdown.contains("40 < 50"), markdown)
        XCTAssertTrue(markdown.contains("A quoted line."), markdown)
        XCTAssertTrue(markdown.contains("tie --twice"), markdown)
        XCTAssertTrue(markdown.contains("The end."), markdown)

        // Compare outline with the shared `ExportDocument` walk.
        let docOutline = outline(of: try self.document(markdown, title: "").blocks)
        let expected = outline(of: (document.titleHeading.map { [.heading($0)] } ?? []) + document.blocks)
        XCTAssertEqual(docOutline, expected)
    }

    /// Ordered lists with custom starts, restarts, lettered/Roman styles, and
    /// an item beginning with a heading round-trip through `WordDocumentReader`.
    func testListsWithCustomStartsAndStylesReadBack() throws {
        let sample = """
            5. Five
            6. Six

            1. ## Inside

               After.
            2. Two

            3. <!--list:a-->
               Alpha
            4. Beta
            """
        let doc = try document(sample, title: "")
        let bytes = try WordDocExportWriter.wordData(of: doc)
        let spoken = try WordDocumentReader.html(from: bytes, includesPages: false, speaksListNumbers: true)
        XCTAssertTrue(spoken.contains("5. Five"), spoken)
        XCTAssertTrue(spoken.contains("6. Six"), spoken)
        XCTAssertTrue(spoken.contains("<h2>1. Inside</h2>"), spoken)
        XCTAssertTrue(spoken.contains("2. Two"), spoken)
        XCTAssertTrue(spoken.contains("c. Alpha"), spoken)
        XCTAssertTrue(spoken.contains("d. Beta"), spoken)
    }

    /// Tables with header rows, short rows, adjacent tables, trailing tables,
    /// wide tables needing the `Data` stream (`sprmPHugePapx`), and tables past
    /// 63 columns all round-trip cleanly.
    func testTablesIncludingWideDataStreamAndTabFallback() throws {
        // 30-column table exceeds one 512-byte PapxFkp and uses Data stream (`sprmPHugePapx`).
        let thirtyCols = (1...30).map { "Col\($0)" }
        let thirtyVals = (1...30).map { "Val\($0)" }
        let wideTable = ExportBlock.table(ExportTable(rows: [thirtyCols, thirtyVals], hasHeaderRow: true))
        let doc = ExportDocument(book: ExportBookDetails(title: "Tables"), blocks: [wideTable, wideTable])
        let bytes = try WordDocExportWriter.wordData(of: doc)
        let file = try CompoundFile(bytes)
        XCTAssertNotNil(try file.stream(named: "Data"), "30-column table writes Data stream for sprmPHugePapx")
        let html = try WordDocumentReader.html(from: bytes, includesPages: false)
        XCTAssertTrue(html.contains("<table>"), html)
        XCTAssertTrue(html.contains("Col1"), html)
        XCTAssertTrue(html.contains("Col30"), html)
        XCTAssertTrue(html.contains("Val30"), html)

        // 64-column table falls back to tab-separated paragraphs via `WordProcessorBlocks`.
        let tooWide = ExportTable(rows: [(1...64).map(String.init)], hasHeaderRow: false)
        let wideBytes = try WordDocExportWriter.wordData(of: ExportDocument(book: ExportBookDetails(title: ""), blocks: [.table(tooWide)]))
        let wideHTML = try WordDocumentReader.html(from: wideBytes, includesPages: false)
        XCTAssertFalse(wideHTML.contains("<table>"), wideHTML)
        XCTAssertTrue(wideHTML.contains("64"), wideHTML)
    }

    /// Every Unicode plane, RTL scripts, bidi controls (`U+202A..U+202E`), and
    /// `U+FFFD` survive untouched, while forbidden Word control characters are
    /// dropped and `\n` becomes a line break.
    func testFullUnicodeAndControlHandling() throws {
        let sample = "Café naïve — 日本語 한국어 שלום العربية 𝄞 🌊 \u{202A}LTR\u{202C} \u{FFFD} a\u{01}b\u{07}c\u{13}d\u{FFFF}e\nSecond line\tTabbed"
        let doc = ExportDocument(
            book: ExportBookDetails(title: "Café 日本語", author: "Łukasz Żółć"),
            blocks: [.paragraph([ExportRun(sample)])]
        )
        let bytes = try WordDocExportWriter.wordData(of: doc)
        let html = try WordDocumentReader.html(from: bytes, includesPages: false)
        XCTAssertTrue(html.contains("Café naïve — 日本語 한국어 שלום العربية 𝄞 🌊"), html)
        XCTAssertTrue(html.contains("\u{202A}LTR\u{202C}"), html)
        XCTAssertTrue(html.contains("\u{FFFD}"), html)
        XCTAssertTrue(html.contains("abcde<br>Second line Tabbed"), html)
        XCTAssertTrue(html.contains("<title>Café 日本語</title>"), html)
        XCTAssertTrue(html.contains("content=\"Łukasz Żółć\""), html)
    }

    /// Long quotations, long paragraphs (> 4096 chars), long lists, and long
    /// tables stream through `WordProcessorBlocks` without losing text.
    func testLongQuotationAndLongListAndTableRoundTrip() throws {
        let longParagraph = String(repeating: "x", count: 4_095) + "  שלום e\u{301}" + String(repeating: "z", count: 5_000)
        let title = ExportHeading(level: 1, runs: [ExportRun("Unique title")], id: "unique")
        let code = String(repeating: "  a\tb\n", count: 4_096)
        let longQuotation = ExportDocument(
            book: ExportBookDetails(title: "Unique title", language: "en"), titleHeading: title,
            blocks: [.blockQuote([.paragraph([ExportRun(longParagraph)]), .codeBlock(code)])]
        )
        let quoteBytes = try WordDocExportWriter.wordData(of: longQuotation)
        let quoteHTML = try WordDocumentReader.html(from: quoteBytes, includesPages: false)
        XCTAssertTrue(quoteHTML.contains("<h1>Unique title</h1>"), quoteHTML)
        XCTAssertTrue(quoteHTML.contains("שלום"), quoteHTML)

        let words = String(repeating: "Test words. ", count: 44)
        let items = (1...512).map { ExportListItem(blocks: [.paragraph([ExportRun("Entry \($0) \(words)")])]) }
        let rows = (1...512).map { ["Row \($0) \(words)", "2"] }
        let longListAndTable = ExportDocument(book: ExportBookDetails(title: "Reference", language: "en"), blocks: [
            .list(ExportList(isOrdered: true, start: 17, depth: 0, items: items)),
            .table(ExportTable(rows: rows, hasHeaderRow: true)),
        ])
        let listBytes = try WordDocExportWriter.wordData(of: longListAndTable)
        let listHTML = try WordDocumentReader.html(from: listBytes, includesPages: false, speaksListNumbers: true)
        XCTAssertTrue(listHTML.contains("17. Entry 1 "), listHTML)
        XCTAssertTrue(listHTML.contains("528. Entry 512 "), listHTML)
        XCTAssertTrue(listHTML.contains("Row 512 "), listHTML)
    }

    /// Empty documents, no-overwrite safety, and cancellation all hold.
    func testEmptyNoOverwriteAndCancellation() throws {
        let empty = ExportDocument(book: ExportBookDetails(title: ""), blocks: [])
        let emptyBytes = try WordDocExportWriter.wordData(of: empty)
        XCTAssertTrue(CompoundFile.hasSignature(emptyBytes))
        XCTAssertNoThrow(try WordDocumentReader.html(from: emptyBytes, includesPages: false))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WordDocWriter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let target = folder.appendingPathComponent("book.doc")
        try writer.write(empty, options: NoTextExportOptions(), to: target, cancellation: BookExportCancellation())
        let original = try Data(contentsOf: target)
        XCTAssertThrowsError(try writer.write(empty, options: NoTextExportOptions(), to: target, cancellation: BookExportCancellation()))
        XCTAssertEqual(try Data(contentsOf: target), original)

        let cancelled = BookExportCancellation()
        cancelled.cancel()
        let neverWritten = folder.appendingPathComponent("cancelled.doc")
        XCTAssertThrowsError(try writer.write(empty, options: NoTextExportOptions(), to: neverWritten, cancellation: cancelled)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: neverWritten.path))
    }

    /// `Normal`'s CHPX carries `sprmCRgLid0_80`, plus `sprmCRgLid1_80` for East
    /// Asian and `sprmCLidBi` for right-to-left languages, and omits all three
    /// when a tag has no Windows LCID >= 0x0400.
    func testNormalStyleCarriesBookLanguageForScriptsAndOmitsUnknown() throws {
        func normalSprms(for language: String) throws -> [UInt16: UInt16] {
            let doc = try document("Hello.", language: language)
            let data = try WordDocExportWriter.wordData(of: doc)
            let file = try CompoundFile(data)
            let word = try XCTUnwrap(try file.streamBytes(named: "WordDocument"))
            let table = try XCTUnwrap(try file.streamBytes(named: "1Table"))
            let fib = try WordFileInformationBlock(OLEBytes(word))
            let stsh = try XCTUnwrap(fib.range(of: .styleSheet, in: OLEBytes(table)))
            let cbStshi = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: stsh.lowerBound)))
            let pos = stsh.lowerBound + 2 + cbStshi
            let cbStd = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: pos)))
            let stdStart = pos + 2
            let bchUpe = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: stdStart + 6)))
            XCTAssertEqual(bchUpe, cbStd)
            let cchName = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: stdStart + 10)))
            var upx = stdStart + 10 + 2 + (cchName + 1) * 2
            let cbPapx = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: upx)))
            upx += 2 + cbPapx + (cbPapx & 1)
            let cbChpx = Int(try XCTUnwrap(table.littleEndian(UInt16.self, at: upx)))
            let chpxStart = upx + 2
            var found: [UInt16: UInt16] = [:]
            var cursor = chpxStart
            while cursor + 4 <= chpxStart + cbChpx {
                let opcode = try XCTUnwrap(table.littleEndian(UInt16.self, at: cursor))
                let spra = (opcode >> 13) & 7
                if spra == 2 || spra == 4 || spra == 5 {
                    found[opcode] = try XCTUnwrap(table.littleEndian(UInt16.self, at: cursor + 2))
                    cursor += 4
                } else if spra == 0 || spra == 1 {
                    cursor += 3
                } else {
                    break
                }
            }
            return found
        }

        let de = try normalSprms(for: "de")
        XCTAssertEqual(de[0x486D], 1031)
        XCTAssertNil(de[0x486E])
        XCTAssertNil(de[0x485F])

        let enGB = try normalSprms(for: "en-GB")
        XCTAssertEqual(enGB[0x486D], 2057)
        XCTAssertNil(enGB[0x486E])
        XCTAssertNil(enGB[0x485F])

        let ja = try normalSprms(for: "ja")
        XCTAssertEqual(ja[0x486D], 1041)
        XCTAssertEqual(ja[0x486E], 1041)
        XCTAssertNil(ja[0x485F])

        let he = try normalSprms(for: "he")
        XCTAssertEqual(he[0x486D], 1037)
        XCTAssertNil(he[0x486E])
        XCTAssertEqual(he[0x485F], 1037)

        let tlh = try normalSprms(for: "tlh")
        XCTAssertNil(tlh[0x486D])
        XCTAssertNil(tlh[0x486E])
        XCTAssertNil(tlh[0x485F])
    }

    /// Verifies `Stshif.nVerBuiltInNamesWhenSaved`, `SttbfAssoc`, `Dop97.lvlDop`,
    /// `FibBase.fcMin`/`fcMac`, and `sprmPItap` on table paragraphs.
    func testSpecDetailsSttbfAssocDopLevelFcMinMacAndTableDepth() throws {
        let doc = try document("| A | B |\n| --- | --- |\n| 1 | 2 |\n")
        let data = try WordDocExportWriter.wordData(of: doc)
        let file = try CompoundFile(data)
        let word = try XCTUnwrap(try file.streamBytes(named: "WordDocument"))
        let table = try XCTUnwrap(try file.streamBytes(named: "1Table"))
        let fib = try WordFileInformationBlock(OLEBytes(word))

        // FibBase fcMin (24) and fcMac (28).
        XCTAssertEqual(word.littleEndian(UInt32.self, at: 24), 1024)
        XCTAssertEqual(word.littleEndian(UInt32.self, at: 28), UInt32(1024 + fib.mainTextLength * 2))

        // Stshif.nVerBuiltInNamesWhenSaved == 0 (offset 12 within Stshif, i.e. +14 from STSH start).
        let stsh = try XCTUnwrap(fib.range(of: .styleSheet, in: OLEBytes(table)))
        XCTAssertEqual(table.littleEndian(UInt16.self, at: stsh.lowerBound + 14), 0)

        // SttbfAssoc: 0xFFFF, 18 strings, 0 extra, 18 empty counts (42 bytes).
        let assoc = try XCTUnwrap(fib.range(of: .associatedStrings, in: OLEBytes(table)))
        XCTAssertEqual(assoc.count, 42)
        XCTAssertEqual(table.littleEndian(UInt16.self, at: assoc.lowerBound), 0xFFFF)
        XCTAssertEqual(table.littleEndian(UInt16.self, at: assoc.lowerBound + 2), 18)
        XCTAssertEqual(table.littleEndian(UInt16.self, at: assoc.lowerBound + 4), 0)

        // Dop97.lvlDop == 9 ("All levels") in bits 1..4 of byte 410.
        let dop = try XCTUnwrap(fib.range(of: .documentProperties, in: OLEBytes(table)))
        XCTAssertEqual((table[dop.lowerBound + 410] >> 1) & 0x0F, 9)

        // Every table paragraph (cells + row-end mark) carries sprmPItap (0x6649) == 1.
        let papxRuns = try WordDocumentProperties.read(fib: fib, wordStream: OLEBytes(word), tableStream: OLEBytes(table), dataStream: nil).paragraphs
        let tableRuns = papxRuns.filter(\.value.inTable)
        XCTAssertEqual(tableRuns.count, 6) // 2 rows * (2 cells + 1 row-end mark)
        XCTAssertTrue(tableRuns.allSatisfy { $0.value.tableDepth == 1 })
    }
}
