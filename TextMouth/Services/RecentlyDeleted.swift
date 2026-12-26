import Darwin
import Foundation
import TextMouthBase

/// A deadline belongs to a removal. Changing the preference, clock zone or
/// daylight saving time can't shorten the interval on disk. A longer choice
/// in the preference does lengthen it, as the caption under it promises.
enum BookRetention: Int, CaseIterable, Codable {
    case week = 7, month = 30, quarter = 90, indefinitely = 0

    static let key = "keepRemovedBooksFor"

    /// Missing or unrecognised preference, including on first launch.
    static func read(_ defaults: UserDefaults) -> Self {
        (defaults.object(forKey: key) as? Int).flatMap(Self.init(rawValue:)) ?? .month
    }

    /// Elapsed days, independent of the calendar the phone now uses.
    func deadline(from date: Date) -> Date? {
        self == .indefinitely ? nil : date.addingTimeInterval(Double(rawValue) * 86_400)
    }
}

/// Each removal owns one directory. Its UUID identifies this particular
/// copy, even if sync brings the book back and it is removed again.
/// Only the iPhone installs this store. Tests can give it a sandbox root.
struct RecentlyDeleted: Sendable {
    let root: URL
    /// What the person now wants removed books kept for, or nil to go by
    /// the receipts alone.
    let keeping: BookRetention?

    /// Use the same root for validation, the rename and any replay.
    init(root: URL, keeping: BookRetention? = nil) {
        self.root = root
        self.keeping = keeping
    }

    private var library: URL { root.appendingPathComponent(TextMouthPaths.libraryFolderName, isDirectory: true) }
    var directory: URL { root.appendingPathComponent("RecentlyDeleted", isDirectory: true) }

    /// The original row and the path *inside* the package. An iOS container's
    /// absolute path can change between runs. The recovery destination is
    /// written before moving out, so adoption never has to guess the row.
    struct Record: Codable {
        let book: Book
        let folderID: UUID?
        let relativePath: String
        let removed: Date
        var deadline: Date?
        var returningTo: String?
        /// When a sweep first found the deadline past.
        var dueSince: Date?

        /// Whether the deadline is past by the clock's word alone, which a
        /// sweep notes before it erases anything.
        func isDue(at now: Date) -> Bool { deadline.map { $0 <= now } ?? false }

        /// `dueSince` where it still counts. One dated later than now came
        /// from a clock since put right, and one from before the deadline
        /// from a shorter choice, since lengthened.
        func foundDue(at now: Date) -> Date? {
            guard let dueSince, let deadline, deadline <= dueSince, dueSince <= now else { return nil }
            return dueSince
        }

        /// When the copy goes. One look at the clock erases nothing: a clock
        /// set forward, or an iPhone restored from an old backup, finds
        /// every deadline past at once, before anyone has seen the list. So
        /// a copy goes a week, the shortest choice there is, after a sweep
        /// first found it due.
        private func end(at now: Date) -> Date? {
            isDue(at: now) ? BookRetention.week.deadline(from: foundDue(at: now) ?? now) : deadline
        }

        /// Round a fraction up. A clock set back cannot cost the book a day.
        func daysLeft(at now: Date) -> Int? {
            end(at: now).map { Int(ceil(max(0, $0.timeIntervalSince(max(now, removed))) / 86_400)) }
        }
    }

    /// A missing record means damage. Never let the clock erase that copy.
    struct Entry: Identifiable {
        let id: UUID
        let record: Record?
        var bytes: Int64 = 0
        /// A removed package still awaiting a durable index change.
        var pending = false
        /// The book was missing before removal, even as a cloud placeholder.
        var missingFile = false
        /// A pointer to a retained manifest can still fetch the book.
        var inCloud = false
        /// The book's own file is here.
        var hasFiles: Bool { record != nil && !missingFile && !inCloud }
    }

    /// One small file, named for the step that reached disk. A pending
    /// removal can still have an old row in library.json. A committed
    /// removal must never take a newly arrived row off the list.
    private static let pending = "removing.json"
    private static let saved = "entry.json"
    private static let deleting = "deleting.json"
    /// Keep only the root URL when passing a scan to a background queue.
    private var files: FileManager { .default }

