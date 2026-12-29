import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// The words of Edit Text in Default Editor and Edit Text With… (FR05):
/// the commands, the explanation given the first time, the app chooser,
/// and what VoiceOver hears as an edit is taken or refused, each built
/// once for the screen and VoiceOver alike.
enum BookTextEditWording {
    // MARK: Commands

    /// The command that opens a book's text in the default app for Markdown.
    static var editTitle: String {
        // Translators: Menu item. Opens book text in default Markdown app.
        InterfaceText.line("bookTextEdit.editTitle", "Edit Text in Default Editor")
    }
    /// The command that opens it in an app the user chooses.
    static var editWithTitle: String {
        // Translators: Menu item. Opens app chooser for book text. Ellipsis shows a chooser follows.
        InterfaceText.line("bookTextEdit.editWithTitle", "Edit Text With…")
    }

    // MARK: The First Time

    /// The title of the explanation given the first time Edit Text is used.
    static func explanationTitle(bookTitle: String) -> String {
        // Translators: First-time Edit Text alert title. %@: book title.
        InterfaceText.line("bookTextEdit.explanationTitle", "Edit the Text of \(bookTitle)?")
    }

    /// What the Mac's explanation says will happen: five whole sentences,
    /// joined the way the language joins sentences.
    static var explanation: String {
        // Translators: Edit Text explanation, sentence 1. Markdown: text format.
        explanation(opening: InterfaceText.line("bookTextEdit.explanation.markdown", "TextMouth opens the book's text in your text editor, as a Markdown file."))
    }

    /// What the iPhone's editor says above the text the first time Edit
    /// Text… is used there (FR84): the Mac's explanation, but for its first
    /// sentence, since the text opens inside TextMouth.
    static var explanationInApp: String {
        // Translators: Edit Text explanation, sentence 1, iPhone editor. Markdown: text format.
        explanation(opening: InterfaceText.line("bookTextEdit.explanation.inApp", "This is the book's text, as Markdown."))
    }

    /// An explanation that begins with `opening`, the sentence that says
    /// where the text opens, and goes on with what both apps say.
    private static func explanation(opening: String) -> String {
        SentenceWording.joined([
            opening,
            // Translators: Edit Text explanation, sentence 2. "<!-- chapter:": literal marker, keep as is.
            InterfaceText.line("bookTextEdit.explanation.beginning", "Each line beginning with <!-- chapter: starts a chapter; keep those lines."),
            // Translators: Edit Text explanation, sentence 3. "<!-- page: … -->": literal marker, keep as is.
            InterfaceText.line("bookTextEdit.explanation.begins", "Each <!-- page: … --> marks where a page begins."),
            // Translators: Edit Text explanation, sentence 4.
            InterfaceText.line("bookTextEdit.explanation.updates", "When you save, the book updates and keeps your place as near as it can."),
            // Translators: Last sentence of Edit Manifest and Edit Text first-time explanations.
            InterfaceText.line("common.thisExplanationAppearsOnlyOnce", "This explanation appears only once."),
        ])
    }

    /// The explanation's buttons: going on, which Return presses, and
    /// Cancel, which Escape presses.
    static var continueTitle: String {
        // Translators: Confirm button in Edit Text explanation alert and another-Mac warning.
        InterfaceText.line("common.continue", "Continue")
    }

    // MARK: Choosing the App

    /// The app chooser's title, message, and button.
    static var appPanelTitle: String {
        // Translators: Title of app chooser panel for Edit Text.
        InterfaceText.line("bookTextEdit.appPanelTitle", "Edit Text With")
    }
    static func appPanelMessage(bookTitle: String) -> String {
        // Translators: Message in app chooser panel for Edit Text. %@: book title.
        InterfaceText.line("bookTextEdit.appPanelMessage", "Choose the app to edit the text of \(bookTitle) with.")
    }
    static var appPanelPrompt: String {
        // Translators: Confirm button of app chooser panel for Edit Text.
        InterfaceText.line("bookTextEdit.appPanelPrompt", "Edit With")
    }

