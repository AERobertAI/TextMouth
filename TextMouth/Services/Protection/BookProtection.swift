import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// One atomic exchange changes the library's copy, or a temporary book's own
/// (FR131), whose home holds every file made on the way. It never writes to
/// the path from which the listener imported the book. Call off the main
/// thread inside the storage boundary, with text changes to the book held.
enum BookProtection {
    enum Edit {
        case protect(Secret)
        case change(SealedFile, Secret)
        case remove(SealedFile)
        case removeNative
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
              !FileManager.default.fileExists(atPath: HeldTextReadings.file(of: book.id, home: book.home).path),
              let package = SealedText.package(of: book),
              !DatalessFiles.isDataless(package), !DatalessFiles.isDataless(book.bookFileURL),
              FileManager.default.isWritableFile(atPath: package.path), !SavedFile.isLocked(book.bookFileURL),
              FileIdentity(itemAt: book.bookFileURL) != nil,
              StoreFetch.pointer(in: package)?.files.contains(where: { !$0.onThisDevice && $0.travels }) != true
        else { throw ProtectionRemoval.Failure.couldNotWrite }
        try checkRecord(of: book, in: package)
        return package
    }

    /// The sealed directory must agree with the record that will be
    /// restored. Verify the new record by the same rule before exchange.
    private static func checkRecord(of book: Book, in folder: URL) throws {
        let saved = try StoredBookRecord.read(from: folder).info.metadata
        guard saved.bookID == book.id, saved.originalFileName == book.bookFileURL.lastPathComponent,
              saved.format == book.format, saved.md5Hash == book.md5Hash
        else { throw ProtectionRemoval.Failure.wouldChangeDocument }
    }

