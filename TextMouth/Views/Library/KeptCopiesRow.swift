import SwiftUI
import TextMouthBase

/// The kept copies of the book that a Book Information sheet of the Mac shows (FU104), for the sheet's own row.
struct KeptCopiesOffer {
    /// How many copies there are, and their size; nil for none, and until they are listed.
    var summary: String?
    /// Opens the list.
    var open: () -> Void = {}
    /// Counts the copies afresh, as after the book was read again.
    var refresh: () -> Void = {}
    /// The height the row adds to a sheet of a fixed size.
    var height: CGFloat { summary == nil ? 0 : 30 }
}

extension EnvironmentValues {
    /// The kept copies of the book that this Book Information shows.
    @Entry var keptCopies = KeptCopiesOffer()
}

/// The row of a Book Information sheet that opens the book's Kept Copies: "Kept Copies, 2, 1.3 MB". Nothing for a book
/// without any.
struct KeptCopiesRow: View {
    @Environment(\.keptCopies) private var offer

    var body: some View {
        if let summary = offer.summary {
            Button(SentenceWording.commaJoined([KeptCopyWording.title, summary]), action: offer.open)
        }
    }
}

extension View {
    /// Has this Book Information, whichever of the Mac's it is, offer the kept copies of `book` where it has a
    /// `KeptCopiesRow`. The iPhone's has a row of its own (`PhoneInfoDetails`).
    func offeringKeptCopies(of book: Book, in library: LibraryViewModel) -> some View {
        #if os(macOS)
        modifier(KeptCopiesOffering(book: book, library: library))
        #else
        self
        #endif
    }
}
