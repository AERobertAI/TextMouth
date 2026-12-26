import Foundation

// MARK: - The Headers and Footers (DR16)

/// Finds and reads the headers and footers of a Word 97-2003 document. They
/// are a story of their own ([MS-DOC] 2.3.3, Headers), which a table
/// (`PlcfHdd`, a list of character positions and nothing else) splits: six
/// separators of the notes, and then six for each section, an empty one
/// standing for that of the section before.
///
/// A Word 6 or Word 95 document has a story of another make, which no real
/// file at hand confirms, so its headers are not read.
enum WordHeaders {
    /// How many stories come before the first section's.
    private static let separatorCount = 6
    /// As in Word 2003 XML, keep at most this many sets of margins.
    private static let mostSections = 100_000

    /// The six of a section by their places in it, in the order they are read.
    private enum Place: Int, CaseIterable {
        case firstHeader = 4, oddHeader = 1, evenHeader = 0
        case firstFooter = 5, oddFooter = 3, evenFooter = 2

        var kind: MarginText.Kind {
            switch self {
            case .firstHeader, .oddHeader, .evenHeader: return .header
            case .firstFooter, .oddFooter, .evenFooter: return .footer
            }
        }

        /// Whether a section shows it: a title page has its own only where the
        /// section says so, and the even pages where the document does. The
        /// odd pages' is otherwise on every page.
        func isShown(hasTitlePage: Bool, hasEvenPages: Bool) -> Bool {
            switch self {
            case .firstHeader, .firstFooter: return hasTitlePage
            case .evenHeader, .evenFooter: return hasEvenPages
            case .oddHeader, .oddFooter: return true
            }
        }
    }

    /// The headers and then the footers on the pages of each section.
    /// - Parameters:
    ///   - story: the character positions of the header story.
    ///   - positions: where the table that splits it lies in `table`, or nil.
    ///     One that does not fit the story reads nothing: which section a
    ///     header belongs to can't be told.
    ///   - titlePages: for each section, whether it has a title page.
    ///   - lines: the lines of the stories at these positions, in order.
    static func margins(
        of story: Range<Int>, positions: Range<Int>?, in table: OLEBytes, titlePages: [Bool], hasEvenPages: Bool,
        lines: ([Range<Int>]) -> [[String]]
    ) -> [[MarginText]] {
        // Only six stories per section can be addressed. An untrusted
        // length must not allocate a table for millions of unused entries.
        let sections = titlePages.prefix(mostSections)
        guard !sections.isEmpty, let positions, positions.count % 4 == 0, positions.count >= 8 else { return [] }
        let slots = Place.allCases.count
        // One position ends the last story. A further one means nothing.
        let count = min(positions.count / 4 - 1, separatorCount + sections.count * slots + 1)
        guard let starts = try? (0..<count).map({ try table.u32(positions.lowerBound + $0 * 4) }),
              zip(starts, starts.dropFirst()).allSatisfy({ $0 <= $1 }), starts.last.map({ $0 <= story.count }) == true else { return [] }
        // A later title page may inherit an earlier header. Skip a kind
        // only if no section can use it.
        let hasTitlePage = sections.contains(true)
        let active = Set(Place.allCases.filter { $0.isShown(hasTitlePage: hasTitlePage, hasEvenPages: hasEvenPages) }.map(\.rawValue))
        let filled = starts.indices.dropLast().dropFirst(separatorCount).filter {
            active.contains(($0 - separatorCount) % slots) && starts[$0] < starts[$0 + 1]
        }
        // Bound the run of UTF-16 units before the first paragraph ends.
        let read = lines(filled.map { index in
            let start = story.lowerBound + starts[index]
            return start..<min(start + MarginLines.inputLimit, story.lowerBound + starts[index + 1])
        })
        let texts = Dictionary(uniqueKeysWithValues: zip(filled, read))

        var inForce: [Place: MarginText] = [:]
        return sections.enumerated().map { section, hasTitlePage in
            for place in Place.allCases {
                if let lines = texts[separatorCount + section * slots + place.rawValue] {
                    inForce[place] = MarginText(place.kind, lines: lines)
                }
            }
            return Place.allCases.filter { $0.isShown(hasTitlePage: hasTitlePage, hasEvenPages: hasEvenPages) }.compactMap { inForce[$0] }
        }
    }