    /// The source check runs twice. A failed read, a later edit, an
    /// unavailable volume or a failed swap leaves the original in place.
    ///
    /// TextMouth itself can save in the package while the new file is made:
    /// the launch writes the record and the text of a book it measures. What
    /// was saved is in the package then, whatever the attempt failed over,
    /// so the next attempt takes it along.
    /// - Parameter attempts: How many there are in all.
    static func apply(
        _ edit: Edit, to book: Book, attempts: Int = 3, swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws -> Replacement {
        try DiagnosticLog.$protectedBookID.withValue(book.id) {
            // Never ask a cloud provider to supply missing files mid-exchange.
            try DatalessFiles.withoutDownloading {
                let package = try checkedPackage(of: book)
                let before = try SealedBook.inventory(in: package)
                do {
                    return try exchange(edit, book: book, in: package, holding: before, swap: swap)
                } catch {
                    // A swap that could not be taken back left another record in place: no attempt follows it.
                    guard attempts > 1, (try? checkedPackage(of: book)) == package,
                          (try? SealedBook.inventory(in: package)) != before else { throw error }
                    return try apply(edit, to: book, attempts: attempts - 1, swap: swap)
                }
            }
        }
    }

    /// One attempt, for a `package` that was found to hold `before`.
    private static func exchange(
        _ edit: Edit, book: Book, in package: URL, holding before: [SealedBook.Entry], swap: (URL, URL) -> Int32?
    ) throws -> Replacement {
        // A checkpoint may have reached the record before the index.
        // Seal or restore the newest set of places once, here.
        let record = try StoredBookRecord.read(from: package)
        var book = book
        if !LibraryPersistenceService.standsOverItsRecord(book) { book.takeStandingReadingState(of: record.info) }
        let stage = try ImportStaging.forProtection(of: package, in: book.home, reading: false)
        defer { stage.discard() }
        let folder = stage.directory
        let name = book.bookFileURL.lastPathComponent
        var destination = folder.appendingPathComponent(name)
        // A locked import can have an empty index. Its real one is
        // inside the envelope. Only the encrypted reading is portable.
        let reserved = [name, TextMouthPaths.bookInfoFileName, TextMouthPaths.contentIndexFileName, StorePointer.fileName]
        let readings = before.filter { $0.path == SealedText.name || $0.path == SealedText.optOut }
        let companions = before.filter { !reserved.contains($0.path) && !readings.contains($0) }
        let file: SealedFile?
        var next = book
        // A new wrapper must never inherit private metadata from
        // the old record. Removal can use the original record again.
        var prior: StoredBookRecord?
        var additions: SealedBook.Additions?
        // The plain record keeps the reading keys for a note that
        // another device seals before the plain file reaches it.
        var retired: [Data]?
        switch edit {
        case .protect(let password):
            // A feed's sweep deletes a played item's file, and the
            // wrapper would go with the edit and the notes' key inside.
            guard !book.isPasswordProtected, !book.isFeedItem else { throw ProtectionRemoval.Failure.wouldChangeDocument }
            // A just-saved edit may have reached the package alone.
            // Its fingerprint then looks exactly like a generated cache.
            if book.editedText == nil { book.editedText = record.info.state.editedText }
            var plan = try SealedBook(book, inventory: before)
            plan.remember(record.info.noteKeys ?? [])
            // Keep the listener's file name inside. A different path
            // also lets a peer install a wrapped folder as one file.
            destination = folder.appendingPathComponent(SealedFile.libraryName(for: book.id, format: book.format))
            let wrapped = try plan.seal(package, to: destination, password: password)
            SealedText.seed(from: book, in: folder, key: wrapped.readingKey)
            file = wrapped
            next = try book.protectedRow(using: wrapped)
        case .change(let held, let password):
            let fresh: SealedFile
            let today = held.readingKey
            if companions.isEmpty && !SealedBook.hasAdditions(book, record.info) {
                fresh = try SealedBook.changingPassword(of: book.bookFileURL, from: held, to: password, into: destination)
            } else {
                // Only unpack to include a new file or a field that a
                // later TextMouth saved in the public record.
                let unpacked = try ImportStaging.forProtection(of: package, in: book.home, reading: true)
                defer { unpacked.discard() }
                var plan = try SealedBook.unpack(held, at: book.bookFileURL, into: unpacked.directory)
                plan.takeAdditions(book, record.info)
                plan.remember([today.bytes])
                try carryCompanions(companions, of: book, to: unpacked.directory)
                try plan.includeAdditions(in: unpacked.directory)
                fresh = try plan.seal(unpacked.directory, to: destination, password: password)
            }
            file = fresh
            next = book.withoutPrivateDetails()
            let earlier = SealedBook.keysBefore(held, at: book.bookFileURL)
            // A note that no key opens stays as it is: the new file names today's key for it too.
            next.bookmarks = try book.bookmarks.map { mark in
                try (try? mark.opened(using: today, or: earlier))?.sealed(using: fresh.readingKey) ?? mark
            }
            try carryCompanions(readings.filter { $0.path == SealedText.optOut }, of: book, to: folder)
            try SealedText.changeKey(of: book, from: held.readingKey, to: fresh.readingKey, in: folder)
        case .remove(let held):
            var plan = try SealedBook.unpack(held, at: book.bookFileURL, into: folder)
            plan.takeAdditions(book, record.info)
            additions = plan.additions
            destination = folder.appendingPathComponent(plan.source)
            try carryCompanions(companions, of: book, to: folder)
            // A separately imported wrapper has a new identity.
            // Never reinstate the sender's feed or automatic downloads.
            let original = try StoredBookRecord.read(from: folder)
            if original.info.metadata.bookID == book.id { prior = original }
            file = nil
            plan.remember([held.readingKey.bytes])
            retired = plan.earlierKeys
            next = try book.restoredRow(from: original.info, in: folder, plan: plan)
            additions?.row.restore(over: &next.unknownKeys)
        case .removeNative:
            prior = record
            // A stop cannot leave a readable PDF or archive with its
            // bookmark words still requiring the vanished password.
            if book.bookmarks.contains(where: \.hasSealedWords) {
                guard let key = UnlockedSources.readingKey(for: book.bookFileURL) else { throw UnlockFailure.damaged }
                next.bookmarks = try book.bookmarks.map { try $0.opened(using: key) }
            }
            if let key = UnlockedSources.readingKey(for: book.bookFileURL) {
                retired = (record.info.noteKeys ?? []) + [key.bytes]
            }
            try ProtectionRemoval.removePassword(fromFileAt: book.bookFileURL, format: book.format, writingTo: destination)
            try carryCompanions(companions, of: book, to: folder)
            next.metadataReaderVersion = nil
            file = nil
        }
        let pointer = StorePointer.fileName
        if before.contains(where: { $0.path == pointer }) {
            try FileManager.default.copyItem(at: package.appendingPathComponent(pointer), to: folder.appendingPathComponent(pointer))
        }

        next.filePath = package.appendingPathComponent(destination.lastPathComponent).path
        next.md5Hash = try fingerprint(of: destination)
        var info = next.bookInfo(
            replacing: prior, contentIndex: nil, revisionFloor: record.info.state.revision ?? 0,
            takingStandingReadingState: false
        )
        // An older content index can predate a hand edit.
        if case .remove = edit { info.state.editedText = next.editedText }
        info.noteKeys = retired
        additions?.record.restore(over: &info.unknownKeys)
        additions?.metadata.restore(over: &info.metadata.unknownKeys)
        additions?.state.restore(over: &info.state.unknownKeys)
        // Rebuilding from a record alone cannot recover the keys
        // unique to the row. Only the plain replacement carries them.
        if file == nil, !next.unknownKeys.isEmpty {
            info.passwordChangeRow = BookInfo.RetainedFields()
            info.passwordChangeRow?.take(next.unknownKeys)
        }
        let saved = try info.saveRecord(to: folder)
        try SavedFile.flushAllToDisk(at: folder)
        try checkRecord(of: next, in: folder)
        guard try FileDigest.sha256(of: TextMouthPaths.bookInfoPath(in: folder)) == SHA256.hash(data: saved).lowercaseHex
        else { throw FileImportError.recordNotReadBack }

        // Do not allow a pending record save between the final check
        // and the exchange. Never fall back to two renames.
        guard let prepared = FileIdentity(itemAt: folder) else { throw ProtectionRemoval.Failure.couldNotWrite }
        // A private book's record is the only row it has, so no index can lag behind it.
        let change = book.belongsToSharedLibrary
            ? try PasswordChangeJournal.begin(from: book, to: next, staging: stage, contents: before) : nil
        var replaced = false
        var pending = false
        book.home.betweenWrites {
            guard (try? checkedPackage(of: book)) == package,
                  (try? SealedBook.inventory(in: package)) == before,
                  swap(folder, package) == nil else { return }
            // Another writer can finish even inside the swap. Only
            // discard what we actually sealed or restored. Keep both
            // sides for recovery if the disk refuses the return swap.
            guard (try? SealedBook.inventory(in: folder)) == before,
                  change?.confirm(book.id) ?? true else {
                if FileIdentity(itemAt: package) != prepared || SavedFile.swapItems(folder, package) != nil {
                    pending = true
                    stage.leaveForRecovery()
                }
                return
            }
            replaced = true
        }
        guard replaced else {
            if !pending { PasswordChangeJournal.finish(book.id) }
            throw ProtectionRemoval.Failure.couldNotWrite
        }
        ProtectionDetector.forget(book.bookFileURL)
        _ = ProtectionDetector.scheme(ofFileAt: next.bookFileURL, format: next.format, afterReplacement: true)
        if file != nil { discardPlainCopies(of: [book.id], home: book.home) }
        StoreFetch.noteDeleted(before.compactMap { $0.digest == nil ? nil : $0.path }, in: package)
        return Replacement(book: next, file: file)
    }

    /// Use the library's existing fingerprint for a file or a folder.
    /// The authenticated copy and its read-back use SHA-256 separately.
    fileprivate static func fingerprint(of url: URL) throws -> String {
        try FolderContents.isFolder(url)
            ? ContentChecksum.folderHash(of: FolderContents.allRegularFilePaths(in: url), in: url)
            : ContentChecksum.md5Hash(of: url)
    }

    /// New files may have arrived since the wrapper was made. Carry
    /// each one across, or leave both packages alone on a disagreement.
    /// Parents come before their children in the sorted inventory.
    private static func carryCompanions(_ entries: [SealedBook.Entry], of book: Book, to folder: URL) throws {
        let files = FileManager.default
        for entry in entries {
            var target = folder.appendingPathComponent(entry.path)
            if let digest = entry.digest {
                let source = book.tmbDirectory.appendingPathComponent(entry.path)
                // A different draft from a peer needs its own name even
                // when the encrypted book already holds an edited text.
                if entry.path == PackageFileNames.contentMarkdownFileName {
                    if FileStamp(of: target) != nil, try FileDigest.sha256(of: target) == digest { continue }
                    let kept = LibraryIndexQuarantine.createCopy(of: target, marker: TextMouthPaths.keptTextCopyMarker, now: Date()) { copy in
                        // A kept copy from the same second can still be
                        // waiting to be carried under its original name.
                        if entries.contains(where: { $0.path == copy.lastPathComponent }) { throw CocoaError(.fileWriteFileExists) }
                        try files.copyItem(at: source, to: copy)
                    }
                    guard let kept else { throw ProtectionRemoval.Failure.couldNotWrite }
                    target = kept
                } else if !files.fileExists(atPath: target.path) {
                    try files.copyItem(at: source, to: target)
                }
                guard FileStamp(of: target) != nil, try FileDigest.sha256(of: target) == digest else {
                    throw ProtectionRemoval.Failure.wouldChangeDocument
                }
            } else if !FolderContents.isFolder(target) {
                try files.createDirectory(at: target, withIntermediateDirectories: false)
            }
        }
    }

    /// Also run after a protected package arrives from another device.
    /// Wait out earlier cache writes. Completed place snapshots preserve
    /// old words during a rebuild, which a protected book never resumes.
    /// An active edit or a pending scan keeps protection from starting.
    static func discardPlainCopies(of ids: Set<UUID>, home: LibraryHome) {
        guard !ids.isEmpty else { return }
        ReadingTextCache.waitForBackgroundWork()
        for id in ids {
            home.readingTexts().remove(bookID: id)
            if home == .shared { LibrarySearchTextStore.shared.remove(bookID: id) }
            home.documentMaps().remove(bookID: id)
        }
        for folder in [MachineLocalPaths.placeSnapshots, MachineLocalPaths.editTextSnapshots] {
            for copy in PlaceSnapshot.leftovers(in: home.localFolder(folder)) where ids.contains(copy.record.bookID) { copy.discard() }
        }
    }

    /// A sync updates the source and deliberately leaves this device's
    /// Markdown and index to it. Retire those copies on a protected
    /// arrival, preserving any text that could be a local edit.
    static func discardDerivedReading(of book: Book) {
        guard let package = SealedText.package(of: book), !BookTextEditSessions.shared.isEditing(book.id),
              book.protectionScheme != nil, let stored = try? StoredBookRecord.read(from: package).info,
              stored.metadata.bookID == book.id else { return }
        let text = MarkdownCacheService.cacheURL(for: book)
        for url in [text, TextMouthPaths.contentIndexPath(in: package)] {
            let name = url.lastPathComponent
            guard !PackageFileNames.isSource(name, of: book.bookFileURL.lastPathComponent),
                  !DatalessFiles.isDataless(url), let before = ContentFileIdentity(of: url) else { continue }
            if url == text {
                guard stored.state.editedText == nil, (try? SealedBook.isGeneratedText(of: book)) == true else { continue }
            }
            guard ContentFileIdentity(of: url) == before, book.protectionScheme != nil else { continue }
            do {
                try FileManager.default.removeItem(at: url)
                StoreFetch.noteDeleted([name], in: package)
            } catch {
                // The protected reader and backup ignore this copy. A
                // subsequent launch can retry after a volume comes back.
                DiagnosticLog.event(.storage, "PROTECTED_READING_RETAINED: \(book.id.logTag)") // l10n: no (diagnostic)
            }
        }
    }
}

/// Between the package exchange and the index write the package's own
/// record is authoritative. Keep only fingerprints and the random stage
/// name on this device, even when the index still has the old notes.
struct PasswordChangeJournal: Codable {
    private let previous: String
    private let replacement: String
    private let stage: String
    /// Present only until we have checked the displaced package. No
    /// names, text or individual file checksums go into this journal.
    private var displaced: String?

