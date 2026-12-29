import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - What a Document's File Holds

/// What the file of a Keynote, Numbers, or Pages document holds
/// (research/IWORK-READING-2026-11-28.md, "The container").
///
/// - A document of 2013 or later is a ZIP archive with its objects in
///   `Index/*.iwa`. A document kept as a package, zipped, has every entry
///   under its own name ("Deck.key/") and its objects in an `Index.zip`
///   inside.
/// - A document of iWork '09 is a ZIP of `index.xml` or `index.apxl`, which
///   this reader does not read; a Pages one carries a PDF of its pages
///   (`QuickLook/Preview.pdf`), which the PDF reader reads.
/// - A document with a password holds `.iwpv2`, and its objects are
///   encrypted.
///
/// Nothing is unpacked onto the disk here: each entry is read into memory,
/// held to `ArchiveEntryLimits`, so an entry's path is only ever a name
/// that is compared, never a place to write.
package enum IWorkPackage {
    /// What a file held.
    package enum Contents {
        /// The objects of a document of 2013 or later.
        case objects(IWorkObjectStore)
        /// A document of iWork '09, with the PDF of its pages when it
        /// carries one.
        case legacy(previewPDF: Data?)
    }

    /// The most files read from one archive, excluding folder entries.
    package static let maximumEntries = 200_000

    /// Reads what the document at `url` holds.
    /// - Parameter fileLimit: The file limit per archive, smaller in tests.
    /// - Throws: `ArchiveBudgetError.tooManyEntries` past that limit,
    ///   `PasswordProtectedDocument` for a document with a
    ///   password, `IWorkDamage.malformed` for a file that is no ZIP
    ///   archive, holds neither kind of document, or whose objects are
    ///   damaged, `IWorkDamage.tooLarge` and `DocumentTooLargeError` past a
    ///   limit, and `ImportCancelled`.
    package static func contents(of url: URL, fileLimit: Int = maximumEntries) throws -> Contents {
        // A ZIP locked with a password of its own is told as one (B27).
        do {
            try UnlockedSources.refuseIfLocked(at: url)
        } catch is EncryptedArchiveError {
            throw PasswordProtectedDocument()
        }
        let archive = try UnlockedSources.openArchive(at: url) { _ in IWorkDamage.malformed }
        let files = try entries(of: archive, fileLimit: fileLimit)
        if let contents = try contents(of: archive, files: files) { return contents }

        // A zipped package: the objects are in an archive inside this one.
        if let inner = files.first(where: { isIndexArchive($0.path) }) {
            let data = try read(inner, in: archive)
            let nested: Archive
            do {
                nested = try Archive(data: data, accessMode: .read)
            } catch {
                throw IWorkDamage.malformed
            }
            let nestedFiles = try entries(of: nested, fileLimit: fileLimit)
            if let contents = try contents(of: nested, files: nestedFiles) { return contents }
        }
        throw IWorkDamage.malformed
    }

    /// Modern documents refer to Data files. An older one's entire
    /// reading came from its preview, which must stay in memory here.
    enum PictureParts {
        case metadata(folder: String, data: Data)
        case preview(Data)
    }

    /// Read just the picture index or the carried PDF, following the
    /// document reader's order even in a package with an inner archive.
    static func pictureParts(in package: ODTDocumentReader.Package) throws -> PictureParts? {
        let path = "Index/Metadata.iwa" // l10n: no (an iWork part)
        if package.firstFile(where: isObjectFile) != nil {
            return try package.part(path).map { .metadata(folder: "", data: $0) }
        }
        if package.firstFile(where: isLegacyDocument) != nil {
            guard let preview = package.firstFile(where: isPreview) else { throw IWorkDamage.malformed }
            return try package.part(preview, limit: EPUBPictures.maximumPictureBytes).map(PictureParts.preview)
        }
        guard let index = package.firstFile(where: isIndexArchive),
              let data = try package.part(index) else { return nil }
        let nested = try Archive(data: data, accessMode: .read)
        let files = try entries(of: nested, fileLimit: maximumEntries)
        if let metadata = files.first(where: { $0.path == path }) {
            return .metadata(folder: String(index.dropLast("Index.zip".count)), data: try read(metadata, in: nested))
        }
        guard !files.contains(where: { isObjectFile($0.path) }), files.contains(where: { isLegacyDocument($0.path) }),
              let preview = files.first(where: { isPreview($0.path) }) else { return nil }
        return .preview(try read(preview, in: nested))
    }

    /// The four names of iWork '09's document, plain or compressed.
    private static func isLegacyDocument(_ path: String) -> Bool {
        ["index.xml", "index.apxl", "index.xml.gz", "index.apxl.gz"].contains(path.lowercased()) // l10n: no (iWork file names)
    }

    /// The carried PDF of an iWork '09 document.
    private static func isPreview(_ path: String) -> Bool {
        path.lowercased() == "quicklook/preview.pdf" // l10n: no (an iWork file name)
    }

    /// What `archive` holds itself, or nil when it holds neither objects
    /// nor an iWork '09 document.
    private static func contents(of archive: Archive, files all: [ArchiveEntry]) throws -> Contents? {
        // The verifier of the document's password.
        if all.contains(where: { lastComponent(of: $0.path) == ".iwpv2" }) { // l10n: no (a name inside the file format)
            throw PasswordProtectedDocument()
        }
        let objectFiles = all.filter { isObjectFile($0.path) }
        if !objectFiles.isEmpty {
            var store = IWorkObjectStore()
            for entry in objectFiles {
                try ImportCancellation.throwIfCancelled()
                try store.add(iwa: [UInt8](try read(entry, in: archive)))
            }
            return .objects(store)
        }
        // iWork '09: the document is one XML file, sometimes gzipped.
        guard all.contains(where: { isLegacyDocument($0.path) }) else { return nil }
        let preview = all.first { isPreview($0.path) }
        return .legacy(previewPDF: try preview.map { try read($0, in: archive) })
    }

    /// Count every entry for the directory check, but only files against
    /// the reader's limit. Never mistake a prefix for the complete document.
    /// - Throws: `ArchiveBudgetError.tooManyEntries` for too many files,
    ///   `ImportCancelled`, and what `ArchiveListing` throws for a short list.
    private static func entries(of archive: Archive, fileLimit: Int) throws -> [ArchiveEntry] {
        var entries: [ArchiveEntry] = []
        var listed = 0
        for entry in archive.entries {
            listed += 1
            if listed.isMultiple(of: 1_024) { try ImportCancellation.throwIfCancelled() }
            guard entry.type == .file else { continue }
            guard entries.count < fileLimit else {
                throw ArchiveBudgetError.tooManyEntries(count: entries.count + 1, limit: fileLimit, withNestedArchives: false)
            }
            entries.append(entry)
        }
        // The archive inside a package has no password scan, which finds a file past the count.
        try ArchiveListing.refuseShortListing(holding: listed, of: archive, lookingPastCount: true) { _, _ in
            IWorkDamage.malformed
        }
        return entries
    }

    /// The bytes of `entry`, held to the limit on a text entry.
    /// - Throws: `DocumentTooLargeError` for an entry past it,
    ///   `ODTPartDamage` for a checksum mismatch on import, and
    ///   `IWorkDamage.malformed` for one that cannot be unpacked.
    private static func read(_ entry: ArchiveEntry, in archive: Archive) throws -> Data {
        let limit = ArchiveEntryLimits.current.text
        do {
            return try ArchiveEntryReader.readDocumentPart(entry, in: archive, limit: limit)
        } catch is ArchiveEntryOverflow {
            throw DocumentTooLargeError(limit: limit)
        } catch {
            // The document can still parse. Name the failing part as
            // Word does, instead of advising an export from another app.
            if case Archive.ArchiveError.invalidCRC32 = error {
                let reason = ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: "IWORK_ZIP_ERROR")
                throw ODTPartDamage(file: entry.path, reason: reason)
            }
            throw IWorkDamage.malformed
        }
    }

    /// The last component of an entry's path.
    private static func lastComponent(of path: String) -> Substring {
        path.split(separator: "/").last ?? ""
    }

    /// Whether the entry at `path` is one of a document's object files: an
    /// `.iwa` file in the `Index` folder at the archive's top.
    private static func isObjectFile(_ path: String) -> Bool {
        path.hasPrefix("Index/") && path.lowercased().hasSuffix(".iwa") // l10n: no (names inside the file format)
    }

    /// Whether the entry at `path` is the archive of a zipped package's
    /// objects: `Index.zip` at the top, or in the one folder the package is.
    private static func isIndexArchive(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.count <= 2 && parts.last == "Index.zip" // l10n: no (a name inside the file format)
    }
}
