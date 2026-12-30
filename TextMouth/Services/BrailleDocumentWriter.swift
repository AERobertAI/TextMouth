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
    /// The pages `blocks` make as braille: each block's print translated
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
        let table = BrailleTableCatalog.table(withID: options.table)
        var texts = blocks.map { printForBraille($0.print) }
        var equations: [Int: [Splice]] = [:]
        if table?.englishCode == .unified {
            for i in blocks.indices where !blocks[i].equations.isEmpty {
                prepare(blocks[i], contracted: table?.contraction != .no, text: &texts[i], equations: &equations[i, default: []])
            }
        }
        if texts.contains(where: \.hasEmphasis), table?.englishCode == .american {
            omitAmericanLayoutEmphasis(blocks, texts: &texts)
        }
        var braille = try BrailleTranslator.translate(
            texts, table: options.table, direction: .printToBraille, workingIn: folder
        )
        // One translation per block, in order; a mismatch would pair a block
        // with another's text, so it is refused rather than guessed at.
        guard braille.count == blocks.count else {
            throw BrailleTranslator.Failure.failed
        }
        var breaks: [Int: UEBMathTranslator.Breaks] = [:]
        var retry: [Int] = []
        for (i, spans) in equations where !spans.isEmpty {
            if let restored = restore(braille[i].text, spans: spans, block: blocks[i].block, width: options.page.clamped.cellsPerLine) {
                braille[i] = EmphasizedText(restored.block.text)
                breaks[i] = restored.breaks
            } else { retry.append(i) }
        }
        // A table may change a marker, or the page may be too narrow for
        // a number. Retry those blocks together with their original reading.
        if !retry.isEmpty {
            let plain = retry.map { printForBraille(blocks[$0].print) }
            let rows = try BrailleTranslator.translate(plain, table: options.table, direction: .printToBraille, workingIn: folder)
            guard rows.count == retry.count else { throw BrailleTranslator.Failure.failed }
            for (i, cells) in zip(retry, rows) { braille[i] = cells }
        }
        // An eight-dot cell a table makes from an ordinary character is never
        // written as its six-dot part: the book fails, naming the character
        // (review R1). Some tables write one for a character they define so,
        // such as "@". No table, bundled or on this Mac, writes an emphasis
        // indicator in eight dots (all 328 of macOS 26's were measured on
        // October 21, 2026), so emphasis adds no such failure.
        for (block, cells) in zip(blocks, braille) {
            guard let cell = BrailleCells.firstEightDotCell(in: cells.text) else { continue }
            let character = try character(writtenWithEightDotsIn: printForBraille(block.block.text), table: options.table, workingIn: folder)
            throw BrailleFileWriter.EightDotCell(cell: cell, character: character)
        }
        // The print pages are numbered together, as a label's neighbours say
        // how to read it, and each block then takes those that begin with it.
        var numbers = BraillePrintPageNumber.numbers(
            for: blocks.flatMap(\.pagesBefore), code: table?.englishCode
        )[...]
        let translated = blocks.indices.map { i in
            let block = blocks[i], cells = braille[i]
            let pages = Array(numbers.prefix(block.pagesBefore.count))
            numbers = numbers.dropFirst(pages.count)
            return BrailleLayoutBlock(
                block: block.block.withText(cells.text), pagesBefore: pages, isContinuation: block.isContinuation,
                breaks: breaks[i] ?? [:]
            )
        }
        return BrailleLayout.pages(of: translated, format: options.page)
    }

    private typealias Splice = (math: UEBMathTranslator.Translation, punctuation: Bool)

    /// Protect math from liblouis's second pass. Only our markers have eight
    /// dots after printForBraille. The o's give quotes and ? ordinary word
    /// context (RUEB 7.5–6) and let the table put emphasis around the marker.
    private static func prepare(_ block: BraillePrintBlock, contracted: Bool, text: inout EmphasizedText, equations: inout [Splice]) {
        let source = block.print, scalars = Array(source.text.unicodeScalars)
        var result = EmphasizedText(), start = 0
        for span in block.equations {
            let range = span.range
            // A unit may start in the next run. Keep one translation for
            // the whole word so numeric mode cannot turn 4cm into 43m.
            guard range.lowerBound >= start, range.upperBound <= scalars.count, !range.isEmpty,
                  scalars[..<range.lowerBound].last.map(CharacterSet.alphanumerics.contains) != true,
                  scalars[range.upperBound...].first.map(CharacterSet.alphanumerics.contains) != true,
                  let math = UEBMathTranslator.translation(Data(span.mathML.utf8), contracted: contracted) else { continue }
            result.append(printForBraille(source.slice(start..<range.lowerBound, scalars: scalars)))
            result.append(contentsOf: "o⣿o", source.hasEmphasis ? source.emphasis[range.lowerBound] : [])
            start = range.upperBound
            // GTM 1.7.3(b). Any closing punctuation stays inside the
            // passage. Do not extend it into an unspaced following word.
            let punctuation = math.passage && scalars[start...].prefix {
                !$0.properties.isWhitespace
            }.allSatisfy { Character($0).isPunctuation }
            equations.append((math, punctuation))
        }
        guard !equations.isEmpty else { return }
        result.append(printForBraille(source.slice(start..<scalars.count, scalars: scalars)))
        text = result
    }

    /// Require one unchanged marker per expression, in order. Move each
    /// equation's runover positions by the actual number of preceding cells.
    private static func restore(_ text: String, spans: [Splice], block: BrailleBlock, width: Int) -> BrailleLayoutBlock? {
        let prose = text.components(separatedBy: "⠕⣿⠕")
        guard prose.count == spans.count + 1, var cells = prose.first else { return nil }
        var breaks: UEBMathTranslator.Breaks = [:], offset = cells.unicodeScalars.count
        for (span, tail) in zip(spans, prose.dropFirst()) {
            for (i, cut) in span.math.breaks { breaks[offset + i] = cut }
            if span.punctuation {
                let end = tail.firstIndex { $0 == "⠀" || $0.isWhitespace } ?? tail.endIndex
                cells += span.math.cells.dropLast(2)
                cells += tail[..<end]
                cells += "⠰⠄"
                cells += tail[end...]
            } else { cells += span.math.cells + tail }
            offset += span.math.cells.unicodeScalars.count + tail.unicodeScalars.count
        }
        let restored = BrailleLayoutBlock(block: block.withText(cells), breaks: breaks)
        return BrailleLayout.canWrapMath(restored, width: width) ? restored : nil
    }

    /// BANA EBAE II §10a(2) omits type used for a centered heading or
    /// a list of words. Do this before translation loses the block kinds.
    /// Preserve emphasis that distinguishes part of a heading or one
    /// item from its neighbours. As in BrailleLayout, a list is one
    /// uninterrupted run of items, even when their depths differ. A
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
            case .listItem:
                while index < blocks.count, case .listItem = blocks[index].block { index += 1 }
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
