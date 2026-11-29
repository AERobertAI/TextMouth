import Foundation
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
enum IWorkPackage {
    /// What a file held.
    enum Contents {
        /// The objects of a document of 2013 or later.
        case objects(IWorkObjectStore)
        /// A document of iWork '09, with the PDF of its pages when it
        /// carries one.
        case legacy(previewPDF: Data?)
    }

    /// The most entries of one archive that are looked at.
    static let maximumEntries = 200_000

    /// Whether the item at `url` is a file that is there, can be read, and
    /// does not begin as a ZIP archive does: what tells a private key named
    /// `.key` from a presentation. A folder, a file that is missing or
    /// cannot be opened, and an empty file's name are left to decide.
    static func isPlainlyNoArchive(fileAt url: URL) -> Bool {
        guard !FileImportService.isFolder(url), let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), !head.isEmpty else { return false }
        // Every ZIP archive that holds a file begins with a local file header.
        return head != Data([0x50, 0x4B, 0x03, 0x04])
    }

    /// Reads what the document at `url` holds.
    /// - Throws: `PasswordProtectedDocument` for a document with a
    ///   password, `IWorkDamage.malformed` for a file that is no ZIP
    ///   archive, holds neither kind of document, or whose objects are
    ///   damaged, `IWorkDamage.tooLarge` and `DocumentTooLargeError` past a
    ///   limit, and `ImportCancelled`.
    static func contents(of url: URL) throws -> Contents {
        // A ZIP locked with a password of its own is told as one (B27).
        do {
            try UnlockedSources.refuseIfLocked(at: url)
        } catch is EncryptedArchiveError {
            throw PasswordProtectedDocument()
        }
        guard let archive = try? UnlockedSources.openArchive(at: url) else { throw IWorkDamage.malformed }
        if let contents = try contents(of: archive) { return contents }

        // A zipped package: the objects are in an archive inside this one.
        if let inner = entries(of: archive).first(where: { isIndexArchive($0.path) }) {
            let data = try read(inner, in: archive)
            let nested: Archive
            do {
                nested = try Archive(data: data, accessMode: .read)
            } catch {
                throw IWorkDamage.malformed
            }
            if let contents = try self.contents(of: nested) { return contents }
        }
        throw IWorkDamage.malformed
    }

    /// What `archive` holds itself, or nil when it holds neither objects
    /// nor an iWork '09 document.
    private static func contents(of archive: Archive) throws -> Contents? {
        let all = entries(of: archive)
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
        let legacyNames: Set<String> = ["index.xml", "index.apxl", "index.xml.gz", "index.apxl.gz"] // l10n: no (names inside the file format)
        guard all.contains(where: { legacyNames.contains($0.path.lowercased()) }) else { return nil }
        let preview = all.first { $0.path.lowercased() == "quicklook/preview.pdf" } // l10n: no (a name inside the file format)
        return .legacy(previewPDF: try preview.map { try read($0, in: archive) })
    }

    /// The file entries of `archive`, at most `maximumEntries` of them.
    private static func entries(of archive: Archive) -> [Entry] {
        var entries: [Entry] = []
        for entry in archive where entry.type == .file {
            guard entries.count < maximumEntries else { break }
            entries.append(entry)
        }
        return entries
    }

    /// The bytes of `entry`, held to the limit on a text entry.
    /// - Throws: `DocumentTooLargeError` for an entry past it, and
    ///   `IWorkDamage.malformed` for one that cannot be unpacked.
    private static func read(_ entry: Entry, in archive: Archive) throws -> Data {
        let limit = ArchiveEntryLimits.current.text
        do {
            return try ArchiveEntryReader.read(entry, in: archive, limit: limit).data
        } catch is ArchiveEntryOverflow {
            throw DocumentTooLargeError(limit: limit)
        } catch {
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
