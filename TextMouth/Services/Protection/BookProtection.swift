import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// One atomic exchange changes the library's copy. It never writes to the
/// path from which the listener imported the book. Call off the main thread
/// inside the storage boundary, with text changes to the book held.
enum BookProtection {
    enum Edit {
        case protect(Secret)
        case change(SealedFile, Secret)
        case remove(SealedFile)
    }

    /// The new row and a temporary hold for any readers already open.
    struct Replacement: Sendable {
        let book: Book
        let file: SealedFile?
    }

    /// A named package is insufficient. A stale row, a parent link or a
    /// shared package could otherwise change a file outside this book.
    static func checkedPackage(of book: Book) throws -> URL {
        guard !book.format.isAudio, !BookTextEditSessions.shared.isEditing(book.id),
              !FileManager.default.fileExists(atPath: HeldTextReadings.file(of: book.id).path),
              let package = SealedText.package(of: book),
              !DatalessFiles.isDataless(package), !DatalessFiles.isDataless(book.bookFileURL),
              FileIdentity(itemAt: book.bookFileURL) != nil,
              StoreFetch.pointer(in: package)?.files.contains(where: { !$0.onThisDevice && $0.travels }) != true
        else { throw ProtectionRemoval.Failure.couldNotWrite }
        let record = try StoredBookRecord.read(from: package).info
        guard record.metadata.bookID == book.id, record.metadata.originalFileName == book.bookFileURL.lastPathComponent
        else { throw ProtectionRemoval.Failure.wouldChangeDocument }
        return package
    }

