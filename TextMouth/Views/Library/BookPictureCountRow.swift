import SwiftUI
import TextMouthBase

extension EnvironmentValues {
    /// How many pictures the book that this Book Settings shows has, and how
    /// many have no description (`BookPictureCount`); nil for none, and until
    /// they are counted.
    @Entry var bookPictureCount: String?
}

/// The Pictures row of Book Settings: "Pictures, 12, 3 without a description".
/// Nothing for a book that shows none.
struct BookPictureCountRow: View {
    @Environment(\.bookPictureCount) private var count

    var body: some View {
        if let count { BookFact(detail: BookInfoDetail(label: PictureWording.countRow, value: count)) }
    }
}

extension View {
    /// Has Book Settings count the pictures of `book` for its Pictures row, and
    /// again once the book has been read again (`isReadingAgain`).
    func countingPictures(of book: Book, isReadingAgain: Bool) -> some View {
        modifier(BookPictureCounting(book: book, isReadingAgain: isReadingAgain))
    }
}

/// Counts a book's pictures while its Book Settings shows.
private struct BookPictureCounting: ViewModifier {
    let book: Book
    let isReadingAgain: Bool
    @State private var count: String?

    func body(content: Content) -> some View {
        content
            .environment(\.bookPictureCount, count)
            .task(id: isReadingAgain) {
                guard !isReadingAgain else { return }
                let counted = await BookPictureCount.line(for: book)
                if !Task.isCancelled { count = counted }
            }
    }
}
