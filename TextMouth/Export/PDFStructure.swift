import CoreGraphics
import Foundation
import TextMouthParsers

// MARK: - The Structure of an Exported PDF (FMT49)

/// What an element of a tagged PDF is: the standard structure types the PDF
/// writer uses (ISO 32000-1, 14.8.4), each under the name the file gives it.
/// A screen reader takes its heading keys, its list and table commands, and
/// its links from these.
enum PDFRole: String, Equatable, Sendable {
    case document = "Document" // l10n: no (a PDF structure type)
    case heading1 = "H1", heading2 = "H2", heading3 = "H3", heading4 = "H4", heading5 = "H5", heading6 = "H6"
    case paragraph = "P"
    case list = "L", listItem = "LI", label = "Lbl", listBody = "LBody" // l10n: no (PDF structure types)
    case table = "Table", row = "TR", headerCell = "TH", dataCell = "TD" // l10n: no (PDF structure types)
    case blockQuote = "BlockQuote" // l10n: no (a PDF structure type)
    case code = "Code" // l10n: no (a PDF structure type)
    case link = "Link" // l10n: no (a PDF structure type)
    case figure = "Figure" // l10n: no (a PDF structure type)
    case span = "Span" // l10n: no (a PDF structure type)

    /// The role of a heading of `level`, kept within 1 to 6.
    static func heading(level: Int) -> PDFRole {
        [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6][min(max(level, 1), 6) - 1]
    }
}

/// What an element says of itself beyond its role, as an attribute object
/// (ISO 32000-1, 14.8.5).
enum PDFStructureAttribute: Equatable, Sendable {
    /// A header cell that heads its column.
    case columnHeader
    /// A list whose items are numbered, or marked with a bullet.
    case list(isOrdered: Bool, style: NumberedListParts.Style? = nil)
    /// A picture that stands as a block of its own in this rectangle of its page.
    case figure(box: CGRect)

    /// The attribute as the bytes of a PDF file.
    var serialized: String {
        switch self {
        case .columnHeader:
            return "<< /O /Table /Scope /Column >>" // l10n: no (PDF syntax)
        case .list(let isOrdered, let style):
            let numbering: String
            if !isOrdered {
                numbering = "Disc" // l10n: no (PDF syntax)
            } else {
                switch style {
                case .lowerLetter: numbering = "LowerAlpha" // l10n: no (PDF syntax)
                case .upperLetter: numbering = "UpperAlpha" // l10n: no (PDF syntax)
                case .lowerRoman: numbering = "LowerRoman" // l10n: no (PDF syntax)
                case .upperRoman: numbering = "UpperRoman" // l10n: no (PDF syntax)
                case nil: numbering = "Decimal" // l10n: no (PDF syntax)
                }
            }
            return "<< /O /List /ListNumbering /\(numbering) >>" // l10n: no (PDF syntax)
        case .figure(let box):
            let corners = [box.minX, box.minY, box.maxX, box.maxY].map(PDFSyntax.number).joined(separator: " ")
            return "<< /O /Layout /Placement /Block /BBox [ \(corners) ] >>" // l10n: no (PDF syntax)
        }
    }
}

/// One thing an element holds, in reading order.
enum PDFStructureKid: Equatable, Sendable {
    /// Another element, by its index in the structure.
    case element(Int)
    /// Content drawn on a page: the marked-content sequence `mark` of the
    /// page `page`, both counted from 0.
    case content(page: Int, mark: Int)
    /// A link's annotation: the annotation `annotation` of the page `page`,
    /// both counted from 0.
    case annotation(page: Int, annotation: Int)
}

/// One element of the structure: a heading, a paragraph, a list, a cell.
struct PDFStructureElement: Equatable, Sendable {
    /// What it is.
    var role: PDFRole
    /// The element that holds it, by index; nil for the document itself.
    var parent: Int?
    /// What it holds, in reading order.
    var kids: [PDFStructureKid] = []
    /// A picture's description, which a screen reader speaks for it.
    var alternativeText: String?
    /// The exact words of its content, where the glyphs drawn do not spell
    /// them in reading order (text written from right to left).
    var actualText: String?
    /// What else it says of itself.
    var attribute: PDFStructureAttribute?
}