    /// The source check runs twice. A failed read, a later edit, an
    /// unavailable volume or a failed swap leaves the original in place.
    static func apply(
        _ edit: Edit, to book: Book, swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws -> Replacement {
        try DiagnosticLog.$protectedBookID.withValue(book.id) {
            try exchange(edit, book: book, swap: swap)
        }
    }

    /// Never ask a cloud provider to supply missing files mid-exchange.
    private static func exchange(
        _ edit: Edit, book: Book, swap: (URL, URL) -> Int32?
    ) throws -> Replacement {
        try DatalessFiles.withoutDownloading {
            let package = try checkedPackage(of: book)
            let before = try SealedBook.inventory(in: package)
            let stage = try ImportStaging.forProtection(of: package, reading: false)
            defer { stage.discard() }
            let folder = stage.directory
            let name = book.bookFileURL.lastPathComponent
            let destination = folder.appendingPathComponent(name)
            let file: SealedFile?
            var next = book
            switch edit {
            case .protect(let password):
                guard !book.isPasswordProtected else { throw ProtectionRemoval.Failure.wouldChangeDocument }
                let plan = try SealedBook(book, inventory: before)
                let wrapped = try plan.seal(package, to: destination, password: password)
                SealedText.seed(from: book, in: folder, key: wrapped.readingKey)
                file = wrapped
                next = try book.protectedRow(using: wrapped)
            case .change(let held, let password):
                file = try held.changingPassword(of: book.bookFileURL, to: password, into: destination)
                // The reading and notes keep their key when the password changes.
                try carryCompanions(before, of: book, to: folder, keepingReading: true)
            case .remove(let held):
                let plan = try SealedBook.unpack(held, at: book.bookFileURL, into: folder)
                guard plan.source == name else { throw ProtectionRemoval.Failure.wouldChangeDocument }
                try carryCompanions(before, of: book, to: folder, keepingReading: false)
                file = nil
                next = try book.restoredRow(from: folder, format: plan.format, using: held)
            }
            let pointer = StorePointer.fileName
            if before.contains(where: { $0.path == pointer }) {
                try FileManager.default.copyItem(at: package.appendingPathComponent(pointer), to: folder.appendingPathComponent(pointer))
            }

            // Some publications, including a folder of braille files,
            // use a fingerprint of their members rather than one file.
            next.md5Hash = try FolderContents.isFolder(destination)
                ? ContentChecksum.folderHash(of: FolderContents.allRegularFilePaths(in: destination), in: destination)
                : ContentChecksum.md5Hash(of: destination)
            if file == nil {
                try next.saveBookInfoThrowing(inPackageAt: folder)
            } else {
                try next.makeBookInfo().saveRecord(to: folder)
            }
            try SavedFile.flushAllToDisk(at: folder)

            // Do not allow a pending record save between the final check
            // and the exchange. Never fall back to two renames.
            var replaced = false
            LibraryPersistenceService.betweenWrites {
                guard (try? checkedPackage(of: book)) == package,
                      (try? SealedBook.inventory(in: package)) == before else { return }
                replaced = swap(folder, package) == nil
            }
            guard replaced else { throw ProtectionRemoval.Failure.couldNotWrite }
            ProtectionDetector.forget(book.bookFileURL)
            _ = ProtectionDetector.scheme(ofFileAt: next.bookFileURL, format: next.format, afterReplacement: true)
            if file != nil { discardPlainCopies(of: [book.id]) }
            StoreFetch.noteDeleted(before.filter { $0.digest != nil }.map(\.path), in: package)
            return Replacement(book: next, file: file)
        }
    }

    /// New files may have arrived since the wrapper was made. Carry
    /// each one across, or leave both packages alone on a disagreement.
    /// Parents come before their children in the sorted inventory.
    private static func carryCompanions(
        _ entries: [SealedBook.Entry], of book: Book, to folder: URL, keepingReading: Bool
    ) throws {
        let excluded = [book.bookFileURL.lastPathComponent, TextMouthPaths.bookInfoFileName, StorePointer.fileName]
        let files = FileManager.default
        for entry in entries where !excluded.contains(entry.path) {
            if !keepingReading, [SealedText.name, SealedText.optOut].contains(entry.path) { continue }
            let target = folder.appendingPathComponent(entry.path)
            if let digest = entry.digest {
                if !files.fileExists(atPath: target.path) {
                    try files.copyItem(at: book.tmbDirectory.appendingPathComponent(entry.path), to: target)
                }
                guard try FileDigest.sha256(of: target) == digest else { throw ProtectionRemoval.Failure.wouldChangeDocument }
            } else if !FolderContents.isFolder(target) {
                try files.createDirectory(at: target, withIntermediateDirectories: false)
            }
        }
    }

    /// Also run after a protected package arrives from another device.
    /// Wait out earlier cache writes. Completed place snapshots preserve
    /// old words during a rebuild, which a protected book never resumes.
    /// An active edit or a pending scan keeps protection from starting.
    static func discardPlainCopies(of ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        ReadingTextCache.waitForBackgroundWork()
        for id in ids {
            ReadingTextCache.shared.remove(bookID: id)
            LibrarySearchTextStore.shared.remove(bookID: id)
        }
        for folder in [MachineLocalPaths.placeSnapshots, MachineLocalPaths.editTextSnapshots] {
            for copy in PlaceSnapshot.leftovers(in: folder) where ids.contains(copy.record.bookID) { copy.discard() }
        }
    }
}

extension Book {
    /// Older versions recognize the encrypted archive marker under the
    /// comic archive type and stop at Locked. The real format is inside
    /// the envelope, and the original path remains valid through a stop.
    fileprivate func protectedRow(using file: SealedFile) throws -> Book {
        var row = self
        row.format = .comic
        row.readingPosition?.anchor = nil
        row.bookmarks = try bookmarks.map { try $0.sealed(using: file.readingKey) }
        row.setSkippedHeadings(nil)
        row.waitingSkippedHeadings = nil
        row.epubPublisher = nil
        row.epubPublicationDate = nil
        row.epubISBN = nil
        row.epubLanguage = nil
        row.epubIdentifier = nil
        row.epubVersion = nil
        row.details = BookDetails()
        row.textCacheFingerprint = nil
        row.cacheFormatVersion = nil
        row.contentIndexVersion = nil
        row.editedText = nil
        row.pageReaderVersion = nil
        row.metadataReaderVersion = nil
        return row
    }

