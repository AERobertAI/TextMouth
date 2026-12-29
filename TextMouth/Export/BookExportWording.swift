import Foundation
import TextMouthBase

// MARK: - The Words Export's Writers Speak

/// The words of Export (FR05) that its writers, the walk of a book's text,
/// and the EPUB package write into a file or give as the reason a file was
/// not written: the export module's half of this enum. The rest of Export's
/// words, the dialog's and the service's, are this enum's too, declared in
/// the app (`Models/BookExportWording+App.swift`).
///
/// Every text is localized (FR34); the English is the key, and a count in a
/// sentence is the sentence's own plural string.
package enum BookExportWording {
    // MARK: The Convert To Picker's First Choice

    /// What the picker calls its first choice, the picker's default: the
    /// book's text as Markdown (`MarkdownExportWriter`).
    package static var markdownChoiceName: String {
        // Translators: Markdown format name (.md) in book details, format column, duplicates, and Export Convert to.
        InterfaceText.line("common.markdown", "Markdown")
    }

    /// What the picker's hint says while Markdown is chosen, and what the
    /// checkbox of "Text as Markdown" says it exports.
    package static var markdownChoiceHint: String {
        // Translators: Export dialog hint for Convert to (Markdown) and Text as Markdown.
        InterfaceText.line("bookExport.markdownChoiceHint", "The book's text as Markdown, with its headings, lists, and emphasis.")
    }

    // MARK: Why a File Was Not Written

    /// Why a book's headings were not written: it keeps no record of them
    /// yet, after the file's name in the export's failure sentence.
    package static var noHeadingsReason: String {
        // Translators: Export failure reason after file name ("Couldn't export Headings: …").
        InterfaceText.line("bookExport.noHeadingsReason", "TextMouth hasn't read this book's headings yet. Open the book once, then export again.")
    }

    /// Why an offered list no longer has a place to write.
    package static var emptyChapterList: String {
        // Translators: Export error: no headings or bookmarks point into the audio.
        InterfaceText.line("bookExport.emptyChapterList", "No entries in this list point to a position in the book's audio.")
    }

    /// Why labels were not written for a book whose audio is in
    /// `fileCount` files: labels mark one file.
    package static func labelsNeedOneFileReason(fileCount: Int) -> String {
        // Translators: Export failure reason (after file name). %lld: audio file count (more than one).
        InterfaceText.line("bookExport.labelsNeedOneFileReason", "Audacity labels mark one audio file, and this book's audio is in \(number: fileCount) files.")
    }

    /// Why a book's text was not exported when a chapter of it nests quotes,
    /// lists, or emphasis past `limit` levels (`ExportWalkError`), and what
    /// to do, as the end of the sentence that names the file: "Chapter 2
    /// of this book nests quotes, lists, or emphasis more than 128 levels
    /// deep, which TextMouth can't export safely. Choose Edit Text, flatten
    /// the nesting, and save; then export again." The chapter is named by its
    /// number, since its title is the book's text, which the log of a failure
    /// may not hold. A text with no chapter markers (`chapter` nil) says "The
    /// text of this book" instead.
    package static func nestedTooDeeply(chapter: Int?, limit: Int) -> String {
        // The clause that says how deep is `MarkdownNestingWording`'s, one
        // phrase shared with Edit Text's refusal.
        let nests = MarkdownNestingWording.nestsTooDeeply(limit: limit)
        guard let chapter else {
            // Translators: Export error (no chapters). %@: depth clause. "Edit Text": command.
            return InterfaceText.line("bookExport.nestedTooDeeply.flatten", "The text of this book \(nests), which TextMouth can't export safely. Choose Edit Text, flatten the nesting, and save; then export again.")
        }
        // The chapter's number names it, so it is written without grouping.
        // Translators: Export error. %1$@: chapter number (no digit grouping). %2$@: depth clause. "Edit Text": command.
        return InterfaceText.line("bookExport.nestedTooDeeply.chapter", "Chapter \(String(chapter)) of this book \(nests), which TextMouth can't export safely. Choose Edit Text, flatten the nesting, and save; then export again.")
    }

    /// Why a PDF was not written: the pages Core Graphics drew were not of
    /// the shape TextMouth writes a PDF's tags into, after the file's name in
    /// the export's failure sentence. No PDF is written without its tags, and
    /// EPUB and Word keep the same headings, lists, and tables.
    package static var pdfCouldNotBeWritten: String {
        // Translators: PDF export error (after file name). "Tags": PDF accessibility tags. EPUB, Word: picker choices.
        InterfaceText.line("bookExport.pdfCouldNotBeWritten", "The PDF could not be written with its tags for screen readers. Choose EPUB or Word instead.")
    }

    // MARK: Words Written Into an Exported File

    /// The heading of the contents list an exported EPUB's navigation
    /// document holds, and the label of the contents list in an exported
    /// web page.
    package static var contentsHeading: String {
        // Translators: Contents list heading in exported EPUB and label in exported web page.
        InterfaceText.line("bookExport.contentsHeading", "Contents")
    }

    /// The heading of the page list an exported EPUB's navigation document
    /// holds.
    package static var pagesHeading: String {
        // Translators: Playback settings heading; iPhone Play VoiceOver rotor; exported EPUB page-list heading.
        InterfaceText.line("common.pages", "Pages")
    }

    /// What an exported file or folder is named after a book whose title has
    /// nothing in it, and what a heading, chapter, or page without words is
    /// called in an exported EPUB.
    package static var untitled: String {
        // Translators: Fallback name for exported file, folder, or EPUB entry without a title.
        InterfaceText.line("bookExport.untitled", "Untitled")
    }
}
