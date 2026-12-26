import CoreGraphics
import Foundation

// MARK: - A Tagged PDF, Read Back (FMT49)

/// A tagged PDF read the way a screen reader's PDF engine reads it, for the
/// tests of the PDF export: the structure tree walked from the catalog with
/// Core Graphics' own object functions (`CGPDFDocument`, `CGPDFDictionary`,
/// `CGPDFScanner`), every piece of marked content decoded through its font
/// back into the words it shows, and the rules of PDF/UA-1 (ISO 14289-1) that
/// a program can check, as the Matterhorn Protocol 1.1 lists them, checked on
/// the way. None of the writer's code is used: what this reads is what the
/// file says.
///
/// What it checks, each a line of `problems` when broken (the Matterhorn
/// checkpoint in brackets):
/// - the file is not encrypted [26], is marked as tagged [06-001 with the
///   structure tree], and asks for its title to be shown [07-001, 07-002];
/// - every element has a standard structure type [02]; a table holds rows,
///   a row holds cells, a header cell says what it heads [15-003]; a list
///   holds items, an item a label and a body [16];
/// - every figure has alternative text [13-004];
/// - everything painted on a page is inside real content or an artifact, and
///   no content inside an artifact [01-003, 01-004, 01-005];
/// - every piece of real content belongs to exactly one element, and the
///   parent tree says the same of it [the structure a reader walks backwards];
/// - every link annotation is held by a link element, says its words, and its
///   page follows the structure's tab order [28-004, 28-008, 28-011];
/// - every font is in the file and its codes map to Unicode [31-009 to 31-027
///   in part].
/// Two rules more are not the standard's. Apple's own engine, which Preview and
/// Safari show a PDF with and VoiceOver reads there, passes over words that are
/// tagged as the standard allows (`Scripts/agents/probes/pdf-tags-probe.m`):
/// - an element that holds content itself is read on that content's page alone,
///   so nothing it holds, or an element under it holds, may be on another page;
/// - a table is read on one page alone, so it may not go on over a page's end.
/// Rules that depend on the book are apart (`headingProblems`, `language`,
/// `title`, `claimsStandard`), for a test to hold against its book.
struct PDFStructureReader {
    /// One element of the structure tree.
    struct Element: Equatable {
        /// Its structure type: "H1", "P", "Table".
        var role: String
        /// Its alternative text, if it has any.
        var alternativeText: String?
        /// The exact words it says its content is, if it says.
        var actualText: String?
        /// What a header cell heads: "Column".
        var scope: String?
        /// How a list's items are marked: "Decimal", "Disc".
        var listNumbering: String?
        /// What it holds, in reading order.
        var kids: [Kid]

        /// The element's words in reading order: its actual text when it has
        /// one, else the words of its content and of the elements it holds.
        var text: String {
            actualText ?? kids.map(\.text).joined()
        }

        /// Every element under this one, itself first, in reading order.
        var all: [Element] {
            [self] + kids.flatMap { kid -> [Element] in
                if case .element(let element) = kid { return element.all }
                return []
            }
        }

        /// The elements it holds directly.
        var children: [Element] {
            kids.compactMap { kid in
                if case .element(let element) = kid { return element }
                return nil
            }
        }

        /// The pages of the content it holds itself, from 1.
        var ownPages: Set<Int> {
            Set(kids.compactMap { kid in
                if case .content(_, let page) = kid { return page }
                return nil
            })
        }

        /// The pages of all its content, that of the elements under it included.
        var pages: Set<Int> {
            children.reduce(into: ownPages) { $0.formUnion($1.pages) }
        }
    }

    /// One thing an element holds.
    indirect enum Kid: Equatable {
        case element(Element)
        /// Content of a page: the words its glyphs show, and the page's number, from 1.
        case content(String, page: Int)
        /// A link annotation: where it leads, and the words it is described by.
        case link(address: String?, contents: String?)

        /// The kid's words.
        var text: String {
            switch self {
            case .element(let element): return element.text
            case .content(let text, _): return text
            case .link: return ""
            }
        }
    }

    /// One entry of the outline.
    struct OutlineEntry: Equatable {
        /// How deep it is: 1 for an entry at the top.
        var depth: Int
        var title: String
        /// The page it leads to, from 1.
        var page: Int
    }