    // MARK: What VoiceOver Hears

    /// An edit was taken as the book's text.
    static var updated: String {
        // Translators: Announced after edited text is accepted. No trailing period.
        InterfaceText.line("bookTextEdit.updated", "Text updated")
    }

    /// The first edit taken in a session of a feed episode's transcript:
    /// "Text updated. This episode's transcript, with your changes, stays
    /// with the episode in its feed, …" (`TranscriptionWording`).
    static var updatedInFeed: String {
        SentenceWording.joined([
            // Translators: Announced after feed episode transcript edit is accepted; followed by another sentence.
            InterfaceText.line("bookTextEdit.updatedInFeed", "Text updated."),
            TranscriptionWording.feedEpisodeTranscriptNote,
        ])
    }

    /// A session ended because its book left the library: it was removed, or
    /// it is a feed episode whose download was deleted. The user's later
    /// saves are not taken, so they are told.
    static func stoppedBookGone(bookTitle: String) -> String {
        // Translators: Announced when Edit Text stops, book removed. %@: book title. Edit Text: menu item.
        InterfaceText.line("bookTextEdit.stoppedBookGone", "Text not updated: \(bookTitle) was removed, or its download deleted, so Edit Text has stopped for it.")
    }

    /// A session ended because Replace Existing put a new copy in its book's
    /// place (ST04): the book keeps its ID, but the text being edited went
    /// with the old copy, so the user's later saves would never be taken.
    /// Said as the session ends, with what to do to edit the new text.
    static func stoppedBookReplaced(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Edit Text stopped announcement (book replaced), sentence 1. %@: book title. Edit Text: menu item.
            InterfaceText.line("bookTextEdit.stoppedBookReplaced.since", "Edit Text has stopped for \(bookTitle), since a new copy replaced it."),
            // Translators: Edit Text stopped announcement, sentence 2. Edit Text: menu item.
            InterfaceText.line("bookTextEdit.stoppedBookReplaced.choose", "Choose Edit Text again to edit the new copy's text."),
        ])
    }

    /// A session ended because the listener had its book's file read again
    /// in another encoding from Book Settings (encodingchoice): the new
    /// reading replaced the text being edited, which was kept beside it.
    /// Said once the re-read is done, as the last part of what VoiceOver
    /// hears of it (`TextEncodingWording.readAgainAnnouncement`), with what
    /// to do to edit the new text.
    static func stoppedBookReadAgain(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Edit Text stopped announcement (file re-read in new encoding), sentence 1. %@: book title. Edit Text: menu item.
            InterfaceText.line("bookTextEdit.stoppedBookReadAgain.since", "Edit Text has stopped for \(bookTitle), since its file was read again."),
            // Translators: Edit Text stopped announcement, sentence 2. Edit Text: menu item.
            InterfaceText.line("bookTextEdit.stoppedBookReadAgain.choose", "Choose Edit Text again to edit the new text."),
        ])
    }

    /// Why an edit was not taken, as VoiceOver hears it once a check found
    /// it, then where the edited text was kept (`kept(_:)`), as in "Text not
    /// updated: the edited text of Harbour Pilots isn't UTF-8 text. Save it
    /// as UTF-8; the book keeps its old text until then.
    /// A copy of the text was saved in Book Settings under Kept Copies."
    static func notTaken(_ refusal: BookTextEditRefusal, bookTitle: String, keptCopy: URL?) -> String {
        SentenceWording.joined([refused(refusal, bookTitle: bookTitle), kept(keptCopy)])
    }

    /// Why an edit was not taken: the book keeps the text it had, unless its
    /// own file changed too, which its text is read from again.
    static func refused(_ refusal: BookTextEditRefusal, bookTitle: String) -> String {
        switch refusal {
        case .notText:
            // Translators: Announced when edited text refused. %@: book title. UTF-8: text encoding.
            return InterfaceText.line("bookTextEdit.refused.notText", "Text not updated: the edited text of \(bookTitle) isn't UTF-8 text. Save it as UTF-8; the book keeps its old text until then.")
        case .noChapters:
            // Translators: Announced when edited text refused. %@: book title.
            return InterfaceText.line("bookTextEdit.refused.noChapters", "Text not updated: the edited text of \(bookTitle) has no chapter with any text. Undo the change and save again; the book keeps its old text until then.")
        case .nestedTooDeeply(let chapter, let limit):
            // The chapter is named by its number: its title is the book's text.
            let nests = MarkdownNestingWording.nestsTooDeeply(limit: limit)
            if let chapter {
                // Translators: Announced when edited text refused. %1$@: chapter number, no grouping. %2$@: book title. %3$@: clause like "nests more than 20 levels deep".
                return InterfaceText.line("bookTextEdit.refused.nestedTooDeeply.chapter", "Text not updated: chapter \(String(chapter)) of the edited text of \(bookTitle) \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change; the book keeps its old text until then.")
            }
            // Translators: Announced when edited text refused. %1$@: book title. %2$@: clause like "nests more than 20 levels deep".
            return InterfaceText.line("bookTextEdit.refused.nestedTooDeeply.updated", "Text not updated: the edited text of \(bookTitle) \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change; the book keeps its old text until then.")
        case .sourceChanged:
            // Translators: Announced when edited text not taken. %@: book title.
            return InterfaceText.line("bookTextEdit.refused.sourceChanged", "Text not updated: the original file of \(bookTitle) changed too. The book's text is read from it again the next time the book opens.")
        case .transcriptChanged:
            // Translators: Announced when edited text not taken. %@: book title.
            return InterfaceText.line("bookTextEdit.refused.transcriptChanged", "Text not updated: the transcript of \(bookTitle) changed too. The book's text is written from it again the next time the book opens.")
        case .chaptersChanged(let found, let expected):
            // Translators: Announced when edited transcript refused. %1$@: book title. %2$@ and %3$@: chapter counts, such as "3 chapters". "<!-- chapter:": literal, keep as is.
            return InterfaceText.line("bookTextEdit.refused.chaptersChanged", "Text not updated: the edited transcript of \(bookTitle) has \(chapters(found)), but the audiobook has \(chapters(expected)). Keep every line beginning with <!-- chapter: and save again; the book keeps its old text until then.")
        case .headingChanged:
            // Translators: Announced when edited transcript refused. %@: book title.
            return InterfaceText.line("bookTextEdit.refused.headingChanged", "Text not updated: the edited transcript of \(bookTitle) changes a chapter's heading, which comes from its audio. Put it back and save again; the book keeps its old text until then.")
        case .wordsWithoutSentences:
            // Translators: Announced when edited transcript refused. %@: book title.
            return InterfaceText.line("bookTextEdit.refused.wordsWithoutSentences", "Text not updated: the edited transcript of \(bookTitle) adds words to a chapter with no speech, where they can't be kept. Remove them and save again; the book keeps its old text until then.")
        case .failed(let reason):
            // Translators: Announced when edited text refused. %@: reason from system or app.
            return InterfaceText.line("bookTextEdit.refused.failed", "Text not updated: \(reason)")
        }
    }

    /// `count` chapters, in words: "1 chapter", "3 chapters". Also the total
    /// of the chapters an import counts (`ImportProgressWording.chapters`).
    static func chapters(_ count: Int) -> String {
        // Translators: Chapter count in edited-transcript sentence, such as "3 chapters". %lld: number.
        InterfaceText.line("bookTextEdit.chapters", "\(number: count) chapters")
    }

    /// Where the edited text was kept, beside content.md
    /// (`KeptCopyWording.kept`). Without a copy, nothing replaces content.md,
    /// which holds the edit, and that is said instead.
    static func kept(_ copy: URL?) -> String {
        guard copy == nil else { return KeptCopyWording.kept }
        // Translators: Error when edited text backup fails. content.md: file name, keep as is.
        return InterfaceText.line("bookTextEdit.kept.content", "No copy of your edited text could be kept, so TextMouth leaves content.md as it is.")
    }

    /// What a reader shows in place of a book it does not open while the
    /// book's edited text cannot be taken (`BookTextEditPending`), as in
    /// "Harbour Pilots can't open while its edited text can't be used: it
    /// isn't UTF-8 text. Save it as UTF-8, and the book
    /// opens. A copy of the text was saved in Book Settings under Kept
    /// Copies." The reader opens the book once an edit is taken.
    static func held(_ refusal: BookTextEditRefusal, bookTitle: String, keptCopy: URL?) -> String {
        SentenceWording.joined([
            // Translators: Reader error when edited text is unusable. %1$@: book title. %2$@: reason, starts lowercase, ends with period.
            InterfaceText.line("bookTextEdit.held", "\(bookTitle) can't open while its edited text can't be used: \(heldReason(refusal))"),
            kept(keptCopy),
        ])
    }

    /// Why an edit cannot be used while it stands, and what the user can do
    /// about it, as the end of a sentence about the book: "it isn't UTF-8
    /// text. Save it as UTF-8, and the book opens." For an
    /// audiobook (`forAudiobook`), whose book does open, with its audio and
    /// without its text, what follows saving is that the text shows.
    static func heldReason(_ refusal: BookTextEditRefusal, forAudiobook: Bool = false) -> String {
        switch refusal {
        case .notText:
            return forAudiobook
                // Translators: Reason after colon, audiobook, starts lowercase. UTF-8: text encoding.
                ? InterfaceText.line("bookTextEdit.heldReason.notText.shows", "it isn't UTF-8 text. Save it as UTF-8, and the text shows.")
                // Translators: Reason after colon, text book, starts lowercase. UTF-8: text encoding.
                : InterfaceText.line("bookTextEdit.heldReason.notText.opens", "it isn't UTF-8 text. Save it as UTF-8, and the book opens.")
        case .noChapters:
            return forAudiobook
                // Translators: Reason after colon, audiobook, starts lowercase.
                ? InterfaceText.line("bookTextEdit.heldReason.noChapters.shows", "it has no chapter with any text. Undo the change and save again, and the text shows.")
                // Translators: Reason after colon, text book, starts lowercase.
                : InterfaceText.line("bookTextEdit.heldReason.noChapters.opens", "it has no chapter with any text. Undo the change and save again, and the book opens.")
        case .nestedTooDeeply(let chapter, let limit):
            let nests = MarkdownNestingWording.nestsTooDeeply(limit: limit)
            if let chapter {
                return forAudiobook
                    // Translators: Reason after colon, audiobook, starts lowercase. %1$@: chapter number, no grouping. %2$@: clause like "nests more than 20 levels deep".
                    ? InterfaceText.line("bookTextEdit.nestedTooDeeply.chapterShows", "its chapter \(String(chapter)) \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change, and the text shows.")
                    // Translators: Reason after colon, text book, starts lowercase. %1$@: chapter number, no grouping. %2$@: clause like "nests more than 20 levels deep".
                    : InterfaceText.line("bookTextEdit.heldReason.nestedTooDeeply.chapter", "its chapter \(String(chapter)) \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change, and the book opens.")
            }
            return forAudiobook
                // Translators: Reason after colon, audiobook, starts lowercase. %@: clause like "nests more than 20 levels deep".
                ? InterfaceText.line("bookTextEdit.heldReason.nestedTooDeeply.shows", "it \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change, and the text shows.")
                // Translators: Reason after colon, text book, starts lowercase. %@: clause like "nests more than 20 levels deep".
                : InterfaceText.line("bookTextEdit.heldReason.nestedTooDeeply.opens", "it \(nests), which TextMouth can't read safely. Flatten it and save again, or undo the change, and the book opens.")
        case .sourceChanged:
            // Translators: Reason after colon, starts lowercase.
            return InterfaceText.line("bookTextEdit.heldReason.sourceChanged", "the book's own file changed too. Open the book again to read its text from that file.")
        case .transcriptChanged:
            // Translators: Reason after colon, starts lowercase.
            return InterfaceText.line("bookTextEdit.heldReason.transcriptChanged", "the book's transcript changed too. Open the book again to read its text from that transcript.")
        case .chaptersChanged(let found, let expected):
            // Translators: Reason after colon, starts lowercase. %1$@ and %2$@: chapter counts, such as "3 chapters". "<!-- chapter:": literal, keep as is.
            return InterfaceText.line("bookTextEdit.heldReason.chaptersChanged", "it has \(chapters(found)), where the audiobook has \(chapters(expected)). Keep every line beginning with <!-- chapter: and save again, and the text shows.")
        case .headingChanged:
            // Translators: Reason after colon, edited transcript, starts lowercase.
            return InterfaceText.line("bookTextEdit.heldReason.headingChanged", "it changes a chapter's heading, which comes from the audio. Put it back and save again, and the text shows.")
        case .wordsWithoutSentences:
            // Translators: Reason after colon, edited transcript, starts lowercase.
            return InterfaceText.line("bookTextEdit.heldReason.wordsWithoutSentences", "it adds words to a chapter with no speech, where they can't be kept. Remove them and save again, and the text shows.")
        case .failed(let reason):
            return reason
        }
    }

    /// A rebuild read the book's text from its own file again, over other
    /// text in content.md, which was kept first: "The text of Harbour Pilots
    /// was read again from its own file. A copy of the text was saved in Book
    /// Settings under Kept Copies." That text is most often what the user
    /// saved, but may be an earlier reading of the file, so it is not called
    /// theirs.
    static func replaced(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Message after re-reading book's text, sentence 1. %@: book title.
            InterfaceText.line("bookTextEdit.replaced.again", "The text of \(bookTitle) was read again from its own file."),
            KeptCopyWording.kept,
        ])
    }

    /// Why adding a book back to the library stopped when the text its
    /// package held differed from the text of the book's file, which the
    /// import replaces, and no copy of it could be kept: "Harbour Pilots was
    /// not added back: no copy of the text its package held could be kept
    /// first, so TextMouth left the text as it was."
    static func addBackNoCopyKept(bookTitle: String) -> String {
        // Translators: Message when re-adding book failed to back up text. %@: book title.
        InterfaceText.line("bookTextEdit.addBackNoCopyKept", "\(bookTitle) was not added back: no copy of the text its package held could be kept first, so TextMouth left the text as it was.")
    }

    /// What a rebuild says when it left a book's text alone because the
    /// user changed it with Edit Text and the rebuild was automatic (B12):
    /// "TextMouth kept the text you changed in Harbour Pilots. Choose Redo
    /// Text Extraction to read the book's file again."
    static func keptOnReRead(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Message when rebuild keeps edited text, sentence 1. %@: book title.
            InterfaceText.line("bookTextEdit.keptOnReRead.changed", "TextMouth kept the text you changed in \(bookTitle)."),
            redoExtraction,
        ])
    }

    /// How to try again when an automatic reading left the text as it was.
    static var redoExtraction: String {
        // Translators: Rebuild-kept-text message, sentence 2. Redo Text Extraction: menu item.
        InterfaceText.line("bookTextEdit.keptOnReRead.extraction", "Choose Redo Text Extraction to read the book's file again.")
    }

    /// Why an edit could not be committed while the book's record could
    /// not take it.
    static var recordUnavailable: String {
        // Translators: Reason after colon when edit cannot be saved now, starts lowercase.
        InterfaceText.line("bookTextEdit.recordUnavailable", "the book's record can't be changed now. TextMouth tries again when you next save or return.")
    }

    /// Why a rebuild left a content.md that is only in the cloud alone.
    static var onlyInCloud: String {
        // Translators: Reason after colon when rebuild keeps edited text. content.md: file name, keep as is.
        InterfaceText.line("bookTextEdit.onlyInCloud", "content.md is only in the cloud, so TextMouth leaves it as it is.")
    }

    /// Why a rebuild left content.md alone when no copy of the text it would
    /// replace could be kept.
    static var noCopyKept: String {
        // Translators: Reason after colon, starts lowercase. content.md: file name, keep as is.
        InterfaceText.line("bookTextEdit.noCopyKept", "no copy of the edited text could be kept, so TextMouth leaves content.md as it is.")
    }

    /// Why a rebuild left alone a save no check had read yet; the check that
    /// reads it follows.
    static var notReadYet: String {
        // Translators: Reason after colon when rebuild keeps edited text.
        InterfaceText.line("bookTextEdit.notReadYet", "TextMouth hasn't read the latest save yet.")
    }

    /// Why Edit Text could not begin for the book `bookTitle`.
    static func cannotBegin(_ failure: BookTextEditStartFailure, bookTitle: String) -> String {
        switch failure {
        case .inCloud:
            return LibraryCloudWording.notDownloaded(titles: [bookTitle])
        case .missing:
            return SentenceWording.joined([
                // Translators: Missing text file message, sentence 1. %@: book title.
                InterfaceText.line("bookTextEdit.cannotBegin.missing.ready", "The text of \(bookTitle) isn't ready to edit yet."),
                // Translators: Missing text file message, sentence 2.
                InterfaceText.line("bookTextEdit.cannotBegin.missing.again", "Open the book once, then try again."),
            ])
        case .unreadable:
            // Translators: Error when Edit Text cannot read book's text. %@: book title.
            return InterfaceText.line("bookTextEdit.cannotBegin.unreadable", "The text of \(bookTitle) can't be read, so it can't be edited.")
        }
    }

    /// An audiobook without a transcript has no text to edit (FR05).
    static func noText(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Edit Text error for audiobook without transcript, sentence 1. %@: book title.
            InterfaceText.line("bookTextEdit.noText.audiobook", "\(bookTitle) is an audiobook without a transcript, so it has no text to edit."),
            // Translators: Sentence 2 of no-transcript Edit Text error. Transcribe Audio: menu item.
            InterfaceText.line("bookTextEdit.noText.transcribe", "Transcribe it first, with Transcribe Audio."),
        ])
    }

    /// Why a transcript no longer fits its audiobook, as the end of a
    /// sentence (FR05).
    static var transcriptStaleReason: String {
        // Translators: Reason after colon, starts lowercase.
        InterfaceText.line("bookTextEdit.transcriptStaleReason", "the audiobook's audio changed since it was transcribed, so its transcript no longer fits it.")
    }

    /// Why a transcribed audiobook's edit was not taken while its audio is
    /// not the audio transcribed any more (FR05).
    static var transcriptStale: String {
        SentenceWording.joined([
            transcriptStaleReason,
            // Translators: Advice after stale-transcript reason.
            InterfaceText.line("bookTextEdit.transcriptStale", "Transcribe it again, then edit the new transcript."),
        ])
    }

    /// Why a transcribed audiobook's edit was not taken while its
    /// transcript cannot be read (FR05).
    static var transcriptUnavailable: String {
        // Translators: Reason after colon, starts lowercase.
        InterfaceText.line("bookTextEdit.transcriptUnavailable", "the audiobook's transcript can't be read now, so the edit can't be taken into it.")
    }

    /// Why a transcribed audiobook's edit could not be laid over its audio
    /// (FR05).
    static var transcriptUnindexable: String {
        // Translators: Reason after colon, starts lowercase.
        InterfaceText.line("bookTextEdit.transcriptUnindexable", "the edited transcript can't be laid over the audiobook's audio.")
    }

    /// The editor could not be opened, with why.
    static func openFailed(bookTitle: String, reason: String) -> String {
        // Translators: Error opening editor for book text. %1$@: book title. %2$@: system reason.
        InterfaceText.line("bookTextEdit.openFailed", "Couldn't open the text of \(bookTitle): \(reason)")
    }
}