    /// Each operation belongs to one book, identified by its file name.
    private static var folder: URL {
        MachineLocalPaths.root.appendingPathComponent("Password Changes", isDirectory: true)
    }

    /// Make the record durable before exchanging the packages.
    static func begin(
        from book: Book, to next: Book, staging: ImportStaging, contents: [SealedBook.Entry]
    ) throws -> Self {
        let record = Self(previous: book.md5Hash, replacement: next.md5Hash, stage: staging.name,
                          displaced: try digest(contents))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try record.save(book.id)
        return record
    }

    /// Hash the sorted inventory identically across a restart.
    private static func digest(_ entries: [SealedBook.Entry]) throws -> String {
        SHA256.hash(data: try StoredJSON.encoder(.sortedKeys).encode(entries)).lowercaseHex
    }

    /// A stop halfway through deleting the verified old package must
    /// never make recovery interpret a partial deletion as a new edit.
    func confirm(_ id: UUID) -> Bool {
        var checked = self
        checked.displaced = nil
        return (try? checked.save(id)) != nil
    }

    /// Flush each transition before the next change to either folder.
    private func save(_ id: UUID) throws {
        let url = Self.folder.appendingPathComponent(id.uuidString)
        try SavedFile.write(JSONEncoder().encode(self), to: url)
        try SavedFile.flushToDisk(url)
    }

