import Foundation

/// Editable and read-only EPUB metadata
package struct EPUBMetadata {
    // Editable fields
    package var title: String
    package var author: String
    package var publisher: String
    package var publicationDate: String

    // Read-only fields
    package var isbn: String
    package var language: String
    package var identifier: String
    package var epubVersion: String
}