/// What was drawn on one page, as far as the structure needs it.
struct PDFPageRecord: Equatable, Sendable {
    /// For each marked-content sequence of the page, in the order drawn,
    /// whether it is an artifact: something to see and nothing to read, such
    /// as a table's rules and the page's number.
    var marksAreArtifacts: [Bool] = []
    /// For each sequence of real content, counted among those alone, the
    /// element that holds it.
    var contentOwners: [Int] = []
    /// For each link annotation of the page, in the order made, the link's
    /// element and the words the annotation is described by.
    var annotations: [(element: Int, contents: String)] = []

    static func == (first: PDFPageRecord, second: PDFPageRecord) -> Bool {
        first.marksAreArtifacts == second.marksAreArtifacts && first.contentOwners == second.contentOwners
            && first.annotations.count == second.annotations.count
            && zip(first.annotations, second.annotations).allSatisfy { $0.element == $1.element && $0.contents == $1.contents }
    }
}

/// The structure of a PDF as it is recorded while its pages are drawn: every
/// element, and for every page what was marked on it. `PDFFileRewriter`
/// writes it into the file.
///
/// Elements are kept in one array and named by their index, so a book of a
/// hundred thousand paragraphs is one allocation that grows, not a tree of
/// objects.
struct PDFStructure: Equatable, Sendable {
    /// Every element; the first is the document.
    private(set) var elements: [PDFStructureElement] = [PDFStructureElement(role: .document)]
    /// A record for each page, in order.
    private(set) var pages: [PDFPageRecord] = []

    /// The index of the document, the element that holds every other.
    static let document = 0

    /// A structure of the document alone, with no page.
    init() {}

    // MARK: Recording

    /// Begins the next page.
    mutating func beginPage() {
        pages.append(PDFPageRecord())
    }

    /// The index of the page being drawn.
    var currentPage: Int { pages.count - 1 }

    /// Adds an element of `role` as the last kid of `parent`, and answers its index.
    mutating func addElement(
        _ role: PDFRole,
        in parent: Int,
        alternativeText: String? = nil,
        attribute: PDFStructureAttribute? = nil
    ) -> Int {
        let index = elements.count
        elements.append(PDFStructureElement(role: role, parent: parent, alternativeText: alternativeText, attribute: attribute))
        elements[parent].kids.append(.element(index))
        return index
    }

    /// Notes that the next marked-content sequence of the page being drawn
    /// is real content of `element`, and answers where the element holds it:
    /// the place among its kids, for `wrapContent(at:of:inSpanSaying:)`.
    mutating func addContent(to element: Int) -> Int {
        let page = currentPage
        let mark = pages[page].contentOwners.count
        pages[page].marksAreArtifacts.append(false)
        pages[page].contentOwners.append(element)
        elements[element].kids.append(.content(page: page, mark: mark))
        return elements[element].kids.count - 1
    }

    /// Notes that the next marked-content sequence of the page being drawn is
    /// an artifact.
    mutating func addArtifact() {
        pages[currentPage].marksAreArtifacts.append(true)
    }

    /// Notes that the next link annotation of the page being drawn is
    /// `element`'s, described by `contents`.
    mutating func addAnnotation(to element: Int, contents: String) {
        let page = currentPage
        elements[element].kids.append(.annotation(page: page, annotation: pages[page].annotations.count))
        pages[page].annotations.append((element, contents))
    }

    /// Puts the content that is kid `place` of `element` into a span of its
    /// own, which says its exact words are `text` where its glyphs do not
    /// spell them in reading order. A kid that is no content stays as it is.
    mutating func wrapContent(at place: Int, of element: Int, inSpanSaying text: String? = nil) {
        guard elements[element].kids.indices.contains(place),
              case let .content(page, mark) = elements[element].kids[place] else { return }
        let span = elements.count
        elements.append(PDFStructureElement(role: .span, parent: element, kids: [.content(page: page, mark: mark)], actualText: text))
        elements[element].kids[place] = .element(span)
        pages[page].contentOwners[mark] = span
    }

    /// Removes `element` when it is the element added last and holds
    /// nothing: what a block whose every part turned out an artifact leaves.
    mutating func removeElementIfEmpty(_ element: Int) {
        guard element == elements.count - 1, element != Self.document, elements[element].kids.isEmpty,
              let parent = elements[element].parent, elements[parent].kids.last == .element(element) else { return }
        elements[parent].kids.removeLast()
        elements.removeLast()
    }