    /// The document element: the structure tree's one kid.
    private(set) var document = Element(role: "", kids: [])
    /// The catalog's language.
    private(set) var language: String?
    /// The title in the document's information.
    private(set) var title: String?
    /// The author in the document's information.
    private(set) var author: String?
    /// The metadata packet, as text.
    private(set) var metadata = ""
    /// How many pages the file has.
    private(set) var pageCount = 0
    /// The outline, in order.
    private(set) var outline: [OutlineEntry] = []
    /// Every rule found broken, in words: empty for a file that keeps them all.
    private(set) var problems: [String] = []
    /// The words of each page's artifacts, in the order drawn.
    private(set) var artifactText: [String] = []
    /// How many times something that is no text (a picture, a rule) was
    /// painted inside real content.
    private(set) var picturesInContent = 0
    /// How many characters this reader left out of the words, because their
    /// font's codes are those of one of Adobe's character collections for
    /// Chinese, Japanese, and Korean, which only a PDF engine's own tables
    /// map to Unicode. A test of such text asks PDFKit for the page's words.
    private(set) var charactersLeftToCollections = 0

    /// Whether the metadata says the file is a PDF/UA-1 file.
    var claimsStandard: Bool {
        metadata.contains("<pdfuaid:part>1</pdfuaid:part>")
    }

    /// The headings, in reading order: their levels and their words.
    var headings: [(level: Int, text: String)] {
        document.all.compactMap { element in
            guard element.role.count == 2, element.role.hasPrefix("H"), let level = Int(element.role.dropFirst()) else { return nil }
            return (level, element.text)
        }
    }

    /// What PDF/UA says against the headings' levels [14-002, 14-003]: the
    /// first is not level 1, or a heading is more than one level under the
    /// heading before it. The levels are the book's, so this is the book's.
    var headingProblems: [String] {
        var found: [String] = []
        var last = 0
        for heading in headings {
            if heading.level > last + 1 { found.append("a level \(heading.level) heading follows level \(last)") }
            last = heading.level
        }
        return found
    }

    // MARK: Reading

    /// Why a file could not be read at all.
    struct Unreadable: Error, CustomStringConvertible {
        var description: String
    }

    /// Reads the PDF at `url`.
    /// - Throws: `Unreadable` for a file that is no PDF or has no structure tree.
    init(contentsOf url: URL) throws {
        guard let file = CGPDFDocument(url as CFURL), let catalog = file.catalog else {
            throw Unreadable(description: "not a PDF Core Graphics opens")
        }
        if file.isEncrypted { problems.append("the file is encrypted") }
        pageCount = file.numberOfPages
        language = Self.string(catalog, "Lang")
        if let information = file.info {
            title = Self.string(information, "Title")
            author = Self.string(information, "Author")
        }
        var stream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream {
            var format = CGPDFDataFormat.raw
            if let data = CGPDFStreamCopyData(stream, &format) as Data? {
                metadata = String(decoding: data, as: UTF8.self)
            }
        } else {
            problems.append("the catalog has no metadata")
        }

        // The catalog's own promises.
        if Self.dictionary(catalog, "MarkInfo").map({ Self.boolean($0, "Marked") }) != true {
            problems.append("the catalog does not say the file is tagged")
        }
        if Self.dictionary(catalog, "ViewerPreferences").map({ Self.boolean($0, "DisplayDocTitle") }) != true {
            problems.append("the file does not ask for its title to be shown")
        }

        // Every page's content, scanned once.
        var scans: [PageScan] = []
        var pageIndexes: [CGPDFDictionaryRef: Int] = [:]
        for number in stride(from: 1, through: pageCount, by: 1) {
            guard let page = file.page(at: number), let dictionary = page.dictionary else {
                throw Unreadable(description: "page \(number) is missing")
            }
            pageIndexes[dictionary] = number - 1
            let scan = PageScan(page: page, number: number)
            scan.run()
            scans.append(scan)
            problems += scan.problems
            artifactText.append(scan.artifactText)
            picturesInContent += scan.picturesInContent
            charactersLeftToCollections += scan.charactersLeftToCollections
        }

        guard let root = Self.dictionary(catalog, "StructTreeRoot") else {
            throw Unreadable(description: "the catalog has no structure tree")
        }
        var walk = TreeWalk(scans: scans, pageIndexes: pageIndexes)
        let top = walk.kids(of: root, parent: root, page: nil, depth: 0)
        if case .element(let element)? = top.first, top.count == 1 {
            document = element
        } else {
            problems.append("the structure tree's root does not hold one element")
        }
        problems += walk.problems

        // Content that no element holds.
        for scan in scans {
            for mark in scan.text.keys.sorted() where walk.owners[MarkKey(page: scan.number - 1, mark: mark)] == nil {
                problems.append("page \(scan.number): content \(mark) is in no element")
            }
        }
        checkParentTree(of: root, scans: scans, walk: walk)
        checkStructureRules()
        outline = Self.outlineEntries(of: file)
    }

