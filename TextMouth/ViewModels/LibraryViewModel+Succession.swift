import Foundation

/// What follows a finished book in its folder or feed (FR19, task B3): the
/// one search the reader's Continue to Next Book asks. Unlike
/// `nextBook(after:going:skippingFinished:)`, which sees only books that are
/// here, a feed's search also finds an episode whose file is not here, so a
/// serial is not read with a part missing: the reader downloads it
/// (`BookSuccession.episodeToDownload`).
extension LibraryViewModel {

    /// What follows `book` going `direction`.
    ///
    /// A plain folder's book is followed by the next book in the folder's
    /// order (`nextBook(after:going:skippingFinished:)`), or by nothing, with
    /// the note that says why: no book lies that way, or only finished ones
    /// do and `skippingFinished` passes over them.
    ///
    /// A feed's item is followed by the next item the library lists
    /// (`FeedCenter.listedItems(of:)`, newest first) that is not passed over:
    /// the book of an item downloaded here, or, for an item whose file is not
    /// here, the order to download it. Items moved into the library are the
    /// library's own, and are left out. When `skippingFinished`, an item
    /// whose book rests at its end (`Book.restsAtEnd`) is passed over, and so
    /// is an item with no file here that was played (`FeedItem.playedDate`),
    /// its file since deleted.
    ///
    /// - Parameters:
    ///   - book: The book that ended.
    ///   - direction: The way to go: down the list, or up it.
    ///   - skippingFinished: Whether finished items are passed over.
    func succession(
        after book: Book,
        going direction: ReadingList.Direction,
        skippingFinished: Bool
    ) -> BookSuccession {
        if let feedID = book.feedLink?.feedID {
            return feedSuccession(after: book, of: feedID, going: direction, skippingFinished: skippingFinished)
        }
        if let next = nextBook(after: book, going: direction, skippingFinished: skippingFinished) {
            return .book(next)
        }
        // Nothing qualified: either nothing lies that way, or all that does
        // is finished.
        return booksBeyond(book, going: direction).isEmpty
            ? Self.nothingMoreInFolder
            : Self.onlyFinishedInFolder(going: direction)
    }

    /// Start at the first matching book or item ID (a download may have been
    /// replaced). Walk the caller's own listing without copying all its items.
    func itemsBeyond(_ book: Book, in items: [FeedItem], going direction: ReadingList.Direction) -> some Sequence<FeedItem> {
        let itemID = book.feedLink?.itemID
        let current = items.firstIndex { $0.state.bookID == book.id || $0.id == itemID }
        let positions = current.flatMap { ListNeighbors.beyond($0, going: direction, in: Array(items.indices)) } ?? []
        return positions.lazy.map { items[$0] }
    }

    /// What follows `book`, an item of the feed `feedID`, in the feed's
    /// listing (`succession(after:going:skippingFinished:)`).
    private func feedSuccession(
        after book: Book,
        of feedID: UUID,
        going direction: ReadingList.Direction,
        skippingFinished: Bool
    ) -> BookSuccession {
        // Items moved into the library are the library's, not the feed's.
        let beyond = itemsBeyond(book, in: feeds.listedItems(of: feedID), going: direction)
            .filter { $0.state.libraryBookID == nil }
        guard !beyond.isEmpty else {
            return Self.nothingMoreInFolder
        }
        for item in beyond {
            if let bookID = item.state.bookID, let row = bookByID(bookID), row.feedLink?.feedID == feedID {
                // Its file is here: its book, unless it is finished and
                // finished books are passed over.
                if !(skippingFinished && row.restsAtEnd) { return .book(row) }
            } else if !(skippingFinished && item.playedDate != nil) {
                // Its file is not here: download it, unless it was played
                // and played items are passed over.
                return .episodeToDownload(feedID: feedID, item: item)
            }
        }
        return Self.onlyFinishedInFolder(going: direction)
    }

    /// The succession of a folder with no book that way: the note and its
    /// English log name from one place, so no call site writes one without
    /// the other.
    private static var nothingMoreInFolder: BookSuccession {
        .nothing(note: EndOfBookWording.noMoreBooksInFolderNote, logName: EndOfBookWording.noMoreBooksInFolderLogName)
    }

    /// The succession of a folder whose books that way are all finished.
    private static func onlyFinishedInFolder(going direction: ReadingList.Direction) -> BookSuccession {
        .nothing(
            note: EndOfBookWording.onlyFinishedBooksInFolderNote(going: direction),
            logName: EndOfBookWording.onlyFinishedBooksInFolderLogName(going: direction)
        )
    }
}
