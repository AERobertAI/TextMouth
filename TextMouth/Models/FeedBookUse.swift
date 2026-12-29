import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Books Held by Work

/// Which books some kind of work holds now, counted for each book, so that
/// two of the kind on one book both end before it is free (REV11 F1).
struct BookHolds {
    /// How many holds each book has; a book with none has no entry.
    private var counts: [UUID: Int] = [:]

    /// The books held now.
    var bookIDs: Set<UUID> { Set(counts.keys) }

    /// Holds each of `ids` once more, until `release(_:)`.
    mutating func hold(_ ids: [UUID]) {
        for id in Set(ids) { counts[id, default: 0] += 1 }
    }

    /// Ends one `hold(_:)` of each of `ids`; a book not held stays so.
    mutating func release(_ ids: [UUID]) {
        for id in Set(ids) {
            guard let count = counts[id] else { continue }
            counts[id] = count > 1 ? count - 1 : nil
        }
    }
}

// MARK: - A Feed Download in Use

/// How a feed item's download is in use now (REV11 F1; the feed follow-ups
/// after FR14, item 1): open in a reader, being transcribed, or being
/// exported. The engine's own rules leave a download in use for their next
/// pass; the listener's own deletions (Delete Download, the library's
/// Remove, Delete Episode…, and Delete Feed…) refuse it, saying why, since
/// the work under way reads the file and would lose what it makes with it:
/// a transcript is saved into the package only once all its audio has been
/// heard, which can take many minutes. A download that is only open has no
/// such work: its reader closes, the place saved, and the deletion goes on
/// (B184, B273, `LibraryViewModel.readyFeedBooksForDeletion`).
///
/// The listener's deletions refuse rather than wait, as the rules do: each
/// is asked for now, by someone who hears what it did, and a deletion that
/// went on minutes later, unannounced, could take a download the listener
/// had since decided to keep. A refusal says what to do instead.
///
/// A download whose text is being edited with Edit Text is not one of these
/// uses: the rules also leave it for their next pass
/// (`LibraryViewModel.feedBooksInUse`), but the listener's deletions go
/// ahead, since an editing session ends only when TextMouth quits and a
/// refusal would stand until then. Its transcript stays in the package when
/// the download goes, and a save made after it went is kept when the episode
/// is downloaded again.
enum FeedBookUse: Equatable, Sendable {
    /// The download is open in a reader, which covers one playing.
    case openInReader
    /// The download is being transcribed (`TranscribedBooks.transcribingBookID`),
    /// from the start of the transcription until its transcript is saved.
    case transcribing
    /// An export is reading the download (`BookExportModel.booksBeingExported`).
    case exporting

    /// What the download is doing, as a sentence goes on after its subject:
    /// "is being transcribed, and deleting its download now would lose the
    /// transcript".
    var clause: String {
        clause(doing: Self.deletingItsDownload)
    }

    /// The same clause in English, for the debug log, which stays English
    /// whatever the interface language is: "is being transcribed".
    var logName: String {
        switch self {
        case .openInReader: return "is open in a reader" // l10n: no (debug log text)
        case .transcribing: return "is being transcribed" // l10n: no (debug log text)
        case .exporting: return "is being exported" // l10n: no (debug log text)
        }
    }

    /// What the book is doing, as a sentence goes on after its subject, with
    /// what doing `action` now would cost where it would cost something:
    /// "is being transcribed, and replacing it now would lose the
    /// transcript". Replace Existing (ST04) waits for the same uses a
    /// download's deletion refuses, and names its own action.
    func clause(doing action: String) -> String {
        switch self {
        case .openInReader:
            // Translators: Refusal clause after book title; request to close follows.
            return InterfaceText.line("feedBookUse.clause.openInReader", "is open in a reader")
        case .transcribing:
            // Translators: Refusal clause after book title. %@: attempted action ("deleting its download", "replacing it").
            return InterfaceText.line("feedBookUse.clause.transcribing", "is being transcribed, and \(action) now would lose the transcript")
        case .exporting:
            // Translators: Refusal clause after book title. %@: attempted action ("deleting its download", "replacing it").
            return InterfaceText.line("feedBookUse.clause.exporting", "is being exported, and \(action) now would stop the export")
        }
    }