    // MARK: The Structure Tree

    /// A piece of marked content: its page, from 0, and its number there.
    fileprivate struct MarkKey: Hashable {
        var page: Int
        var mark: Int
    }

    /// The walk of the structure tree from its root.
    fileprivate struct TreeWalk {
        let scans: [PageScan]
        let pageIndexes: [CGPDFDictionaryRef: Int]
        /// The element that holds each piece of content.
        var owners: [MarkKey: CGPDFDictionaryRef] = [:]
        /// The link element that holds each annotation.
        var annotationOwners: [CGPDFDictionaryRef: CGPDFDictionaryRef] = [:]
        var problems: [String] = []

        /// The kids of the element or root `holder`, whose content is on
        /// `page` unless it says otherwise.
        mutating func kids(of holder: CGPDFDictionaryRef, parent: CGPDFDictionaryRef, page: Int?, depth: Int) -> [Kid] {
            guard depth < 64 else {
                problems.append("the structure tree is deeper than 64 levels")
                return []
            }
            var object: CGPDFObjectRef?
            guard CGPDFDictionaryGetObject(holder, "K", &object), let object else { return [] }
            var entries: [CGPDFObjectRef] = []
            var array: CGPDFArrayRef?
            if CGPDFObjectGetValue(object, .array, &array), let array {
                for index in 0..<CGPDFArrayGetCount(array) {
                    var entry: CGPDFObjectRef?
                    if CGPDFArrayGetObject(array, index, &entry), let entry { entries.append(entry) }
                }
            } else {
                entries = [object]
            }
            return entries.compactMap { kid(of: $0, holder: holder, page: page, depth: depth) }
        }

        /// The kid that `entry` of `holder`'s K is.
        private mutating func kid(of entry: CGPDFObjectRef, holder: CGPDFDictionaryRef, page: Int?, depth: Int) -> Kid? {
            var mark: CGPDFInteger = 0
            if CGPDFObjectGetValue(entry, .integer, &mark) {
                return content(mark: Int(mark), page: page, holder: holder)
            }
            var dictionary: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(entry, .dictionary, &dictionary), let dictionary else {
                problems.append("a kid is neither a number nor a dictionary")
                return nil
            }
            switch PDFStructureReader.name(dictionary, "Type") {
            case "MCR":
                let ownPage = PDFStructureReader.dictionary(dictionary, "Pg").flatMap { pageIndexes[$0] } ?? page
                return content(mark: PDFStructureReader.integer(dictionary, "MCID") ?? -1, page: ownPage, holder: holder)
            case "OBJR":
                guard let annotation = PDFStructureReader.dictionary(dictionary, "Obj") else {
                    problems.append("an object reference names no object")
                    return nil
                }
                if annotationOwners.updateValue(holder, forKey: annotation) != nil {
                    problems.append("an annotation is in two elements")
                }
                let action = PDFStructureReader.dictionary(annotation, "A")
                return .link(
                    address: action.flatMap { PDFStructureReader.string($0, "URI") },
                    contents: PDFStructureReader.string(annotation, "Contents")
                )
            default:
                return element(dictionary, parent: holder, depth: depth)
            }
        }

        /// The content `mark` of `page`, noted as `holder`'s.
        private mutating func content(mark: Int, page: Int?, holder: CGPDFDictionaryRef) -> Kid? {
            guard let page, scans.indices.contains(page), let text = scans[page].text[mark] else {
                problems.append("an element names content \(mark) that its page does not have")
                return nil
            }
            if owners.updateValue(holder, forKey: MarkKey(page: page, mark: mark)) != nil {
                problems.append("page \(page + 1): content \(mark) is in two elements")
            }
            return .content(text, page: page + 1)
        }

        /// The element that `dictionary` is.
        private mutating func element(_ dictionary: CGPDFDictionaryRef, parent: CGPDFDictionaryRef, depth: Int) -> Kid? {
            guard let role = PDFStructureReader.name(dictionary, "S") else {
                problems.append("an element has no structure type")
                return nil
            }
            if PDFStructureReader.dictionary(dictionary, "P") != parent {
                problems.append("a \(role) element does not name its parent")
            }
            let attributes = PDFStructureReader.dictionary(dictionary, "A")
            let page = PDFStructureReader.dictionary(dictionary, "Pg").flatMap { pageIndexes[$0] }
            return .element(Element(
                role: role,
                alternativeText: PDFStructureReader.string(dictionary, "Alt"),
                actualText: PDFStructureReader.string(dictionary, "ActualText"),
                scope: attributes.flatMap { PDFStructureReader.name($0, "Scope") },
                listNumbering: attributes.flatMap { PDFStructureReader.name($0, "ListNumbering") },
                kids: kids(of: dictionary, parent: dictionary, page: page, depth: depth + 1)
            ))
        }
    }

