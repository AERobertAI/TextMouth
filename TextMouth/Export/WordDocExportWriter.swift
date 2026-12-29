import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Word 97-2003 (.doc) Writer (FR47)

/// Writes a text book as a Word 97-2003 binary document (.doc, [MS-DOC]) on
/// both macOS and iOS, using `CompoundFileWriter` and the same shared
/// `WordProcessorBlocks` walk as `DOCXExportWriter` and `ODTExportWriter`.
///
/// The text is stored in one uncompressed UTF-16LE piece (`Clx`), so every
/// character of Unicode survives unchanged. Headings use Word's built-in
/// `Heading 1` to `Heading 9` styles (`sti` 1 to 9) with their outline levels
/// (`sprmPOutLvl`), so screen readers and Word's navigation pane list them.
/// Bold, italic, code font, right-to-left text, block quotes, thematic breaks,
/// native Word lists (`PlfLst`/`PlfLfo`), native Word tables (`sprmTDefTable`),
/// the book's language in `Normal`, and SummaryInformation title and author
/// ([MS-OLEPS]) are all written from the specifications. Hyperlinks keep their
/// text without field addresses, since a simple reader would show or speak a
/// field's instructions.
package struct WordDocExportWriter: TextExportFileWriter {
    package let id = "doc"
    package let name = "Word 97-2003 (.doc)" // l10n: no (a file format's name)
    package let fileExtension = "doc"
    package var hint: String {
        // Translators: Hint of Export Convert to picker for Word 97-2003 (.doc). Word, Pages: app names.
        InterfaceText.line("wordDocExportWriter.hint", "Word 97-2003 document, with each heading at its outline level, for Word, Pages, and other word processors.")
    }

    /// Creates a Word 97-2003 writer.
    package init() {}

    /// The sentence a Word 97-2003 export fails with when a document exceeds
    /// the binary format's 30-bit file-offset limit.
    package static var failureSentence: String {
        // Translators: Word 97-2003 export error after file name.
        InterfaceText.line("wordDocExportWriter.failureSentence", "The book's text could not be made into a Word 97-2003 document.")
    }

    /// Writes `document` as a new Word 97-2003 compound file at `url`, never
    /// overwriting an existing file.
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try cancellation.checkCancelled()
        let bytes = try Self.wordData(of: document, cancellation: cancellation)
        try cancellation.checkCancelled()
        try bytes.write(to: url, options: .withoutOverwriting)
    }

    /// Encodes `document` as a Word 97-2003 binary document (`Data`).
    package static func wordData(
        of document: ExportDocument,
        cancellation: BookExportCancellation = BookExportCancellation()
    ) throws -> Data {
        var builder = DocumentBuilder(document)
        try builder.build(cancellation: cancellation)
        return try builder.finish()
    }
}

// MARK: - Binary Word Document Builder

private extension WordDocExportWriter {
    typealias Look = WordProcessorLook

    /// Writer-specific SPRM opcodes ([MS-DOC] 2.6) beyond those `WordSprm` already defines.
    enum Sprm {
        static let keepFollow: UInt16 = 0x2406
        static let spaceBefore: UInt16 = 0xA413
        static let spaceAfter: UInt16 = 0xA414
        static let leftIndent: UInt16 = 0x845E
        static let firstLineIndent: UInt16 = 0x8460
        static let bidiParagraph: UInt16 = 0x2441
        static let bottomBorder: UInt16 = 0x6426
        static let defineTable: UInt16 = 0xD608
        static let fontFE: UInt16 = 0x4A50
        static let fontOther: UInt16 = 0x4A51
        static let fontBi: UInt16 = 0x4A5E
        static let bidiRun: UInt16 = 0x085A
        static let boldBi: UInt16 = 0x085C
        static let italicBi: UInt16 = 0x085D
        static let fontSizeBi: UInt16 = 0x4A61
        static let lidDefault: UInt16 = 0x486D
        static let lidEastAsia: UInt16 = 0x486E
        static let lidBi: UInt16 = 0x485F
        static let pageWidth: UInt16 = 0xB01F
        static let pageHeight: UInt16 = 0xB020
        static let marginLeft: UInt16 = 0xB021
        static let marginRight: UInt16 = 0xB022
        static let marginTop: UInt16 = 0x9023
        static let marginBottom: UInt16 = 0x9024
    }

    /// Walks `WordProcessorBlocks` once and assembles the compound file's streams.
    struct DocumentBuilder {
        private static let textStart = 1024
        /// Maximum UTF-16 byte length fitting `FcCompressed`'s 30-bit offset ([MS-DOC] 2.9.73).
        private static let maxTextBytes = 0x3FFF_FFFF - textStart
        private static let fkpSize = 512
        /// Maximum `grpprl` bytes that fit inline inside a 512-byte `PapxFkp` page.
        private static let maxInlinePapxSprms = 484
        private static let mostOrderedLists = 2_000
        private static let highestListStart = 32_767
        /// `CLSID_WordDocument` (`{00020906-0000-0000-C000-000000000046}`).
        private static let wordCLSID: [UInt8] = [
            0x06, 0x09, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00,
            0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46,
        ]
        /// `FMTID_SummaryInformation` (`{F29F85E0-4FF9-1068-AB91-08002B27B3D9}`).
        private static let summaryFMTID: [UInt8] = [
            0xE0, 0x85, 0x9F, 0xF2, 0xF9, 0x4F, 0x68, 0x10,
            0xAB, 0x91, 0x08, 0x00, 0x2B, 0x27, 0xB3, 0xD9,
        ]

        private enum LastBlock { case paragraph, table }

        private struct OrderedListInstance {
            let level: Int
            let start: Int
            let style: NumberedListParts.Style?
        }

        private struct FormatRun {
            var startFC: Int
            var endFC: Int
            let blob: [UInt8]
        }

