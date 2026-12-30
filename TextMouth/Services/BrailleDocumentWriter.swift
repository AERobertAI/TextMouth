import Foundation
import TextMouthExport
import TextMouthParsers

// MARK: - Options

/// What a braille export writes (FMT22): the user's October 17 defaults,
/// each changeable in the Export dialog, whose options view sets them
/// (`BrailleExportOptionsView`); the BRF and PEF writers take them as their
/// `TextExportOptions`.
struct BrailleExportOptions: TextExportOptions {
    /// Cells per line, lines per page, and whether pages carry numbers.
    var page = BraillePageFormat()
    /// Whether the braille shows where each page of the printed book begins,
    /// by its number (PG15), for a book that has pages.
    var showsPrintPages = true
    /// The table, by its stored value (a bundled table's file name, or "mac:"
    /// and one of this Mac's): the code and its contraction. Choosing
    /// another forgets `replacedTable`.
    var table = BrailleTableCatalog.defaultTableID {
        didSet { if table != oldValue { replacedTable = nil } }
    }
    /// The line end a BRF file writes after each row (a PEF always uses LF).
    var lineEnd = BrailleLineEnd.crlf
    /// The braille file characters a BRF file writes each cell as, its
    /// braille file code (braillecodes): North American Braille ASCII unless
    /// another is chosen; `standard()` starts from the Braille tab's choice.
    /// A PEF writes Unicode braille patterns whatever it is.
    var fileCode = BrailleFileCode.northAmerican
    /// The Braille setting's table, when this Mac cannot use it and the
    /// options start from the default table instead (review R4), which the
    /// options view says; nil otherwise.
    var replacedTable: String?

    /// The defaults (40 cells by 25 lines, page numbers on, CR LF), with the
    /// table the Braille setting chose (`BraillePreferences.importTable()`:
    /// the setting, or a test's bound table) and the braille file characters
    /// the Braille tab chose (`BraillePreferences.importFileCode()`: the
    /// setting, or a test's bound code; North American Braille ASCII for an
    /// id that names no code). A table the export cannot start from
    /// (`exportCannotStart(from:)`: on the Mac one of its own that it does not
    /// offer, or that its check refused this session; on the iPhone one no
    /// export list has) is replaced by the default table, so the pop-ups show
    /// what the export will use (review R4); the braille file characters are
    /// kept either way.
    static func standard() -> BrailleExportOptions {
        let setting = BraillePreferences.importTable()
        let fileCode = BrailleFileCode.code(withID: BraillePreferences.importFileCode()) ?? .northAmerican
        guard exportCannotStart(from: setting) else { return BrailleExportOptions(table: setting, fileCode: fileCode) }
        return BrailleExportOptions(table: BrailleTableCatalog.defaultTableID, fileCode: fileCode, replacedTable: setting)
    }

    /// Whether an export cannot start from `table`, the Braille setting's. On the Mac, when it is one of this Mac's tables
    /// that it does not offer, or that a check refused for the session. On the iPhone, which has no folder of the Mac's
    /// tables and judges any Settings table, when the translator would refuse it: the pack has no table of its file name
    /// (`BrailleTableCatalog.bundledID(forStored:)`, which the translator asks and which finds a usable table hidden
    /// behind a twin in the lists). So a `mac:` value of a table the pack has is kept, as FR40 reads it with the pack's
    /// table of that name, and one the pack lacks is replaced, which the options say (`replacedTable`).
    static func exportCannotStart(from table: String) -> Bool {
        #if os(iOS)
        return BrailleTableCatalog.bundledID(forStored: table) == nil
        #else
        guard BrailleTableCatalog.readsFromMacFolder(table) else { return false }
        guard BrailleTableCatalog.table(withID: table) != nil else { return true }
        if case .refused? = MacBrailleTableCheck.verdicts.verdict(for: table) { return true }
        return false
        #endif
    }
}

// MARK: - Writer

