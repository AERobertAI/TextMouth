import Foundation
import TextMouthBase

// LibraryViewModel+LostWebBooks.swift: a book from a web address whose whole package is gone from this device waits for its
// address again (B196), as on a device that has yet to fetch it (FR69), when no sync brings it back: one that reloads by
// itself, whose files stay out of the sync's backup (`LostPackages.stage`), and any other where sync is off (FU111).
// Without this its row could never be opened: after its package's deletion in Finder, and on an iPhone restored from a
// backup.

/// Where the files of a book that its web address brings are, as a look at its package found
/// (`LibraryViewModel.lookForWebBook(_:)`).
enum WebBookFiles: Equatable, Sendable {
    /// On this device, as far as anyone can tell.
    case here
    /// Still to be fetched: the book has the package of one that this device has yet to fetch.
    case atItsAddress
    /// Missed where they belong, but perhaps not lost: the package was moved to another folder of the library, hasn't
    /// arrived in a library in a cloud folder, or can't be made anew at this moment.
    case unclear
}

extension LibraryViewModel {
    /// Looks for the package of the book `bookID`, if its web address brings it (`isBroughtByItsAddress(_:)`). When the
    /// package is gone, the book gets that of one this device has yet to fetch (`SyncPlaceholder.makeWebPackage`), and its
    /// row says so. The place, the bookmarks, the choices, and how many words the book had stay: the next reload finds
    /// the places in the page as it is then, and weighs the page against the words (`reloadFromWeb`).
    ///
    /// A package on its way somewhere isn't lost, so everything is looked at twice, as for a synced book's
    /// (`putBackLostPackages`): off the main actor, and in the step that makes the package anew.
    func lookForWebBook(_ bookID: UUID) async -> WebBookFiles {
        guard let missed = bookByID(bookID), Self.isBroughtByItsAddress(missed), FileImportService.namesManagedPackage(missed) else { return .here }
        let libraryDirectory = TextMouthPaths.libraryDir, removals = recentlyDeleted?.store, storage = CloudServices.bookStorage
        let place = SyncPlaceholder.packageDirectory(of: missed, in: libraryDirectory)
        let found = await OffMainWork.run { () -> WebBookFiles in
            if SyncPlaceholder.awaitsWebLoad(place) { return .atItsAddress }
            guard LostPackages.isLost(place, in: libraryDirectory) else { return .here }
            guard !storage.libraryLocation().isCloud,
                  let elsewhere = try? LostPackages.elsewhere([missed.tmbDirectoryName], in: libraryDirectory, removals: removals)
            else { return .unclear }
            return elsewhere.isEmpty ? .atItsAddress : .unclear
        }
        guard found == .atItsAddress else { return found }
        // A reading that ended just now reaches its row up to half a second later, and would say that the book is here.
        analysisSummaries.flush()
        guard let index = library.books.firstIndex(where: { $0.id == bookID }) else { return .unclear }
        var row = library.books[index]
        // After a stop between the two steps below, the package waits and the row doesn't: both are made again.
        let isMade = SyncPlaceholder.awaitsWebLoad(place)
        if isMade, row.awaitsFirstWebLoad { return .atItsAddress }
        guard Self.isBroughtByItsAddress(row), mayReturnPackages(in: libraryDirectory), isPackageLeftAlone(of: row, at: place, in: libraryDirectory),
              isMade || LostPackages.isLost(place, in: libraryDirectory) else { return .unclear }
        // A write that still waits holds the reading that went with the package.
        LibraryPersistenceService.forgetDeletedBook(row)
        row.forgetReading()
        row.webSource?.awaitsFirstLoad = true
        do {
            row = try SyncPlaceholder.makeWebPackage(for: row, libraryDirectory: libraryDirectory)
        } catch {
            DiagnosticLog.event(.storage, "\(Self.webBookLostLogTag): \(row.title): its package is gone, and can't be made anew (\(type(of: error)))") // l10n: no (debug log text)
            return .unclear
        }
        library.books[index] = row
        LibraryPersistenceService.saveAndWait(library)
        DiagnosticLog.event(.storage, "\(Self.webBookLostLogTag): \(row.title): its package is gone, so its web address brings it again") // l10n: no (debug log text)
        return .atItsAddress
    }

    /// Whether nothing but its web address brings the files of `book` back: TextMouth reloads it by itself, so they are in
    /// no backup, or this device syncs with no folder (FU111). The folder it joined is asked for as well, not only whether
    /// sync runs, since a book may open at launch before sync does.
    static func isBroughtByItsAddress(_ book: Book) -> Bool {
        book.staysOffSyncBackup
            || (book.offersWebReload && !SyncActivity.isOn && SyncPreferences.storeID.read(from: TextMouthRuntime.current.preferences) == nil)
    }

    /// The tag that begins the log line of a web book whose package was gone.
    nonisolated static let webBookLostLogTag = "WEB_BOOK_LOST"
}

extension Book {
    /// Forgets what a reading of the book's files recorded, for files that are gone: the versions, the fingerprints, and
    /// the edit. How long the book was stays.
    mutating func forgetReading() {
        contentAnalysisFields = ContentAnalysisFields(
            totalWordCount: totalWordCount, totalCharacterCount: totalCharacterCount, audioDuration: audioDuration,
            contentIndexVersion: nil, cacheFormatVersion: nil
        )
    }

    /// Whether this device never held the book, whose row the sync made from its web address alone (FR69): the kind of
    /// file the row names is a stand-in then, and it tells no length. A book whose package is gone was here (B196): it has
    /// the length that its import measured, or at least the time its address last gave it (FU111), and its kind is known.
    var wasNeverFetchedHere: Bool {
        awaitsFirstWebLoad && totalWordCount == nil && audioDuration == nil && webSource?.lastChecked == nil
    }
}
