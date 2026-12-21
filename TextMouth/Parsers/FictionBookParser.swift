import Foundation
import TextMouthBase

/// Reads a FictionBook (`.fb2`, FMT26) into the reading text: TextMouth's own
/// reader, the same on the Mac and on iOS, with no helper program.
///
/// A FictionBook is one XML file: a description of the book, its text, and
/// its pictures. `FictionBookContentReader` reads it in one pass, and
/// `MOBIParser.preparedBook` makes chapters of what it read, as it does of a
/// Kindle book's parts, so both end in the same `PreparedBook`. A `.fb2.zip`
/// is an archive that holds a book, opened as every archive of books is.
///
/// A file that is damaged, or is no FictionBook, is refused with the errors
/// of a damaged file inside an EPUB (`EPUBParserError.damagedFile` and
/// `.unsafeFile`), which name the file and say what to do.
package enum FictionBookParser {

    /// A book read in its chapters (the MOBI reader's type, shared).
    package typealias PreparedBook = MOBIParser.PreparedBook

    /// Reads the FictionBook at `url` for direct reading.
    /// - Throws: what `prepareBook(url:fallbackTitle:)` throws.
    package static func parse(url: URL) throws -> DocumentContent {
        try prepareBook(url: url).content
    }

    /// Reads the FictionBook at `url` in its chapters. The direct reader and
    /// the Markdown cache both read one here, so they hear the same words.
    /// - Parameter fallbackTitle: The title for a book that names none; its
    ///   file's name when nil.
    /// - Throws: `EPUBParserError.damagedFile` for a file that is damaged,
    ///   nests too deeply, or is no FictionBook, `.unsafeFile` for one that
    ///   defines entities of its own or is in an encoding TextMouth cannot
    ///   check, `DocumentTooLargeError` for one past `DocumentByteLimit`,
    ///   `FileImportError.noTextToRead` for one with no words, and
    ///   `ImportCancelled` when the import running it was cancelled.
    package static func prepareBook(url: URL, fallbackTitle: String? = nil) throws -> PreparedBook {
        let reader = try read(url, stopsAtText: false)
        let names = reader.metadata
        return try MOBIParser.preparedBook(
            sections: reader.sections,
            metadata: MOBIBook.Metadata(title: names.title, author: names.author, language: names.language),
            fallbackTitle: fallbackTitle ?? url.deletingPathExtension().lastPathComponent
        )
    }

    /// What the FictionBook at `url` says of itself, in the form an EPUB's
    /// details are kept; its text is not read.
    /// - Throws: what `prepareBook(url:fallbackTitle:)` throws, for damage
    ///   before the text.
    package static func readMetadata(url: URL) throws -> EPUBMetadata {
        try read(url, stopsAtText: true).metadata
    }

    /// A reader that has read the file at `url`, up to its text when
    /// `stopsAtText` is true.
    private static func read(_ url: URL, stopsAtText: Bool) throws -> FictionBookContentReader {
        let reader = FictionBookContentReader(
            data: try DocumentByteLimit.contents(of: url), file: url.lastPathComponent, stopsAtText: stopsAtText)
        try reader.read()
        return reader
    }
}