/// Turns a document's print blocks into a BRF or PEF file (FMT22, Phase A):
/// it translates the blocks to braille through liblouis
/// (`BrailleTranslator`), lays them out in pages (`BrailleLayout`), and
/// frames the pages as a file (`BrailleFileWriter`).
///
/// Every input here is print, as the document walker (team `export`, wired
/// in by Phase B) produces it. The layout and the file writers are pure, so
/// only the translation runs a process, the watched helper, in `folder`.
enum BrailleDocumentWriter {
    /// The pages `blocks` make as braille: each block's print, or each line of
    /// it where it has line breaks, translated
    /// with `options.table` and the emphasis the helper can read back,
    /// keeping its kind and its level or depth, then
    /// laid out at `options.page`. No blocks give no pages (the translator
    /// runs no helper for them, but still refuses an unknown table).
    /// - Parameter folder: Where the translator makes its hidden files; it is
    ///   left empty again.
    /// - Throws: whatever `BrailleTranslator.translate` throws, unchanged;
    ///   and `BrailleFileWriter.EightDotCell`, naming the character, when
    ///   the table writes a block with an eight-dot cell that TextMouth's
    ///   six-dot files cannot hold (review R1).
    static func pages(
        of blocks: [BraillePrintBlock],
        options: BrailleExportOptions,
        workingIn folder: URL
    ) throws -> [[String]] {
        let blocks = BraillePrintBlock.linesApart(in: blocks)
        let table = BrailleTableCatalog.table(withID: options.table)
        var equations: [Int: [Splice]] = [:]
        var texts = blocks.enumerated().map { i, block -> EmphasizedText in
            guard !block.equations.isEmpty, table?.englishCode == .unified else { return printForBraille(block.print) }
            return prepare(block, contracted: table?.contraction != .no, equations: &equations[i, default: []])
        }
        if texts.contains(where: \.hasEmphasis), table?.englishCode == .american {
            omitAmericanLayoutEmphasis(blocks, texts: &texts)
        }
        /// A missing row would pair a block with another block's text.
        func translate(_ rows: [EmphasizedText]) throws -> [EmphasizedText] {
            let cells = try BrailleTranslator.translate(rows, table: options.table, direction: .printToBraille, workingIn: folder)
            guard cells.count == rows.count else { throw BrailleTranslator.Failure.failed }
            return cells
        }
        // The print pages are numbered together, as a label's neighbours say
        // how to read it, and each block then takes those that begin with it.
        var numbers = BraillePrintPageNumber.numbers(for: blocks.flatMap(\.pagesBefore), code: table?.englishCode)[...]
        var translated = zip(blocks, try translate(texts)).map { block, cells in
            let pages = Array(numbers.prefix(block.pagesBefore.count))
            numbers = numbers.dropFirst(pages.count)
            return BrailleLayoutBlock(
                block: block.block.withText(cells.text), pagesBefore: pages, isContinuation: block.isContinuation, stanza: block.stanza
            )
        }
        // Retry changed markers or overwide mathematical units in one batch.
        var retry: [Int] = []
        for (i, spans) in equations where !spans.isEmpty {
            if let block = restore(translated[i], spans: spans, width: options.page.clamped.cellsPerLine) { translated[i] = block }
            else { retry.append(i) }
        }
        if !retry.isEmpty {
            let plain = try translate(retry.map { printForBraille(blocks[$0].print) })
            for (i, cells) in zip(retry, plain) { translated[i].block = blocks[i].block.withText(cells.text) }
        }
        // An eight-dot cell a table makes from an ordinary character is never
        // written as its six-dot part: the book fails, naming the character
        // (review R1). Some tables write one for a character they define so,
        // such as "@". No table, bundled or on this Mac, writes an emphasis
        // indicator in eight dots (all 328 of macOS 26's were measured on
        // October 21, 2026), so emphasis adds no such failure.
        for (block, output) in zip(blocks, translated) {
            guard let cell = BrailleCells.firstEightDotCell(in: output.block.text) else { continue }
            let character = try character(writtenWithEightDotsIn: printForBraille(block.block.text), table: options.table, workingIn: folder)
            throw BrailleFileWriter.EightDotCell(cell: cell, character: character)
        }
        return BrailleLayout.pages(of: translated, format: options.page)
    }

    private typealias Splice = (math: UEBMathTranslator.Word, suffix: String, punctuation: Bool)

