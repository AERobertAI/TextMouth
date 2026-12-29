import CryptoKit
import Foundation
import TextMouthBase
import ZIPFoundation

// MARK: - A Picture of a Book

/// The bytes, identifier and first place in the text of one picture
/// that the author gave no alternative text.
package struct BookPicture: Equatable, Sendable {
    /// The SHA-256 of the picture, or of the document digest and region
    /// for a page rendering whose pixels can differ between devices.
    package var digest: String
    /// The picture's file or the rendered region.
    package var bytes: Data
    /// The chapter the picture first stands in, among the book's chapters,
    /// and its number among that chapter's pictures, both from 0.
    package var chapter: Int
    package var order: Int

    /// The SHA-256 of `bytes`, as a description's record names a picture.
    package static func digest(of bytes: Data) -> String {
        SHA256.hash(data: bytes).lowercaseHex
    }
}

/// Where one picture that the author gave no alternative text stands in a
/// book. An inline URL stays encoded until the loader needs the picture.
///
/// A book may hold hundreds of megabytes of pictures, so a run never holds
/// them together: it lists these, and loads one picture's bytes at a time
/// (`EPUBPictures.picture(at:)`), which matters most on an iPhone.
package struct BookPicturePlace: Equatable, Sendable {
    /// The identifier that `BookPicture.digest` will have.
    package var digest: String
    /// The chapter the picture first stands in, among the book's chapters,
    /// and its number among that chapter's pictures, both from 0.
    package var chapter: Int
    package var order: Int
    /// The source's own key, such as a path in an archive or a record number.
    package var path: String
    /// An inline address supplies its own bytes instead of naming a file.
    var inline = false
}

/// A binary's local name can itself begin with "data:". The two kinds of
/// address must stay distinct even in the digest cache.
package struct PictureAddress: Hashable, Sendable {
    package let path: String
    package var inline = false
}

/// A chapter's text with its base for relative references. Most readers
/// write whole names and need no base.
package typealias BookPictureText = (markdown: String, path: String)

/// The result of the digest pass. Missing files have no digest, so keep
/// their count apart from the places the describer can visit.
package struct BookPictureList: Sendable {
    package var places: [BookPicturePlace] = []
    package var missing = 0
    /// In an edited text the same picture can remain at many different
    /// places. Their numbers refer to that exact text, not to a reimport.
    package var editedReferences: [Int: String] = [:]

    /// An empty list also represents a book without references.
    package init() {}
}

/// A book names each picture in Markdown. Only the way to resolve the
/// name and get the original bytes differs between formats.
package protocol BookPictureSource {
    /// The key of a picture inside the book, or nil for an external source.
    static func path(ofPictureAt source: String, inDocument documentPath: String) -> String?

    /// The bytes at that key, or nil for a missing or damaged picture.
    func bytes(atPath path: String) -> Data?

    /// Rendered pages have no image file of their own. Name them by
    /// their document and position, independent of either device's pixels.
    var renderingSourceDigest: String? { get }
}

// MARK: - An EPUB's Pictures

/// Reads the pictures of an EPUB book.
///
/// A chapter's Markdown names each picture by the source its document
/// gave, relative to that document (`PictureMarkdown`), so a picture is
/// found by the chapter's path in the archive and that source. Only a
/// picture inside the book is read. The shared reader handles a data
/// URL before asking the archive for any named part.
package struct EPUBPictures: BookPictureSource {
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
              entry.matches(read.checksum) else { return nil }
        return read.data
    }

    /// Whether `source` begins with a URL scheme ("https:", "data:"), and
    /// so names nothing inside the book.
    package static func hasScheme(_ source: String) -> Bool {
        ParserUtilities.schemeName(in: source) != nil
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
        // An edited reference that climbs past the root must never pick a
        // different file at the root, even when its name happens to match.
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("//"),
              let path = try? ParserUtilities.packagePath(of: source, in: documentPath, outside: { _, _ in
                  CocoaError(.fileReadInvalidFileName)
              }),
              let entry = archive.file(at: path), entry.type == .file else { return nil }
        return entry.path
    }

    /// The pictures of the EPUB at `url`, and the places of those that
    /// have no alternative text.
    /// - Throws: `EPUBParserError`, as reading the book does.
    package static func undescribedPictures(inBookAt url: URL) throws -> (source: EPUBPictures, places: [BookPicturePlace]) {
        let book = try EPUBParser.prepareBook(url: url)
        let source = try EPUBPictures(url: url)
        return (source, source.placesOfPicturesWithoutAlternativeText(in: book.chapters))
    }
}

// MARK: - Listing and describing pictures

extension BookPictureSource {
    /// Ordinary pictures use a digest of their own file.
    package var renderingSourceDigest: String? { nil }

    /// The same region need never be rendered for listing or weaving.
    package func renderingDigest(at path: String) -> String? {
        renderingSourceDigest.map { BookPicture.digest(of: Data(($0 + path).utf8)) }
    }

