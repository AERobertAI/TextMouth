import Foundation
import TextMouthBase

// MARK: - What Is Read of a Document's Margins

/// Which of the words beside a document's text are read with it: the headers
/// and footers of its pages or slides (DR16), and the comments on it (DR15).
/// Neither is read unless the listener asks. Slide headings, on the other
/// hand, have always had numbers, so it is their omission that is recorded.
///
/// A book records the reading its text was made with (`Book.marginReading`),
/// so that every later reading of its file makes the same text, one that
/// rebuilds a lost content.md included, whatever the settings say by then.
///
/// The readers ask `current` as they begin, on the thread that called them,
/// and never again: one book is read one way from its first word to its last.
package enum MarginReading: String, Codable, Hashable, Sendable, CaseIterable {
    /// The original reading, including the numbers of slide headings.
    case neither
    case headersAndFooters
    case comments
    case both
    /// The four readings above with automatic slide numbers turned off.
    /// Only the preferences need all four combinations. Each book keeps
    /// just the choices its format understands.
    case skipSlideNumbers
    case headersWithoutNumbers
    case commentsWithoutNumbers
    case bothWithoutNumbers

    /// How the document being read now is to be read.
    @TaskLocal package static var current: MarginReading = .neither

    /// The three switches as one value that can travel with a reading.
    package init(headersAndFooters: Bool, comments: Bool, skipSlideNumbers: Bool = false) {
        switch (headersAndFooters, comments) {
        case (false, false): self = skipSlideNumbers ? .skipSlideNumbers : .neither
        case (true, false): self = skipSlideNumbers ? .headersWithoutNumbers : .headersAndFooters
        case (false, true): self = skipSlideNumbers ? .commentsWithoutNumbers : .comments
        case (true, true): self = skipSlideNumbers ? .bothWithoutNumbers : .both
        }
    }

    package var readsHeadersAndFooters: Bool {
        self == .headersAndFooters || self == .both || self == .headersWithoutNumbers || self == .bothWithoutNumbers
    }
    package var readsComments: Bool {
        self == .comments || self == .both || self == .commentsWithoutNumbers || self == .bothWithoutNumbers
    }
    package var skipsSlideNumbers: Bool {
        self == .skipSlideNumbers || self == .headersWithoutNumbers || self == .commentsWithoutNumbers || self == .bothWithoutNumbers
    }

    /// What the two readings have in common: `self` held to what a format has.
    package func intersection(_ other: MarginReading) -> MarginReading {
        MarginReading(
            headersAndFooters: readsHeadersAndFooters && other.readsHeadersAndFooters,
            comments: readsComments && other.readsComments,
            skipSlideNumbers: skipsSlideNumbers && other.skipsSlideNumbers
        )
    }
}

// MARK: - One Header or Footer