    /// The ordinary import sweep must leave unresolved exchanges alone,
    /// including when the package was unavailable during startup.
    static func awaitsCheck(_ stage: String) -> Bool {
        guard let ids = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return ids.contains { name in
            guard let id = UUID(uuidString: name), let change = read(id) else { return false }
            return change.stage == stage && change.displaced != nil
        }
    }

    /// Forget the operation only when both sides agree, or it never began.
    static func finish(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString))
    }

    /// A missing or malformed record cannot authorize a change.
    private static func read(_ id: UUID) -> Self? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(id.uuidString)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// A checkpoint can land between the swap and the index write.
    /// Carry the temporary row fields only for that replacement.
    static func awaitsIndex(_ book: Book) -> Bool {
        read(book.id)?.replacement == book.md5Hash
    }

    /// A checkpoint queued before the exchange must not write the old
    /// format, note text or headings back over the replacement's record.
    static func supersedes(_ book: Book, in record: BookMetadata) -> Bool {
        guard book.md5Hash != record.md5Hash, book.id == record.bookID else { return false }
        if let change = read(book.id), change.previous == book.md5Hash, change.replacement == record.md5Hash { return true }
        // A retry can outlive the journal. When a wrapper replaced a
        // file or gave it back, the former path is gone. For a password
        // change the path is the same but the new bytes own the record.
        // A genuine new edition from sync must still be able to save.
        guard book.format == .comic || record.format == .comic || book.bookmarks.contains(where: \.hasSealedWords),
              let package = SealedText.package(of: book), let saved = source(of: record, in: package) else { return false }
        return DatalessFiles.withoutDownloading {
            if book.bookFileURL.lastPathComponent != record.originalFileName {
                return FileIdentity(itemAt: book.bookFileURL) == nil && FileIdentity(itemAt: saved) != nil
            }
            guard book.bookmarks.contains(where: \.hasSealedWords) || SealedFile.recognizes(saved) else { return false }
            return (try? BookProtection.fingerprint(of: saved)) == record.md5Hash
        }
    }

    /// A stored source must name one file directly inside its package.
    private static func source(of record: BookMetadata, in package: URL) -> URL? {
        let name = record.originalFileName
        guard !name.contains("/"), !name.utf8.contains(0), StoreFetch.isSafePackagePath(name) else { return nil }
        return package.appendingPathComponent(name)
    }

    /// Recover only the named packages. An unavailable library or package
    /// leaves the journal for the next launch, without forcing a download.
    static func recover(in library: inout Library) {
        guard library.belongsToSharedLibrary else { return }
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path), !files.isEmpty else { return }
        var repaired: [UUID] = []
        DatalessFiles.withoutDownloading {
            for name in files {
                guard let id = UUID(uuidString: name), let change = read(id),
                      let row = library.books.firstIndex(where: { $0.id == id }) else { continue }
                let book = library.books[row]
                guard [change.previous, change.replacement].contains(book.md5Hash),
                      let package = SealedText.package(of: book),
                      let info = try? StoredBookRecord.read(from: package).info,
                      info.metadata.bookID == id, let source = source(of: info.metadata, in: package),
                      [change.previous, change.replacement].contains(info.metadata.md5Hash) else { continue }
                guard (try? BookProtection.fingerprint(of: source)) == info.metadata.md5Hash else { continue }
                let stage = package.deletingLastPathComponent().appendingPathComponent(change.stage)
                let staged = ImportStaging.isStagedPackageName(change.stage) && !change.stage.contains("/")
                    && ImportStaging.directory(ofStagedPackage: change.stage) == nil
                    && (try? stage.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
                if let expected = change.displaced, info.metadata.md5Hash == change.replacement {
                    // A stop immediately after exchange can precede the
                    // final check. Put back an original with a late save.
                    guard staged, let found = try? digest(SealedBook.inventory(in: stage)) else { continue }
                    if found != expected {
                        guard book.md5Hash == change.previous,
                              let prior = try? StoredBookRecord.read(from: stage).info.metadata,
                              prior.bookID == id, prior.md5Hash == change.previous,
                              SavedFile.swapItems(stage, package) == nil else { continue }
                        ProtectionDetector.forget(source)
                        ProtectionDetector.forget(book.bookFileURL)
                        finish(id)
                        ImportStaging.removeStagedPackage(at: stage)
                        continue
                    }
                    guard change.confirm(id) else { continue }
                }
                if info.metadata.md5Hash == change.replacement, book.md5Hash != change.replacement {
                    var restored = Book(record: info, filePath: source.path, folderPath: book.folderPath,
                                        tmbDirectoryName: book.tmbDirectoryName, home: book.home)
                    info.passwordChangeRow?.restore(over: &restored.unknownKeys)
                    library.books[row] = restored
                    repaired.append(id)
                } else if info.metadata.md5Hash == book.md5Hash {
                    finish(id)
                } else { continue }
                // A stop can leave the other half under its staging name.
                if staged, (try? StoredBookRecord.read(from: stage).info.metadata.bookID) == id {
                    // The stop came before the exchange told the sync which files went: it would fetch them back.
                    let old = (try? FileManager.default.subpathsOfDirectory(atPath: stage.path)) ?? []
                    StoreFetch.noteDeleted(old.filter { !FolderContents.isFolder(stage.appendingPathComponent($0)) }, in: package)
                    ImportStaging.removeStagedPackage(at: stage)
                }
            }
        }
        if !repaired.isEmpty, LibraryPersistenceService.saveAndWait(library) { repaired.forEach(finish) }
    }
}