        private let book: ExportBookDetails
        private var blocks: WordProcessorBlocks
        private let isRightToLeft: Bool?
        private var directions = ExportTextDirection.Stretches(of: "", inRightToLeftParagraph: false)
        private var last: LastBlock?

        /// Main `WordDocument` bytes: 1024-byte FIB space, then UTF-16LE text, then Sepx and FKPs.
        private var word: [UInt8]
        /// Optional `Data` stream for `sprmPHugePapx` (wide table rows whose PAPX exceeds one FKP).
        private var dataStream: [UInt8] = []
        private var paragraphRuns: [FormatRun] = []
        private var characterRuns: [FormatRun] = []
        /// Active list stack: nil means plain-text fallback; 1 is bullets; 2... are ordered instances.
        private var listInstances: [Int?] = []
        private var orderedLists: [OrderedListInstance] = []
        private var usesBullets = false

        /// State for a streamed long paragraph (`.opening` followed by `.words`).
        private var openParagraphStartFC = 0
        private var openParagraphProps: [UInt8] = []
        private var openParagraphIsCode = false

        init(_ document: ExportDocument) {
            book = document.book
            blocks = WordProcessorBlocks(document)
            isRightToLeft = document.book.knownLanguage.map(ExportTextDirection.isRightToLeft)
            word = [UInt8](repeating: 0, count: Self.textStart)
        }

        /// Consumes every piece of `WordProcessorBlocks`, checking cancellation regularly.
        mutating func build(cancellation: BookExportCancellation) throws {
            var piecesSeen = 0
            while let piece = blocks.next() {
                piecesSeen += 1
                if piecesSeen & 63 == 0 { try cancellation.checkCancelled() }
                switch piece {
                case let .heading(heading, indent):
                    writeParagraph(style: headingStyle(heading.level), indent: indent.total, runs: heading.runs)
                case let .paragraph(runs, indent):
                    writeParagraph(
                        style: 0, indent: indent.total,
                        spaceAfter: indent.list > 0 ? Look.listParagraphSpace : nil, runs: runs
                    )
                case let .code(text, indent):
                    writeParagraph(style: 0, indent: indent.total, runs: [ExportRun(text, isCode: true)])
                case .line:
                    writeParagraph(style: 0, hasBottomBorder: true, runs: [])
                case let .list(list, _):
                    if !list.isOrdered { usesBullets = true }
                    listInstances.append(list.isOrdered ? nil : 1)
                case let .item(item):
                    writeListItem(item)
                case .endItem:
                    break
                case .endList:
                    listInstances.removeLast()
                case let .row(row):
                    writeTableRow(row)
                case let .opening(text, isCode, indent):
                    let rtl = isRightToLeft ?? ExportTextDirection.opensFromTheRight(text)
                    directions = .init(of: text, inRightToLeftParagraph: rtl)
                    openParagraphStartFC = word.count
                    openParagraphIsCode = isCode
                    openParagraphProps = paragraphBlob(
                        style: 0, indent: indent.total,
                        spaceAfter: indent.list > 0 ? Look.listParagraphSpace : nil, isRTL: rtl
                    )
                case let .words(text, isLast):
                    try cancellation.checkCancelled()
                    for (part, rtl) in directions.take(text) {
                        appendRun(part, isBold: false, isItalic: false, isCode: openParagraphIsCode, isRTL: rtl)
                    }
                    if isLast {
                        appendControl(0x0D)
                        paragraphRuns.append(FormatRun(startFC: openParagraphStartFC, endFC: word.count, blob: openParagraphProps))
                        last = .paragraph
                    }
                }
                if word.count - Self.textStart > Self.maxTextBytes {
                    throw TextExportError(WordDocExportWriter.failureSentence)
                }
            }
            // Word requires at least one paragraph, and a paragraph after any trailing table.
            if last != .paragraph { writeParagraph(style: 0, runs: []) }
        }

        // MARK: Paragraphs, Lists, and Tables

        /// Maps a heading level to Word's built-in `Heading 1`..`Heading 9` style slot (`1...9`).
        private func headingStyle(_ level: Int) -> Int {
            min(max(level, 1), 9)
        }

        /// Writes one list item's opening paragraph or heading, allocating a `PlfLfo` instance when needed.
        private mutating func writeListItem(_ item: WordProcessorBlocks.Item) {
            let level = Look.listLevel(item.list)
            let place = listInstances.count - 1
            if item.list.isOrdered, item.isFirst || item.restarts {
                listInstances[place] = allocateOrderedList(level: level, start: item.number, style: item.list.style)
            }
            let instance = listInstances[place]
            let style = item.heading.map { headingStyle($0.level) } ?? 0
            let indent = (instance == nil || item.indent.quotes > 0) ? item.indent.total : 0
            let prefix = instance == nil ? Look.mark(of: item.number, in: item.list) + "\t" : ""
            writeParagraph(
                style: style, indent: indent, hangs: instance == nil,
                spaceAfter: item.heading == nil ? Look.listParagraphSpace : nil,
                list: instance.map { ($0, level) }, prefix: prefix, runs: item.runs
            )
        }

        /// Allocates a 1-based `PlfLfo` index (`2...`) for an ordered list or restart, or nil past the cap.
        private mutating func allocateOrderedList(level: Int, start: Int, style: NumberedListParts.Style?) -> Int? {
            guard orderedLists.count < Self.mostOrderedLists, (0...Self.highestListStart).contains(start) else { return nil }
            orderedLists.append(OrderedListInstance(level: level, start: start, style: style))
            return 1 + orderedLists.count
        }

