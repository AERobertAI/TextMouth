import SwiftUI
import TextMouthBase

extension EnvironmentValues {
    /// How many pictures the book that this Book Information shows has, and how
    /// many have no description (`BookPictureCount`); nil for none, and until
    /// they are counted.
    @Entry var bookPictureCount: String?
}

/// The Pictures row of Book Information on the Mac: "Pictures, 12, 3 without a
/// description". Nothing for a book that shows none.
struct BookPictureCountRow: View {
    @Environment(\.bookPictureCount) private var count

    var body: some View {
        if let count {
            LabeledContent(PictureWording.countRow) {
                Text(count)
            }
        }
    }
}

extension View {
    /// Has this Book Information, whichever it is, count the pictures of `book`
    /// for its Pictures row, and again once the book has been read again
    /// (`isReadingAgain`).
    func countingPictures(of book: Book, isReadingAgain: Bool = false) -> some View {
        modifier(BookPictureCounting(book: book, isReadingAgain: isReadingAgain))
    }
}

/// Counts a book's pictures while its Book Information shows.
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
