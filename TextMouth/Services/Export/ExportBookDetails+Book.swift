import Foundation
import TextMouthExport

// MARK: - A Library Row's Details

/// The details an export takes from a library row: the app's, beside the
/// type rather than in it, since only the app knows `Book`.
extension ExportBookDetails {
    /// The details of `book` as the library holds them: its title, its
    /// author unless it is the placeholder for none (`Book.isUnknownAuthor`),
    /// the language its metadata names when that is a language tag, and its
    /// series with its number there, and whether it was made from a braille
    /// file.
    init(_ book: Book) {
        // A transfer can bring a protected file before its sparse row.
        // Keep private names out of newly generated public metadata too.
        let book = book.isProtectedForDisplay ? book.withoutPrivateDetails() : book
        self.init(
            title: book.title,
            language: book.epubLanguage.flatMap(Self.languageTag),
            identifier: book.id,
            series: book.details[.series]?.nonBlank,
            seriesNumber: book.details[.seriesNumber]?.nonBlank
        )
        authors = book.authorNames
        publisher = book.epubPublisher?.nonBlank
        publicationDate = book.epubPublicationDate?.nonBlank
        isbn = book.epubISBN?.nonBlank
        named = book.namedDetails
        isMadeFromBraille = book.format == .braille
    }
}
