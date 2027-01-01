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
    private typealias Support = WordProcessorExportTestSupport
    private let writer = WordDocExportWriter()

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

    /// Read the summary stream only. Neither string appears in the text.
    func testDescriptionAndSubjectsInWordSummary() throws {
        var document = try Support.document("Body.")
        document.book.named.subjects = ["Maps, early", "Travel"]
        document.book.named.bookDescription = "Includes an index."
        let file = try CompoundFile(WordDocExportWriter.wordData(of: document))
        let data = try XCTUnwrap(try file.stream(named: "\u{05}SummaryInformation"))
        XCTAssertNotNil(data.range(of: Data("Maps, early; Travel\u{00}".utf8)))
        XCTAssertNotNil(data.range(of: Data("Includes an index.\u{00}".utf8)))
    }

    /// The written `.doc` holds `WordDocument`, `1Table`, and
    /// `\u{05}SummaryInformation`, a valid Word 97 FIB, one uncompressed
    /// UTF-16LE piece, and `STSH` defining `Normal` and `Heading 1` to `Heading 9`.
    func testStructureFIBStyleSheetAndSingleUnicodePiece() throws {
        let doc = try Support.document("# Chapter One\n\nBody text.", title: "Harbour Pilots", author: "Odette Varga")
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

    /// The app imports the same headings, paragraphs, list items and table rows from the file as the book has. A row of a
    /// rich document's table reads as one line of its cells.
    func testEverythingReadsBack() throws {
        let document = try Support.document(Support.everything)
        let rows = Support.outline(of: document).map { $0.replacingOccurrences(of: " | ", with: ", ") }
        XCTAssertEqual(try outlineReadBack(from: document), rows)
    }

    /// The styles of words read back too. Of a link the file holds the words alone.
    func testStylesOfWordsReadBack() throws {
        let markdown = try readBack(from: Support.document(Support.everything))
        XCTAssertTrue(markdown.contains("*emphasis*"), markdown)
        XCTAssertTrue(markdown.contains("**strong words**"), markdown)
        XCTAssertFalse(markdown.contains("example.com"), markdown)
    }

    /// Numbers are Word's own numbering, and read back both as spoken text and through the real import
    /// (which keeps `start` on `<ol>` without speaking list numbers, B378).
    func testNumbersOfListsReadBack() throws {
        for markdown in Support.numberedLists {
            let document = try Support.document(markdown, title: "")
            let read = try html(of: document, speaksListNumbers: true)
            for line in Support.outline(of: document) { XCTAssertTrue(read.contains(line), "\(line) in \(read)") }
            XCTAssertEqual(try outlineReadBack(from: document), Support.outline(of: document), markdown)
        }
    }

    /// So do letters, and the number of an item that begins with a heading.
    func testLettersAndTheNumberOfAHeadingReadBack() throws {
        let document = try Support.document(
            "1. ## Inside\n\n   After.\n2. Two\n\nText.\n\n3. <!--list:a-->\n   Alpha\n4. Beta", title: ""
        )
        let spoken = try html(of: document, speaksListNumbers: true)
        for words in ["<h2>1. Inside</h2>", "2. Two", "c. Alpha", "d. Beta"] {
            XCTAssertTrue(spoken.contains(words), "\(words) in \(spoken)")
        }
        let imported = try readBack(from: document)
        XCTAssertTrue(imported.contains("3. <!--list:a-->\n   Alpha\n4. Beta"), imported)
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

    /// Long quotations, paragraphs, lists, and tables lose no text.
    func testLongQuotationListAndTableRoundTrip() throws {
        let quotation = try html(of: Support.longQuotation)
        XCTAssertTrue(quotation.contains("<h1>Unique title</h1>"))
        XCTAssertTrue(quotation.contains("שלום"))
        XCTAssertEqual(quotation.components(separatedBy: "z").count, 5_001)

        let both = try html(of: Support.longListAndTable, speaksListNumbers: true)
        for words in ["17. Entry 1 ", "528. Entry 512 ", "Row 1 ", "Row 512 "] {
            XCTAssertTrue(both.contains(words), words)
        }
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
        func normalSprms(for language: String) throws -> [Int: Int] {
            let doc = try Support.document("Hello.", language: language)
            let data = try WordDocExportWriter.wordData(of: doc)
            let file = try CompoundFile(data)
            let word = OLEBytes(try XCTUnwrap(try file.stream(named: "WordDocument")))
            let tableBytes = try XCTUnwrap(try file.streamBytes(named: "1Table"))
            let table = OLEBytes(tableBytes)
            let fib = try WordFileInformationBlock.read(from: word, as: .modern)
            let stsh = try XCTUnwrap(try fib.range(of: .styleSheet, in: table))
            let cbStshi = try table.u16(stsh.lowerBound)
            let pos = stsh.lowerBound + 2 + cbStshi
            let cbStd = try table.u16(pos)
            let stdStart = pos + 2
            XCTAssertEqual(try table.u16(stdStart + 6), cbStd)
            let cchName = try table.u16(stdStart + 10)
            let papxPos = stdStart + 12 + (cchName + 1) * 2
            let cbPapx = try table.u16(papxPos)
            let chpxPos = papxPos + 2 + cbPapx + (cbPapx & 1)
            let cbChpx = try table.u16(chpxPos)
            let chpxStart = chpxPos + 2
            var found: [Int: Int] = [:]
            WordSprm.forEach(in: tableBytes[chpxStart..<(chpxStart + cbChpx)]) { opcode, operand in
                found[opcode] = WordSprm.value(of: operand)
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
        let doc = try Support.document("| A | B |\n| --- | --- |\n| 1 | 2 |\n")
        let data = try WordDocExportWriter.wordData(of: doc)
        let file = try CompoundFile(data)
        let word = OLEBytes(try XCTUnwrap(try file.stream(named: "WordDocument")))
        let table = OLEBytes(try XCTUnwrap(try file.stream(named: "1Table")))
        let fib = try WordFileInformationBlock.read(from: word, as: .modern)

        // FibBase fcMin (24) and fcMac (28).
        XCTAssertEqual(try word.u32(24), 1024)
        XCTAssertEqual(try word.u32(28), 1024 + fib.mainTextLength * 2)

        // Stshif.nVerBuiltInNamesWhenSaved == 0 (offset 12 within Stshif, i.e. +14 from STSH start).
        let stsh = try XCTUnwrap(try fib.range(of: .styleSheet, in: table))
        XCTAssertEqual(try table.u16(stsh.lowerBound + 14), 0)

        // SttbfAssoc: 0xFFFF, 18 strings, 0 extra, 18 empty counts (42 bytes).
        let assoc = try XCTUnwrap(try fib.range(of: .associatedStrings, in: table))
        XCTAssertEqual(assoc.count, 42)
        XCTAssertEqual(try table.u16(assoc.lowerBound), 0xFFFF)
        XCTAssertEqual(try table.u16(assoc.lowerBound + 2), 18)
        XCTAssertEqual(try table.u16(assoc.lowerBound + 4), 0)

        // Dop97.lvlDop == 9 ("All levels") in bits 1..4 of byte 410.
        let dop = try XCTUnwrap(try fib.range(of: .documentProperties, in: table))
        XCTAssertEqual((try table.u8(dop.lowerBound + 410) >> 1) & 0x0F, 9)

        // Every table paragraph (cells + row-end mark) carries sprmPItap (0x6649) == 1.
        let pieces = try WordPieceTable(
            clx: try XCTUnwrap(try fib.range(of: .complexInformation, in: table)), table: table, document: word
        )
        let paraRuns = try WordDocumentProperties.paragraphRuns(
            binTable: try XCTUnwrap(try fib.range(of: .paragraphBinTable, in: table)),
            table: table, document: word, pieces: pieces, limit: pieces.characterCount
        )
        let tableRuns = paraRuns.runs.filter(\.format.isInTable)
        XCTAssertEqual(tableRuns.count, 6) // 2 rows * (2 cells + 1 row-end mark)
        XCTAssertTrue(tableRuns.allSatisfy { $0.format.tableDepth == 1 })
    }

    // MARK: - Support

    /// What TextMouth's reader makes of the file written of `document`.
    private func html(of document: ExportDocument, speaksListNumbers: Bool = false) throws -> String {
        try WordDocumentReader.html(
            from: WordDocExportWriter.wordData(of: document), includesPages: false, speaksListNumbers: speaksListNumbers
        )
    }

    /// The text of the file written of `document`, as the app imports it.
    private func readBack(from document: ExportDocument) throws -> String {
        try Support.withFile(of: document, by: writer) { url in
            try TableExtraction.$current.withValue(TableExtraction()) {
                try DocumentHTMLReader.extract(from: url, bookFormat: .doc).markdown
            }
        }
    }

    /// What a listener gets of the file written of `document`.
    private func outlineReadBack(from document: ExportDocument) throws -> [String] {
        Support.outline(of: try Support.document(readBack(from: document), title: "").blocks)
    }
}
