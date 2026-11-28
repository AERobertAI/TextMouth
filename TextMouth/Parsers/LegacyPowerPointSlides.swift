import Foundation

// MARK: - A PowerPoint 97-2003 File as a Slide Deck

/// Makes the slide model (`SlideDeck`) of a PowerPoint 97-2003 file (.ppt,
/// the show .pps, the template .pot), so that `SlideBookWriter` makes the
/// same book of it as of a .pptx: `LegacyPowerPointDeck` says what the
/// file's records hold, and this says how it reads, by the rules the .pptx
/// reader follows:
/// - a slide is numbered by its place, hidden slides counted, and a hidden
///   slide is kept in the deck and marked, for the writer to leave out;
/// - a body placeholder's paragraphs are list items when they look like a
///   list (two or more, or an indented one) unless a paragraph says of
///   itself that it has no bullet; any other text's paragraphs are list
///   items only when they say so;
/// - a table is its rows, and a shape without words its description;
/// - the notes are plain paragraphs.
///
/// The deck's title and author are `LegacyOfficeNames`'.
enum LegacyPowerPointSlides {

    // MARK: The File

    /// How many times the most bytes of one document (`DocumentByteLimit`) a
    /// PowerPoint 97-2003 file may hold. Its pictures are in the same
    /// compound file as its words and the file is read whole, so a lecture's
    /// deck passes 64 MB long before its words do.
    static let byteLimitMultiple: Int64 = 4

    /// The most bytes of a PowerPoint 97-2003 file that are read: 256 MB
    /// under the standard limit.
    static var byteLimit: Int64 {
        let product = DocumentByteLimit.current.multipliedReportingOverflow(by: byteLimitMultiple)
        return product.overflow ? Int64.max : product.partialValue
    }

    /// The bytes of the PowerPoint 97-2003 file at `url`, held to `byteLimit`.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `DocumentTooLargeError` for one past the limit, and the file
    ///   system's error for one that cannot be read.
    static func contents(of url: URL) throws -> Data {
        try DocumentByteLimit.$current.withValue(byteLimit) { try DocumentByteLimit.contents(of: url) }
    }

    // MARK: The Deck

    /// The deck in the compound file `data`, its text charged to `budget`.
    /// - Throws: `PasswordProtectedDocument` for a presentation saved with a
    ///   password, `SlideDeckError.unreadable` for a file that is no
    ///   readable PowerPoint 97-2003 presentation, `SlideDeckError.tooManySlides`,
    ///   `DocumentTooLargeError` when the text passes the budget, and
    ///   `ImportCancelled` when the import is cancelled.
    static func deck(in data: Data, budget: SlideReadingBudget) throws -> SlideDeck {
        let read: LegacyPowerPointDeck
        do {
            read = try LegacyPowerPointDeck.read(data)
        } catch is OLEDamage {
            throw SlideDeckError.unreadable
        }
        let named = LegacyOfficeNames.names(in: data)
        var deck = SlideDeck(title: named.title, author: named.author)
        for slide in read.slides {
            let title = slide.title ?? ""
            try budget.spend(text: title)
            deck.slides.append(Slide(
                number: slide.number, isHidden: slide.isHidden, title: title,
                blocks: try slide.elements.flatMap { try blocks(of: $0, budget: budget) },
                notes: try slide.notes.map { try paragraph($0, bulletedByDefault: false, budget: budget) }
            ))
        }
        return deck
    }

    // MARK: Blocks

    /// The blocks `element` reads as.
    private static func blocks(of element: LegacyPowerPointDeck.Element, budget: SlideReadingBudget) throws -> [SlideBlock] {
        switch element {
        case .text(let kind, let paragraphs):
            // Where bullets are the default, paragraphs that say nothing of
            // bullets read as a list when they look like one.
            let looksLikeList = paragraphs.count > 1 || paragraphs.contains { $0.level > 0 }
            return try paragraphs.map { try paragraph($0, bulletedByDefault: kind == .body && looksLikeList, budget: budget) }
        case .table(let rows):
            for row in rows { try row.forEach(budget.spend(text:)) }
            return [.table(rows: rows)]
        case .picture(let description):
            try budget.spend(text: description)
            return [.picture(description: description)]
        }
    }

    /// `paragraph` as a block: a list item when it says so itself, or else
    /// when `bulletedByDefault` says so.
    private static func paragraph(
        _ paragraph: LegacyPowerPointDeck.Paragraph, bulletedByDefault: Bool, budget: SlideReadingBudget
    ) throws -> SlideBlock {
        try budget.spend(text: paragraph.text)
        let isListItem = paragraph.hasBullet ?? bulletedByDefault
        return .paragraph(SlideParagraph(text: paragraph.text, level: paragraph.level, list: isListItem ? .bulleted : .none))
    }
}