    /// Checks that the parent tree names, for every piece of content and
    /// every link annotation, the element the structure tree holds it in, and
    /// that every link annotation of a page is held by a link element.
    private mutating func checkParentTree(of root: CGPDFDictionaryRef, scans: [PageScan], walk: TreeWalk) {
        guard let tree = Self.dictionary(root, "ParentTree") else {
            problems.append("the structure tree has no parent tree")
            return
        }
        var entries: [Int: CGPDFObjectRef] = [:]
        Self.gatherNumberTree(tree, into: &entries, depth: 0)

        for scan in scans {
            let pageNumber = scan.number
            guard let pageDictionary = scan.page.dictionary else { continue }
            // The page's content.
            if !scan.text.isEmpty {
                var parents: CGPDFArrayRef?
                if let key = Self.integer(pageDictionary, "StructParents"), let entry = entries[key],
                   CGPDFObjectGetValue(entry, .array, &parents), let parents {
                    for mark in scan.text.keys.sorted() {
                        var parent: CGPDFDictionaryRef?
                        let found = mark < CGPDFArrayGetCount(parents) && CGPDFArrayGetDictionary(parents, mark, &parent)
                        if !found || parent != walk.owners[MarkKey(page: pageNumber - 1, mark: mark)] {
                            problems.append("page \(pageNumber): the parent tree names another element for content \(mark)")
                        }
                    }
                } else {
                    problems.append("page \(pageNumber): no entry in the parent tree")
                }
            }
            // The page's link annotations.
            var annotations: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(pageDictionary, "Annots", &annotations), let annotations else { continue }
            if Self.name(pageDictionary, "Tabs") != "S" {
                problems.append("page \(pageNumber): annotations without the structure's tab order")
            }
            for index in 0..<CGPDFArrayGetCount(annotations) {
                var annotation: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annotations, index, &annotation), let annotation,
                      Self.name(annotation, "Subtype") == "Link" else { continue }
                guard let owner = walk.annotationOwners[annotation] else {
                    problems.append("page \(pageNumber): a link annotation is in no element")
                    continue
                }
                if Self.name(owner, "S") != "Link" {
                    problems.append("page \(pageNumber): a link annotation is in an element that is no link")
                }
                if (Self.string(annotation, "Contents") ?? "").isEmpty {
                    problems.append("page \(pageNumber): a link annotation does not say its words")
                }
                var parent: CGPDFDictionaryRef?
                if let key = Self.integer(annotation, "StructParent"), let entry = entries[key],
                   CGPDFObjectGetValue(entry, .dictionary, &parent), parent == owner {
                    continue
                }
                problems.append("page \(pageNumber): the parent tree names another element for a link annotation")
            }
        }
    }

    /// Gathers the entries of the number tree node `node` and the nodes under it.
    private static func gatherNumberTree(_ node: CGPDFDictionaryRef, into entries: inout [Int: CGPDFObjectRef], depth: Int) {
        guard depth < 16 else { return }
        var numbers: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Nums", &numbers), let numbers {
            for index in stride(from: 0, to: CGPDFArrayGetCount(numbers) - 1, by: 2) {
                var key: CGPDFInteger = 0
                var value: CGPDFObjectRef?
                if CGPDFArrayGetInteger(numbers, index, &key), CGPDFArrayGetObject(numbers, index + 1, &value), let value {
                    entries[Int(key)] = value
                }
            }
        }
        var kids: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
            for index in 0..<CGPDFArrayGetCount(kids) {
                var kid: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(kids, index, &kid), let kid {
                    gatherNumberTree(kid, into: &entries, depth: depth + 1)
                }
            }
        }
    }

    // MARK: The Rules of Structure

    /// The standard structure types (ISO 32000-1, 14.8.4).
    private static let standardRoles: Set<String> = [
        "Document", "Part", "Art", "Sect", "Div", "BlockQuote", "Caption", "TOC", "TOCI", "Index", "NonStruct", "Private",
        "P", "H", "H1", "H2", "H3", "H4", "H5", "H6", "L", "LI", "Lbl", "LBody", "Table", "TR", "TH", "TD", "THead",
        "TBody", "TFoot", "Span", "Quote", "Note", "Reference", "BibEntry", "Code", "Link", "Annot", "Ruby", "RB", "RT",
        "RP", "Warichu", "WT", "WP", "Figure", "Formula", "Form",
    ]

    /// Checks the rules that hold between an element and what it holds.
    private mutating func checkStructureRules() {
        if document.role != "Document" { problems.append("the structure tree's element is \(document.role), not Document") }
        for element in document.all {
            let childRoles = element.children.map(\.role)
            /// Notes a kid of `element` whose role is not one of `allowed`.
            func hold(_ allowed: Set<String>) {
                for role in childRoles where !allowed.contains(role) {
                    problems.append("a \(element.role) holds a \(role)")
                }
            }
            if !Self.standardRoles.contains(element.role) { problems.append("\(element.role) is no standard structure type") }
            if let page = element.ownPages.min(), element.pages != [page] {
                problems.append("a \(element.role) holds content of page \(page) itself and goes on over the page's end")
            }
            switch element.role {
            case "Table":
                hold(["TR", "THead", "TBody", "TFoot", "Caption"])
                if element.pages.count > 1 { problems.append("a table goes on over the end of page \(element.pages.min() ?? 0)") }
            case "THead", "TBody", "TFoot": hold(["TR"])
            case "TR": hold(["TH", "TD"])
            case "TH":
                if element.scope == nil { problems.append("a header cell does not say what it heads") }
            case "L": hold(["LI", "Caption"])
            case "LI": hold(["Lbl", "LBody"])
            case "Figure":
                if (element.alternativeText ?? element.actualText ?? "").isEmpty { problems.append("a figure has no alternative text") }
            case "Link":
                if !element.kids.contains(where: { if case .link = $0 { return true } else { return false } }) {
                    problems.append("a link element holds no annotation")
                }
            default: break
            }
            if element.role != "Link",
               element.kids.contains(where: { if case .link = $0 { return true } else { return false } }) {
                problems.append("a \(element.role) holds a link annotation")
            }
        }
    }

    // MARK: The Outline

    /// The outline of `file`, flattened in order.
    private static func outlineEntries(of file: CGPDFDocument) -> [OutlineEntry] {
        guard let outline = file.outline as? [String: Any] else { return [] }
        var entries: [OutlineEntry] = []
        /// Adds the children of `node`, which are `depth` deep.
        func add(_ node: [String: Any], depth: Int) {
            guard depth <= 32, let children = node[kCGPDFOutlineChildren as String] as? [[String: Any]] else { return }
            for child in children {
                entries.append(OutlineEntry(
                    depth: depth,
                    title: child[kCGPDFOutlineTitle as String] as? String ?? "",
                    page: child[kCGPDFOutlineDestination as String] as? Int ?? 0
                ))
                add(child, depth: depth + 1)
            }
        }
        add(outline, depth: 1)
        return entries
    }

    // MARK: Reading Objects

    /// The dictionary under `key` of `dictionary`.
    fileprivate static func dictionary(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dictionary, key, &value) ? value : nil
    }

    /// The name under `key` of `dictionary`.
    fileprivate static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    /// The text string under `key` of `dictionary`.
    fileprivate static func string(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value else { return nil }
        return CGPDFStringCopyTextString(value) as String?
    }

    /// The whole number under `key` of `dictionary`.
    fileprivate static func integer(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Int? {
        var value: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(dictionary, key, &value) ? Int(value) : nil
    }

    /// Whether `key` of `dictionary` is true.
    fileprivate static func boolean(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Bool {
        var value: CGPDFBoolean = 0
        return CGPDFDictionaryGetBoolean(dictionary, key, &value) && value != 0
    }
}

// MARK: - A Page's Content

/// One page's content stream, scanned with `CGPDFScanner`: the words of each
/// piece of marked content, and what is painted outside any.
private final class PageScan {
    /// What a marked-content sequence that is open is.
    enum Mark {
        case artifact
        case content(Int)
        /// A sequence that says the exact words of its glyphs (`ActualText`),
        /// which were noted when it began: its glyphs add none.
        case replaced
        case other
    }

    let page: CGPDFPage
    /// The page's number, from 1.
    let number: Int
    /// The words of each piece of real content, by its number.
    var text: [Int: String] = [:]
    /// The words of the artifacts.
    var artifactText = ""
    /// How many pictures and paths were painted inside real content.
    var picturesInContent = 0
    /// How many characters were left out because only a character collection's tables map them.
    var charactersLeftToCollections = 0
    var problems: [String] = []
    /// The sequences that are open, the innermost last.
    private var open: [Mark] = []
    /// The font in use, and the fonts met, by their names in the page's resources.
    private var font: FontDecoder?
    private var fonts: [String: FontDecoder] = [:]

    /// A scan of `page`, the page `number`.
    init(page: CGPDFPage, number: Int) {
        self.page = page
        self.number = number
    }

    /// The scan that `info` is, for the scanner's callbacks.
    private static func scan(_ info: UnsafeMutableRawPointer?) -> PageScan? {
        info.map { Unmanaged<PageScan>.fromOpaque($0).takeUnretainedValue() }
    }

    /// Scans the page's content.
    func run() {
        guard let table = CGPDFOperatorTableCreate() else { return }
        CGPDFOperatorTableSetCallback(table, "BDC") { scanner, info in
            var properties: CGPDFDictionaryRef?
            var tag: UnsafePointer<CChar>?
            let hasProperties = CGPDFScannerPopDictionary(scanner, &properties)
            if !hasProperties { _ = CGPDFScannerPopName(scanner, &tag) }
            _ = CGPDFScannerPopName(scanner, &tag)
            var mark: CGPDFInteger = 0
            var replacement: CGPDFStringRef?
            let isArtifact = tag.map { String(cString: $0) } == "Artifact"
            if !isArtifact, let properties, CGPDFDictionaryGetInteger(properties, "MCID", &mark) {
                PageScan.scan(info)?.begin(.content(Int(mark)))
            } else if !isArtifact, let properties, CGPDFDictionaryGetString(properties, "ActualText", &replacement),
                      let replacement {
                PageScan.scan(info)?.beginReplacement((CGPDFStringCopyTextString(replacement) as String?) ?? "")
            } else {
                PageScan.scan(info)?.begin(isArtifact ? .artifact : .other)
            }
        }
        CGPDFOperatorTableSetCallback(table, "BMC") { scanner, info in
            var tag: UnsafePointer<CChar>?
            _ = CGPDFScannerPopName(scanner, &tag)
            PageScan.scan(info)?.begin(tag.map { String(cString: $0) } == "Artifact" ? .artifact : .other)
        }
        CGPDFOperatorTableSetCallback(table, "EMC") { _, info in
            PageScan.scan(info)?.end()
        }
        CGPDFOperatorTableSetCallback(table, "Tf") { scanner, info in
            var size: CGPDFReal = 0
            var name: UnsafePointer<CChar>?
            _ = CGPDFScannerPopNumber(scanner, &size)
            if CGPDFScannerPopName(scanner, &name), let name {
                PageScan.scan(info)?.useFont(String(cString: name))
            }
        }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            var string: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &string), let string { PageScan.scan(info)?.show(string) }
        }
        CGPDFOperatorTableSetCallback(table, "'") { scanner, info in
            var string: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &string), let string { PageScan.scan(info)?.show(string) }
        }
        CGPDFOperatorTableSetCallback(table, "\"") { scanner, info in
            var string: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &string), let string { PageScan.scan(info)?.show(string) }
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array else { return }
            for index in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?
                if CGPDFArrayGetString(array, index, &string), let string { PageScan.scan(info)?.show(string) }
            }
        }
        // Everything that paints something other than text.
        for painting in ["f", "F", "f*", "B", "B*", "b", "b*", "S", "s", "sh", "Do", "EI"] {
            CGPDFOperatorTableSetCallback(table, painting) { _, info in
                PageScan.scan(info)?.paint()
            }
        }
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        if !CGPDFScannerScan(scanner) { problems.append("page \(number): the content does not scan") }
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        CGPDFOperatorTableRelease(table)
        if !open.isEmpty { problems.append("page \(number): a marked-content sequence is left open") }
    }

    /// Opens a sequence. Real content may be inside no other content and no
    /// artifact, and an artifact inside no content.
    private func begin(_ mark: Mark) {
        for outer in open {
            switch (outer, mark) {
            case (.content, .content), (.artifact, .content): problems.append("page \(number): content inside marked content")
            case (.content, .artifact): problems.append("page \(number): an artifact inside content")
            default: break
            }
        }
        if case .content(let number) = mark {
            if text[number] != nil { problems.append("page \(self.number): content \(number) is marked twice") }
            text[number] = ""
        }
        open.append(mark)
    }

    /// Opens a sequence whose glyphs stand for exactly `words`, as Core
    /// Graphics writes around a ligature.
    private func beginReplacement(_ words: String) {
        note(words)
        open.append(.replaced)
    }

    /// Closes the innermost sequence.
    private func end() {
        if open.popLast() == nil { problems.append("page \(number): a marked-content sequence ends that never began") }
    }

    /// The innermost sequence that is content or an artifact.
    private var current: Mark? {
        open.last { mark in
            switch mark {
            case .content, .artifact: return true
            case .replaced, .other: return false
            }
        }
    }

    /// Makes the font named `name` in the page's resources the font in use.
    private func useFont(_ name: String) {
        if let known = fonts[name] {
            font = known
            return
        }
        var resources: CGPDFDictionaryRef?
        var all: CGPDFDictionaryRef?
        var dictionary: CGPDFDictionaryRef?
        guard let pageDictionary = page.dictionary,
              CGPDFDictionaryGetDictionary(pageDictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "Font", &all), let all,
              CGPDFDictionaryGetDictionary(all, name, &dictionary), let dictionary else {
            problems.append("page \(number): the font \(name) is not in the page's resources")
            font = nil
            return
        }
        let decoder = FontDecoder(dictionary)
        problems += decoder.problems.map { "page \(number), font \(name): \($0)" }
        fonts[name] = decoder
        font = decoder
    }

    /// Notes the words that `string` shows.
    private func show(_ string: CGPDFStringRef) {
        guard let bytes = CGPDFStringGetBytePtr(string) else { return }
        let codes = Array(UnsafeBufferPointer(start: bytes, count: CGPDFStringGetLength(string)))
        guard let font else {
            problems.append("page \(number): text is shown with no font")
            return
        }
        // Glyphs whose words their sequence has said add none.
        if case .replaced? = open.last { return }
        let (words, unknown) = font.decode(codes)
        if font.usesCharacterCollection {
            charactersLeftToCollections += unknown
        } else if unknown > 0 {
            problems.append("page \(number): \(unknown) codes of a font map to no character")
        }
        note(words)
    }

    /// Adds `words` to the content or the artifact that is open.
    private func note(_ words: String) {
        switch current {
        case .content(let mark): text[mark, default: ""] += words
        case .artifact: artifactText += words
        case .replaced, .other, nil: problems.append("page \(number): text is neither content nor an artifact")
        }
    }

    /// Notes that something other than text was painted.
    private func paint() {
        switch current {
        case .content: picturesInContent += 1
        case .artifact: break
        case .replaced, .other, nil: problems.append("page \(number): something painted is neither content nor an artifact")
        }
    }
}

