import Foundation

/// Editable and read-only EPUB metadata
package struct EPUBMetadata {
    // Editable fields
    package var title: String
    package var author: String
    package var publisher: String
    package var publicationDate: String
    /// The book's series, its number there, and who narrates it (FR110,
    /// FR114).
    package var details: NamedDetails

    // Read-only fields
    package var isbn: String
    package var language: String
    package var identifier: String
    package var epubVersion: String

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        title: String,
        author: String,
        publisher: String,
        publicationDate: String,
        isbn: String,
        language: String,
        identifier: String,
        epubVersion: String,
        details: NamedDetails = NamedDetails()
    ) {
        self.title = title
        self.author = author
        self.publisher = publisher
        self.publicationDate = publicationDate
        self.isbn = isbn
        self.language = language
        self.identifier = identifier
        self.epubVersion = epubVersion
        self.details = details
    }
}
