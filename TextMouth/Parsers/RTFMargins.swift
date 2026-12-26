import Foundation

// MARK: - The Headers and Footers of Rich Text

/// Gathers the headers and footers of a Rich Text Format document as
/// `RTFInterpreter` reads them (DR16), and knows which of them stand on the
/// pages of the section being read.
///
/// By the specification a section's come before its text, one that defines
/// none keeps those of the section before it, `\headerf` stands only on the
/// first page of a section with `\titlepg`, and `\headerl` and `\headerr`
/// belong to a document with `\facingp`. (Word writes `\headerr` alone too,
/// for every page of a document without.)
struct RTFMargins {

    // MARK: Places

    /// Where a header or footer stands.
    struct Place: Hashable {
        /// The pages it stands on.
        enum Pages { case first, every, right, left }

        let kind: MarginText.Kind
        let pages: Pages

        init(_ kind: MarginText.Kind, _ pages: Pages) {
            self.kind = kind
            self.pages = pages
        }

        /// The place of the destination `name`, or nil when it is neither a
        /// header nor a footer.
        init?(destination name: String) {
            guard let place = Self.byName[name] else { return nil }
            self = place
        }

        private static let byName: [String: Place] = [
            "header": Place(.header, .every), "headerf": Place(.header, .first),
            "headerr": Place(.header, .right), "headerl": Place(.header, .left),
            "footer": Place(.footer, .every), "footerf": Place(.footer, .first),
            "footerr": Place(.footer, .right), "footerl": Place(.footer, .left)
        ]
    }

    /// Whether the document's left pages have their own (`\facingp`), and
    /// whether the section's first page has (`\titlepg`, until `\sectd`).
    var hasLeftPages = false { didSet { isSettled = isSettled && hasLeftPages == oldValue } }
    var hasTitlePage = false { didSet { isSettled = isSettled && hasTitlePage == oldValue } }

    /// The headers and footers in force, by their places.
    private var inForce: [Place: MarginText] = [:]
    /// Whether `changed()` has given those of the pages being read.
    private var isSettled = true

    /// The headers and footers on the section's pages, the first page's
    /// before the others', when they may be others than at the last call;
    /// nil when they are the same.
    mutating func changed() -> [MarginText]? {
        guard !isSettled else { return nil }
        isSettled = true
        return MarginText.Kind.allCases.flatMap { kind in
            [
                hasTitlePage ? inForce[Place(kind, .first)] : nil,
                inForce[Place(kind, .right)] ?? inForce[Place(kind, .every)],
                hasLeftPages ? inForce[Place(kind, .left)] : nil
            ].compactMap { $0 }
        }
    }

    // MARK: Reading One

    /// The place of the one being read, its lines, and the fields open in it.
    private var place: Place?
    private var lines = MarginLines()
    private var fields = WordMarginFields()

    /// Whether a header or footer is being read.
    var isReading: Bool { place != nil }

    /// The header or footer of `place` begins.
    mutating func begin(at place: Place) {
        self.place = place
        lines = MarginLines()
        fields = WordMarginFields()
        beginPart()
    }

    /// The one being read ends: it takes the place of the one before it.
    mutating func end() {
        endPart()
        guard let place else { return }
        // One for every page takes the place of those for some.
        if place.pages == .every {
            inForce[Place(place.kind, .right)] = nil
            inForce[Place(place.kind, .left)] = nil
        }
        inForce[place] = MarginText(place.kind, lines: lines.lines)
        self.place = nil
        isSettled = false
    }

    /// Its text, or that of a text box in it, begins or ends.
    mutating func beginPart() { lines.beginParagraph() }
    mutating func endPart() { lines.endParagraph() }

    /// Adds `text`, words that are shown.
    mutating func add(_ text: String) {
        if !fields.leavesWordsOut { lines.addWords(text) }
    }

    /// What follows stands apart from what came before: at a tab, or on
    /// another line.
    mutating func addBreak() { lines.add("\n") }

    /// Adds the page's number (`\chpgn`).
    mutating func addPageNumber() {
        if !fields.leavesWordsOut { lines.add(MarginText.pageNumber("")) }
    }

    /// A field begins, its code first; what it shows begins; it ends.
    mutating func beginField() { fields.begin() }
    mutating func addFieldCode(_ text: String) { fields.addCode(text) }
    mutating func showField() { lines.add(fields.show()) }
    mutating func endField() { lines.add(fields.end()) }
}