// MARK: - A Font's Codes

/// How a font's codes are read back into characters: by its ToUnicode map
/// (ISO 32000-1, 9.10.3), or for a simple font without one by its encoding.
private struct FontDecoder {
    /// How many bytes a code has.
    private var codeLength = 1
    /// The characters of each code that the ToUnicode map names.
    private var characters: [Int: String] = [:]
    /// The encoding of a simple font's codes without a map.
    private var encoding: String.Encoding?
    /// Whether the font's codes are those of one of Adobe's character
    /// collections for Chinese, Japanese, and Korean, which a PDF engine maps
    /// to Unicode by tables of its own, so the font needs no map (ISO
    /// 14289-1, 7.21.7). This reader has no such tables: it leaves those
    /// characters out and counts them (`PDFStructureReader.charactersLeftToCollections`).
    private(set) var usesCharacterCollection = false
    /// What is wrong with the font, for a file that is to be accessible.
    private(set) var problems: [String] = []

    /// The decoder of the font that `font` describes.
    init(_ font: CGPDFDictionaryRef) {
        let subtype = PDFStructureReader.name(font, "Subtype")
        // The font's program must be in the file: a Type 0 font's is its descendant's.
        var described = font
        var descendants: CGPDFArrayRef?
        var descendant: CGPDFDictionaryRef?
        if subtype == "Type0", CGPDFDictionaryGetArray(font, "DescendantFonts", &descendants), let descendants,
           CGPDFArrayGetDictionary(descendants, 0, &descendant), let descendant {
            described = descendant
            codeLength = 2
            if let system = PDFStructureReader.dictionary(descendant, "CIDSystemInfo"),
               PDFStructureReader.string(system, "Registry") == "Adobe",
               ["Japan1", "GB1", "CNS1", "Korea1"].contains(PDFStructureReader.string(system, "Ordering") ?? "") {
                usesCharacterCollection = true
            }
        }
        if subtype != "Type3" {
            let descriptor = PDFStructureReader.dictionary(described, "FontDescriptor")
            var program: CGPDFStreamRef?
            var isEmbedded = false
            if let descriptor {
                for key in ["FontFile", "FontFile2", "FontFile3"] where CGPDFDictionaryGetStream(descriptor, key, &program) {
                    isEmbedded = true
                }
            }
            if !isEmbedded { problems.append("the font is not in the file") }
        }

        var map: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(font, "ToUnicode", &map), let map {
            var format = CGPDFDataFormat.raw
            if let data = CGPDFStreamCopyData(map, &format) as Data? {
                readMap(String(decoding: data, as: UTF8.self))
            }
        } else {
            switch PDFStructureReader.name(font, "Encoding") {
            case "MacRomanEncoding": encoding = .macOSRoman
            case "WinAnsiEncoding": encoding = .windowsCP1252
            default:
                if !usesCharacterCollection { problems.append("the font has neither a ToUnicode map nor a standard encoding") }
            }
        }
    }