    /// An inline address holds its own bytes and needs no chapter base.
    /// Keep page renderings confined to their numbered regions.
    package func reference(
        _ name: String, in document: String, resolvingEdit: ((String) -> String?)? = nil
    ) -> PictureAddress? {
        if renderingSourceDigest == nil, InlinePictures.isInline(name) { return PictureAddress(path: name, inline: true) }
        let path: String?
        if let resolvingEdit { path = resolvingEdit(name) }
        else { path = Self.path(ofPictureAt: name, inDocument: document) }
        return path.map { PictureAddress(path: $0) }
    }

    /// The digest of a picture, read once however often the book shows it.
    /// Cache a failed read too, so a repeated bad picture costs one lookup.
    private func digest(at address: PictureAddress, known: inout [PictureAddress: String?]) -> String? {
        if let answer = known[address] { return answer }
        let digest = renderingDigest(at: address.path) ?? autoreleasepool { boundedBytes(at: address).map(BookPicture.digest(of:)) }
        // Assigning nil directly to this subscript would remove the key.
        known[address] = .some(digest)
        return digest
    }

    /// The places of the pictures of `chapters` that have no alternative
    /// text, each picture once (a picture shown twice is one picture), in
    /// the order the book shows them first. Each picture's file is read
    /// once for its digest and let go, so the list holds no picture.
    package func placesOfPicturesWithoutAlternativeText(in chapters: [EPUBParser.PreparedChapter]) -> [BookPicturePlace] {
        pictures(in: chapters.map { ($0.markdown, $0.path) }).places
    }

    /// List only references present in the text. Count a broken local file
    /// once even when several chapters name it. Never follow external URLs.
    package func pictures(
        in texts: [BookPictureText], resolvingEdit: ((_ source: String) -> String?)? = nil
    ) -> BookPictureList {
        var result = BookPictureList()
        var seen = Set<String>()
        var digests: [PictureAddress: String?] = [:]
        var unresolved = Set<String>()
        for (chapter, text) in texts.enumerated() {
            for (order, name, marked) in PictureMarkdown.candidates(in: text.markdown) {
                if Task.isCancelled || ImportCancellation.current?.isCancelled == true { return result }
                guard let address = reference(name, in: text.path, resolvingEdit: resolvingEdit) else {
                    if resolvingEdit != nil, Self.path(ofPictureAt: name, inDocument: "") != nil { unresolved.insert(name) }
                    continue
                }
                guard let digest = digest(at: address, known: &digests) else { continue }
                if resolvingEdit != nil {
                    // The writer preserves a caption whose address the
                    // listener changed. Never count it as a new result.
                    if let marked, !digest.hasPrefix(marked) { continue }
                    result.editedReferences[order] = digest
                }
                guard seen.insert(digest).inserted else { continue }
                result.places.append(BookPicturePlace(
                    digest: digest, chapter: chapter, order: order, path: address.path, inline: address.inline
                ))
            }
        }
        result.missing = unresolved.count + digests.values.count { $0 == nil }
        return result
    }

    /// Individual readers also enforce this limit before allocating.
    /// Keep the same ceiling on every route into ImageIO.
    package func boundedBytes(at address: PictureAddress) -> Data? {
        let loaded = address.inline ? InlinePictures().bytes(atPath: address.path) : bytes(atPath: address.path)
        guard let data = loaded, !data.isEmpty, data.count <= EPUBPictures.maximumPictureBytes else { return nil }
        return data
    }

    /// The picture at `place`, with its bytes, or nil when the book no
    /// longer holds those bytes there (its file changed since the listing).
    package func picture(at place: BookPicturePlace) -> BookPicture? {
        let address = PictureAddress(path: place.path, inline: place.inline)
        guard let bytes = autoreleasepool(invoking: { boundedBytes(at: address) }),
              (renderingDigest(at: place.path) ?? BookPicture.digest(of: bytes)) == place.digest else { return nil }
        return BookPicture(digest: place.digest, bytes: bytes, chapter: place.chapter, order: place.order)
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
    ) throws -> (markdown: [String], wroteAny: Bool) {
        try weaving(record, into: chapters.map { ($0.markdown, $0.path) })
    }

    /// Both a book of chapters and a single document use the same digest
    /// lookup. Do not read any pictures when there is no record.
    package func weaving(
        _ record: PictureDescriptionRecord, into texts: [BookPictureText]
    ) throws -> (markdown: [String], wroteAny: Bool) {
        let descriptions = record.descriptionsByDigest
        guard !descriptions.isEmpty else { return (texts.map { $0.markdown }, false) }
        var digests: [PictureAddress: String?] = [:]
        var wroteAny = false
        var budget = PictureMarkdown.Budget()
        let woven = try texts.map { chapter -> String in
            try budget.add(chapter.markdown)
            let markdown = try PictureMarkdown.weaving(chapter.markdown) { source in
                guard let address = reference(source, in: chapter.path),
                      let digest = digest(at: address, known: &digests), let caption = descriptions[digest] else { return nil }
                try budget.add(caption)
                return caption
            }
            if markdown != chapter.markdown { wroteAny = true }
            return markdown
        }
        return (woven, wroteAny)
    }
}
