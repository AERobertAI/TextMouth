import Foundation
import TextMouthBase

// PhoneReadingListOptions.swift: the Reading List's options on the iPhone
// (FR88) and its Keep switch in Settings' Sync section (FU08), in plain types
// the Mac's test host can run. The choices are the Mac's own, kept with the
// list (`ReadingList.continuation`, `skipsFinished`, `removesFinished`) and
// with the device (`KeptBooks.keepsReadingListBooks`), and saved by the
// library's own setters; what is the phone's alone is here: where the options
// are offered, and the sentences that name a window or this Mac.

// MARK: - The iPhone's Forms of the Reading List's Lines

/// The lines of the Reading List's options that differ on the iPhone from
/// the Mac's: a sentence that names a window, or this Mac. Each chooses by
/// the platform flag, as `SyncWording`'s do, so both are pinned on the Mac.
extension ReadingListWording {
    /// The hint of Remove books when finished: the Mac's names the book's
    /// window, which an iPhone has not, so the iPhone's names its reader.
    static func removeFinishedHint(isPhone: Bool) -> String {
        guard isPhone else { return removeFinishedHint }
        // Translators: VoiceOver hint of the iPhone Reading List's Remove books when finished switch. The reader is the screen that reads a book.
        return InterfaceText.line("phoneReadingList.removeFinishedHint", "Takes each finished book off the list when its reader moves on or closes. Books finished before you turn it on stay.")
    }

    /// The label of the choice to keep the list's books downloaded: the
    /// Mac's stands above the list and says "these books"; the iPhone's
    /// stands in Settings' Sync section, so it names the list and the
    /// iPhone.
    static func keepBooksLabel(isPhone: Bool) -> String {
        guard isPhone else { return keepBooksLabel }
        // Translators: Switch of the iPhone's Sync settings, shown while sync is on: keep the reading list's books downloaded on this iPhone.
        return InterfaceText.line("phoneReadingList.keepBooksLabel", "Keep the reading list's books on this iPhone")
    }

    /// The hint of that choice, in the iPhone's words: a choice of this
    /// device's alone, which removes nothing when it is turned off.
    static func keepBooksHint(isPhone: Bool) -> String {
        guard isPhone else { return keepBooksHint }
        // Translators: VoiceOver hint of the iPhone's switch that keeps the reading list's books downloaded: a choice of this iPhone's alone.
        return InterfaceText.line("phoneReadingList.keepBooksHint", "Keeps the reading list's books downloaded on this iPhone; each device chooses for itself. Turning it off removes no download.")
    }
}

// MARK: - The Options at the Reading List

/// The Reading List's options on the iPhone (FR88): one row of the Reading
/// List's screen, "Reading List Options", directly under Library view, which
/// opens a sheet holding the Mac's three choices in the Mac's words: When a
/// book ends, Skip finished books, and Remove books when finished.
///
/// One row and a sheet, not three controls above the list as on the Mac:
/// every book of the list is then one flick further from Library view, not
/// three, and the list's first book keeps its place whatever the choices
/// say.
enum PhoneReadingListOptions {
    /// Whether a Library screen showing `location` offers the options: at
    /// the Reading List alone, as the Mac shows its options bar there.
    static func areOffered(at location: LibraryLocation) -> Bool {
        location.keepsItsOwnOrder
    }

    /// The row's label, and the sheet's title.
    static var title: String {
        // Translators: Label of the iPhone Reading List's row that opens its options, and the title of the sheet it opens. Title case.
        InterfaceText.line("phoneReadingList.optionsTitle", "Reading List Options")
    }

    /// What the row does, as its VoiceOver hint.
    static var hint: String {
        // Translators: VoiceOver hint of the iPhone Reading List's Reading List Options row.
        InterfaceText.line("phoneReadingList.optionsHint", "Chooses what a book opened from the list does when it ends, and whether finished books are skipped or removed.")
    }

    /// The row's value: what a book opened from the list does when it ends,
    /// the choice that decides most, "Play the book below", so VoiceOver
    /// reads it without the sheet being opened.
    static func value(for list: ReadingList) -> String {
        list.continuation.title
    }
}

// MARK: - The Keep Switch in the Sync Section

/// The Reading List's Keep switch in the iPhone's Sync section (FU08): the
/// Mac's choice to keep the list's books downloaded
/// (`KeptBooks.keepsReadingListBooks`), which the Mac shows above the
/// Reading List while its books can be only in the cloud. On the iPhone that
/// is while sync is on, and the switch stands with the device's other
/// choices of which books it keeps.
@MainActor
enum PhoneKeepReadingListBooks {
    /// Whether the Sync section shows the switch: only while sync is on, as
    /// nothing of sync is added before a folder is chosen (R1).
    static func isShown(syncIsOn: Bool) -> Bool {
        syncIsOn
    }

    /// Whether this device keeps the list's books, as the switch reads it.
    static func isOn(in library: LibraryViewModel) -> Bool {
        library.cloudCommands.kept.keepsReadingListBooks
    }

    /// Keeps the list's books on this device, or stops, by the Mac's own
    /// setter (`LibraryViewModel.setKeepsReadingListBooks(_:)`), and saves
    /// the choice on this device. While it is on, the list's books that are
    /// only in the sync folder download after each sync, where the network
    /// allows (`LibraryViewModel.syncDidApply(keptBookIDs:mayDownload:)`), so
    /// turning it on acts at the next sync, as on a Mac that syncs. Turning
    /// it off removes nothing: a book on the list is never taken off the
    /// device for being unopened (`isProtectedFromUnopenedRemoval(_:)`).
    static func set(_ keeps: Bool, in library: LibraryViewModel) {
        library.setKeepsReadingListBooks(keeps)
    }
}