/// The words of one header or footer, as its reader found them.
///
/// The number of the page is no word of it: it is another on every page, and
/// a header is read once. The reader marks where it stands
/// (`pageNumber(_:)`), so that two headers that differ in it alone are one
/// (`key`), and the page the header is read on can be put there.
package struct MarginText: Equatable, Sendable {
    /// Which margin of the page it stands in.
    package enum Kind: Equatable, CaseIterable, Sendable {
        case header
        case footer
    }

    /// The marks around a page's number: scalars no text may hold (Unicode
    /// sets them apart for a program's own use), which `cleaned(_:)` takes
    /// out of a file that holds them all the same. (`PictureMarkdown` and
    /// `KFXInlineText` use two others.)
    private static let pageStart = Unicode.Scalar(0xFDD2 as UInt32) ?? "\u{FFFD}"
    private static let pageEnd = Unicode.Scalar(0xFDD3 as UInt32) ?? "\u{FFFD}"

    package private(set) var kind: Kind

    /// A Word part can be referenced as either margin, even both. Reuse
    /// the normalized text and key when only its label changes.
    func labelled(_ kind: Kind) -> Self {
        var copy = self
        copy.kind = kind
        return copy
    }
    /// What stands apart in it, in order: its paragraphs, the cells of a
    /// table, and the words at the left, in the middle, and at the right of
    /// one line, which a tab parts.
    private let parts: [String]
    /// A number on its own ("- 3 -"), empty for a field with no saved
    /// result. It is spoken once, unless another line already names the page.
    let separatePage: String?
    /// Whether one of the parts already names the page in its own words.
    let namesPage: Bool
    /// The words without the page's number. Compute this once, even for
    /// a header inherited by thousands of sections.
    let key: String

    /// The most kept of one, in bytes. A real one is a line or two; a file
    /// made to change a long one with every section could take hours.
    private static let limit = 10_000

    /// The header or footer that holds `lines`, each a paragraph or a cell.
    package init(_ kind: Kind, lines: [String]) {
        self.kind = kind
        var bytesLeft = Self.limit
        var kept: [String] = []
        var separate: String?
        var inline = false
        // Stop before splitting or normalizing the rest of a long part.
        linesLoop: for line in lines {
            for piece in line.split(whereSeparator: { $0 == "\t" || $0.isNewline }) {
                let part = piece.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                bytesLeft -= part.utf8.count
                guard bytesLeft >= 0 else { break linesLoop }
                let words = Self.words(of: part, pageNumber: "")
                if words.unicodeScalars.contains(where: TextutilPageBreaks.isCounted) {
                    kept.append(part)
                    inline = inline || part.unicodeScalars.contains(Self.pageStart)
                } else if separate == nil, let start = part.range(of: Self.pageNumberStart),
                          let end = part[start.upperBound...].range(of: Self.pageNumberEnd) {
                    separate = String(part[start.upperBound..<end.lowerBound])
                }
            }
        }
        parts = kept
        separatePage = separate
        namesPage = inline
        key = Self.words(of: kept, pageNumber: "")
    }

    /// The number of the page, standing in a line where the file last showed
    /// it as `stored`.
    package static func pageNumber(_ stored: String) -> String {
        "\(pageStart)\(cleaned(stored))\(pageEnd)"
    }

    /// The two marks of `pageNumber(_:)`, for a reader that meets the number
    /// a piece at a time.
    package static var pageNumberStart: String { String(pageStart) }
    package static var pageNumberEnd: String { String(pageEnd) }

    /// `text`, the file's own words, without the marks.
    package static func cleaned(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0 == pageStart || $0 == pageEnd }) else { return text }
        var cleaned = text
        cleaned.unicodeScalars.removeAll { $0 == pageStart || $0 == pageEnd }
        return cleaned
    }

    /// `part` with each page number in it replaced by `number`, or by what
    /// the file last showed there when `number` is nil.
    private static func words(of part: String, pageNumber number: String?) -> String {
        var words = String.UnicodeScalarView()
        var isInNumber = false
        for scalar in part.unicodeScalars {
            switch scalar {
            case pageStart:
                isInNumber = true
                words.append(contentsOf: (number ?? "").unicodeScalars)
            case pageEnd:
                isInNumber = false
            default:
                if !isInNumber || number == nil { words.append(scalar) }
            }
        }
        return String(words)
    }

    /// The whole of it as one line, its parts a comma apart, or only a space
    /// after one that ends as a sentence does.
    private static func words(of parts: [String], pageNumber number: String?) -> String {
        parts.reduce(into: "") { line, part in
            if let last = line.last { line += ".!?:;,".contains(last) ? " " : SheetBookWriter.cellSeparator }
            line += Self.words(of: part, pageNumber: number)
        }
    }

    /// Whether it holds anything to read.
    package var hasWords: Bool { !parts.isEmpty }

    /// The line it is read as, "Header: Harbour Report, page 3", on the page
    /// named `page`; nil for a book without pages.
    package func line(page: String?) -> String {
        let words = Self.words(of: parts, pageNumber: page).trimmingCharacters(in: .whitespaces)
        switch kind {
        case .header: return MarginWording.header(words)
        case .footer: return MarginWording.footer(words)
        }
    }
}

// MARK: - Which Are Read Where

