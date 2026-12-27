import Foundation
import TextMouthBase
import TextMouthParsers

extension Book {
    /// A source the describer can open, and a package to keep its record.
    /// The command and every later reading of that record agree on both.
    nonisolated var supportsPictureDescriptions: Bool {
        (format == .epub || format == .fictionBook) && !tmbDirectoryName.isEmpty
    }
}

/// The Pictures line of Book Information (FR62): how many pictures a book has,
/// and how many of them have no description. Decoration and ornaments, which
/// the book's text leaves silent, are not counted.
enum BookPictureCount {
    /// The formats whose readers pass on every picture that has no description
    /// (`PictureMarkdown.notingUndescribed`). In any other, the text can't tell
    /// how many there are.
    static let formats: Set<BookFormat> = [
        .epub, .html, .webarchive, .daisy, .mobi, .fictionBook, .docx, .rtf, .rtfd, .doc, .odt, .wordml,
        .slides, .iworkKeynote, .iworkPages, .iworkNumbers,
    ]

    /// The line's value for `book`, "12, 3 without a description"; nil when the
    /// book shows no picture, or its text doesn't tell. Reads the stored text
    /// off the main thread, and downloads nothing.
    static func line(for book: Book) async -> String? {
        // A text from an older reader may lack the notes the count goes by.
        guard formats.contains(book.format), !book.tmbDirectoryName.isEmpty, !PageReaderVersions.isDueForPages(book) else { return nil }
        let package = book.tmbDirectory
        let hasReaderVersion = PageReaderVersions.current(for: book.format) != nil
        return await OffMainWork.run {
            guard let bytes = try? SavedFile.readWithoutDownloading(TextMouthPaths.contentMarkdownPath(in: package)) else { return nil }
            let count = PictureMarkdown.count(
                in: String(decoding: bytes, as: UTF8.self), wordless: PictureDescriptionStore.wordlessPictures(in: package)
            )
            // Nothing says how old the text of such a format is: one with silent
            // pictures and no note may be from before the notes.
            if !hasReaderVersion, count.hasSilent, !count.hasNotes { return nil }
            return PictureWording.count(all: count.all, undescribed: count.undescribed)
        }
    }
}