    /// Only direct children under a real directory are ever modified.
    func folder(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Do not confuse access denied (including protected data) with absence.
    private func isDirectory(_ url: URL) throws -> Bool {
        do {
            let attributes = try files.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadCorruptFile) }
            return true
        } catch CocoaError.fileReadNoSuchFile { return false }
    }

    /// A link in an ancestor can alias a different book even when both
    /// resolved paths are inside Library. Only the root may have aliases.
    private func validateFolder(_ path: String) throws {
        guard BookFolder.isValidLibraryPath(path) else { throw CocoaError(.fileReadCorruptFile) }
        var current = library
        guard try isDirectory(current) else { return }
        for name in path.split(separator: "/") {
            current.appendPathComponent(String(name))
            guard try isDirectory(current) else { return }
        }
    }

    /// Delete Everything has already moved each named book. Only empty
    /// folders may go now. A package awaiting adoption or a new file that
    /// arrives during the walk must survive even if no row names it.
    func removeEmptyFolders(_ rootFolder: URL) throws {
        let prefix = library.standardizedFileURL.path + "/"
        let path = rootFolder.standardizedFileURL.path
        guard path.hasPrefix(prefix) else { throw CocoaError(.fileReadCorruptFile) }
        try validateFolder(String(path.dropFirst(prefix.count)))
        guard try isDirectory(rootFolder) else { return }
        var folders = [rootFolder]
        var waiting = folders
        while let folder = waiting.popLast() {
            guard !FileImportService.isManagedPackageName(folder.lastPathComponent) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for child in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                guard try isDirectory(child) else { continue }
                waiting.append(child)
                folders.append(child)
            }
        }
        for folder in folders.reversed() { try removeEmpty(folder) }
    }

    /// Exclusive same-volume rename. Never replace another copy, and never
    /// fall back to a recursive copy and unlink across file systems.
    private func move(_ source: URL, _ destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// The caller drops the live row only after this returns. The write
    /// seam lets tests fail at ENOSPC, without filling a device.
    func put(
        _ book: Book, folderID: UUID?, retention: BookRetention, now: Date = Date(),
        write: (Data, URL) throws -> Void = SavedFile.write
    ) throws -> UUID {
        try validateFolder(book.folderPath)
        let source = try FileImportService.managedPackageURLForDeletion(book, libraryDirectory: library)
        let path = URL(fileURLWithPath: book.filePath).standardizedFileURL.path
        let prefix = book.packageDirectory(inDataDirectory: root).standardizedFileURL.path + "/"
        guard !book.isFeedItem, path.hasPrefix(prefix), path.count > prefix.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let hasPackage = try isDirectory(source)
        let record = Record(book: book, folderID: folderID, relativePath: String(path.dropFirst(prefix.count)),
                            removed: now, deadline: retention.deadline(from: now))
        let id = UUID()
        let entry = folder(id)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard try isDirectory(directory) else { throw CocoaError(.fileNoSuchFile) }
        try files.createDirectory(at: entry, withIntermediateDirectories: false)
        do {
            try write(JSONEncoder().encode(record), entry.appendingPathComponent(Self.pending))
            let destination = entry.appendingPathComponent(book.tmbDirectoryName)
            if hasPackage {
                try move(source, destination)
            } else {
                // A positively absent package still has a row with notes
                // and a place. Give that row an empty package to return to.
                // An access error or a failed rename never takes this path.
                try files.createDirectory(at: destination, withIntermediateDirectories: false)
            }
        } catch {
            // Never recursively remove a target after a failed rename.
            // If something else took the destination, leave it visible.
            try? files.removeItem(at: entry.appendingPathComponent(Self.pending))
            try? removeEmpty(entry)
            throw error
        }
        return id
    }

    /// Replaces the receipt of a whole copy in one step. The draft is written
    /// beside the copies, where `ids()` doesn't look. Left inside the copy by
    /// an app that ended halfway, as `.atomic` leaves its own, it would make
    /// the whole book a damaged one, which can only be erased.
    private func replaceReceipt(of id: UUID, with record: Record, write: (Data, URL) throws -> Void) throws {
        let draft = directory.appendingPathComponent(id.uuidString + ".json")
        try write(JSONEncoder().encode(record), draft)
        guard rename(draft.path, folder(id).appendingPathComponent(Self.saved).path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Called only once library.json no longer contains the old row.
    func commit(_ id: UUID) throws {
        let entry = folder(id)
        try move(entry.appendingPathComponent(Self.pending), entry.appendingPathComponent(Self.saved))
    }

    /// Validate both the directory and record before trusting a deadline,
    /// moving a package, or reconstructing its row.
    private func read(_ id: UUID, name: String) throws -> Record {
        let entry = folder(id)
        let json = entry.appendingPathComponent(name)
        guard try isDirectory(directory), try isDirectory(entry), !FileImportService.isSymbolicLink(json)
        else { throw CocoaError(.fileReadCorruptFile) }
        var record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: json))
        guard !record.book.isFeedItem, FileImportService.namesManagedPackage(record.book),
              !record.relativePath.isEmpty, !record.relativePath.hasPrefix("/"),
              !record.relativePath.split(separator: "/").contains(".."),
              record.deadline.map({ deadline in
                  BookRetention.allCases.contains { $0.deadline(from: record.removed) == deadline }
              }) ?? true else { throw CocoaError(.fileReadCorruptFile) }
        if let own = record.deadline, let keeping {
            record.deadline = keeping.deadline(from: record.removed).map { max(own, $0) }
        }
        return record
    }

    /// Rebuild paths using today's root. The folder is followed by ID, so
    /// a different folder that took its name never gets the book.
    private func restored(_ record: Record, to path: String) throws -> Book {
        try validateFolder(path)
        var book = record.book
        book.folderPath = path
        book.filePath = book.packageDirectory(inDataDirectory: root).appendingPathComponent(record.relativePath).path
        _ = try FileImportService.managedPackageURLForDeletion(book, libraryDirectory: library)
        return book
    }

    /// Resolve IDs and package ownership once for Recover All. Even a
    /// shelved episode or a row missing its files still owns its place.
    struct Recovery {
        var ids: Set<UUID>
        var packages: Set<String>
        let folders: [UUID: String]
        let kept: KeptRowPackages

        /// A launch sets feed items aside before it looks for unanswered
        /// copies. They and the rows we cannot read still own their IDs,
        /// both when we offer Recover and when the user chooses it.
        static func unlistedIDs(in index: Library) -> Set<UUID> {
            index.unreadableBookIDs.union(index.feedShelf.rows.lazy.map(\.id))
        }

        /// Include rows that are intentionally absent from the book list.
        init(_ index: Library) {
            ids = Self.unlistedIDs(in: index).union(index.books.lazy.map(\.id))
            packages = Set(index.books.lazy.filter { !$0.isFeedItem }.map(Self.key))
            folders = Dictionary(index.folders.map { ($0.id, $0.fullPath) }, uniquingKeysWith: { first, _ in first })
            kept = index.keptRowPackages
        }

        /// Match even alternate spellings of the same directory.
        static func key(_ book: Book) -> String {
            FolderPathEquivalence.caseInsensitive.comparisonKey(for: book.folderPath + "/" + book.tmbDirectoryName)
        }
    }

    /// One recovery uses the same checks as Recover All.
    func recover(_ id: UUID, into index: inout Library) throws -> Book? {
        var batch = Recovery(index)
        guard let book = try recover(id, in: &batch) else { return nil }
        index.books.append(book)
        return book
    }

    /// Reserve each ID and destination only once the rename succeeds. The
    /// write seam lets tests end the app halfway through the receipt.
    func recover(
        _ id: UUID, in batch: inout Recovery, write: (Data, URL) throws -> Void = { try $0.write(to: $1) }
    ) throws -> Book? {
        var record = try read(id, name: Self.saved)
        guard !batch.ids.contains(record.book.id) else { return nil }
        let path = record.folderID.flatMap { batch.folders[$0] } ?? ""
        let book = try restored(record, to: path)
        let source = folder(id).appendingPathComponent(book.tmbDirectoryName)
        guard try isDirectory(source), !batch.packages.contains(Recovery.key(book)),
              !batch.kept.owns(folderPath: path, tmbDirectoryName: book.tmbDirectoryName)
        else { throw CocoaError(.fileWriteFileExists) }
        // Recover answers a duplicate's outstanding question (B309). Wait
        // until now to clear it, so a quit during the original move leaves
        // either a marked package or a copy in Recently Deleted. Ordinary
        // books must come back even with another item of the same name.
        if DuplicateQuestionMarker.isHeld(by: source) {
            try DuplicateQuestionMarker.remove(from: source)
        }
        let target = book.packageDirectory(inDataDirectory: root)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        record.returningTo = path
        try replaceReceipt(of: id, with: record, write: write)
        try move(source, target)
        batch.ids.insert(book.id)
        batch.packages.insert(Recovery.key(book))
        return book
    }

    /// Remove only the receipt and an empty directory. An unexpected file
    /// must remain visible, even after recovery.
    func finish(_ id: UUID, name: String = "entry.json") throws {
        let entry = folder(id)
        try files.removeItem(at: entry.appendingPathComponent(name))
        try removeEmpty(entry)
    }

    /// rmdir cannot recursively erase a package left behind.
    private func removeEmpty(_ entry: URL) throws {
        guard rmdir(entry.path) == 0 else { throw POSIXError(.ENOTEMPTY) }
    }

    /// Make the copy unrecoverable *before* any partial erase. An
    /// interruption leaves a damaged row that can still be cleared by hand.
    /// With a date, as a sweep calls it, the first look past the deadline
    /// only notes that date in the receipt (`Record.dueSince`).
    func erase(_ id: UUID, expiredAt date: Date? = nil) throws {
        let entry = folder(id)
        guard try isDirectory(directory), try isDirectory(entry) else { throw CocoaError(.fileNoSuchFile) }
        let names = try files.contentsOfDirectory(atPath: entry.path)
        // Never discard the only evidence of a move across a failed save.
        if names.contains(Self.pending), (try? read(id, name: Self.pending)) != nil {
            throw MoveToLibraryError.libraryUnavailable
        }
        if names == [Self.saved], let record = try? read(id, name: Self.saved), record.returningTo != nil {
            throw MoveToLibraryError.libraryUnavailable
        }
        if let date {
            var record = try read(id, name: Self.saved)
            guard record.isDue(at: date), Set(names) == [Self.saved, record.book.tmbDirectoryName],
                  try isDirectory(entry.appendingPathComponent(record.book.tmbDirectoryName)) else { return }
            guard record.daysLeft(at: date) == 0 else {
                if record.foundDue(at: date) == nil {
                    record.dueSince = date
                    try replaceReceipt(of: id, with: record) { try $0.write(to: $1) }
                }
                return
            }
        }
        if names.contains(Self.saved) {
            try move(entry.appendingPathComponent(Self.saved), entry.appendingPathComponent(Self.deleting))
        }
        // As `FileImportService.deleteBookPackage(_:)` does, for a folder that came in read-only (B340).
        SavedFile.forAll(in: entry, SavedFile.makeWritable)
        try files.removeItem(at: entry)
    }

    /// Directories never came from an index. A failure to enumerate the
    /// store must not be reported as an empty list.
    private func ids() throws -> [UUID] {
        guard try isDirectory(directory) else { return [] }
        return try files.contentsOfDirectory(atPath: directory.path).compactMap(UUID.init(uuidString:))
    }

    /// The names of the packages whose removal has reached no index yet. The list may still hold such a book, and a
    /// placeholder at its old place would keep it there for good (B173). The receipts aren't read: a damaged one
    /// tells just as well that its package is on the way out.
    /// - Throws: Why the store can't be read, which must not pass for "none".
    func packagesBeingRemoved() throws -> Set<String> {
        var packages: Set<String> = []
        for id in try ids() {
            do {
                let names = try files.contentsOfDirectory(atPath: folder(id).path)
                if names.contains(Self.pending) { packages.formUnion(names) }
            } catch CocoaError.fileReadNoSuchFile {
                // Recovered or erased since the store was listed.
            }
        }
        return packages.subtracting([Self.pending])
    }

    /// Before adoption or orphan repair. Cross the rename boundary only
    /// upon *positive* evidence. If saving fails the receipt stays for a
    /// retry. A damaged receipt is neither trusted nor discarded.
    /// Run the returned cleanup only once the repaired index is durable.
    func reconcile(_ index: inout Library) throws -> (() throws -> Void)? {
        var removed: [UUID] = []
        var recovered: [UUID] = []
        for id in try ids() {
            let entry = folder(id)
            guard (try? isDirectory(entry)) == true,
                  let names = try? files.contentsOfDirectory(atPath: entry.path) else { continue }
            if names.isEmpty { try? removeEmpty(entry); continue }
            if names.contains(Self.pending), let record = try? read(id, name: Self.pending) {
                let book = record.book
                if names == [Self.pending] {
                    try? finish(id, name: Self.pending)
                    continue
                }
                guard (try? isDirectory(entry.appendingPathComponent(book.tmbDirectoryName))) == true else { continue }
                if let row = index.books.first(where: { $0.id == book.id }),
                   row.tmbDirectoryName == book.tmbDirectoryName, row.folderPath == book.folderPath,
                   (try? isDirectory(row.packageDirectory(inDataDirectory: root))) == false {
                    index.removeBook(id: row.id)
                }
                removed.append(id)
            } else if names == [Self.saved], let record = try? read(id, name: Self.saved),
                      let path = record.returningTo, let book = try? restored(record, to: path),
                      (try? isDirectory(book.packageDirectory(inDataDirectory: root))) == true {
                if !index.books.contains(where: { $0.id == book.id }) {
                    guard !index.unreadableBookIDs.contains(book.id) else { continue }
                    index.books.append(book)
                }
                recovered.append(id)
            }
        }
        guard !removed.isEmpty || !recovered.isEmpty else { return nil }
        return {
            for id in removed { try commit(id) }
            for id in recovered { try finish(id) }
        }
    }

    /// Include the JSON, hidden sync pointer, edits, original files and
    /// transcripts. The sync backup size deliberately excludes some of them.
    private func size(_ entry: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard (try? isDirectory(entry)) == true,
              let walk = files.enumerator(at: entry, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var bytes: Int64 = 0
        for case let url as URL in walk {
            if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        return bytes
    }

    /// Never silently skip unreadable records or interrupted erases.
    func entries() throws -> [Entry] {
        try ids().compactMap { entry($0, sized: true) }
            .sorted { ($0.record?.removed ?? .distantFuture) > ($1.record?.removed ?? .distantFuture) }
    }

    /// One copy of each of `books` that has a whole one, for a merge that
    /// is to put them back: the latest that holds the book's files, which a
    /// placeholder removed after it must not hide. No sizes are read.
    func copies(of books: Set<UUID>) throws -> [Entry] {
        let found = try ids().compactMap { entry($0, sized: false) }
            .filter { $0.record.map { books.contains($0.book.id) } ?? false }
        return Dictionary(grouping: found) { $0.record?.book.id }.values.compactMap { copies in
            copies.max { ($0.hasFiles ? 1 : 0, $0.record?.removed ?? .distantPast) < ($1.hasFiles ? 1 : 0, $1.record?.removed ?? .distantPast) }
        }
    }

    /// What the directory of one removal holds, or nil once its package is
    /// back in the Library.
    private func entry(_ id: UUID, sized: Bool) -> Entry? {
        let entry = folder(id)
        guard (try? isDirectory(entry)) == true,
              let names = try? files.contentsOfDirectory(atPath: entry.path) else {
            return Entry(id: id, record: nil)
        }
        let pending = names.contains(Self.pending)
        let name = pending ? Self.pending : Self.saved
        let candidate = try? read(id, name: name)
        // The returned package is already in the Library. Its receipt
        // must survive until launch can finish saving the index.
        if names == [Self.saved], let candidate, let path = candidate.returningTo,
           let book = try? restored(candidate, to: path),
           (try? isDirectory(book.packageDirectory(inDataDirectory: root))) == true { return nil }
        let bytes = sized ? size(entry) : 0
        guard let candidate, Set(names) == [name, candidate.book.tmbDirectoryName],
              (try? isDirectory(entry.appendingPathComponent(candidate.book.tmbDirectoryName))) == true
        else { return Entry(id: id, record: nil, bytes: bytes) }
        let package = entry.appendingPathComponent(candidate.book.tmbDirectoryName)
        let inCloud = StoreFetch.isMissingFiles(package)
        let missing = !inCloud && !SyncPlaceholder.awaitsWebLoad(package)
            && !files.fileExists(atPath: package.appendingPathComponent(candidate.relativePath).path)
        return Entry(id: id, record: candidate, bytes: bytes, pending: pending, missingFile: missing, inCloud: inCloud)
    }
}