    /// The lines of the stories at `ranges`, which go forward: the words a
    /// person sees, by the rules the text is read by (`WordHTMLWriter`), with
    /// the page's number marked. A symbol of a font of symbols, a picture, and
    /// a text box are left out.
    static func lines(
        of ranges: [Range<Int>], pieces: WordPieceTable, document: OLEBytes, styles: WordStyleSheet,
        paragraphs: WordFormatRuns<WordParagraphFormat>, characters: WordFormatRuns<WordCharacterFormat>
    ) -> [[String]] {
        var paragraphCursor = paragraphs.cursor()
        var characterCursor = characters.cursor()
        return ranges.map { range in
            var lines = MarginLines()
            var fields = WordMarginFields()
            // The words read and not yet written: UTF-16, which halves some characters.
            var units: [UInt16] = []
            func writeWords() {
                lines.addWords(String(decoding: units, as: UTF16.self))
                units = []
            }
            lines.beginParagraph()
            pieces.forEachCharacter(from: range.lowerBound, upTo: range.upperBound, in: document, codePages: nil) { position, unit in
                switch unit {
                case 0x13:
                    writeWords()
                    fields.begin()
                case 0x14:
                    writeWords()
                    lines.add(fields.show())
                case 0x15:
                    writeWords()
                    lines.add(fields.end())
                case 0x07, 0x0D:
                    writeWords()
                    lines.endParagraph()
                    lines.beginParagraph()
                case _ where fields.isInCode:
                    fields.addCode(String(decoding: [unit], as: UTF16.self))
                case 0x09, 0x0B, 0x0C, 0x0E:
                    // A tab, and what begins a line, a page, or a column.
                    writeWords()
                    lines.add("\t")
                case _ where fields.leavesWordsOut:
                    break
                default:
                    let format = characterCursor.format(at: position) ?? WordCharacterFormat()
                    let paragraph = paragraphCursor.format(at: position) ?? WordParagraphFormat()
                    if format.isDeleted || styles.hides(format, in: paragraph) { break }
                    switch unit {
                    case 0x1E: units.append(0x2D)
                    case 0xF000...0xF0FF: units.append(0x20)
                    case 0x28 where format.isSpecial: units.append(0x20)
                    case 0x00..<0x20, 0x7F, 0xFFFE, 0xFFFF: break
                    default: units.append(unit)
                    }
                }
            }
            writeWords()
            lines.endParagraph()
            return lines.lines
        }
    }
}

// MARK: - The Comments (DR15)

/// Finds the comments of a Word 97-2003 document: a story split as the notes
/// are (`WordNotes`), whose reference table (`PlcfandRef`) says besides who
/// wrote each. One of a Word 6 or Word 95 document is not read, as with its
/// headers.
enum WordComments {
    /// The size of what the reference table keeps of each comment
    /// (`ATRDPre10`), and where in it the number of its author stands.
    private static let descriptorSize = 30
    private static let authorOffset = 20

    /// The comments of `story` to read, in order: where each lies, and the
    /// words that introduce it, using the name when the file says. One whose
    /// reference is not shown is left out. Tables that do not fit read the
    /// whole story as one comment of nobody's, so no words are lost to damage.
    static func shown(
        of story: Range<Int>, references: Range<Int>?, texts: Range<Int>?, authors: Range<Int>?, in table: OLEBytes,
        leadForAuthor: (String) -> String, isNotShown: ([Int]) -> [Bool]
    ) -> [(range: Range<Int>, lead: String)] {
        guard !story.isEmpty else { return [] }
        guard let references,
              let (marks, starts) = WordNotes.positions(references: references, texts: texts, descriptorSize: descriptorSize, in: table)
        else { return [(story, leadForAuthor(""))] }
        let names = names(at: authors, in: table)
        let descriptors = references.lowerBound + (marks.count + 1) * 4
        // One long name may introduce thousands of comments. Share its
        // formatted text until the writer charges each use to its byte limit.
        var leads: [Int: String] = [:]
        return zip(marks.indices, isNotShown(marks)).compactMap { index, isHidden in
            let start = min(story.lowerBound + starts[index], story.upperBound)
            let end = min(story.lowerBound + starts[index + 1], story.upperBound)
            guard !isHidden, start < end else { return nil }
            let number = (try? table.u16(descriptors + index * descriptorSize + authorOffset)) ?? -1
            if let lead = leads[number] { return (start..<end, lead) }
            let lead = leadForAuthor(names.indices.contains(number) ? names[number] : "")
            leads[number] = lead
            return (start..<end, lead)
        }
    }

    /// The names of those who wrote the comments (`GrpXstAtnOwners`): each a
    /// count of characters and the characters, up to the first that does not fit.
    private static func names(at range: Range<Int>?, in table: OLEBytes) -> [String] {
        guard let range else { return [] }
        var names: [String] = []
        var position = range.lowerBound
        // No descriptor can refer past the last unsigned 16-bit index.
        while names.count <= Int(UInt16.max), position + 2 <= range.upperBound,
              let count = try? table.u16(position), position + 2 + count * 2 <= range.upperBound,
              let units = try? (0..<count).map({ UInt16(truncatingIfNeeded: try table.u16(position + 2 + $0 * 2)) }) {
            names.append(String(decoding: units, as: UTF16.self))
            position += 2 + count * 2
        }
        return names
    }
}
