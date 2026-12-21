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
        let data = withoutOutdatedDeclaration(try DocumentByteLimit.contents(of: url))
        let reader = FictionBookContentReader(data: data, file: url.lastPathComponent, stopsAtText: stopsAtText)
        try reader.read()
        return reader
    }

    /// `data` as the XML parser is to read it. A book converted to UTF-8 often
    /// keeps the declaration of its old encoding, which the parser would obey,
    /// making nonsense of every letter past ASCII. So letters past ASCII that
    /// are valid UTF-8 are read as UTF-8 whatever the declaration says, as in
    /// a text file (`TextFileDecoder`). The declaration gives way to spaces,
    /// so everything after it stays where it was.
    private static func withoutOutdatedDeclaration(_ data: Data) -> Data {
        let start = data.prefix(TextFileDecoder.declarationScanLength)
        guard let opening = start.range(of: Data("<?xml".utf8)),
              let closing = start.range(of: Data("?>".utf8), in: opening.upperBound..<start.endIndex)
        else { return data }
        let declaration = String(decoding: start[opening.upperBound..<closing.lowerBound], as: UTF8.self).lowercased()
        guard declaration.contains("encoding"), !declaration.contains("utf-8"),
              data.contains(where: { $0 >= 0x80 }), String(data: data, encoding: .utf8) != nil
        else { return data }
        let outdated = opening.lowerBound..<closing.upperBound
        var data = data
        data.replaceSubrange(outdated, with: repeatElement(UInt8(ascii: " "), count: outdated.count))
        return data
    }
}
