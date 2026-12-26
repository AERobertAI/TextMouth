import Foundation
import TextMouthBase

// MARK: - Headers and Footers of a Word Document (DR16)

/// The headers and footers one section names (`w:headerReference` and
/// `w:footerReference` of its `w:sectPr`): the relationship of the part each
/// is kept in, by the pages it stands on.
struct DOCXMarginReferences: Equatable {
    /// The pages of a section that can have a header of their own, in the
    /// order their headers are read.
    enum Pages: String, CaseIterable {
        case first
        case `default`
        case even
    }

    /// The relationships, by margin and pages.
    private(set) var headers: [Pages: String] = [:]
    private(set) var footers: [Pages: String] = [:]
    /// Whether the section's first page has its own (`w:titlePg`).
    var hasTitlePage = false

    /// Every relationship named.
    var ids: [String] { Array(headers.values) + Array(footers.values) }

    /// Adds the reference with `attributes`. One of no kind known is that of
    /// the ordinary pages, as the format says of one that names none.
    mutating func add(_ kind: MarginText.Kind, _ attributes: [String: String]) {
        guard let id = attributes["r:id"] else { return }
        let pages = attributes["w:type"].flatMap(Pages.init(rawValue:)) ?? .default
        switch kind {
        case .header: headers[pages] = id
        case .footer: footers[pages] = id
        }
    }

    /// These references, with those of `earlier`, the section before, for
    /// the pages this one names none for: Word links such a header to the
    /// one before it.
    func inheriting(from earlier: DOCXMarginReferences) -> DOCXMarginReferences {
        var all = self
        all.headers.merge(earlier.headers) { own, _ in own }
        all.footers.merge(earlier.footers) { own, _ in own }
        return all
    }
}

/// Reads the headers and footers of a document, once each, and says which
/// stand on the pages of each section.
///
/// All of a section's are read where it begins: the first page's, then those
/// of the ordinary and of the even pages. Where in the text the second page
/// begins is known only of a document that Word itself laid out last, so a
/// header that waited for it would often never be read.
struct DOCXMarginReader {
    /// The bytes of the part at a path of the package; nil for none.
    let part: (String) throws -> Data?
    /// The lines of the header or footer part `data` at a path, and its
    /// damage when it broke off after some of them.
    let lines: (_ data: Data, _ path: String) throws -> (lines: [String], diagnostic: DOCXParserError?)
    /// The damage of the parts read so far: what a damaged one lost is left
    /// out, since a header changes nothing about how the text reads and so
    /// never refuses a book.
    private(set) var damage: [DOCXParserError] = []

    init(
        part: @escaping (String) throws -> Data?,
        lines: @escaping (_ data: Data, _ path: String) throws -> (lines: [String], diagnostic: DOCXParserError?)
    ) {
        self.part = part
        self.lines = lines
    }

    /// The headers and footers of each of `sections`, in order.
    /// - Parameters:
    ///   - targets: the document's relationships, by ID.
    ///   - limit: the most bytes of parts to read: the parts are the
    ///     document's own, a few kilobytes each, unless it was made to harm.
    /// - Throws: `ImportCancelled`; a damaged part is noted (`damage`).
    mutating func margins(
        of sections: [DOCXSection], targets: [String: String], limit: Int64 = DocumentByteLimit.current
    ) throws -> [[MarginText]] {
        // The even pages' stand on none unless the whole document says so.
        let hasEvenPages = try optional(DOCXParser.Part.settings) { data, path in
            try DOCXSettingsParser(data: data, file: path).parse()
        } ?? false

        // Each part is read once, however many sections name it.
        var read: [String: [String]] = [:]
        var bytesLeft = limit
        let lines = lines
        for id in Set(sections.flatMap(\.margins.ids)).sorted() {
            guard let path = targets[id].flatMap({ OfficePartPaths.resolve($0, relativeTo: DOCXParser.Part.document) }) else {
                continue
            }
            let found = try optional(path) { data, path -> (lines: [String], diagnostic: DOCXParserError?) in
                bytesLeft -= Int64(data.count)
                return try bytesLeft >= 0 ? lines(data, path) : ([], nil)
            }
            read[id] = found?.lines
            if let diagnostic = found?.diagnostic { damage.append(diagnostic) }
        }

        var references = DOCXMarginReferences()
        return sections.map { section in
            references = section.margins.inheriting(from: references)
            let pages = DOCXMarginReferences.Pages.allCases.filter { pages in
                switch pages {
                case .first: return section.margins.hasTitlePage
                case .default: return true
                case .even: return hasEvenPages
                }
            }
            let headers = pages.compactMap { references.headers[$0] }.compactMap { read[$0] }
            let footers = pages.compactMap { references.footers[$0] }.compactMap { read[$0] }
            return headers.map { MarginText(.header, lines: $0) } + footers.map { MarginText(.footer, lines: $0) }
        }
    }

