import CryptoKit
import Foundation
import ZIPFoundation

// MARK: - A Picture of a Book

/// One picture of a book that the author gave no alternative text: its
/// bytes as the book holds them, their digest, and where it first stands.
package struct BookPicture: Equatable, Sendable {
    /// The SHA-256 of `bytes`, as lowercase hexadecimal digits.
    package var digest: String
    /// The picture's file, as the book holds it.
    package var bytes: Data
    /// The chapter the picture first stands in, among the book's chapters,
    /// and its number among that chapter's pictures, both from 0.
    package var chapter: Int
    package var order: Int

    /// The SHA-256 of `bytes`, as a description's record names a picture.
    package static func digest(of bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02hhx", $0) }.joined()
    }
}

/// Where one picture that the author gave no alternative text stands in a
/// book, without its bytes: what a run of Describe Pictures lists for the
/// whole book before it describes anything.
///
/// A book may hold hundreds of megabytes of pictures, so a run never holds
/// them together: it lists these, and loads one picture's bytes at a time
/// (`EPUBPictures.picture(at:)`), which matters most on an iPhone.
package struct BookPicturePlace: Equatable, Sendable {
    /// The SHA-256 of the picture's bytes, as lowercase hexadecimal digits.
    package var digest: String
    /// The chapter the picture first stands in, among the book's chapters,
    /// and its number among that chapter's pictures, both from 0.
    package var chapter: Int
    package var order: Int
    /// The picture's path inside the book's archive.
    package var path: String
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
package struct EPUBPictures {
    /// The most bytes one picture's file may hold. A book's largest
    /// pictures are a few megabytes; `PageImageDecoding` bounds the pixels.
    package static let maximumPictureBytes: Int64 = 64 * 1024 * 1024

    /// The book's archive, its entries indexed.
    private let archive: IndexedArchive

    /// The pictures of the EPUB at `url`.
    /// - Throws: `EPUBParserError`, as opening the book to read it does.
    package init(url: URL) throws {
        archive = IndexedArchive(try EPUBParser.openArchive(at: url))
    }

    /// The path, inside the archive, of the picture that the document at
    /// `documentPath` names as `source`, or nil when the source names
    /// nothing inside the book: it is empty, or has a scheme.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !hasScheme(trimmed) else { return nil }
        return ParserUtilities.resolvedPackagePath(trimmed, relativeTo: documentPath, preserveFragment: false)
    }

    /// The bytes of the picture at `path` in the archive, or nil when the
    /// book holds no such file, or the file is damaged, too large, or holds
    /// more than the archive records for it (the package guard admitted the
    /// book by those sizes, `PackageGuard`).
    package func bytes(atPath path: String) -> Data? {
        guard let entry = archive.file(at: path), entry.type == .file,
              let read = try? ArchiveEntryReader.read(
                  entry, in: archive.archive, limit: Self.maximumPictureBytes, holdingToDeclaredSize: true
              ),
              // A checksum of 0 cannot judge the data (see `EPUBParser.text(of:in:)`).
              entry.checksum == 0 || read.checksum == entry.checksum else { return nil }
        return read.data
    }

    /// The digest of the picture at `path`, read once however often the
    /// book shows it: `known` keeps each path's answer, nil for a path
    /// that holds no readable picture.
    private func digest(atPath path: String, known: inout [String: String?]) -> String? {
        if let answer = known[path] { return answer }
        let digest = bytes(atPath: path).map(BookPicture.digest(of:))
        known[path] = digest
        return digest
    }

    /// Whether `source` begins with a URL scheme ("https:", "data:"), and
    /// so names nothing inside the book. A scheme is a letter followed by
    /// letters, digits, `+`, `-`, or `.`, then a colon, before any slash.
    package static func hasScheme(_ source: String) -> Bool {
        guard let colon = source.firstIndex(of: ":"), let first = source.unicodeScalars.first,
              first.isASCII, first.properties.isAlphabetic else { return false }
        return source[..<colon].unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
                || scalar == "+" || scalar == "-" || scalar == ".")
        }
    }

    // MARK: Finding a Text's Pictures

    /// The first document of each folder that holds documents of the reading
    /// order, in that order. A picture is named relative to its document, so
    /// these are all the places a source in the book's text can be read from:
    /// enough to find most pictures without reading a chapter, also in a text
    /// that was edited and no longer has the book's chapters.
    /// - Throws: `EPUBParserError` when the container or the package document
    ///   cannot be read.
    package func firstDocumentOfEachFolder() throws -> [String] {
        let container = try EPUBParser.extractString(archive: archive, path: EPUBParser.containerPath)
        let packagePath = try EPUBParser.parseContainerForOPFPath(container)
        let package = try EPUBParser.parseOPF(
            EPUBParser.extractString(archive: archive, path: packagePath), file: packagePath
        )
        var folders = Set<String>()
        return package.spineItemRefs
            .compactMap { package.manifest[$0]?.href }
            .map { ParserUtilities.resolvedPackagePath($0, relativeTo: packagePath, preserveFragment: false) }
            .filter { folders.insert(($0 as NSString).deletingLastPathComponent).inserted }
    }

    /// The path, as the archive spells it, of the file that the document at
    /// `documentPath` names as `source`; nil when the source names nothing
    /// inside the book (`path(ofPictureAt:inDocument:)`) or the archive holds
    /// no such file.
    package func file(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        guard let path = Self.path(ofPictureAt: source, inDocument: documentPath),
              let entry = archive.file(at: path), entry.type == .file else { return nil }
        return entry.path
    }

    // MARK: Listing

    /// The places of the pictures of `chapters` that have no alternative
    /// text, each picture once (a picture shown twice is one picture), in
    /// the order the book shows them first. Each picture's file is read
    /// once for its digest and let go, so the list holds no picture.
    package func placesOfPicturesWithoutAlternativeText(in chapters: [EPUBParser.PreparedChapter]) -> [BookPicturePlace] {
        var places: [BookPicturePlace] = []
        var seen = Set<String>()
        var digests: [String: String?] = [:]
        for (chapterIndex, chapter) in chapters.enumerated() {
            let images = PictureMarkdown.images(in: chapter.markdown)
            for (order, image) in images.enumerated() where !image.hasAlternativeText {
                guard let path = Self.path(ofPictureAt: image.destination, inDocument: chapter.path),
                      let digest = digest(atPath: path, known: &digests),
                      seen.insert(digest).inserted else { continue }
                places.append(BookPicturePlace(digest: digest, chapter: chapterIndex, order: order, path: path))
            }
        }
        return places
    }

    /// The picture at `place`, with its bytes, or nil when the book no
    /// longer holds those bytes there (its file changed since the listing).
    package func picture(at place: BookPicturePlace) -> BookPicture? {
        guard let bytes = bytes(atPath: place.path), BookPicture.digest(of: bytes) == place.digest else { return nil }
        return BookPicture(digest: place.digest, bytes: bytes, chapter: place.chapter, order: place.order)
    }

    /// The pictures of the EPUB at `url`, and the places of those that
    /// have no alternative text.
    /// - Throws: `EPUBParserError`, as reading the book does.
    package static func undescribedPictures(inBookAt url: URL) throws -> (source: EPUBPictures, places: [BookPicturePlace]) {
        let book = try EPUBParser.prepareBook(url: url)
        let source = try EPUBPictures(url: url)
        return (source, source.placesOfPicturesWithoutAlternativeText(in: book.chapters))
    }

    // MARK: Writing Descriptions

    /// The Markdown of `chapters` with `record`'s descriptions written at
    /// the pictures they describe (`PictureMarkdown.weaving`), one string
    /// for each chapter, and whether any description was written at all.
    ///
    /// A picture's digest is taken once however often the book shows it,
    /// and the record is indexed once, so the work grows with the book's
    /// pictures and not with their product.
    package func markdown(
        of chapters: [EPUBParser.PreparedChapter], describedBy record: PictureDescriptionRecord
    ) -> (markdown: [String], wroteAny: Bool) {
        let descriptions = record.descriptionsByDigest
        var digests: [String: String?] = [:]
        var wroteAny = false
        let woven = chapters.map { chapter -> String in
            let markdown = PictureMarkdown.weaving(chapter.markdown) { source in
                guard let path = Self.path(ofPictureAt: source, inDocument: chapter.path),
                      let digest = digest(atPath: path, known: &digests) else { return nil }
                return descriptions[digest]
            }
            if markdown != chapter.markdown { wroteAny = true }
            return markdown
        }
        return (woven, wroteAny)
    }
}