    /// The action a deletion of a download names in its clause.
    static var deletingItsDownload: String {
        // Translators: In "…and <phrase> now would…" (delete refusal); phrase starting a clause after "and".
        InterfaceText.line("feedBookUse.deletingItsDownload", "deleting its download")
    }

    /// The action Replace Existing (ST04) names in the clause, and so does
    /// Reload from Web, which replaces the book's copy too.
    static var replacingIt: String {
        // Translators: In "…and <phrase> now would…" (replace refusal; "it" is the book); phrase after "and".
        InterfaceText.line("feedBookUse.replacingIt", "replacing it")
    }

    /// What the listener can do before trying again: "Close it", or "Wait
    /// until the transcription ends, or cancel it".
    var remedy: String {
        switch self {
        case .openInReader:
            // Translators: First part of refusal remedy, before ", then try again". No full stop.
            return InterfaceText.line("feedBookUse.remedy.openInReader", "Close it")
        case .transcribing:
            // Translators: First part of refusal remedy, before ", then try again". No full stop.
            return InterfaceText.line("feedBookUse.remedy.transcribing", "Wait until the transcription ends, or cancel it")
        case .exporting:
            // Translators: First part of "…, then try again." refusal remedy. No full stop.
            return InterfaceText.line("feedBookUse.remedy.exporting", "Wait until the export ends")
        }
    }

    /// The refusal of a deletion of the download `subject` names, which ends
    /// with `retry`, what to do once the remedy is done: "“Ep. 368” is being
    /// transcribed, and deleting its download now would lose the transcript.
    /// Wait until the transcription ends, or cancel it, then try again."
    func refusal(of subject: String, retry: String = FeedBookUse.tryAgain) -> String {
        refusal(of: subject, doing: Self.deletingItsDownload, retry: retry)
    }

    /// The refusal of `action`, done to the book `subject` names, which ends
    /// with `retry`: "“Moby-Dick” is being transcribed, and replacing it now
    /// would lose the transcript. Wait until the transcription ends, or
    /// cancel it, then choose Replace Existing again."
    func refusal(of subject: String, doing action: String, retry: String) -> String {
        SentenceWording.joined([
            // Translators: Delete/replace refusal. First %@: quoted title or "It"; second: clause ("is open in a reader").
            InterfaceText.line("feedBookUse.refusal.period", "\(subject) \(clause(doing: action))."),
            // Translators: Refusal remedy sentence. First %@: action ("Close it"); second: next step ("try again", "choose Delete Feed… again").
            InterfaceText.line("feedBookUse.refusal.then", "\(remedy), then \(retry)."),
        ])
    }

    /// The end of a refusal whose command is not named again.
    static var tryAgain: String {
        // Translators: Follows "then" in refusal ("Close it, then try again."). Lowercase, no full stop.
        InterfaceText.line("feedBookUse.tryAgain", "try again")
    }

    /// The end of a refusal that names its command again, by the name on its
    /// button or in its menu: "choose Replace Existing again".
    static func chooseAgain(_ command: String) -> String {
        // Translators: Follows "then" after refusal ("Close it, then choose Delete Feed… again."). Lowercase, no full stop. %@: command name.
        InterfaceText.line("feed.deleteFeedRefused.downloadInUse", "choose \(command) again")
    }
}

/// The listener's own deletion of a feed item's download refused while the
/// download is in use (`FeedBookUse`): nothing was deleted. Its description
/// names the download as "It", as the library's list of the books a removal
/// left names each by its title first ("Ep. 368: It is open in a reader.
/// Close it, then try again."); an alert of its own names the title
/// (`sentence`).
struct FeedDownloadInUseError: LocalizedError, Equatable, Sendable {
    /// The download's title.
    let title: String
    /// How it is in use.
    let use: FeedBookUse

    /// The refusal as a sentence of its own, naming the download: "“Ep. 368”
    /// is open in a reader. Close it, then try again."
    var sentence: String {
        use.refusal(of: RemovalText.quoted(title))
    }

    var errorDescription: String? {
        // Translators: Subject starting refusal after book title ("Title: It is open in a reader."). Capitalized.
        use.refusal(of: InterfaceText.line("feedDownloadInUseError.errorDescription", "It"))
    }
}