    /// What `read` makes of the part at `path`; nil when the package has
    /// none there, or when it is damaged, which is noted.
    private mutating func optional<Value>(_ path: String, _ read: (Data, String) throws -> Value) throws -> Value? {
        try ImportCancellation.throwIfCancelled()
        do {
            return try part(path).map { try read($0, path) }
        } catch let error as DOCXParserError {
            damage.append(error)
            return nil
        }
    }
}

/// Reads the document's settings part (`word/settings.xml`) for the one that
/// matters here: whether its even pages have headers and footers of their own.
private final class DOCXSettingsParser: DOCXSAXParser {
    private var hasEvenPages = false

    /// Whether `w:evenAndOddHeaders` is on.
    /// - Throws: `DOCXParserError` for a damaged part, and `ImportCancelled`.
    func parse() throws -> Bool {
        try parseDocument()
        return hasEvenPages
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if stopIfCancelled(parser) { return }
        if ParserUtilities.stripNamespacePrefix(elementName) == "evenAndOddHeaders" {
            hasEvenPages = DOCXOnOff.isOn(attributes["w:val"])
        }
    }
}

// MARK: - The Fields of a Header

/// Follows the fields of a header or footer part (`w:fldSimple`, and the runs
/// of `w:fldChar` and `w:instrText`), to say what the words of each are:
/// - the page's number stands between the marks of `MarginText`;
/// - a heading repeated from the text (`STYLEREF`) is left out: it is another
///   on every page, and the file keeps the one Word happened to show last;
/// - any other (a date, the count of the pages) is read as the file last
///   showed it.
struct DOCXMarginFields {
    /// A field that is open: what it computes, and whether what it shows,
    /// rather than its own code, is being read.
    private struct Field {
        var code = ""
        var isShowing = false

        /// The field's own name, the first word of its code.
        private var name: String {
            code.split(whereSeparator: \.isWhitespace).first.map { $0.uppercased() } ?? ""
        }
        var isPageNumber: Bool { name == "PAGE" }
        var isHeading: Bool { name == "STYLEREF" }
    }

    /// The fields open, outermost first.
    private var fields: [Field] = []

    /// Whether the words being read are not shown on the page, or are a
    /// heading's.
    var leavesWordsOut: Bool { fields.contains { !$0.isShowing || $0.isHeading } }

    /// Adds `text` to the innermost field's code (`w:instrText`).
    mutating func addCode(_ text: String) {
        guard let last = fields.indices.last, !fields[last].isShowing else { return }
        fields[last].code += text
    }

    /// A `w:fldSimple` whose code is `code` begins.
    /// - Returns: what to write where it stands.
    mutating func beginSimple(code: String?) -> String {
        fields.append(Field(code: code ?? "", isShowing: true))
        return mark(MarginText.pageNumberStart)
    }

    /// The `w:fldSimple` begun last ends.
    /// - Returns: what to write where it stands.
    mutating func endSimple() -> String {
        defer { _ = fields.popLast() }
        return mark(MarginText.pageNumberEnd)
    }

    /// A `w:fldChar` of the type `type`: it begins a field, parts its code
    /// from what it shows, or ends it.
    /// - Returns: what to write where it stands.
    mutating func character(type: String?) -> String {
        switch type {
        case "begin":
            fields.append(Field())
        case "separate" where !fields.isEmpty:
            fields[fields.count - 1].isShowing = true
            return mark(MarginText.pageNumberStart)
        case "end":
            defer { _ = fields.popLast() }
            // A field that shows nothing yet has a number all the same.
            if let last = fields.last, !last.isShowing {
                fields[fields.count - 1].isShowing = true
                return mark(MarginText.pageNumber(""))
            }
            return mark(MarginText.pageNumberEnd)
        default:
            break
        }
        return ""
    }

    /// `mark` when the innermost field is the page's number and is shown.
    private func mark(_ mark: String) -> String {
        fields.last?.isPageNumber == true && !leavesWordsOut ? mark : ""
    }
}