extension ReadingPosition {
    /// A former recording can leave words inside a time or passage mark
    /// even on a book whose current edition is a text.
    mutating func omitWords() {
        anchor = nil
        audioPlace = nil
        passage = nil
        unknownKeys = UnknownKeys()
    }
}

extension Book {
    /// Older versions recognize the encrypted archive marker under the
    /// comic archive type and stop at Locked. The real format is inside
    /// the envelope. The package record names the file through a stop.
    fileprivate func protectedRow(using file: SealedFile) throws -> Book {
        var row = withoutPrivateDetails()
        row.format = .comic
        // Only an already protected row can contain ciphertext. A plain
        // book can contain any label, including the on-disk marker.
        row.bookmarks = try bookmarks.map { try $0.sealed(using: file.readingKey) }
        return row
    }

    /// What the file says of itself in words. One list for hiding and for
    /// giving back, so that no field can be hidden and never restored.
    /// Made at each use: a stored list of key paths is not safe to share between threads.
    private static var privateTexts: [WritableKeyPath<Book, String?>] {
        [\.audioAlbum, \.audioGenre, \.audioYear, \.epubPublisher, \.epubPublicationDate, \.epubISBN, \.epubLanguage,
         \.epubIdentifier, \.epubVersion]
    }

    /// The same fields stay out of outgoing sync when a device still
    /// has an older row at the time the protected file arrives.
    /// On an ordinary launch the wrapped row can also have fields a
    /// later app added. Only a change of edition retires those fields.
    func withoutPrivateDetails(keepingUnknownKeys: Bool = false) -> Book {
        var row = self
        if !keepingUnknownKeys || format != .comic { row.unknownKeys = UnknownKeys() }
        row.readingPosition?.omitWords()
        row.setSkippedHeadings(nil)
        row.waitingSkippedHeadings = nil
        for field in Self.privateTexts { row[keyPath: field] = nil }
        row.sourceFilePath = nil
        // An address can contain a search or a private archive path.
        // The protected book travels as a file until removal.
        row.webSource = nil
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
    fileprivate func restoredRow(from info: BookInfo, in folder: URL, plan: SealedBook) throws -> Book {
        let original = Book(record: info, filePath: filePath, folderPath: folderPath, tmbDirectoryName: tmbDirectoryName, home: home)
        guard original.format == plan.format else { throw UnlockFailure.damaged }
        var row = self
        row.format = plan.format
        // The last of the plan's keys is the file's own. A note that none
        // of them opens stays in the record as it is, and is never shown raw.
        let keys = plan.earlierNoteKeys
        row.bookmarks = bookmarks.map { mark in keys.last.flatMap { try? mark.opened(using: $0, or: keys) } ?? mark }
        if let saved = readingPosition, let earlier = original.readingPosition,
           saved.chapterIndex == earlier.chapterIndex, saved.characterOffset == earlier.characterOffset {
            row.readingPosition?.anchor = earlier.anchor
            row.readingPosition?.audioPlace = earlier.audioPlace
            row.readingPosition?.passage = earlier.passage
            row.readingPosition?.unknownKeys = earlier.unknownKeys
        }
        row.setSkippedHeadings(original.skippedHeadings)
        row.waitingSkippedHeadings = original.waitingSkippedHeadings
        for field in Self.privateTexts { row[keyPath: field] = original[keyPath: field] }
        if original.id == id {
            row.unknownKeys = UnknownKeys(plan.extraFields ?? [:])
            row.unknownKeys.unreadable = plan.unreadableFields ?? [:]
            row.sourceFilePath = original.sourceFilePath
            row.webSource = original.webSource
        }
        row.details = details.filled(from: original.details)
        if plan.carriesEditedText {
            row.contentAnalysisFields = original.contentAnalysisFields
            // Older packages can hold the listener's only edit without a
            // fingerprint. On the next open an automatic rebuild must
            // respect the exact bytes we kept, just as Edit Text does.
            let text = folder.appendingPathComponent(PackageFileNames.contentMarkdownFileName)
            let digest = try ContentChecksum.md5Hash(of: text)
            // A scan's own reading travels inside too, and is no edit.
            if row.editedText?.cacheDigest != digest, row.textCacheFingerprint?.cache.digest != digest {
                row.editedText = EditedText(cacheDigest: digest, takenAt: Date(), writtenOver: original.editedText?.namedByTheNext)
            }
        }
        row.metadataReaderVersion = nil
        return row
    }
}

extension Bookmark {
    private static let prefix = "\u{1e}TM1:"  // l10n: no (encrypted bookmark record identifier)
    /// Only an authenticated note may be shown or replace this value. After
    /// the marker it has the letters of Base64 alone, even one cut short, so
    /// a listener's sentence that begins with the marker is still a sentence.
    var hasSealedWords: Bool {
        guard label.hasPrefix(Self.prefix) else { return false }
        return label.utf8.dropFirst(Self.prefix.utf8.count).allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "+"), UInt8(ascii: "/"), UInt8(ascii: "="): return true
            default: return false
            }
        }
    }

    /// Only a numbered place with no private fields can travel as it is.
    var needsSealing: Bool {
        (!label.isEmpty && !hasSealedWords) || anchor != nil || audioPlace != nil || passage != nil || unknownKeys != UnknownKeys()
    }

    /// In plain input even the marker is part of the listener's words.
    var hasPrivateFields: Bool { !label.isEmpty || needsSealing }

    /// The place is still usable when its words are unavailable.
    var withoutWords: Bookmark {
        var result = self
        result.label = ""
        result.anchor = nil
        result.audioPlace = nil
        result.passage = nil
        result.unknownKeys = UnknownKeys()
        return result
    }

    /// A note copied from a different bookmark must fail authentication.
    private var context: Data { Data(("TextMouth.Bookmark.1." + id.uuidString).utf8) }

    /// The caller supplies a plain mark, including a newly typed note.
    /// A numbered place with neither note nor anchor needs no ciphertext.
    func sealed(using key: SymmetricKey) throws -> Bookmark {
        guard hasPrivateFields else { return self }
        // Use the bookmark's own coding rules to keep older audio marks
        // and future fields together with the words that give them meaning.
        let data = try JSONEncoder().encode(self)
        guard let bytes = try AES.GCM.seal(data, using: key, authenticating: context).combined else { throw UnlockFailure.damaged }
        var saved = withoutWords
        saved.label = Self.prefix + bytes.base64EncodedString()
        return saved
    }

    /// Records made before encrypted notes have no marker. Never turn a
    /// damaged note into an empty one when removing a password.
    /// - Parameter earlier: The reading keys of the files before today's,
    ///   asked for only when today's key does not open the note.
    func opened(using key: SymmetricKey, or earlier: @autoclosure () -> [SymmetricKey] = []) throws -> Bookmark {
        guard hasSealedWords else { return self }
        guard let bytes = Data(base64Encoded: String(label.dropFirst(Self.prefix.count))),
              let box = try? AES.GCM.SealedBox(combined: bytes) else { throw UnlockFailure.damaged }
        let aad = context
        guard let data = (try? AES.GCM.open(box, using: key, authenticating: aad))
            ?? earlier().firstResult({ try? AES.GCM.open(box, using: $0, authenticating: aad) })
        else { throw UnlockFailure.damaged }
        let words = try JSONDecoder().decode(Self.self, from: data)
        var result = self
        result.label = words.label
        result.anchor = words.anchor
        result.audioPlace = words.audioPlace
        result.passage = words.passage
        result.unknownKeys = words.unknownKeys
        return result
    }
}

