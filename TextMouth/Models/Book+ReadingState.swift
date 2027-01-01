import Foundation

// MARK: - The Listener's Reading State, Weighed Between Two Copies

extension Book {
    /// What the listener's own use of a book leaves in its library row and
    /// in its record (bookInfo.json), apart from the book's details: where
    /// they are in it, when they last opened and played it, their
    /// bookmarks, the headings they skip, and the book's own settings
    /// (`hasOwnSettings`: voice, speed, pitch, heading pause, what happens at its end, the
    /// units of a skip, and how much of its formatted text shows at once).
    /// Two copies of a book can hold it apart: the row this Mac holds, and
    /// the record another Mac sharing the library in the cloud wrote since
    /// (risk 2 of LOCAL-FIRST-LIBRARY-RESEARCH-2026-11-13.md).
    /// `readingState(standingAgainst:)` weighs them.
    ///
    /// A view of fields `Book` keeps, not a field of its own, so it adds
    /// nothing to library.json or a record.
    struct ReadingState: Equatable, Sendable {
        var readingPosition: ReadingPosition?
        var lastOpened: Date?
        var lastPlaybackStarted: Date?
        var lastPlaybackStopped: Date?
        var bookmarks: [Bookmark]
        var skippedHeadingIDs: [String]?
        var skippedHeadings: [SkippedHeading]?
        var waitingSkippedHeadings: [SkippedHeading]?
        var localVoiceID: String?
        var localWPM: Double?
        var localPitch: Double?
        var localHeadingPause: Double?
        var localEndOfBookBehavior: String?
        var localSkipForwardUnit: String?
        var localSkipBackwardUnit: String?
        var formattedTextScope: String?

        /// The reading state `record` keeps, read through the book it
        /// describes (`Book(record:filePath:folderPath:tmbDirectoryName:home:)`),
        /// so a record's fields are mapped in one place.
        init(record: BookInfo) {
            self = Book(record: record, filePath: "", folderPath: "", tmbDirectoryName: "", home: .shared).readingState
        }

        /// Each field given, as `Book.readingState` reads them.
        init(
            readingPosition: ReadingPosition?,
            lastOpened: Date?,
            lastPlaybackStarted: Date?,
            lastPlaybackStopped: Date?,
            bookmarks: [Bookmark],
            skippedHeadingIDs: [String]?,
            skippedHeadings: [SkippedHeading]?,
            waitingSkippedHeadings: [SkippedHeading]?,
            localVoiceID: String?,
            localWPM: Double?,
            localPitch: Double?,
            localHeadingPause: Double?,
            localEndOfBookBehavior: String?,
            localSkipForwardUnit: String?,
            localSkipBackwardUnit: String?,
            formattedTextScope: String?
        ) {
            self.readingPosition = readingPosition
            self.lastOpened = lastOpened
            self.lastPlaybackStarted = lastPlaybackStarted
            self.lastPlaybackStopped = lastPlaybackStopped
            self.bookmarks = bookmarks
            self.skippedHeadingIDs = skippedHeadingIDs
            self.skippedHeadings = skippedHeadings
            self.waitingSkippedHeadings = waitingSkippedHeadings
            self.localVoiceID = localVoiceID
            self.localWPM = localWPM
            self.localPitch = localPitch
            self.localHeadingPause = localHeadingPause
            self.localEndOfBookBehavior = localEndOfBookBehavior
            self.localSkipForwardUnit = localSkipForwardUnit
            self.localSkipBackwardUnit = localSkipBackwardUnit
            self.formattedTextScope = formattedTextScope
        }
    }