        /// Writes one table row: cell paragraphs ending in `0x07`, then a row-end mark with `sprmTDefTable`.
        private mutating func writeTableRow(_ row: WordProcessorBlocks.Row) {
            if row.isFirst, last == .table { writeParagraph(style: 0, runs: []) }
            for cell in row.cells {
                writeParagraph(
                    style: 0, spaceAfter: 0, inTable: true, forceBold: row.isHeader,
                    terminator: 0x07, runs: [ExportRun(cell)]
                )
            }
            // Row-end mark (`0x07`) carrying `sprmPFInTable`, `sprmPFTtp`, optional `sprmTTableHeader`, `sprmTDefTable`.
            let markStart = word.count
            appendControl(0x07)
            let columns = row.cells.count
            let indent = row.indent.total
            let width = max(1, (Look.textWidth - indent) / columns)
            var sprms: [UInt8] = []
            appendSprm1(&sprms, UInt16(WordSprm.inTable), 1)
            appendSprm1(&sprms, UInt16(WordSprm.rowEnd), 1)
            appendSprm4(&sprms, UInt16(WordSprm.tableDepth), 1)
            if row.isHeader { appendSprm1(&sprms, UInt16(WordSprm.headerRow), 1) }
            // sprmTDefTable ([MS-DOC] 2.9.307): cb = operandBytes - 1 = 4 + 22 * columns.
            sprms.appendLittleEndian(Sprm.defineTable)
            sprms.appendLittleEndian(UInt16(4 + 22 * columns))
            sprms.append(UInt8(columns))
            for boundary in 0...columns {
                sprms.appendLittleEndian(UInt16(bitPattern: Int16(clamping: indent + boundary * width)))
            }
            // Each TC80 (20 bytes): 4 zero bytes + 4 Brc80 borders (0.5pt single auto: [4, 1, 0, 0]).
            let cellBorder: [UInt8] = [4, 1, 0, 0]
            for _ in 0..<columns {
                sprms += [0, 0, 0, 0] + cellBorder + cellBorder + cellBorder + cellBorder
            }
            paragraphRuns.append(FormatRun(startFC: markStart, endFC: word.count, blob: makePapxBlob(style: 0, sprms: sprms)))
            if row.isLast { last = .table }
        }

        /// Writes one complete paragraph with its runs and ending mark (`0x0D` or `0x07`).
        private mutating func writeParagraph(
            style: Int,
            indent: Int = 0,
            hangs: Bool = false,
            spaceAfter: Int? = nil,
            hasBottomBorder: Bool = false,
            inTable: Bool = false,
            list: (instance: Int, level: Int)? = nil,
            forceBold: Bool = false,
            prefix: String = "",
            terminator: UInt16 = 0x0D,
            runs: [ExportRun]
        ) {
            let startFC = word.count
            let plain = runs.plainText
            let rtl = isRightToLeft ?? ExportTextDirection.opensFromTheRight(plain)
            if !prefix.isEmpty {
                appendRun(prefix, isBold: false, isItalic: false, isCode: false, isRTL: rtl)
            }
            var stretches = ExportTextDirection.Stretches(of: plain, inRightToLeftParagraph: rtl)
            for run in runs {
                for (part, runRTL) in stretches.take(run.text) {
                    appendRun(
                        part, isBold: run.isStrong || forceBold, isItalic: run.isEmphasis,
                        isCode: run.isCode, isRTL: runRTL
                    )
                }
            }
            appendControl(terminator)
            let blob = paragraphBlob(
                style: style, indent: indent, hangs: hangs, spaceAfter: spaceAfter,
                hasBottomBorder: hasBottomBorder, inTable: inTable, list: list, isRTL: rtl
            )
            paragraphRuns.append(FormatRun(startFC: startFC, endFC: word.count, blob: blob))
            if !inTable { last = .paragraph }
        }

