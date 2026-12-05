import Foundation
import TextMouthArchives
import TextMouthBase

// MARK: - The Limit

/// The most bytes TextMouth reads from one document that its own readers
/// take whole: a rich-text, Word 97-2003, OpenDocument, or Word 2003 XML
/// document before textutil converts it, the HTML textutil writes from it,
/// a web archive, and an SSML file (FMT13, FMT03, FMT07).
///
/// It is 64 MB, the limit for one text file inside a book's archive
/// (`ArchiveEntryLimits.standard.text`): a 1,000-page novel is 2 to 5 MB as
/// rich text, so it fits many times over, while a file far larger is
/// refused with a sentence instead of filling the Mac's memory.
package enum DocumentByteLimit {
    /// The documented limit every reader uses.
    package static let standard: Int64 = ArchiveEntryLimits.standard.text

    /// The limit readers use: `standard`, unless a test binds a smaller one
    /// with `DocumentByteLimit.$current.withValue(_:operation:)`, which
    /// changes only the reading that operation does on its own thread. A
    /// detached task does not inherit it, so a reader checks a size before
    /// it hands any work to one.
    @TaskLocal package static var current: Int64 = standard

    /// `limit` (the limit in force, by default) times `multiple`, or
    /// `Int64.max` when the product would overflow: the larger limit of a
    /// reader whose files hold more than their words (a deck's pictures,
    /// a package's markup).
    package static func scaled(_ limit: Int64 = DocumentByteLimit.current, by multiple: Int64) -> Int64 {
        let product = limit.multipliedReportingOverflow(by: multiple)
        return product.overflow ? Int64.max : product.partialValue
    }

    /// Refuses `byteCount` bytes when they pass the limit in force.
    /// - Throws: `DocumentTooLargeError` naming that limit.
    package static func check(byteCount: Int64) throws {
        guard byteCount <= current else { throw DocumentTooLargeError(limit: current) }
    }

    /// The size of the document file at `url`, which is known to be within the
    /// limit and not empty. A symbolic link is sized by what it points to, not
    /// by its own few bytes, so a link to a huge file is refused; a link that
    /// points nowhere cannot be read. A reader that opens the file itself (an
    /// archive, which is not read whole) asks this before it does.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `DocumentTooLargeError` for one past the limit, and the file
    ///   system's error for one that cannot be read.
    package static func size(ofFileAt url: URL) throws -> Int64 {
        // Resolve the link first: the file size of a link is the length of
        // its path, which would let any link past the limit.
        let size = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0 else { throw FileImportError.noTextToRead }
        try check(byteCount: Int64(size))
        return Int64(size)
    }

    /// The bytes of the document file at `url`, read whole once its size,
    /// taken from the file system before anything is read, is known to be
    /// within the limit; the bytes read are checked again, for a file that
    /// grew meanwhile. A symbolic link is sized by what it points to, not
    /// by its own few bytes, so a link to a huge file is refused before
    /// that file is read; a link that points nowhere cannot be read.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `DocumentTooLargeError` for one past the limit, and the file
    ///   system's error for one that cannot be read.
    package static func contents(of url: URL) throws -> Data {
        let target = url.resolvingSymlinksInPath()
        _ = try size(ofFileAt: url)
        let data = try Data(contentsOf: target)
        guard !data.isEmpty else { throw FileImportError.noTextToRead }
        try check(byteCount: Int64(data.count))
        return data
    }
}

// MARK: - The Refusal

/// A document that holds more than the most TextMouth reads from one
/// document (`DocumentByteLimit`). Its sentence names the limit, never the
/// file: an import's failure names the file before it (`ImportFailure`).
package struct DocumentTooLargeError: LocalizedError, LogDescribing, Equatable {
    /// The limit the document passed, in bytes.
    package let limit: Int64

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(limit: Int64) {
        self.limit = limit
    }

    package var errorDescription: String? {
        // Translators: Why a document could not be imported: it is larger than the most TextMouth reads from one document. %@ is that limit with its unit, such as "64 MB".
        InterfaceText.line("documentTooLargeError.errorDescription", "This document holds more than \(ArchiveFigures.size(limit)), the most TextMouth reads from one document.")
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        "This document holds more than \(limit) bytes, the most TextMouth reads from one document." // l10n: no (debug log)
    }
}
