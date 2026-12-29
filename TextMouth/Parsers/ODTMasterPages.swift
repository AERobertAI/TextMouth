import Foundation

// MARK: - Master Pages (DR16)

/// The master pages of an OpenDocument text document (`style:master-page`),
/// which hold the headers and footers of its pages.
struct ODTMasterPages {
    /// One master page.
    struct Page {
        /// Its own name, and that of the master page the page after it has: a
        /// title page is followed by ordinary ones, a left page by a right one.
        let name: String
        let next: String?
        /// Its headers and then its footers.
        var margins: [MarginText] = []
    }

    /// The master page of a document that names none, in every program that
    /// writes the format.
    private static let usualName = "Standard" // l10n: no (a style's name in a file)
    /// The most master pages that follow one another from one paragraph; real
    /// documents have two or three.
    private static let longestChain = 8

    /// The master pages by name, and the name of the first defined.
    private var pages: [String: Page] = [:]
    private var firstName: String?

    /// Whether there is none, as when headers and footers are not read.
    var isEmpty: Bool { pages.isEmpty }

    /// Adds `page`.
    mutating func add(_ page: Page) {
        pages[page.name] = page
        firstName = firstName ?? page.name
    }

    /// The headers and footers of the pages that begin with the master page
    /// `name`, or, for one that is empty or nil, with the document's own: its,
    /// and those of the pages that follow it.
    func margins(from name: String?) -> [MarginText] {
        var next = name.flatMap { $0.isEmpty ? nil : $0 } ?? (pages[Self.usualName] == nil ? firstName : Self.usualName)
        var followed: Set<String> = []
        var margins: [MarginText] = []
        while followed.count < Self.longestChain, let page = next.flatMap({ pages[$0] }), followed.insert(page.name).inserted {
            margins += page.margins
            next = page.next
        }
        return margins
    }
}

// MARK: - Reading Them

/// Reads the master pages of `styles.xml` or of a flat document: the words of
/// their headers and footers, by the same rules as the text (no comment, note,
/// or tracked deletion), and nothing else of them. No picture is described
/// (a letterhead's logo), and the name of the chapter (`text:chapter`) is left
/// out: it is another on every page, and the file keeps only one.
struct ODTMasterPageCollector {
    /// The headers and footers a master page can have, in the order they are
    /// read: the first page's, the ordinary ones', the left pages'.
    private static let marginElements = [
        "style:header-first", "style:header", "style:header-left", "style:footer-first", "style:footer", "style:footer-left",
    ]
    /// In addition to what the body reader omits, a printed margin
    /// leaves out notes, chapter titles and descriptions of a logo.
    private static let skippedElements: Set<String> = [
        "text:chapter", "text:note", "svg:title", "svg:desc",
    ]

    /// The master page open, and its headers and footers so far, by their
    /// places in `marginElements`.
    private var page: ODTMasterPages.Page?
    private var found: [Int: MarginText] = [:]
    /// The header or footer open, by its place in `marginElements`.
    private var margin: (place: Int, lines: MarginLines)?
    /// How deep inside a subtree that is not read the reading is; 0 outside one.
    private var skippedDepth = 0

    /// Whether a master page is open.
    var isOpen: Bool { page != nil }

    /// An element starts.
    /// - Returns: whether it is a master page, or is in one.
    mutating func start(_ name: String, _ attributes: [String: String], styles: ODTStyleSheet) -> Bool {
        guard isOpen else {
            guard name == "style:master-page" else { return false }
            page = ODTMasterPages.Page(name: attributes["style:name"] ?? "", next: attributes["style:next-style-name"])
            found = [:]
            return true
        }
        if skippedDepth > 0 {
            skippedDepth += 1
        } else if margin == nil {
            // A master page holds other things (shapes behind the text) that are not read.
            if let place = Self.marginElements.firstIndex(of: name),
               attributes["style:display"] != "false", attributes["style:display"] != "0" {
                margin = (place, MarginLines())
            } else {
                skippedDepth = 1
            }
        } else if Self.skippedElements.contains(name) || ODTContentReader.isSkipped(name, attributes) {
            skippedDepth = 1
        } else {
            switch name {
            case "text:p", "text:h":
                let style = styles.properties(family: "paragraph", name: attributes["text:style-name"])
                if style.hidden == true { skippedDepth = 1 } else { margin?.lines.beginParagraph() }
            case "text:span", "text:a":
                let style = styles.properties(family: "text", name: attributes["text:style-name"])
                if style.hidden == true { skippedDepth = 1 }
            case "text:hidden-paragraph":
                if attributes["text:is-hidden"] == "true" || attributes["text:is-hidden"] == "1" { margin?.lines.hideParagraph() }
            case "text:s": margin?.lines.add(" ")
            case "text:tab": margin?.lines.add("\t")
            case "text:line-break": margin?.lines.add("\n")
            case "text:page-number": margin?.lines.add(MarginText.pageNumberStart)
            default: break
            }
        }
        return true
    }

    /// An element of the master page open, or the page itself, ends.
    /// - Returns: the master page that ended, if one did.
    mutating func end(_ name: String) -> ODTMasterPages.Page? {
        if skippedDepth > 0 {
            skippedDepth -= 1
            return nil
        }
        switch name {
        case "text:p", "text:h": margin?.lines.endParagraph()
        case "text:page-number": margin?.lines.add(MarginText.pageNumberEnd)
        case "style:master-page":
            defer { page = nil }
            page?.margins = found.sortedStably { $0.key < $1.key }.map(\.value)
            return page
        default:
            if let finished = margin, Self.marginElements[finished.place] == name {
                found[finished.place] = MarginText(name.hasPrefix("style:header") ? .header : .footer, lines: finished.lines.lines)
                margin = nil
            }
        }
        return nil
    }

    /// Text inside the element open now.
    mutating func characters(_ text: String) {
        if skippedDepth == 0 { margin?.lines.addWords(text) }
    }
}