        /// Encodes `text` as UTF-16LE into `word`, substituting `\n` -> `0x0B` and `\r` -> space,
        /// dropping forbidden Word control codes, and recording its character formatting run.
        private mutating func appendRun(_ text: String, isBold: Bool, isItalic: Bool, isCode: Bool, isRTL: Bool) {
            let startFC = word.count
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x0A: word.appendLittleEndian(UInt16(0x000B))
                case 0x09: word.appendLittleEndian(UInt16(0x0009))
                case 0x0D: word.appendLittleEndian(UInt16(0x0020))
                case 0x00..<0x20, 0x7F, 0xFFFE, 0xFFFF: continue
                default:
                    for unit in scalar.utf16 { word.appendLittleEndian(unit) }
                }
            }
            guard word.count > startFC else { return }
            recordCharacterRun(startFC: startFC, endFC: word.count, blob: characterBlob(
                isBold: isBold, isItalic: isItalic, isCode: isCode, isRTL: isRTL
            ))
        }

        /// Appends one Word structural control character (`0x0D` or `0x07`) with default character properties.
        private mutating func appendControl(_ unit: UInt16) {
            let startFC = word.count
            word.appendLittleEndian(unit)
            recordCharacterRun(startFC: startFC, endFC: word.count, blob: [])
        }

        /// Merges adjacent character runs sharing identical formatting bytes to keep `ChpxFkp` compact.
        private mutating func recordCharacterRun(startFC: Int, endFC: Int, blob: [UInt8]) {
            if let lastIndex = characterRuns.indices.last,
               characterRuns[lastIndex].endFC == startFC,
               characterRuns[lastIndex].blob == blob {
                characterRuns[lastIndex].endFC = endFC
            } else {
                characterRuns.append(FormatRun(startFC: startFC, endFC: endFC, blob: blob))
            }
        }

        // MARK: Property Blobs (PAPX / CHPX)

        /// Builds a paragraph property blob (`istd` + `grpprl`); plain `Normal` carries `istd = 0`
        /// so readers such as Apple's `textutil` apply `Normal`'s style properties like Word does.
        private mutating func paragraphBlob(
            style: Int,
            indent: Int = 0,
            hangs: Bool = false,
            spaceAfter: Int? = nil,
            hasBottomBorder: Bool = false,
            inTable: Bool = false,
            list: (instance: Int, level: Int)? = nil,
            isRTL: Bool = false
        ) -> [UInt8] {
            var sprms: [UInt8] = []
            if let list {
                appendSprm1(&sprms, UInt16(WordSprm.listLevel), UInt8(list.level))
                appendSprm2(&sprms, UInt16(WordSprm.listIndex), UInt16(list.instance))
            }
            if inTable {
                appendSprm1(&sprms, UInt16(WordSprm.inTable), 1)
                appendSprm4(&sprms, UInt16(WordSprm.tableDepth), 1)
            }
            if isRTL { appendSprm1(&sprms, Sprm.bidiParagraph, 1) }
            if indent > 0 {
                appendSprm2(&sprms, Sprm.leftIndent, UInt16(bitPattern: Int16(clamping: indent)))
                if hangs {
                    appendSprm2(&sprms, Sprm.firstLineIndent, UInt16(bitPattern: Int16(-Look.listStep)))
                }
            }
            if let spaceAfter { appendSprm2(&sprms, Sprm.spaceAfter, UInt16(spaceAfter)) }
            if hasBottomBorder {
                sprms.appendLittleEndian(Sprm.bottomBorder)
                sprms += [4, 1, 0, 1] // 0.5pt single auto-color border, 1pt space
            }
            return makePapxBlob(style: style, sprms: sprms)
        }

        /// Builds `GrpprlAndIstd`, redirecting oversized `sprms` into `Data` via `sprmPHugePapx`.
        private mutating func makePapxBlob(style: Int, sprms: [UInt8]) -> [UInt8] {
            var blob: [UInt8] = []
            blob.appendLittleEndian(UInt16(style))
            if sprms.count <= Self.maxInlinePapxSprms {
                blob += sprms
            } else {
                let offset = dataStream.count
                dataStream.appendLittleEndian(UInt16(sprms.count))
                dataStream += sprms
                blob.appendLittleEndian(UInt16(WordSprm.hugeParagraphProperties))
                blob.appendLittleEndian(UInt32(offset))
            }
            return blob
        }

        /// Builds a character property `grpprl`, or empty when no direct styling applies.
        private func characterBlob(isBold: Bool, isItalic: Bool, isCode: Bool, isRTL: Bool) -> [UInt8] {
            var sprms: [UInt8] = []
            if isBold {
                appendSprm1(&sprms, UInt16(WordSprm.bold), 1)
                appendSprm1(&sprms, Sprm.boldBi, 1)
            }
            if isItalic {
                appendSprm1(&sprms, UInt16(WordSprm.italic), 1)
                appendSprm1(&sprms, Sprm.italicBi, 1)
            }
            if isCode {
                appendSprm2(&sprms, UInt16(WordSprm.fontAscii), 1)
                appendSprm2(&sprms, Sprm.fontFE, 1)
                appendSprm2(&sprms, Sprm.fontOther, 1)
                appendSprm2(&sprms, Sprm.fontBi, 1)
            }
            if isRTL { appendSprm1(&sprms, Sprm.bidiRun, 1) }
            return sprms
        }

        // MARK: Stream Assembly

        /// Finalizes `WordDocument`, `1Table`, `\u{05}SummaryInformation`, and optional `Data`,
        /// returning the finished compound file.
        mutating func finish() throws -> Data {
            let textEndFC = word.count
            let ccpText = (textEndFC - Self.textStart) / 2

            // Section properties (`Sepx`): Letter (12240 x 15840 twips) with 1-inch margins.
            let sepxOffset = word.count
            var sepxSprms: [UInt8] = []
            appendSprm2(&sepxSprms, Sprm.pageWidth, 12_240)
            appendSprm2(&sepxSprms, Sprm.pageHeight, 15_840)
            appendSprm2(&sepxSprms, Sprm.marginLeft, 1_440)
            appendSprm2(&sepxSprms, Sprm.marginRight, 1_440)
            appendSprm2(&sepxSprms, Sprm.marginTop, 1_440)
            appendSprm2(&sepxSprms, Sprm.marginBottom, 1_440)
            word.appendLittleEndian(UInt16(sepxSprms.count))
            word += sepxSprms
            pad(&word, toMultipleOf: Self.fkpSize)

            // Formatted disk pages (`PapxFkp` and `ChpxFkp`) appended to `WordDocument`.
            let paragraphBinTable = packFKPs(paragraphRuns, isParagraph: true)
            let characterBinTable = packFKPs(characterRuns, isParagraph: false)
            if word.count < CompoundFile.miniStreamCutoff {
                word += [UInt8](repeating: 0, count: CompoundFile.miniStreamCutoff - word.count)
            }

            // Build `1Table` stream and record FIB (offset, length) pairs.
            var table: [UInt8] = []
            var pairs: [(WordFileInformationBlock.Structure, Int, Int)] = []

            let stsh = styleSheetBytes()
            pairs.append((.originalStyleSheet, table.count, stsh.count))
            pairs.append((.styleSheet, table.count, stsh.count))
            table += stsh
            pad(&table, toMultipleOf: 4)

            let sed = sectionTableBytes(ccpText: ccpText, sepxOffset: sepxOffset)
            pairs.append((.sectionTable, table.count, sed.count))
            table += sed
            pad(&table, toMultipleOf: 4)

            pairs.append((.characterBinTable, table.count, characterBinTable.count))
            table += characterBinTable
            pad(&table, toMultipleOf: 4)

            pairs.append((.paragraphBinTable, table.count, paragraphBinTable.count))
            table += paragraphBinTable
            pad(&table, toMultipleOf: 4)

            let ffn = fontTableBytes()
            pairs.append((.fontTable, table.count, ffn.count))
            table += ffn
            pad(&table, toMultipleOf: 4)

            let dop = documentPropertiesBytes()
            pairs.append((.documentProperties, table.count, dop.count))
            table += dop
            pad(&table, toMultipleOf: 4)

            let assoc: [UInt8] = [0xFF, 0xFF, 18, 0, 0, 0] + [UInt8](repeating: 0, count: 36)
            pairs.append((.associatedStrings, table.count, assoc.count))
            table += assoc
            pad(&table, toMultipleOf: 4)

            let clx = pieceTableBytes(ccpText: ccpText)
            pairs.append((.complexInformation, table.count, clx.count))
            table += clx
            pad(&table, toMultipleOf: 4)

            if usesBullets || !orderedLists.isEmpty {
                let lists = listTablesBytes()
                pairs.append((.listFormats, table.count, lists.plfLstHeader.count))
                table += lists.plfLstHeader + lists.levels
                pad(&table, toMultipleOf: 4)
                pairs.append((.listOverrides, table.count, lists.plfLfo.count))
                table += lists.plfLfo
                pad(&table, toMultipleOf: 4)
            }
            if table.count < CompoundFile.miniStreamCutoff {
                table += [UInt8](repeating: 0, count: CompoundFile.miniStreamCutoff - table.count)
            }

            // Write the Word 97 FIB ([MS-DOC] 2.5.1) into `word[0..<900]`.
            writeFIB(ccpText: ccpText, textEndFC: textEndFC, pairs: pairs)

            var streams = [
                CompoundFileWriter.Stream(name: "WordDocument", bytes: word),
                CompoundFileWriter.Stream(name: "1Table", bytes: table),
                CompoundFileWriter.Stream(name: "\u{05}SummaryInformation", bytes: summaryInformationBytes()),
            ]
            if !dataStream.isEmpty {
                if dataStream.count < CompoundFile.miniStreamCutoff {
                    dataStream += [UInt8](repeating: 0, count: CompoundFile.miniStreamCutoff - dataStream.count)
                }
                streams.append(CompoundFileWriter.Stream(name: "Data", bytes: dataStream))
            }
            return CompoundFileWriter.data(streams: streams, rootCLSID: Self.wordCLSID)
        }

        /// Writes the Word 97 FIB (`FibBase`, `FibRgW97`, `FibRgLw97`, `FibRgFcLcb97`, `cswNew`).
        private mutating func writeFIB(ccpText: Int, textEndFC: Int, pairs: [(WordFileInformationBlock.Structure, Int, Int)]) {
            // FibBase (32 bytes, [MS-DOC] 2.5.2): wIdent, nFib, lid, flags (fWhichTblStm | fExtChar), nFibBack, fcMin, fcMac.
            word.setLittleEndian(UInt16(WordFileInformationBlock.identifier), at: 0)
            word.setLittleEndian(UInt16(WordFileInformationBlock.firstWord97Version), at: 2)
            word.setLittleEndian(UInt16(0x0409), at: 6)
            word.setLittleEndian(UInt16(0x1200), at: 10)
            word.setLittleEndian(UInt16(0x00BF), at: 12)
            word.setLittleEndian(UInt32(Self.textStart), at: 24)
            word.setLittleEndian(UInt32(textEndFC), at: 28)
            // csw = 14 (`FibRgW97`, 28 bytes), lidFE at 0x3C.
            word.setLittleEndian(UInt16(14), at: 32)
            word.setLittleEndian(UInt16(0x0409), at: 60)
            // cslw = 22 (`FibRgLw97`, 88 bytes): cbMac at 64, ccpText at 76.
            word.setLittleEndian(UInt16(22), at: 62)
            word.setLittleEndian(UInt32(word.count), at: 64)
            word.setLittleEndian(UInt32(ccpText), at: 76)
            // cbRgFcLcb = 93 (`FibRgFcLcb97`, pairs start at 154).
            word.setLittleEndian(UInt16(93), at: 152)
            for (structure, offset, length) in pairs {
                let slot = 154 + structure.rawValue * 8
                word.setLittleEndian(UInt32(offset), at: slot)
                word.setLittleEndian(UInt32(length), at: slot + 4)
            }
        }

        // MARK: Formatted Disk Pages

        /// Packs contiguous `runs` into 512-byte `PapxFkp` or `ChpxFkp` pages in `word`,
        /// deduplicating identical property blobs within each page, and returns the bin table PLC.
        private mutating func packFKPs(_ runs: [FormatRun], isParagraph: Bool) -> [UInt8] {
            let entrySize = isParagraph ? 13 : 1
            let maxRuns = (Self.fkpSize - 1 - 4) / (4 + entrySize)
            var pageNumbers: [UInt32] = []
            var pageFirstFCs: [UInt32] = []
            var index = 0
            while index < runs.count {
                var page = [UInt8](repeating: 0, count: Self.fkpSize)
                var top = Self.fkpSize - 1
                var count = 0
                var placed: [[UInt8]: Int] = [:]
                var runOffsets: [UInt8] = []
                while index + count < runs.count, count < maxRuns {
                    let raw = runs[index + count].blob
                    let framed = frameBlob(raw, isParagraph: isParagraph)
                    let usedAfter = (count + 2) * 4 + (count + 1) * entrySize
                    if framed.isEmpty {
                        if usedAfter > top { break }
                        runOffsets.append(0)
                    } else if let existing = placed[framed] {
                        if usedAfter > top { break }
                        runOffsets.append(UInt8(existing / 2))
                    } else {
                        let newTop = (top - framed.count) & ~1
                        if usedAfter > newTop { break }
                        page.replaceSubrange(newTop..<newTop + framed.count, with: framed)
                        placed[framed] = newTop
                        top = newTop
                        runOffsets.append(UInt8(newTop / 2))
                    }
                    count += 1
                }
                for position in 0..<count {
                    page.setLittleEndian(UInt32(runs[index + position].startFC), at: position * 4)
                    page[(count + 1) * 4 + position * entrySize] = runOffsets[position]
                }
                page.setLittleEndian(UInt32(runs[index + count - 1].endFC), at: count * 4)
                page[Self.fkpSize - 1] = UInt8(count)
                pageNumbers.append(UInt32(word.count / Self.fkpSize))
                pageFirstFCs.append(UInt32(runs[index].startFC))
                word += page
                index += count
            }
            var plc: [UInt8] = []
            plc.reserveCapacity((pageFirstFCs.count + 1) * 4 + pageNumbers.count * 4)
            for fc in pageFirstFCs { plc.appendLittleEndian(fc) }
            plc.appendLittleEndian(UInt32(runs.last?.endFC ?? Self.textStart))
            for pn in pageNumbers { plc.appendLittleEndian(pn) }
            return plc
        }

        /// Adds the FKP length prefix (`PapxInFkp` word-count prefix or `Chpx` byte-count prefix).
        private func frameBlob(_ blob: [UInt8], isParagraph: Bool) -> [UInt8] {
            guard !blob.isEmpty else { return [] }
            if isParagraph {
                return blob.count % 2 == 1 ? [UInt8((blob.count + 1) / 2)] + blob : [0, UInt8(blob.count / 2)] + blob
            }
            return [UInt8(blob.count)] + blob
        }

        // MARK: Table-Stream Structures

        /// Builds `STSH` ([MS-DOC] 2.9.271): `Normal` (0), `Heading 1`..`Heading 9` (1..9),
        /// `Default Paragraph Font` (10), and empty fixed slots 11..14.
        private func styleSheetBytes() -> [UInt8] {
            // Stshi: cbStshi (18) + Stshif (cstd=15, cbSTDBaseInFile=10, flags=1, stiMax=105, istdMaxFixed=15, ver=0, fonts=[0,0,0]).
            var bytes: [UInt8] = []
            for value: UInt16 in [18, 15, 10, 1, 105, 15, 0, 0, 0, 0] { bytes.appendLittleEndian(value) }

            // Slot 0: Normal.
            var normalPapx: [UInt8] = []
            appendSprm2(&normalPapx, Sprm.spaceAfter, UInt16(Look.paragraphSpace))
            var normalChpx: [UInt8] = []
            appendSprm2(&normalChpx, UInt16(WordSprm.fontSize), UInt16(Look.bodySize))
            appendSprm2(&normalChpx, Sprm.fontSizeBi, UInt16(Look.bodySize))
            appendSprm2(&normalChpx, UInt16(WordSprm.fontAscii), 0)
            appendSprm2(&normalChpx, Sprm.fontFE, 0)
            appendSprm2(&normalChpx, Sprm.fontOther, 0)
            appendSprm2(&normalChpx, Sprm.fontBi, 0)
            if let tag = book.knownLanguage, let lid = Self.windowsLanguageID(for: tag) {
                appendSprm2(&normalChpx, Sprm.lidDefault, lid)
                if ExportTextDirection.isEastAsian(language: tag) { appendSprm2(&normalChpx, Sprm.lidEastAsia, lid) }
                if ExportTextDirection.isRightToLeft(language: tag) { appendSprm2(&normalChpx, Sprm.lidBi, lid) }
            }
            bytes += styleBytes(sti: 0, kind: 1, basedOn: 0x0FFF, next: 0, istd: 0, name: "Normal", papx: normalPapx, chpx: normalChpx) // l10n: no (Word style name)

            // Slots 1..9: Heading 1 to Heading 9 with outline levels 0..8.
            for level in 1...9 {
                let size = level <= Look.headingSizes.count ? Look.headingSizes[level - 1] : Look.bodySize
                var papx: [UInt8] = []
                appendSprm1(&papx, UInt16(WordSprm.outlineLevel), UInt8(level - 1))
                appendSprm1(&papx, Sprm.keepFollow, 1)
                appendSprm2(&papx, Sprm.spaceBefore, UInt16(Look.headingSpace))
                appendSprm2(&papx, Sprm.spaceAfter, UInt16(Look.paragraphSpace))
                var chpx: [UInt8] = []
                appendSprm1(&chpx, UInt16(WordSprm.bold), 1)
                appendSprm1(&chpx, Sprm.boldBi, 1)
                appendSprm2(&chpx, UInt16(WordSprm.fontSize), UInt16(size))
                appendSprm2(&chpx, Sprm.fontSizeBi, UInt16(size))
                bytes += styleBytes(sti: level, kind: 1, basedOn: 0, next: 0, istd: level, name: "Heading \(level)", papx: papx, chpx: chpx) // l10n: no (Word style name)
            }

            // Slot 10: Default Paragraph Font (mandatory character style, sti = 65).
            bytes += styleBytes(sti: 65, kind: 2, basedOn: 0x0FFF, next: 10, istd: 10, name: "Default Paragraph Font", papx: [], chpx: []) // l10n: no (Word style name)
            // Slots 11..14: empty fixed slots.
            for _ in 11..<15 { bytes.appendLittleEndian(UInt16(0)) }
            return bytes
        }

        /// Encodes one `LPStd` (`cbStd` + `StdfBase` + `xstzName` + `UPX` groups).
        private func styleBytes(
            sti: Int, kind: Int, basedOn: Int, next: Int, istd: Int, name: String, papx: [UInt8], chpx: [UInt8]
        ) -> [UInt8] {
            let cupx = kind == 1 ? 2 : 1
            var std: [UInt8] = []
            std.appendLittleEndian(UInt16(sti & 0x0FFF))
            std.appendLittleEndian(UInt16((kind & 0x0F) | ((basedOn & 0x0FFF) << 4)))
            std.appendLittleEndian(UInt16((cupx & 0x0F) | ((next & 0x0FFF) << 4)))
            std.appendLittleEndian(UInt16(0))
            std.appendLittleEndian(UInt16(0))
            let units = Array(name.utf16)
            std.appendLittleEndian(UInt16(units.count))
            for unit in units { std.appendLittleEndian(unit) }
            std.appendLittleEndian(UInt16(0))
            func appendUPX(_ group: [UInt8]) {
                std.appendLittleEndian(UInt16(group.count))
                std += group
                if group.count % 2 == 1 { std.append(0) }
            }
            if kind == 1 {
                var paragraphGroup: [UInt8] = []
                paragraphGroup.appendLittleEndian(UInt16(istd))
                paragraphGroup += papx
                appendUPX(paragraphGroup)
            }
            appendUPX(chpx)
            std.setLittleEndian(UInt16(std.count), at: 6) // StdfBase.bchUpe == cbStd ([MS-DOC] 2.9.260)
            var lpStd: [UInt8] = []
            lpStd.appendLittleEndian(UInt16(std.count))
            lpStd += std
            return lpStd
        }

        /// Builds `SttbfFfn` ([MS-DOC] 2.9.268) naming `Helvetica` (0) and `Courier New` (1).
        private func fontTableBytes() -> [UInt8] {
            let entries: [(name: String, flags: UInt8)] = [(Look.textFont, 0x24), (Look.codeFont, 0x35)]
            var bytes: [UInt8] = []
            bytes.appendLittleEndian(UInt16(entries.count))
            bytes.appendLittleEndian(UInt16(0))
            for entry in entries {
                let units = Array(entry.name.utf16)
                let nameBytes = (units.count + 1) * 2
                bytes.append(UInt8(39 + nameBytes))
                bytes.append(entry.flags)
                bytes.appendLittleEndian(UInt16(400)) // normal weight
                bytes += [0, 0] + [UInt8](repeating: 0, count: 34)
                for unit in units { bytes.appendLittleEndian(unit) }
                bytes.appendLittleEndian(UInt16(0))
            }
            return bytes
        }

        /// Builds `PlcfSed` ([MS-DOC] 2.8.25) with one section covering `0..<ccpText`.
        private func sectionTableBytes(ccpText: Int, sepxOffset: Int) -> [UInt8] {
            var bytes: [UInt8] = []
            bytes.appendLittleEndian(UInt32(0))
            bytes.appendLittleEndian(UInt32(ccpText))
            bytes.appendLittleEndian(UInt16(0))
            bytes.appendLittleEndian(UInt32(sepxOffset))
            bytes.appendLittleEndian(UInt16(0))
            bytes.appendLittleEndian(UInt32(0))
            return bytes
        }

        /// Builds `Dop97` (500 bytes, [MS-DOC] 2.7.5) with default tab stop, hyphenation zone,
        /// and `lvlDop = 9` ("All levels" shown in outline view).
        private func documentPropertiesBytes() -> [UInt8] {
            var dop = [UInt8](repeating: 0, count: 500)
            dop.setLittleEndian(UInt16(720), at: 10)
            dop.setLittleEndian(UInt16(360), at: 14)
            dop[410] = 9 << 1
            return dop
        }

        /// Builds `Clx` ([MS-DOC] 2.9.38) holding one uncompressed UTF-16LE piece at `textStart`.
        private func pieceTableBytes(ccpText: Int) -> [UInt8] {
            var bytes: [UInt8] = [0x02]
            bytes.appendLittleEndian(UInt32(16)) // PlcPcd: 2 CPs (8) + 1 Pcd (8)
            bytes.appendLittleEndian(UInt32(0))
            bytes.appendLittleEndian(UInt32(ccpText))
            bytes.appendLittleEndian(UInt16(0))
            bytes.appendLittleEndian(UInt32(Self.textStart)) // bit 30 clear => UTF-16LE
            bytes.appendLittleEndian(UInt16(0))
            return bytes
        }

        /// Builds `PlfLst` (header + `LVL` stream) and `PlfLfo` ([MS-DOC] 2.9.200–201).
        private func listTablesBytes() -> (plfLstHeader: [UInt8], levels: [UInt8], plfLfo: [UInt8]) {
            // Abstract lists: 1 = bullet, 2 = decimal, then any letter/Roman styles used.
            let extraStyles: [(style: NumberedListParts.Style, nfc: UInt8)] = [
                (.lowerLetter, 4), (.upperLetter, 3), (.lowerRoman, 2), (.upperRoman, 1),
            ]
            var abstractDefs: [(lsid: Int, nfc: UInt8)] = [(1, 0x17), (2, 0)]
            var styleLSIDs: [NumberedListParts.Style: Int] = [:]
            for (style, nfc) in extraStyles where orderedLists.contains(where: { $0.style == style }) {
                let lsid = 3 + styleLSIDs.count
                styleLSIDs[style] = lsid
                abstractDefs.append((lsid, nfc))
            }

            var header: [UInt8] = []
            var levels: [UInt8] = []
            header.appendLittleEndian(UInt16(abstractDefs.count))
            for def in abstractDefs {
                header.appendLittleEndian(UInt32(def.lsid))
                header.appendLittleEndian(UInt32(0))
                for _ in 0..<9 { header.appendLittleEndian(UInt16(0x0FFF)) }
                header += [0, 0]
                for level in 0..<9 { levels += listLevelBytes(level: level, nfc: def.nfc) }
            }

            // PlfLfo: entry 1 is bullet (lsid 1, 0 overrides); entries 2... are ordered lists.
            let instanceCount = 1 + orderedLists.count
            var lfo: [UInt8] = []
            lfo.appendLittleEndian(UInt32(instanceCount))
            // LFO 1: bullets.
            lfo.appendLittleEndian(UInt32(1))
            lfo += [UInt8](repeating: 0, count: 12)
            // LFO 2...: ordered lists with 1 LFOLVL each.
            for ordered in orderedLists {
                let lsid = ordered.style.flatMap { styleLSIDs[$0] } ?? 2
                lfo.appendLittleEndian(UInt32(lsid))
                lfo += [UInt8](repeating: 0, count: 8) + [1, 0, 0, 0]
            }
            // LFOData for bullet (cp = 0xFFFFFFFF, 0 LFOLVLs).
            lfo.appendLittleEndian(UInt32(0xFFFF_FFFF))
            // LFOData for each ordered list (cp + 1 LFOLVL overriding iStartAt at level).
            for ordered in orderedLists {
                lfo.appendLittleEndian(UInt32(0xFFFF_FFFF))
                lfo.appendLittleEndian(UInt32(ordered.start))
                lfo.appendLittleEndian(UInt32((ordered.level & 0x0F) | 0x10))
            }
            return (header, levels, lfo)
        }

        /// Encodes one `LVL` ([MS-DOC] 2.9.149) for `level` (0..8) with format `nfc`.
        private func listLevelBytes(level: Int, nfc: UInt8) -> [UInt8] {
            var papx: [UInt8] = []
            appendSprm2(&papx, Sprm.leftIndent, UInt16(bitPattern: Int16(Look.listStep * (level + 1))))
            appendSprm2(&papx, Sprm.firstLineIndent, UInt16(bitPattern: Int16(-Look.listStep)))
            let isBullet = nfc == 0x17
            var bytes: [UInt8] = []
            bytes.appendLittleEndian(UInt32(1)) // iStartAt
            bytes.append(nfc)
            bytes.append(0) // jc = left, fLegal = 0, fNoRestart = 0
            bytes += (isBullet ? [0] : [1]) + [UInt8](repeating: 0, count: 8) // rgbxchNums
            bytes.append(0) // ixchFollow = tab
            bytes += [UInt8](repeating: 0, count: 8) // dxaIndentSav, unused2
            bytes += [0, UInt8(papx.count), 0, 0] // cbGrpprlChpx, cbGrpprlPapx, ilvlRestartLim, grfhic
            bytes += papx
            if isBullet {
                bytes.appendLittleEndian(UInt16(1))
                bytes.appendLittleEndian(UInt16(0x2022))
            } else {
                bytes.appendLittleEndian(UInt16(2))
                bytes.appendLittleEndian(UInt16(level))
                bytes.appendLittleEndian(UInt16(0x002E)) // "."
            }
            return bytes
        }

        /// Builds `\u{05}SummaryInformation` ([MS-OLEPS]) using UTF-8 (`CodePage = 65001`) `VT_LPSTR`.
        private func summaryInformationBytes() -> [UInt8] {
            var properties: [(id: UInt32, value: [UInt8])] = []
            // PID_CODEPAGE (1): VT_I2 = 65001 (UTF-8), 4-byte padded.
            var codePage: [UInt8] = []
            codePage.appendLittleEndian(UInt32(0x0002))
            codePage.appendLittleEndian(UInt16(65_001))
            codePage += [0, 0]
            properties.append((1, codePage))

            func appendString(_ text: String?, id: UInt32) {
                guard let text, XMLEscaping.hasVisibleText(text) else { return }
                var encoded = Array(text.utf8)
                encoded.append(0)
                var value: [UInt8] = []
                value.appendLittleEndian(UInt32(0x001E)) // VT_LPSTR
                value.appendLittleEndian(UInt32(encoded.count))
                value += encoded
                pad(&value, toMultipleOf: 4)
                properties.append((id, value))
            }
            appendString(book.title, id: 2)
            appendString(book.author, id: 4)

            let valuesStart = 8 + properties.count * 8
            var table: [UInt8] = []
            var values: [UInt8] = []
            for prop in properties {
                table.appendLittleEndian(prop.id)
                table.appendLittleEndian(UInt32(valuesStart + values.count))
                values += prop.value
            }
            var bytes: [UInt8] = []
            bytes.appendLittleEndian(UInt16(0xFFFE))
            bytes.appendLittleEndian(UInt16(0))
            bytes.appendLittleEndian(UInt32(0x0002_0105))
            bytes += [UInt8](repeating: 0, count: 16)
            bytes.appendLittleEndian(UInt32(1))
            bytes += Self.summaryFMTID
            bytes.appendLittleEndian(UInt32(48))
            bytes.appendLittleEndian(UInt32(valuesStart + values.count))
            bytes.appendLittleEndian(UInt32(properties.count))
            bytes += table + values
            if bytes.count < CompoundFile.miniStreamCutoff {
                bytes += [UInt8](repeating: 0, count: CompoundFile.miniStreamCutoff - bytes.count)
            }
            return bytes
        }

        // MARK: Small Byte Helpers

        /// Maps a BCP-47 tag to a Windows LCID (`>= 0x0400`), or nil when none applies.
        private static func windowsLanguageID(for tag: String) -> UInt16? {
            let maximal = Locale.Language(identifier: tag).maximalIdentifier
            let parts = Locale.Language.Components(identifier: maximal)
            let langRegion = [parts.languageCode?.identifier, parts.region?.identifier].compactMap { $0 }.joined(separator: "_")
            for candidate in [maximal.replacingOccurrences(of: "-", with: "_"), langRegion] {
                if let code = Locale.windowsLocaleCode(fromIdentifier: candidate), code >= 0x0400, code <= Int(UInt16.max) {
                    return UInt16(code)
                }
            }
            return nil
        }

        private func appendSprm1(_ buffer: inout [UInt8], _ opcode: UInt16, _ value: UInt8) {
            buffer.appendLittleEndian(opcode)
            buffer.append(value)
        }

        private func appendSprm2(_ buffer: inout [UInt8], _ opcode: UInt16, _ value: UInt16) {
            buffer.appendLittleEndian(opcode)
            buffer.appendLittleEndian(value)
        }

        private func appendSprm4(_ buffer: inout [UInt8], _ opcode: UInt16, _ value: UInt32) {
            buffer.appendLittleEndian(opcode)
            buffer.appendLittleEndian(value)
        }

        private func pad(_ buffer: inout [UInt8], toMultipleOf alignment: Int) {
            let remainder = buffer.count % alignment
            if remainder != 0 { buffer += [UInt8](repeating: 0, count: alignment - remainder) }
        }
    }
}
