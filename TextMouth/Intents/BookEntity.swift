import AppIntents
import TextMouthBase

/// A book of the library, as Shortcuts and Siri name it (FR128). The system
/// is given its title and author, as the Library's row shows them, and
/// nothing more of it.
struct BookEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        // Translators: What an action in Shortcuts asks for: a book of the library.
        name: LocalizedStringResource("common.book", defaultValue: "Book", table: "Intents")
    )
    static let defaultQuery = BookQuery()

    /// The book's permanent ID, by which a saved shortcut finds it again.
    let id: UUID
    /// Its title.
    let title: String
    /// Its author, or nil when that is unknown.
    let author: String?

    /// `book`, as the library has it now.
    init(_ book: Book) {
        id = book.id
        title = book.title
        author = Book.isUnknownAuthor(book.author) ? nil : book.briefAuthor
    }

    /// The title and author, as values, so that a percent sign stays one.
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: author.map { "\($0)" })
    }
}

/// Finds books for the actions that ask for one: by name as the Library's
/// search field does, and with no name those opened last.
struct BookQuery: EntityStringQuery {
    /// The books with these IDs that are still in the library.
    func entities(for identifiers: [UUID]) async throws -> [BookEntity] {
        try await AppActions.books(withIDs: identifiers)
    }

    /// The books that a search of the Library for `string` finds.
    func entities(matching string: String) async throws -> [BookEntity] {
        try await AppActions.books(matching: string)
    }

    /// The books opened last, newest first, for a list to choose from.
    func suggestedEntities() async throws -> [BookEntity] {
        try await AppActions.booksOpenedLast()
    }
}
