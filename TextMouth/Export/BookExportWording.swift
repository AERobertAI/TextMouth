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
        // Translators: The name of the Markdown format, the first choice of the Convert to picker in the Export dialog.
        InterfaceText.line("common.markdown", "Markdown")
    }

    /// What the picker's hint says while Markdown is chosen, and what the
    /// checkbox of "Text as Markdown" says it exports.
    package static var markdownChoiceHint: String {
        // Translators: The hint of the Convert to picker in the Export dialog while Markdown is chosen, and of the Text as Markdown checkbox.
        InterfaceText.line("bookExport.markdownChoiceHint", "The book's text as Markdown, with its headings, lists, and emphasis.")
    }

    // MARK: Why a File Was Not Written

    /// Why a book's headings were not written: it keeps no record of them
    /// yet, after the file's name in the export's failure sentence.
    package static var noHeadingsReason: String {
        // Translators: Why a book's headings could not be exported, after the file's name in a failure sentence such as "Couldn't export Headings: ...".
        InterfaceText.line("bookExport.noHeadingsReason", "TextMouth hasn't read this book's headings yet. Open the book once, then export again.")
    }

    /// Why an offered list no longer has a place to write.
    package static var emptyChapterList: String {
        // Translators: Why no file was exported when none of the book's headings or bookmarks still has a position in the audio.
        InterfaceText.line("bookExport.emptyChapterList", "No entries in this list point to a position in the book's audio.")
    }

    /// Why labels were not written for a book whose audio is in
    /// `fileCount` files: labels mark one file.
    package static func labelsNeedOneFileReason(fileCount: Int) -> String {
        // Translators: Why Audacity labels could not be exported, after the file's name in a failure sentence. %lld is the number of audio files the book has, always more than one.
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
            // Translators: Why a book's text was not exported: it nests quotes, lists, or emphasis too deeply, and has no chapter markers. %@ is the clause that says how deep, such as "nests quotes, lists, or emphasis more than 128 levels deep". "Edit Text" is a command.
            return InterfaceText.line("bookExport.nestedTooDeeply.flatten", "The text of this book \(nests), which TextMouth can't export safely. Choose Edit Text, flatten the nesting, and save; then export again.")
        }
        // The chapter's number names it, so it is written without grouping.
        // Translators: Why a book's text was not exported: a chapter of it nests quotes, lists, or emphasis too deeply. %1$@ is the chapter's number, an identifier written without digit grouping, and %2$@ the clause that says how deep, such as "nests quotes, lists, or emphasis more than 128 levels deep". "Edit Text" is a command.
        return InterfaceText.line("bookExport.nestedTooDeeply.chapter", "Chapter \(String(chapter)) of this book \(nests), which TextMouth can't export safely. Choose Edit Text, flatten the nesting, and save; then export again.")
    }

    /// Why a PDF was not written: the pages Core Graphics drew were not of
    /// the shape TextMouth writes a PDF's tags into, after the file's name in
    /// the export's failure sentence. No PDF is written without its tags, and
    /// EPUB and Word keep the same headings, lists, and tables.
    package static var pdfCouldNotBeWritten: String {
        // Translators: Why the export of a PDF failed, after the file's name in a failure sentence such as "Couldn't export Moby-Dick - Text.pdf: ...". "Tags" is PDF's own word for the marks that tell a screen reader what is a heading, a list, or a table. EPUB and Word are choices of the same picker as PDF.
        InterfaceText.line("bookExport.pdfCouldNotBeWritten", "The PDF could not be written with its tags for screen readers. Choose EPUB or Word instead.")
    }

    // MARK: Words Written Into an Exported File

    /// The heading of the contents list an exported EPUB's navigation
    /// document holds, and the label of the contents list in an exported
    /// web page.
    package static var contentsHeading: String {
        // Translators: The heading of the contents list written into an exported EPUB's navigation document, and the label of the contents list in an exported web page.
        InterfaceText.line("bookExport.contentsHeading", "Contents")
    }

    /// The heading of the page list an exported EPUB's navigation document
    /// holds.
    package static var pagesHeading: String {
        // Translators: The heading of the page list written into an exported EPUB's navigation document.
        InterfaceText.line("common.pages", "Pages")
    }

    /// What an exported file or folder is named after a book whose title has
    /// nothing in it, and what a heading, chapter, or page without words is
    /// called in an exported EPUB.
    package static var untitled: String {
        // Translators: The name given to an exported file or folder, or to an entry of an exported EPUB, when the book's title or the heading has no words.
        InterfaceText.line("bookExport.untitled", "Untitled")
    }
}
