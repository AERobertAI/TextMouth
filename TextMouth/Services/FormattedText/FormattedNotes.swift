import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Feed's Notes as Formatted Text (FR78's phase 4)

/// A text that is no book's, shown as formatted text: a feed's description
/// in Feed Settings, and an episode's or article's notes in Show Description….
///
/// A feed gives its notes as HTML, which TextMouth keeps as plain text and
/// as Markdown (`FeedText`). The notes are shown from the Markdown, read by
/// the walk every book's Markdown is read by, with its structure
/// (`MarkdownDocParser.parseChapterWithStructure`), and written by the
/// book's own writer (`FormattedMarkdownWriter`): the page holds the walk's
/// reading text, its lists, emphasis, and headings, and its web links, and
/// nothing of the feed's HTML, which the walk leaves out as it leaves out a
/// book's.
enum FormattedNotes {
    /// What is shown, as a sheet has it.
    struct Source: Equatable, Sendable {
        /// The notes as Markdown (`FeedText.markdown`); nil when there are
        /// none, and `plainText` is all there is to show.
        var markdown: String?
        /// The notes as plain text, shown when the Markdown gives nothing:
        /// it is missing, reads as nothing, or nests too deeply to read.
        var plainText: String
        /// What VoiceOver calls the text, as the sheet's text area was
        /// labelled.
        var name: String
    }

    /// The notes read: their reading text, and its structure when the
    /// Markdown gave one. Both cross from the thread that read them.
    struct Read: Equatable, Sendable {
        /// The text shown.
        var text: String
        /// Where its lists, emphasis, headings, and links stand; nil for
        /// plain text.
        var structure: MarkdownStructure?

        /// The notes as the chapter the writers take: a text with no
        /// headings of a book's, no pages, and no place.
        func chapter(named name: String) -> Chapter {
            Chapter(title: name, text: text)
        }
    }

    /// `source` read, on the thread that calls it.
    static func read(_ source: Source) -> Read {
        if let markdown = source.markdown,
           let parsed = try? MarkdownDocParser.parseChapterWithStructure(markdown: markdown, title: source.name),
           !parsed.chapter.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Read(text: parsed.chapter.text, structure: parsed.structure)
        }
        return Read(text: source.plainText, structure: nil)
    }

    /// `source` read off the caller's actor: an article's whole text may be
    /// long, and the walk runs on a thread of its own besides.
    static func load(_ source: Source) async -> Read {
        await Task.detached(priority: .userInitiated) { read(source) }.value
    }
}
