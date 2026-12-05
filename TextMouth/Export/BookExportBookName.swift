import Foundation

// MARK: - A Book an Export Names

/// A book an export names: its ID, which tells books apart, and its title,
/// which the words name it by.
package struct BookExportBookName: Equatable, Sendable {
    package let id: UUID
    package let title: String

    /// The name `title` of the book whose ID is `id`, for a caller that has
    /// no `Book` to name, such as a test of the question an export asks.
    package init(id: UUID, title: String) {
        self.id = id
        self.title = title
    }
}
