import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Reading a Chapter's Structure for Formatted Text (FR78's phase 3)

/// Finds the structure of the chapter the formatted Book content shows:
/// the chapter's Markdown in the book's content.md is parsed again, off the
/// main actor, with the reading walk telling where its lists, tables,
/// emphasis, code, and quotations stand (`MarkdownStructure`).
///
/// The structure is used only when the walk's reading text is, unit for
/// unit, the text the reader holds for the chapter. Anything else shows the
/// chapter without its structure (`FormattedChapterWriter`), by one of two
/// routes:
/// - **By rule, silently:** a book with a password, which has no
///   content.md; a book without a package; a chapter the reader refused and
///   keeps as written; and a content.md that is missing, only in the
///   cloud, or cannot be read.
/// - **As a bug, logged** (`mismatchLogTag`): a walk whose text differs
///   from the reader's chapter, or a file that has no such chapter. The
///   reader read the same file with the same walk, so either means the
///   observer changed the walk, or content.md changed under the reader.
enum FormattedChapterStructure {
    /// The tag of the line that says a chapter's walk did not give the
    /// reader's text. The line holds numbers only, never the book's words.
    static let mismatchLogTag = "FORMATTED_WALK_MISMATCH" // l10n: no (a log tag)

    /// Where a book's Markdown is, and what parsing it needs: all that the
    /// read takes off the main actor.
    struct Source: Sendable {
        /// The book's content.md.
        var contentURL: URL
        /// The book's title, which a file of one chapter without markers
        /// gives its chapter.
        var bookTitle: String
        /// How the book records that its tables are read
        /// (`ContentMarkdown.cacheText(from:at:tables:)`).
        var tableReading: TableReading?

        /// The source of `book`'s structure, or nil for a book that takes
        /// the plain route by rule: an audiobook, a book with a password
        /// (FR41: no content.md is ever written for one), and a book
        /// without a package.
        init?(_ book: Book) {
            guard !book.format.isAudio, !book.isPasswordProtected, !book.tmbDirectoryName.isEmpty else { return nil }
            contentURL = MarkdownCacheService.cacheURL(for: book)
            bookTitle = book.title
            tableReading = book.tableReading
        }

        /// A source of `contentURL`, for a book titled `bookTitle`.
        init(contentURL: URL, bookTitle: String) {
            self.contentURL = contentURL
            self.bookTitle = bookTitle
        }
    }

    /// What looking for a chapter's structure found.
    enum Outcome: Equatable, Sendable {
        /// The structure, whose walk gave the reader's text.
        case structure(MarkdownStructure)
        /// The reader refused the chapter (it nests too deeply) and keeps
        /// it as written: there is no structure to show, by rule.
        case refused
        /// The walk gave another text than the reader holds, by these
        /// lengths in UTF-16 units, or the file has no such chapter
        /// (`walked` is then -1): a bug.
        case mismatch(walked: Int, expected: Int)
    }

    /// The structure of chapter `chapterIndex` of `markdown`, a content.md's
    /// text, checked against `readingText`, the text the reader holds for
    /// that chapter.
    static func outcome(
        inContentMarkdown markdown: String,
        chapterIndex: Int,
        readingText: String,
        bookTitle: String
    ) -> Outcome {
        do {
            guard let parsed = try ContentMarkdown.chapterWithStructure(
                in: markdown, at: chapterIndex, bookTitle: bookTitle
            ) else {
                return .mismatch(walked: -1, expected: readingText.utf16Length)
            }
            // Byte for byte, which for two strings is unit for unit: `==`
            // would take "e" with a combining accent for "é", and every
            // offset of the structure counts units.
            guard parsed.chapter.text.utf8.elementsEqual(readingText.utf8) else {
                return .mismatch(walked: parsed.chapter.text.utf16Length, expected: readingText.utf16Length)
            }
            return .structure(parsed.structure)
        } catch {
            // The parser refuses only what nests too deeply, and the reader
            // keeps such a chapter as written.
            return .refused
        }
    }

    /// The structure of chapter `chapterIndex` of the book at `source`,
    /// whose reading text the reader holds as `readingText`; nil when the
    /// chapter is shown without one. The file is read and parsed off the
    /// main actor, and never downloaded: a content.md that is only in the
    /// cloud is passed over.
    ///
    /// A read whose task is cancelled, because a newer page took its place,
    /// gives nil without reading on: chapters passed over quickly leave no
    /// read of a long book running behind the one shown.
    static func load(from source: Source, chapterIndex: Int, readingText: String) async -> MarkdownStructure? {
        guard !Task.isCancelled else { return nil }
        // Detached, so the parse never runs on the caller's actor; its own
        // cancellation follows the caller's.
        let work = Task.detached(priority: .userInitiated) {
            read(from: source, chapterIndex: chapterIndex, readingText: readingText)
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// `load`'s work, on the thread that calls it. A cancelled task stops
    /// after reading the file and after decoding it, giving nil.
    static func read(from source: Source, chapterIndex: Int, readingText: String) -> MarkdownStructure? {
        // A file that cannot be read now (missing, only in the cloud, or
        // not UTF-8) leaves the chapter plain, by rule: the reader, which
        // has the chapter, read it before, and says so itself when it
        // cannot.
        guard let bytes = try? DatalessFiles.withoutDownloading({ try Data(contentsOf: source.contentURL) }),
              !Task.isCancelled,
              let markdown = try? ContentMarkdown.cacheText(from: bytes, at: source.contentURL, tables: source.tableReading),
              !Task.isCancelled else { return nil }
        switch outcome(
            inContentMarkdown: markdown, chapterIndex: chapterIndex, readingText: readingText,
            bookTitle: source.bookTitle
        ) {
        case .structure(let structure):
            return structure
        case .refused:
            return nil
        case .mismatch(let walked, let expected):
            logMismatch(chapterIndex: chapterIndex, walked: walked, expected: expected)
            return nil
        }
    }

    /// Records that chapter `chapterIndex` is shown without its structure
    /// because of a bug: its walk gave `walked` units where the reader
    /// holds `expected`, or (`walked` -1) the structure did not fit the
    /// chapter or the file had no such chapter.
    static func logMismatch(chapterIndex: Int, walked: Int, expected: Int) {
        DiagnosticLog.event(
            .playback,
            "\(mismatchLogTag): chapter=\(chapterIndex) walked=\(walked) expected=\(expected)"
        )
    }
}