extension Book {
    /// The reading keys from before today's, oldest first: of an unlocked
    /// TextMouth file from its directory, read once while it is held, and
    /// of a plain book from the record that Remove Password left. A late
    /// note from another device opens with one of them.
    var earlierNoteKeys: [SymmetricKey] {
        let file = bookFileURL
        if let kept = UnlockedSources.earlierReadingKeys(for: file, read: { SealedBook.keysBefore($0, at: file) }) { return kept }
        guard !isPasswordProtected, let package = SealedText.package(of: self) else { return [] }
        let keys = DatalessFiles.withoutDownloading { try? StoredBookRecord.read(from: package).info.noteKeys }
        return (keys ?? []).map { SymmetricKey(data: $0) }
    }

    /// A view of the notes for an open reader. Keep the record in the
    /// library, every copy used for saving, and the sync projection sealed.
    /// An unreadable note stays in the record even if the key is missing.
    var readerBookmarks: [Bookmark] { openingBookmarks().marks }

    /// Report an authentication or decoding failure separately. A mark
    /// can legitimately have an empty label and no text anchor.
    func openingBookmarks() -> (marks: [Bookmark], damaged: Bool) {
        let sealed = bookmarks.contains(where: \.hasSealedWords)
        guard !bookmarks.isEmpty, sealed || isProtectedForDisplay else { return (bookmarks, false) }
        // Asked of the file or the record once, and only for a note that needs them.
        var kept: [SymmetricKey]?
        func earlier() -> [SymmetricKey] {
            let keys = kept ?? earlierNoteKeys
            kept = keys
            return keys
        }
        let today: SymmetricKey
        if isProtectedForDisplay || (sealed && isPasswordProtected) {
            guard let key = UnlockedSources.readingKey(for: bookFileURL) else { return (bookmarks.map(\.withoutWords), false) }
            today = key
        } else {
            // A book that never had a password keeps any label as the
            // listener's own words, even one that begins as a sealed one.
            guard let key = earlier().last else { return (bookmarks, false) }
            today = key
        }
        var damaged = false
        let marks = bookmarks.map { mark in
            do { return try mark.opened(using: today, or: earlier()) }
            catch {
                damaged = true
                return mark.withoutWords
            }
        }
        return (marks, damaged)
    }
}