    /// Reads the `bfchar` and `bfrange` sections of the ToUnicode map `map`.
    private mutating func readMap(_ map: String) {
        /// The hexadecimal strings and brackets of `section`, in order.
        func tokens(of section: Substring) -> [String] {
            var found: [String] = []
            var rest = section
            while let start = rest.firstIndex(where: { $0 == "<" || $0 == "[" || $0 == "]" }) {
                if rest[start] != "<" {
                    found.append(String(rest[start]))
                    rest = rest[rest.index(after: start)...]
                } else if let end = rest[start...].firstIndex(of: ">") {
                    found.append(String(rest[rest.index(after: start)..<end]).filter { !$0.isWhitespace })
                    rest = rest[rest.index(after: end)...]
                } else {
                    break
                }
            }
            return found
        }
        /// The text that the UTF-16 in the hexadecimal digits `digits` spells.
        func text(_ digits: String) -> String {
            var units: [UInt16] = []
            var index = digits.startIndex
            while let end = digits.index(index, offsetBy: 4, limitedBy: digits.endIndex) {
                units.append(UInt16(digits[index..<end], radix: 16) ?? 0xFFFD)
                index = end
            }
            return String(utf16CodeUnits: units, count: units.count)
        }
        /// Every section of the map between `begin` and `end`.
        func sections(_ begin: String, _ end: String) -> [Substring] {
            var found: [Substring] = []
            var rest = map[...]
            while let start = rest.range(of: begin), let stop = rest[start.upperBound...].range(of: end) {
                found.append(rest[start.upperBound..<stop.lowerBound])
                rest = rest[stop.upperBound...]
            }
            return found
        }

        for section in sections("beginbfchar", "endbfchar") {
            let pairs = tokens(of: section)
            for index in stride(from: 0, to: pairs.count - 1, by: 2) {
                guard let code = Int(pairs[index], radix: 16) else { continue }
                codeLength = max(1, pairs[index].count / 2)
                characters[code] = text(pairs[index + 1])
            }
        }
        for section in sections("beginbfrange", "endbfrange") {
            let all = tokens(of: section)
            var index = 0
            while index + 2 < all.count {
                guard let low = Int(all[index], radix: 16), let high = Int(all[index + 1], radix: 16), low <= high,
                      high - low < 65536 else { break }
                codeLength = max(1, all[index].count / 2)
                if all[index + 2] == "[" {
                    // A character for each code, listed.
                    var place = index + 3
                    var code = low
                    while place < all.count, all[place] != "]" {
                        characters[code] = text(all[place])
                        code += 1
                        place += 1
                    }
                    index = place + 1
                } else {
                    // The first code's character, and the ones after it in turn.
                    let first = Array(text(all[index + 2]).utf16)
                    for code in low...high {
                        var units = first
                        if let last = units.indices.last { units[last] = units[last] &+ UInt16(code - low) }
                        characters[code] = String(utf16CodeUnits: units, count: units.count)
                    }
                    index += 3
                }
            }
        }
    }

    /// The characters that `codes` show, and how many codes map to none.
    func decode(_ codes: [UInt8]) -> (text: String, unknown: Int) {
        var text = ""
        var unknown = 0
        var index = 0
        while index < codes.count {
            var code = 0
            for offset in 0..<codeLength where index + offset < codes.count {
                code = code << 8 | Int(codes[index + offset])
            }
            index += codeLength
            if let known = characters[code] {
                text += known
            } else if let encoding, code < 256, let character = String(bytes: [UInt8(code)], encoding: encoding) {
                text += character
            } else {
                unknown += 1
            }
        }
        return (text, unknown)
    }
}
