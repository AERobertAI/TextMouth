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
    /// The bytes of an optional part, held to the remaining budget as
    /// they are inflated. Nil for a path absent from the package.
    let part: (String, Int64) throws -> Data?
    /// The lines of the header or footer part `data` at a path, and its
    /// damage when it broke off after some of them.
    let lines: (_ data: Data, _ path: String) throws -> (lines: [String], diagnostic: DOCXParserError?)
    /// The damage of the parts read so far: what a damaged one lost is left
    /// out, since a header changes nothing about how the text reads and so
    /// never refuses a book.
    private(set) var damage: [DOCXParserError] = []

    init(
        part: @escaping (String, Int64) throws -> Data?,
        lines: @escaping (_ data: Data, _ path: String) throws -> (lines: [String], diagnostic: DOCXParserError?)
    ) {
        self.part = part
        self.lines = lines
    }

    /// The headers and footers of each of `sections`, in order.
    /// - Parameters:
    ///   - settings: the settings part's path, when the link is usable.
    ///   - resolve: the internal target of a relationship of the story, by ID.
    ///   - limit: the most bytes of parts to read: the parts are the
    ///     document's own, a few kilobytes each, unless it was made to harm.
    /// - Throws: `ImportCancelled` or a checksum failure on import.
    ///   Other damage is noted in `damage`.
    mutating func margins(
        of sections: [DOCXSection], settings: String? = DOCXParser.Part.settings,
        limit: Int64 = DocumentByteLimit.current, resolve: (String) -> String?
    ) throws -> [[MarginText]] {
        // The even pages' stand on none unless the whole document says so.
        let hasEvenPages = try settings.flatMap { file in
            try optional(file, limit: limit) { data, path in
                try DOCXSettingsParser(data: data, file: path).parse()
            }
        } ?? false

        // A relationship is resolved on first use. Two relationships
        // can point at the same part, so remember its path too, including
        // missing and damaged parts. Inherited margins share their text.
        var triedIDs = Set<String>()
        var triedPaths = Set<String>()
        var byID: [String: MarginText] = [:]
        var byPath: [String: MarginText] = [:]
        var bytesLeft = limit
        let lines = lines

        /// The chosen part, read only for a page that can use it.
        func text(_ id: String, as kind: MarginText.Kind) throws -> MarginText? {
            if triedIDs.insert(id).inserted, let path = resolve(id) {
                if bytesLeft > 0, triedPaths.insert(path).inserted {
                    let found = try optional(path, limit: bytesLeft) { data, path in
                        bytesLeft -= Int64(data.count)
                        return try lines(data, path)
                    }
                    if let found {
                        byPath[path] = MarginText(kind, lines: found.lines)
                        if let diagnostic = found.diagnostic { damage.append(diagnostic) }
                    }
                }
                byID[id] = byPath[path]
            }
            return byID[id]?.labelled(kind)
        }

        var references = DOCXMarginReferences()
        return try sections.map { section in
            try ImportCancellation.throwIfCancelled()
            references = section.margins.inheriting(from: references)
            let pages = DOCXMarginReferences.Pages.allCases.filter { pages in
                switch pages {
                case .first: return section.margins.hasTitlePage
                case .default: return true
                case .even: return hasEvenPages
                }
            }
            let headers = try pages.compactMap { references.headers[$0] }.compactMap { try text($0, as: .header) }
            let footers = try pages.compactMap { references.footers[$0] }.compactMap { try text($0, as: .footer) }
            return headers + footers
        }
    }

    /// What `read` makes of the part at `path`; nil when the package has
    /// none there, or when it is damaged, which is noted.
    private mutating func optional<Value>(_ path: String, limit: Int64, _ read: (Data, String) throws -> Value) throws -> Value? {
        try ImportCancellation.throwIfCancelled()
        do {
            return try part(path, limit).map { try read($0, path) }
        } catch let error as DOCXParserError {
            try error.refuseWrongChecksum()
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