    /// Protect math from liblouis's second pass. Only our markers have eight
    /// dots after printForBraille. Letters give ? and quotes ordinary word
    /// context (RUEB 7.5–6). A lone final o makes the table read a closing
    /// single quote after five markers as an apostrophe.
    private static func prepare(_ block: BraillePrintBlock, contracted: Bool, equations: inout [Splice]) -> EmphasizedText {
        let source = block.print, scalars = Array(source.text.unicodeScalars)
        var result = EmphasizedText(), start = 0
        // Keep an unspaced word together. Numeric mode survives a period
        // or comma (4.b, RUEB 6.5.2), and invisible marks may disappear.
        func boundary(_ side: some Sequence<Unicode.Scalar>) -> Bool {
            for scalar in side {
                if scalar.properties.isWhitespace || scalar.properties.generalCategory == .dashPunctuation { return true }
                if !Character(scalar).isPunctuation && !Character(scalar).isSymbol { return false }
            }
            return true
        }
        for span in block.equations {
            let range = span.range
            guard range.lowerBound >= start, range.upperBound <= scalars.count, !range.isEmpty,
                  boundary(scalars[..<range.lowerBound].reversed()), boundary(scalars[range.upperBound...]),
                  let math = UEBMathTranslator.translation(Data(span.mathML.utf8), contracted: contracted) else { continue }
            result.append(printForBraille(source.slice(start..<range.lowerBound, scalars: scalars)))
            start = range.upperBound
            let style = source.hasEmphasis ? source.emphasis[range.lowerBound] : []
            // A straight quote in 12" can denote inches. Show the table
            // the digit context unless quotes enclose the equation (RUEB 3.15, 7.6).
            let inches = scalars[start...].first == "\"" && scalars[..<range.lowerBound].last != "\""
                && scalars[range].last?.properties.numericType == .decimal
            // Liblouis chooses emphasis by word count (RUEB 9.3–4). A single
            // marker for "x = 2" would leave only the x in bold.
            for (index, word) in math.enumerated() {
                if index > 0 { result.append(" ", style) }
                if let text = word.printWord { result.append(contentsOf: text, style); continue }
                let (marker, suffix) = inches && index + 1 == math.count ? ("o⣿1", "⠼⠁") : ("o⣿ok", "⠕⠅")
                result.append(contentsOf: marker, style)
                // GTM 1.7.3(b). Put the terminator after closing punctuation,
                // without extending the passage into a following word.
                let trailing = word.terminator.isEmpty ? [] : scalars[start...].prefix { !$0.properties.isWhitespace }
                let punctuation = !trailing.isEmpty && trailing.allSatisfy { Character($0).isPunctuation }
                equations.append((word, suffix, punctuation))
            }
        }
        result.append(printForBraille(source.slice(start..<scalars.count, scalars: scalars)))
        return result
    }

    /// Require one unchanged marker per word, in order. Move each
    /// equation's runover positions by the actual number of preceding cells.
    private static func restore(_ original: BrailleLayoutBlock, spans: [Splice], width: Int) -> BrailleLayoutBlock? {
        let prose = original.block.text.components(separatedBy: "⠕⣿")
        guard prose.count == spans.count + 1, var cells = prose.first else { return nil }
        var block = original
        for (span, part) in zip(spans, prose.dropFirst()) {
            guard part.hasPrefix(span.suffix) else { return nil }
            let tail = part.dropFirst(span.suffix.count)
            let offset = cells.utf8.count / 3 // all braille cells occupy three bytes
            for (i, cut) in span.math.breaks { block.breaks[offset + i] = cut }
            cells += span.math.cells
            let end = span.punctuation ? (tail.firstIndex { $0 == "⠀" || $0.isWhitespace } ?? tail.endIndex) : tail.startIndex
            cells += tail[..<end]
            cells += span.math.terminator
            cells += tail[end...]
        }
        block.block = original.block.withText(cells)
        return BrailleLayout.canWrapMath(block, width: width) ? block : nil
    }

    /// BANA EBAE II §10a(2) omits type used for a centered heading or
    /// a list of words. Do this before translation loses the block kinds.
    /// Preserve emphasis that distinguishes part of a heading or one
    /// item from its neighbours. As in BrailleLayout, a list is one
    /// uninterrupted run of items, even when their depths differ, and the
    /// lines of a stanza are no list. A
    /// heading or an item in whose middle a print page begins is one
    /// still, though it is several blocks (PG15).
    private static func omitAmericanLayoutEmphasis(_ blocks: [BraillePrintBlock], texts: inout [EmphasizedText]) {
        var index = 0
        while index < blocks.count {
            let first = index
            let text = texts[first]
            index += 1
            switch blocks[first].block {
            case let .heading(level, _) where level <= 2:
                while index < blocks.count, blocks[index].isContinuation { index += 1 }
                guard texts[first..<index].allSatisfy({ part in
                    part.hasEmphasis && part.emphasis.allSatisfy { $0 == text.firstEmphasis }
                }) else { continue }
                for part in first..<index { texts[part] = EmphasizedText(texts[part].text) }
            case .listItem where blocks[first].stanza == nil:
                while index < blocks.count, case .listItem = blocks[index].block, blocks[index].stanza == nil { index += 1 }
                // An item cut in two holds more than a word.
                guard index - first > 1, !blocks[first..<index].contains(where: \.isContinuation),
                      let style = listWordStyle(text),
                      texts[(first + 1)..<index].allSatisfy({ listWordStyle($0) == style }) else { continue }
                for item in first..<index { texts[item] = EmphasizedText(texts[item].text) }
            default: continue
            }
        }
    }

