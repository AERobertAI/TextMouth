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
/// A file whose only damage is wrong closing tags is read past them, where
/// the text is clear (`FictionBookTags`). Any other that is damaged, or is no
/// FictionBook, is refused (`FictionBookError`, and `.unsafeFile` of
/// `EPUBParserError`).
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
    /// - Parameters:
    ///   - fallbackTitle: The title for a book that names none; its file's
    ///     name when nil.
    ///   - notesPictures: Whether its pictures without a description get their
    ///     notes (`MOBIParser.preparedBook`).
    /// - Throws: `FictionBookError` for a file that is damaged, nests too
    ///   deeply, or is no FictionBook, `EPUBParserError.unsafeFile` for one
    ///   that defines entities of its own or is in an encoding TextMouth
    ///   cannot check, `DocumentTooLargeError` for one past `DocumentByteLimit`,
    ///   `FileImportError.noTextToRead` for one with no words, and
    ///   `ImportCancelled` when the import running it was cancelled.
    package static func prepareBook(url: URL, fallbackTitle: String? = nil, notesPictures: Bool = true) throws -> PreparedBook {
        try bookAndPictures(url: url, fallbackTitle: fallbackTitle, notesPictures: notesPictures, readsPictures: false).book
    }

    /// Reads the chapters and their picture IDs in one pass. A normal read
    /// needs only the chapters. A new or saved description needs both.
    package static func bookAndPictures(
        url: URL, fallbackTitle: String? = nil, notesPictures: Bool = true, readsPictures: Bool = true
    ) throws -> (book: PreparedBook, pictures: FictionBookPictures) {
        let reader = try read(url, stopsAtText: false, readsPictures: readsPictures)
        let names = reader.metadata
        let book = try MOBIParser.preparedBook(
            sections: reader.sections,
            metadata: MOBIBook.Metadata(title: names.title, author: names.author, language: names.language),
            fallbackTitle: fallbackTitle ?? url.deletingPathExtension().lastPathComponent, notesPictures: notesPictures
        )
        return (book, reader.pictures)
    }

    /// Reopens the book for the describer, without another chapter conversion.
    package static func pictures(at url: URL) throws -> FictionBookPictures {
        try read(url, stopsAtText: false, readsPictures: true).pictures
    }

    /// What the FictionBook at `url` says of itself, in the form an EPUB's
    /// details are kept; its text is not read.
    /// - Throws: what `prepareBook(url:fallbackTitle:)` throws, for damage
    ///   before the text.
    package static func readMetadata(url: URL) throws -> EPUBMetadata {
        try read(url, stopsAtText: true).metadata
    }

    /// A reader that has read the file at `url`, up to its text when
    /// `stopsAtText` is true. A damaged file is read once more with its
    /// closing tags and its lone signs put right, if that is what is wrong
    /// with it.
    private static func read(_ url: URL, stopsAtText: Bool, readsPictures: Bool = false) throws -> FictionBookContentReader {
        let file = url.lastPathComponent
        func read(_ data: Data) throws -> FictionBookContentReader {
            let reader = FictionBookContentReader(data: data, file: file, stopsAtText: stopsAtText, readsPictures: readsPictures)
            try reader.read()
            return reader
        }
        let data = withoutOutdatedDeclaration(try DocumentByteLimit.contents(of: url))
        do {
            return try read(data)
        } catch let damage as FictionBookError {
            guard let mended = try FictionBookTags.mended(data) else { throw damage }
            // Other damage is told in place of the tags': it is what stops the read.
            let reader = try read(mended.data)
            DiagnosticLog.event(.import, "FB2_TAGS_MENDED: \(file): \(mended.corrections) closing tags and signs put right; the parser had said: \(damage.logDescription)")
            return reader
        }
    }

    /// `data` as the XML parser is to read it. A book converted to UTF-8 may
    /// keep the declaration of its old encoding, which the parser would obey,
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

/// The encoded picture data is bounded by the same 64 MB document limit
/// as the text. Decode only the picture being looked up, by its local ID.
package struct FictionBookPictures: BookPictureSource {
    /// Only the top-level binaries belong to this document.
    var files = XMLPictureFiles()

    /// An XLink fragment names a binary in the book. A file name or URL
    /// before the fragment names another document and is never followed.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        guard source.first == "#", source.count > 1 else { return nil }
        return String(source.dropFirst()).removingPercentEncoding
    }

    /// Decode only the picture the caller wants.
    package func bytes(atPath path: String) -> Data? {
        files.bytes(atPath: path)
    }
}

/// The XML readers already limit the whole document. Keep each named
/// binary encoded until it is asked for, even when split across CDATA.
struct XMLPictureFiles {
    private var encoded: [String: Data] = [:]
    private var current = Data()

    /// Leave invalid characters in place so the strict decoder rejects
    /// them. Only XML's four whitespace characters may be left out.
    mutating func append(_ text: String) {
        for byte in text.utf8 where byte != 9 && byte != 10 && byte != 13 && byte != 32 {
            current.append(byte)
        }
    }

    /// Repeated IDs are ambiguous, even if one copy is unreadable. Keep
    /// the index bounded for documents full of tiny empty elements.
    mutating func finish(_ id: String) {
        if encoded[id] != nil { encoded[id] = Data() }
        else if encoded.count < 65_536 { encoded[id] = current }
        current = Data()
    }

    /// An empty value also stands for a duplicate, ambiguous ID.
    func bytes(atPath path: String) -> Data? {
        guard let text = encoded[path], !text.isEmpty,
              let bytes = Data(base64Encoded: text), !bytes.isEmpty else { return nil }
        return bytes
    }
}

/// Why a FictionBook cannot be read.
package enum FictionBookError: LocalizedError, LogDescribing, Equatable, SelfDescribingCase {
    /// The file is damaged, or is no FictionBook; `reason` completes "This
    /// FictionBook is damaged or incomplete: …", as `PackageSAXParser` words
    /// it, with the line where there is one.
    case damaged(reason: String)

    package var errorDescription: String? {
        switch self {
        case .damaged(let reason):
            // Translators: Why a FictionBook (an e-book format, .fb2) could not be imported: it is damaged, and what to do. FictionBook is the format's name. %@ is the reason, a phrase in English that begins with a lowercase letter and has no full stop.
            return InterfaceText.line("fictionBookError.damaged", "This FictionBook is damaged or incomplete: \(reason). Get a fresh copy, then import it again.")
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .damaged(let reason):
            return "This FictionBook is damaged or incomplete: \(reason). Get a fresh copy, then import it again." // l10n: no (debug log)
        }
    }
}

/// The text Swift's reflection printed for each case, which the libraries'
/// own build no longer holds the metadata for (`SelfDescribingCase`).
extension FictionBookError {
    package var description: String {
        switch self {
        case .damaged(let reason): return "damaged(reason: \(String(reflecting: reason)))"  // l10n: no (log text)
        }
    }
}