/// Follows a document's headers and footers from section to section, or from
/// slide to slide, and says which are read where: each once, before the first
/// words of the section where it first applies or has changed.
///
/// A section without a header is no change: the header that comes back after
/// it, as after a chapter's first page, was read already.
package struct MarginTracker {
    /// The most text the headers and footers may add to one book, in bytes.
    /// A book's are a few lines for each chapter; a file made to name two
    /// long ones by turns, in every paragraph, could fill the memory with
    /// them, and hears no more of them past this.
    private static let limit = 1_000_000

    /// What was read last of each kind: the headers of the last section that
    /// had any, by their keys.
    private var heard: [MarginText.Kind: Set<String>] = [:]
    /// The headers and footers of the section, and those of them that wait
    /// for its first words.
    private var section: [MarginText] = []
    private var waiting: [MarginText] = []
    /// A page field set apart from the words, and the label last read
    /// from one. Two margins on the same page say its number once.
    private var separatePage: String?
    private var lastPage: String?
    private var bytesLeft = Self.limit

    package init() {}

    /// Whether anything waits to be read.
    package var isWaiting: Bool { !waiting.isEmpty || separatePage != nil }

    /// A section begins, on whose pages `texts` stand: what waited for the
    /// words of the section before it, which had none, is forgotten.
    package mutating func begin(_ texts: [MarginText], readsSeparatePage: Bool = true) {
        // Once a book has used the allowance, changing sections should
        // no longer format, hash or allocate lines that cannot be heard.
        guard bytesLeft > 0 else { return }
        section = texts.filter(\.hasWords)
        separatePage = readsSeparatePage && !section.contains(where: \.namesPage)
            ? texts.lazy.compactMap(\.separatePage).first : nil
        waiting = []
        for text in section where heard[text.kind]?.contains(text.key) != true {
            if !waiting.contains(where: { $0.kind == text.kind && $0.key == text.key }) { waiting.append(text) }
        }
        if waiting.isEmpty { noteHeard() }
    }

    /// The lines to read now, before the section's first words, on the page
    /// named `page` (nil for a book without pages).
    package mutating func take(page: String?) -> [String] {
        guard isWaiting else { return [] }
        var lines = waiting.map { $0.line(page: page) }
        if let stored = separatePage {
            let label = page ?? stored
            if !label.isEmpty, label != lastPage {
                lines.append(MarginWording.page(label))
                lastPage = label
            }
            separatePage = nil
        }
        waiting = []
        noteHeard()
        bytesLeft -= lines.reduce(0) { $0 + $1.utf8.count }
        return bytesLeft >= 0 ? lines : []
    }

    /// Notes the section's headers and footers as read.
    private mutating func noteHeard() {
        for kind in MarginText.Kind.allCases {
            let keys = section.filter { $0.kind == kind }.map(\.key)
            if !keys.isEmpty { heard[kind] = Set(keys) }
        }
    }
}

// MARK: - Wording

/// The words TextMouth puts before what it reads from a document's margins,
/// so that a listener can tell it from the text. They are written into the
/// book's text when it is read, in the interface language of that moment, as
/// a slide's "Speaker notes:" is.
package enum MarginWording {
    /// A page number that stands alone in either margin.
    static func page(_ label: String) -> String {
        // Translators: The page number printed by itself in a header or footer. %@ is its label, such as 5 or iv.
        InterfaceText.line("common.pageValue", "Page \(label)")
    }

    /// A header, where it first applies.
    static func header(_ words: String) -> String {
        // Translators: A line read aloud in a document's or a presentation's book: the header printed at the top of the document's pages, read once where it begins. %@ is the header's own words.
        InterfaceText.line("marginWording.header", "Header: \(words)")
    }

    /// A footer, where it first applies.
    static func footer(_ words: String) -> String {
        // Translators: A line read aloud in a document's or a presentation's book: the footer printed at the bottom of the pages or slides, read once where it begins. %@ is the footer's own words.
        InterfaceText.line("marginWording.footer", "Footer: \(words)")
    }

    /// What begins a comment, before its words: who wrote it, when the
    /// document says.
    package static func comment(by author: String) -> String {
        let author = author.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !author.isEmpty else {
            // Translators: Read aloud in a document's book before the words of a comment somebody put on the document (a remark beside the text), when the document doesn't say who wrote it. The comment's words follow.
            return InterfaceText.line("marginWording.comment", "Comment:")
        }
        // Translators: Read aloud in a document's book before the words of a comment somebody put on the document (a remark beside the text). %@ is the name of the person who wrote it. The comment's words follow.
        return InterfaceText.line("marginWording.commentBy", "Comment by \(author):")
    }
}
