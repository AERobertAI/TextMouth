import Foundation
import TextMouthBase

/// What of a temporary book is the listener's own work (FR131), which closing the book would lose: its bookmarks with
/// their notes, its details, its edited text, and the book's own settings. The reading place is not: listening and moving
/// about change nothing that anybody made.
///
/// Two values differ exactly when the listener changed something between them. What TextMouth settles by itself as a book
/// opens is left out: the places of bookmarks, which follow a text read anew, and the checksum, which a converted sound
/// file changes.
struct TemporaryBookWork: Equatable, Sendable {
    /// Each bookmark's note by the bookmark's ID: adding, removing and rewording one are changes, moving with the text is not.
    private let notes: [UUID: String]
    /// The details that Book Info edits, without the file's checksum.
    private let details: Book.EditableMetadata
    /// The record of a text that the listener edited.
    private let editedText: EditedText?
    /// The book's own settings of voice, speed, pitch, pauses, the end of the book and the skips, and the sections it
    /// skips, each as its stored text.
    private let settings: [String]
    /// How the book's file is read, where the listener chose it: its encoding, its braille table, its tables and margins.
    private let reading: [String]

    /// The listener's work in `book`.
    init(of book: Book) {
        notes = Dictionary(book.bookmarks.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        var metadata = book.editableMetadata
        metadata.md5Hash = ""
        details = metadata
        editedText = book.editedText
        let own: [Any?] = [
            book.localVoiceID, book.localWPM, book.localPitch, book.localHeadingPause, book.localEndOfBookBehavior,
            book.localSkipForwardUnit, book.localSkipBackwardUnit, book.skippedHeadingIDs,
        ]
        settings = own.map { String(describing: $0) }
        let read: [Any?] = [
            book.textEncoding, book.brailleTable, book.brailleFileCode, book.htmlReading, book.tableReading, book.marginReading,
        ]
        reading = read.map { String(describing: $0) }
    }
}

/// What the listener answered when asked about a temporary book that is about to go (FR131).
enum TemporaryBookCloseChoice: Equatable, Sendable {
    /// Make it a book of the library.
    case save
    /// Let it go, with what was done in it.
    case delete
    /// Keep the book open, or on the iPhone go back into it.
    case cancel
}

/// What happens when a temporary book is closed (FR131): the setting's three choices.
///
/// The raw values are what config.json stores (`temporaryBookClosing`), so they never change.
enum TemporaryBookClosing: String, Codable, CaseIterable, Sendable {
    /// The book is deleted without a question, whatever was done in it.
    case deleteSilently = "Delete Silently" // l10n: no (stored id: config.json keeps it)
    /// A question comes first when the listener changed something (`TemporaryBookWork`).
    case askWhenChanged = "Ask When Changed" // l10n: no (stored id: config.json keeps it)
    /// A question always comes first.
    case alwaysAsk = "Always Ask" // l10n: no (stored id: config.json keeps it)

    /// What a new installation starts with, as the user accepted on December 30, 2026.
    static let standard = SettingsPolicy.temporaryBookClosing.defaultValue

    /// Whether closing a book asks first, given whether the listener `changed` something in it.
    func asks(changed: Bool) -> Bool {
        switch self {
        case .deleteSilently: return false
        case .askWhenChanged: return changed
        case .alwaysAsk: return true
        }
    }
}
