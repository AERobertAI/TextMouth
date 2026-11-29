import CryptoKit
import Foundation
import ZIPFoundation

// MARK: - A Picture of a Book

/// One picture of a book that the author gave no alternative text: its
/// bytes as the book holds them, their digest, and where it first stands.
struct BookPicture: Equatable, Sendable {
    /// The SHA-256 of `bytes`, as lowercase hexadecimal digits.
    var digest: String
    /// The picture's file, as the book holds it.
    var bytes: Data
    /// The chapter the picture first stands in, among the book's chapters,
    /// and its number among that chapter's pictures, both from 0.
    var chapter: Int
    var order: Int

    /// The SHA-256 of `bytes`, as a description's record names a picture.
    static func digest(of bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02hhx", $0) }.joined()
    }
}

// MARK: - An EPUB's Pictures

/// Reads the pictures of an EPUB book: the first source of pictures the
/// describer has (the other formats' are the design's third phase).
///
/// A chapter's Markdown names each picture by the source its document
/// gave, relative to that document (`PictureMarkdown`), so a picture is
/// found by the chapter's path in the archive and that source. Only a
/// picture inside the book is read: a source with a scheme (a web address,
/// or a `data:` URL) names nothing here.
struct EPUBPictures {
    /// The most bytes one picture's file may hold. A book's largest
    /// pictures are a few megabytes; `PageImageDecoding` bounds the pixels.
    static let maximumPictureBytes: Int64 = 64 * 1024 * 1024

    /// The book's archive, its entries indexed.
    private let archive: IndexedArchive

    /// The pictures of the EPUB at `url`.
    /// - Throws: `EPUBParserError`, as opening the book to read it does.
    init(url: URL) throws {
        archive = IndexedArchive(try EPUBParser.openArchive(at: url))
    }

    /// The bytes of the picture that the document at `documentPath` names
    /// as `source`, or nil when the book holds no such file, the source
    /// points outside the book, or the file is damaged or too large.
    func bytes(ofPictureAt source: String, inDocument documentPath: String) -> Data? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Self.hasScheme(trimmed) else { return nil }
        let path = ParserUtilities.resolvedPackagePath(trimmed, relativeTo: documentPath, preserveFragment: false)
        guard let entry = archive.file(at: path), entry.type == .file,
              let read = try? ArchiveEntryReader.read(entry, in: archive.archive, limit: Self.maximumPictureBytes),
              // A checksum of 0 cannot judge the data (see `EPUBParser.text(of:in:)`).
              entry.checksum == 0 || read.checksum == entry.checksum else { return nil }
        return read.data
    }

    /// Whether `source` begins with a URL scheme ("https:", "data:"), and
    /// so names nothing inside the book. A scheme is a letter followed by
    /// letters, digits, `+`, `-`, or `.`, then a colon, before any slash.
    static func hasScheme(_ source: String) -> Bool {
        guard let colon = source.firstIndex(of: ":"), let first = source.unicodeScalars.first,
              first.isASCII, first.properties.isAlphabetic else { return false }
        return source[..<colon].unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                || scalar == "+" || scalar == "-" || scalar == ".")
        }
    }

    // MARK: Listing

    /// The pictures of `chapters` that have no alternative text, each once
    /// (a picture shown twice is one picture), in the order the book shows
    /// them first.
    func picturesWithoutAlternativeText(in chapters: [EPUBParser.PreparedChapter]) -> [BookPicture] {
        var pictures: [BookPicture] = []
        var seen = Set<String>()
        for (chapterIndex, chapter) in chapters.enumerated() {
            let images = PictureMarkdown.images(in: chapter.markdown)
            for (order, image) in images.enumerated() where !image.hasAlternativeText {
                guard let bytes = bytes(ofPictureAt: image.destination, inDocument: chapter.path) else { continue }
                let digest = BookPicture.digest(of: bytes)
                guard seen.insert(digest).inserted else { continue }
                pictures.append(BookPicture(digest: digest, bytes: bytes, chapter: chapterIndex, order: order))
            }
        }
        return pictures
    }

    /// The pictures of the EPUB at `url` that have no alternative text.
    /// - Throws: `EPUBParserError`, as reading the book does.
    static func picturesWithoutAlternativeText(inBookAt url: URL) throws -> [BookPicture] {
        let book = try EPUBParser.prepareBook(url: url)
        return try EPUBPictures(url: url).picturesWithoutAlternativeText(in: book.chapters)
    }

    // MARK: Writing Descriptions

    /// The Markdown of `chapters` with `record`'s descriptions written at
    /// the pictures they describe (`PictureMarkdown.weaving`), one string
    /// for each chapter, and whether any description was written at all.
    ///
    /// A picture's digest is taken once however often the book shows it.
    func markdown(
        of chapters: [EPUBParser.PreparedChapter], describedBy record: PictureDescriptionRecord
    ) -> (markdown: [String], wroteAny: Bool) {
        var digests: [String: String?] = [:]
        var wroteAny = false
        let woven = chapters.map { chapter -> String in
            let markdown = PictureMarkdown.weaving(chapter.markdown) { source in
                let path = ParserUtilities.resolvedPackagePath(source, relativeTo: chapter.path, preserveFragment: false)
                let digest: String?
                if let known = digests[path] {
                    digest = known
                } else {
                    digest = bytes(ofPictureAt: source, inDocument: chapter.path).map(BookPicture.digest(of:))
                    digests[path] = digest
                }
                return digest.flatMap(record.description(forDigest:))
            }
            if markdown != chapter.markdown { wroteAny = true }
            return markdown
        }
        return (woven, wroteAny)
    }
}