    /// The uniform emphasis on one word, ignoring only the plain number
    /// and period that BrailleExportBlocks adds to an ordered list item.
    private static func listWordStyle(_ text: EmphasizedText) -> BrailleEmphasis? {
        let style = text.lastEmphasis
        guard !style.isEmpty else { return nil }
        let prefix = text.emphasis.prefix(while: { $0.isEmpty }).count
        let scalars = text.text.unicodeScalars
        if prefix > 0 {
            let number = String(String.UnicodeScalarView(scalars.prefix(prefix)))
            guard prefix > 2, number.hasSuffix(". "), number.dropLast(2).allSatisfy(\.isWholeNumber) else { return nil }
        }
        guard text.emphasis.dropFirst(prefix).allSatisfy({ $0 == style }),
              !scalars.dropFirst(prefix).contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) else { return nil }
        return style
    }

    /// `text` as an export gives it to the translator (review F1). Every
    /// bundled table writes a braille pattern in the print as itself
    /// (`braille-patterns.cti`), so an eight-dot pattern there, as in braille
    /// art or a text about eight-dot braille ("⣏⣀⣹"), is written as its
    /// six-dot part, its dots 7 and 8 dropped, as every export wrote such a
    /// cell before review R1; an eight-dot cell a table makes from an
    /// ordinary character is still refused. Unicode's noncharacters
    /// (U+FDD0 to U+FDEF, and the last two code points of every plane, such
    /// as U+FFFF), which hold no text and which liblouis writes as an
    /// eight-dot cell, are removed.
    static func printForBraille(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.compactMap(printScalar)))
    }

    /// `printForBraille(_:)` of a text with its emphasis: each scalar kept
    /// keeps its emphasis, and a scalar removed takes its emphasis with it.
    static func printForBraille(_ text: EmphasizedText) -> EmphasizedText {
        // Most print can go to the translator unchanged, with its existing
        // scalar count and emphasis. Only rebuild when a cell needs cleaning.
        if text.text.unicodeScalars.allSatisfy({ printScalar($0) == $0 }) { return text }
        guard text.hasEmphasis else { return EmphasizedText(printForBraille(text.text)) }
        var result = EmphasizedText()
        for (scalar, flags) in zip(text.text.unicodeScalars, text.emphasis) {
            guard let kept = printScalar(scalar) else { continue }
            result.append(kept, flags)
        }
        return result
    }

    /// The scalar `printForBraille(_:)` gives the translator for `scalar`:
    /// an eight-dot braille pattern's six-dot part, nothing for a
    /// noncharacter, and any other scalar as it is.
    private static func printScalar(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        let value = scalar.value
        if (0xFDD0...0xFDEF).contains(value) || value & 0xFFFE == 0xFFFE { return nil }
        return BrailleCells.usesEightDots(scalar) ? BrailleCells.sixDotPart(of: scalar) : scalar
    }

    /// The character of `text` that `table` writes with an eight-dot cell:
    /// each distinct character of `text` but white space is translated
    /// alone, in one run of the helper, and the first whose cells hold such
    /// a cell is the one. Nil when no character does so alone, as for a rule
    /// that spans several characters.
    /// - Throws: whatever `BrailleTranslator.translate` throws.
    private static func character(
        writtenWithEightDotsIn text: String,
        table: String,
        workingIn folder: URL
    ) throws -> Character? {
        var seen = Set<Character>()
        let characters = text.filter { !$0.isWhitespace && seen.insert($0).inserted }
        let cells = try BrailleTranslator.translate(
            characters.map(String.init), table: table, direction: .printToBraille, workingIn: folder
        )
        return zip(characters, cells).first { BrailleCells.firstEightDotCell(in: $0.1) != nil }?.0
    }

    /// `blocks` (print) as the bytes of a BRF file: the pages of `pages(of:…)`
    /// in the braille file code `options.fileCode`, with `options.lineEnd`.
    /// No blocks give an empty file.
    /// - Throws: the translator's errors, unchanged, and
    ///   `BrailleFileWriter.EightDotCell` (review R1).
    static func brf(of blocks: [BraillePrintBlock], options: BrailleExportOptions, workingIn folder: URL) throws -> Data {
        try BrailleFileWriter.brf(
            pages: try pages(of: blocks, options: options, workingIn: folder),
            lineEnd: options.lineEnd,
            code: options.fileCode
        )
    }

    /// `blocks` (print) as the bytes of a PEF file: the pages of `pages(of:…)`
    /// under `metadata`, in a volume the size of `options.page`. No blocks
    /// give a PEF with no `page`.
    /// - Throws: the translator's errors, unchanged, and
    ///   `BrailleFileWriter.EightDotCell` (review R1).
    static func pef(
        of blocks: [BraillePrintBlock],
        metadata: PEFMetadata,
        options: BrailleExportOptions,
        workingIn folder: URL
    ) throws -> Data {
        try BrailleFileWriter.pef(
            pages: try pages(of: blocks, options: options, workingIn: folder), metadata: metadata, format: options.page
        )
    }
}
