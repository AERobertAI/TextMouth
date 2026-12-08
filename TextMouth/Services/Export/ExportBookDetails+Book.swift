import Foundation
import TextMouthExport

// MARK: - A Library Row's Details

/// The details an export takes from a library row: the app's, beside the
/// type rather than in it, since only the app knows `Book`.
extension ExportBookDetails {
    /// The details of `book` as the library holds them: its title, its
    /// author unless it is the placeholder for none (`Book.isUnknownAuthor`),
    /// and the language its metadata names when that is a language tag.
    init(_ book: Book) {
        self.init(
            title: book.title,
            author: Book.isUnknownAuthor(book.author) ? nil : book.author,
            language: book.epubLanguage.flatMap(Self.languageTag),
            identifier: book.id
        )
    }
}
