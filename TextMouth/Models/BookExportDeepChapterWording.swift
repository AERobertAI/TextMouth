import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// The words of the question an export asks when a chapter of a book nests
/// quotes, lists, or emphasis past the reader's limit (FR24), built once for
/// the screen and VoiceOver alike: the alert's title, its message, and each
/// button's title and hint.
///
/// The chapter is named by its number, never by its title, as every sentence
/// about such a chapter is (`BookExportWording.nestedTooDeeply(chapter:limit:)`);
/// the book is named by its title, which the person chose.
enum BookExportDeepChapterWording {
    // MARK: The Alert

    /// What the question is about: "Chapter 2 of Deep Notes", or "The text of
    /// Deep Notes" for a text with no chapter markers.
    static func subject(of question: ExportDeepChapterQuestion) -> String {
        guard let chapter = question.chapter else {
            // Translators: Deep-nesting alert subject (book without chapters). %@: book title.
            return InterfaceText.line("bookExportDeepChapter.subject.text", "The text of \(question.bookTitle)")
        }
        // The chapter's number names it, so it is written without grouping.
        // Translators: Deep-nesting alert subject. %1$@: chapter number (no digit grouping). %2$@: book title.
        return InterfaceText.line("bookExportDeepChapter.subject.ofBook", "Chapter \(String(chapter)) of \(question.bookTitle)")
    }

    /// The alert's title, which VoiceOver reads first: "Chapter 2 of Deep
    /// Notes nests too deeply".
    static func title(for question: ExportDeepChapterQuestion) -> String {
        // Translators: Deep-nesting export alert title. %@: subject ("Chapter 2 of Deep Notes").
        InterfaceText.line("bookExportDeepChapter.title", "\(subject(of: question)) nests too deeply")
    }

    /// The alert's message: what is wrong, what each button does, and that
    /// Cancel Export keeps the files already written. The sentence that
    /// names the nesting is `MarkdownNestingWording`'s, as in the refusal.
    static func message(for question: ExportDeepChapterQuestion) -> String {
        let nests = MarkdownNestingWording.nestsTooDeeply(limit: question.limit)
        var sentences = [
            // Translators: Deep-nesting alert, sentence 1. %1$@: subject ("Chapter 2 of Deep Notes"). %2$@: depth clause.
            InterfaceText.line("bookExportDeepChapter.message.structure", "\(subject(of: question)) \(nests), which TextMouth can't export with its structure."),
            question.chapter == nil
                // Translators: Deep-nesting alert, sentence 2 (whole book). %@: Export as Written button name.
                ? InterfaceText.line("bookExportDeepChapter.message.text", "\(exportAsWrittenTitle) writes the text as plain paragraphs of its lines, with its quote and list marks kept as characters, and exports everything else as usual.")
                // Translators: Deep-nesting alert, sentence 2 (chapter). %@: Export as Written button name.
                : InterfaceText.line("bookExportDeepChapter.message.paragraphs", "\(exportAsWrittenTitle) writes that chapter as plain paragraphs of its lines, with its quote and list marks kept as characters, and exports everything else as usual.")
        ]
        if question.offersEveryOne {
            sentences.append(
                // Translators: Deep-nesting alert, sentence 3. %@: "Export Every Such Chapter as Written".
                InterfaceText.line("bookExportDeepChapter.message.without", "\(exportEveryOneAsWrittenTitle) does the same for every such chapter of this export, without asking again.")
            )
        }
        // Translators: Deep-nesting alert, last sentence. %@: Cancel Export button name.
        sentences.append(InterfaceText.line("bookExportDeepChapter.message.already", "\(cancelTitle) stops the whole export. Files already written stay."))
        return SentenceWording.joined(sentences)
    }

    // MARK: The Buttons

    /// The default button, which Return presses: writes the chapter as it is
    /// written.
    static var exportAsWrittenTitle: String {
        // Translators: Deep-nesting export alert default button: flatten this chapter.
        InterfaceText.line("bookExportDeepChapter.exportAsWrittenTitle", "Export as Written")
    }

    /// The button that does the same for every such chapter of the export.
    static var exportEveryOneAsWrittenTitle: String {
        // Translators: Deep-nesting export alert button: flatten all deep chapters.
        InterfaceText.line("bookExportDeepChapter.exportAllAsWrittenTitle", "Export Every Such Chapter as Written")
    }

    /// The button Escape presses: stops the whole export.
    static var cancelTitle: String {
        // Translators: Deep-nesting export alert: button that stops the export.
        InterfaceText.line("bookExportDeepChapter.cancelTitle", "Cancel Export")
    }

    /// What Export as Written does, as its hint.
    static var exportAsWrittenHint: String {
        // Translators: Deep-nesting export alert: Export as Written button hint.
        InterfaceText.line("bookExportDeepChapter.exportAsWrittenHint", "Writes this chapter as plain paragraphs of its lines, and exports everything else as usual.")
    }

    /// What Export Every Such Chapter as Written does, as its hint.
    static var exportEveryOneAsWrittenHint: String {
        // Translators: Deep-nesting export alert: Export Every Such Chapter as Written hint.
        InterfaceText.line("bookExportDeepChapter.exportAllAsWrittenHint", "Writes this and every other too-deeply nested chapter of this export as plain paragraphs of lines, without asking again.")
    }

    /// What Cancel Export does, as its hint.
    static var cancelHint: String {
        // Translators: Deep-nesting export alert: Cancel Export button hint.
        InterfaceText.line("bookExportDeepChapter.cancelHint", "Stops the whole export. Files already written stay.")
    }
}