    /// Puts the content that an element holds itself into spans, for every
    /// element that goes on over a page's end: called once, when the last page
    /// is drawn. An element's own content is then all on one page.
    ///
    /// The standard lets an element hold content of several pages, but Apple's
    /// engine, which Preview and Safari show a PDF with and VoiceOver reads
    /// there, takes an element that holds content itself for one of that
    /// content's page, and passes over all that it, or an element under it,
    /// holds on another: half of every paragraph that a page's end cuts. An
    /// element that holds nothing but elements is read on each of their pages
    /// (`Scripts/agents/probes/pdf-tags-probe.m`, macOS 27.2.1).
    mutating func putCutContentInSpans() {
        // The first and the last page of what each element holds. An element
        // comes before those under it, so going backwards theirs are known first.
        var pagesHeld = [ClosedRange<Int>?](repeating: nil, count: elements.count)
        for index in elements.indices.reversed() {
            for kid in elements[index].kids {
                let held: ClosedRange<Int>?
                switch kid {
                case .element(let child): held = pagesHeld[child]
                case .content(let page, _), .annotation(let page, _): held = page...page
                }
                guard let held else { continue }
                pagesHeld[index] = pagesHeld[index].map {
                    min($0.lowerBound, held.lowerBound)...max($0.upperBound, held.upperBound)
                } ?? held
            }
            if let held = pagesHeld[index], held.count > 1 {
                for place in elements[index].kids.indices { wrapContent(at: place, of: index) }
            }
        }
    }

    // MARK: Writing

    /// The object of the element `index`, whose own number is
    /// `firstObject + index`, as the bytes of a PDF file.
    /// - Parameters:
    ///   - root: The number of the structure tree's root object, the parent
    ///     of the document.
    ///   - pageObjects: The number of each page's object.
    ///   - annotationObjects: For each page, the number of each of its link
    ///     annotations' objects.
    func serializedElement(
        _ index: Int, firstObject: Int, root: Int, pageObjects: [Int], annotationObjects: [[Int]]
    ) -> String {
        let element = elements[index]
        // The page of the content the element holds itself (`putCutContentInSpans()`).
        var ownPage: Int?
        var kids: [String] = []
        for kid in element.kids {
            switch kid {
            case .element(let child):
                kids.append("\(firstObject + child) 0 R")
            case let .content(page, mark):
                ownPage = page
                kids.append(String(mark))
            case let .annotation(page, annotation):
                kids.append("<< /Type /OBJR /Pg \(pageObjects[page]) 0 R /Obj \(annotationObjects[page][annotation]) 0 R >>") // l10n: no (PDF syntax)
            }
        }
        var entries = "/Type /StructElem /S /\(element.role.rawValue) /P \((element.parent.map { firstObject + $0 } ?? root)) 0 R" // l10n: no (PDF syntax)
        if let ownPage { entries += " /Pg \(pageObjects[ownPage]) 0 R" } // l10n: no (PDF syntax)
        if let text = element.alternativeText { entries += " /Alt \(PDFSyntax.textString(text))" }
        if let text = element.actualText { entries += " /ActualText \(PDFSyntax.textString(text))" }
        if let attribute = element.attribute { entries += " /A \(attribute.serialized)" }
        entries += " /K [ \(kids.joined(separator: " ")) ]"
        return "<< \(entries) >>"
    }

    /// The entries of the parent tree (ISO 32000-1, 14.7.4.4), in the order of
    /// their keys: for each page, under the page's index, the element of each
    /// of its marked-content sequences; then for each link annotation, under
    /// the keys after the pages', its link's element.
    /// - Parameter each: Called with each key and its value as PDF syntax.
    func forEachParentTreeEntry(firstObject: Int, _ each: (_ key: Int, _ value: String) throws -> Void) rethrows {
        for (index, page) in pages.enumerated() {
            try each(index, "[ " + page.contentOwners.map { "\(firstObject + $0) 0 R" }.joined(separator: " ") + " ]")
        }
        var key = pages.count
        for page in pages {
            for annotation in page.annotations {
                try each(key, "\(firstObject + annotation.element) 0 R")
                key += 1
            }
        }
    }

    /// The key of the parent tree under which the link annotation
    /// `annotation` of the page `page` stands
    /// (`forEachParentTreeEntry(firstObject:_:)`): an annotation's
    /// `StructParent`.
    func annotationKeys() -> [[Int]] {
        var key = pages.count
        return pages.map { page in
            page.annotations.map { _ in
                defer { key += 1 }
                return key
            }
        }
    }
}