    /// The reading state that stands between this book's and `recorded`,
    /// the one its record holds: the one rule by which a library row and
    /// its record are weighed, at every write of the record
    /// (`bookInfo(replacing:contentIndex:revisionFloor:...)`) and when a
    /// reader opens the book (`ReaderViewModel.takeNewerRecordedState(_:)`).
    /// It follows section 5 of LOCAL-FIRST-LIBRARY-RESEARCH-2026-11-13.md,
    /// the rules a later merge of two devices will keep, as far as today's
    /// records carry a clock:
    ///
    /// - The place: the later by its date (`ReadingPosition.lastUpdated`),
    ///   compared to the second, as both files keep it, so two copies of
    ///   one save tie, and a tie keeps this book's. The later place wins
    ///   even when it is earlier in the book, since going back to reread a
    ///   chapter is a later place, and a place beats none. A place saved
    ///   without moving keeps its date (`ReaderViewModel.savePosition()`),
    ///   so opening a book never makes an old place the later one.
    /// - Everything else here has no clock of its own in today's files: a
    ///   bookmark keeps only the date it was made, and the skipped headings
    ///   and the book's settings keep none. So they go with the later place,
    ///   as one, the skipped headings' three lists together: the copy whose
    ///   place is later was written by whoever read the book last, and holds
    ///   them as that reader left them. A union of the two copies' bookmarks
    ///   would bring back every bookmark deleted where the book was read
    ///   last, since nothing marks a deletion yet (section 5 keeps one, a
    ///   tombstone, in Phase 2). A change made on a Mac whose place is the
    ///   earlier, and not moved since, gives way to the other Mac's.
    /// - The playback times go with the later place as a pair; the date the
    ///   book was last opened is the later of the two, since an opening
    ///   without a move dates the opening and not the place.
    ///
    /// On one Mac the record is written from the row, so its place is never
    /// the later and this book's state stands, exactly as before. Returns
    /// this book's state when it stands.
    func readingState(standingAgainst recorded: ReadingState) -> ReadingState {
        let own = readingState
        guard let recordedPosition = recorded.readingPosition,
              recordedPosition.isSavedLater(than: own.readingPosition) else { return own }
        var standing = recorded
        standing.lastOpened = [own.lastOpened, recorded.lastOpened].compactMap { $0 }.max()
        return standing
    }

    /// Takes the reading state that stands between this book's and the one
    /// `record` holds (`readingState(standingAgainst:)`), when `record` is
    /// this book's own; another book's record, as an old shared package may
    /// hold, changes nothing. Returns whether anything changed.
    @discardableResult
    mutating func takeStandingReadingState(of record: BookInfo) -> Bool {
        guard record.metadata.bookID == id else { return false }
        let standing = readingState(standingAgainst: ReadingState(record: record))
        guard standing != readingState else { return false }
        readingState = standing
        return true
    }
}

// MARK: - Which Place Was Saved Later

extension ReadingPosition {
    /// Whether this place was saved later than `other`, to the second, as
    /// library.json and bookInfo.json keep a place's date (ISO 8601 drops
    /// the fraction), so the two copies of one save are never later than
    /// each other, whichever was read back from a file. A place is later
    /// than none.
    func isSavedLater(than other: ReadingPosition?) -> Bool {
        guard let other else { return true }
        return Self.storedSecond(of: lastUpdated) > Self.storedSecond(of: other.lastUpdated)
    }

    /// `date` as the files keep it: in whole seconds.
    private static func storedSecond(of date: Date) -> TimeInterval {
        date.timeIntervalSince1970.rounded(.down)
    }

    /// When `place` was saved, in whole seconds since 1970, and 0 for no place.
    static func savedSecond(of place: ReadingPosition?) -> TimeInterval {
        place.map { storedSecond(of: $0.lastUpdated) } ?? 0
    }

    /// The earliest date that counts as later than `date` (`isSavedLater(than:)`).
    static func nextDate(after date: Date) -> Date {
        date.addingTimeInterval(1)
    }

    /// The date this place takes when it moves because its book changed: its text was read again or edited, its tracks
    /// were put in another order, or its audio was cut. A place's date says when the listener was there, and nobody has
    /// read on, so the moved place must never win over later reading, on this device or another (B197). It was once
    /// dated at the move, and an update that read a book again on one device undid the reading done since on another.
    ///
    /// - A place with its words keeps its date. A copy of it that didn't move, as a crash or another Mac leaves one,
    ///   counts as saved at the same time, and its words find it again.
    /// - A place without words (an audiobook's, or one saved before places had them) is only its numbers, which are
    ///   wrong in the changed book. It takes the next date, so it wins over every copy that didn't move, and still
    ///   loses to any reading after it.
    var dateOnceMoved: Date {
        anchor == nil ? Self.nextDate(after: lastUpdated) : lastUpdated
    }
}
