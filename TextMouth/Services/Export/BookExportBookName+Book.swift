import Foundation
import TextMouthExport

// MARK: - A Library Row as an Export Names It

extension BookExportBookName {
    /// The name of `book`. It is the app's, beside the type rather than in
    /// it, since only the app knows `Book`.
    init(_ book: Book) {
        self.init(id: book.id, title: book.title)
    }
}