    /// Original private fields are in the old record. The title, author,
    /// numbers, bookmarks and playback choices may have changed since.
    fileprivate func restoredRow(from folder: URL, format: BookFormat, using file: SealedFile) throws -> Book {
        let info = try StoredBookRecord.read(from: folder).info
        let original = Book(record: info, filePath: filePath, folderPath: folderPath, tmbDirectoryName: tmbDirectoryName)
        guard original.format == format else { throw UnlockFailure.damaged }
        var row = self
        row.format = format
        row.bookmarks = try bookmarks.map { try $0.opened(using: file.readingKey) }
        if let saved = readingPosition, let earlier = original.readingPosition,
           saved.chapterIndex == earlier.chapterIndex, saved.characterOffset == earlier.characterOffset {
            row.readingPosition?.anchor = earlier.anchor
        }
        row.setSkippedHeadings(original.skippedHeadings)
        row.waitingSkippedHeadings = original.waitingSkippedHeadings
        row.epubPublisher = original.epubPublisher
        row.epubPublicationDate = original.epubPublicationDate
        row.epubISBN = original.epubISBN
        row.epubLanguage = original.epubLanguage
        row.epubIdentifier = original.epubIdentifier
        row.epubVersion = original.epubVersion
        row.details = details.filled(from: original.details)
        row.editedText = original.editedText
        row.metadataReaderVersion = nil
        return row
    }
}

extension Bookmark {
    /// Keep a bookmark's note and its surrounding words under one tag.
    /// The existing sync value then carries that bookmark independently,
    /// including its number and UUID, across every supported version.
    private struct Words: Codable {
        let label: String
        let anchor: TextAnchor?
    }

    private static let prefix = "\u{1e}TM1:"  // l10n: no (encrypted bookmark record identifier)
    /// Only an authenticated note may be shown or replace this value.
    var hasSealedWords: Bool { label.hasPrefix(Self.prefix) }

    /// The place is still usable when its words are unavailable.
    var withoutWords: Bookmark {
        var result = self
        result.label = ""
        result.anchor = nil
        return result
    }

    /// A note copied from a different bookmark must fail authentication.
    private var context: Data { Data(("TextMouth.Bookmark.1." + id.uuidString).utf8) }

    /// Only the reader sees the words. A numbered place with neither
    /// note nor anchor needs no ciphertext.
    func sealed(using key: SymmetricKey) throws -> Bookmark {
        guard !label.isEmpty || anchor != nil else { return self }
        let data = try JSONEncoder().encode(Words(label: label, anchor: anchor))
        guard let bytes = try AES.GCM.seal(data, using: key, authenticating: context).combined else { throw UnlockFailure.damaged }
        var saved = self
        saved.label = Self.prefix + bytes.base64EncodedString()
        saved.anchor = nil
        return saved
    }

    /// Records made before encrypted notes have no marker. Never turn a
    /// damaged note into an empty one when removing a password.
    func opened(using key: SymmetricKey) throws -> Bookmark {
        guard hasSealedWords else { return self }
        guard let bytes = Data(base64Encoded: String(label.dropFirst(Self.prefix.count))) else { throw UnlockFailure.damaged }
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key, authenticating: context)
        let words = try JSONDecoder().decode(Words.self, from: data)
        var result = self
        result.label = words.label
        result.anchor = words.anchor
        return result
    }
}

extension Book {
    /// A view of the notes for an open reader. Keep the record in the
    /// library, every copy used for saving, and the sync projection sealed.
    /// An unreadable note stays in the record even if the key is missing.
    var readerBookmarks: [Bookmark] {
        guard bookmarks.contains(where: \.hasSealedWords) || (!bookmarks.isEmpty && isProtectedForDisplay) else {
            return bookmarks
        }
        guard let key = UnlockedSources.readingKey(for: bookFileURL) else { return bookmarks.map(\.withoutWords) }
        return bookmarks.map { (try? $0.opened(using: key)) ?? $0.withoutWords }
    }
}
