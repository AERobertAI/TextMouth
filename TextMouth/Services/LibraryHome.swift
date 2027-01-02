import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// A library and its rows keep this identity even in a copy waiting on a queue.
/// Only the listener's home follows the data directory when it moves.
final class LibraryHome: Sendable, Equatable {
    static let shared = LibraryHome()
    let directory: URL?
    let package: URL?
    /// The folder that temporary() made, as the disk knows it. `remove()` takes no other, whatever has its name by then.
    private let identity: FileIdentity?
    let writes = DispatchQueue(label: "com.textmouth.privateBook", qos: .utility)
    private let lastSave = OSAllocatedUnfairLock(initialState: Result<Void, Error>.success(()))
    private let givenUp = OSAllocatedUnfairLock(initialState: false)

    /// Only temporary() may supply a directory, and only `staged(at:)` another package.
    private init(directory: URL? = nil, package: URL? = nil, identity: FileIdentity? = nil) {
        self.directory = directory
        self.package = package ?? directory?.appendingPathComponent("Book.tmb", isDirectory: true)
        self.identity = identity
    }

    /// This home for a book that an import still builds in the hidden package `staged` (`ImportStaging`): its caches go to
    /// the same private folder, and its paths lead into that package. The listener's home finds a staged package by name.
    func staged(at staged: URL) -> LibraryHome {
        directory.map { LibraryHome(directory: $0, package: staged) } ?? self
    }

    /// Whether the book of this home was given up, so that its files are going. Nothing that still works on the book tells
    /// anybody how it ended.
    var isGivenUp: Bool { givenUp.withLock { $0 } }

    /// The book of this private home is given up, before `remove()` takes its files.
    func giveUp() { givenUp.withLock { $0 = true } }

    /// Two private readers never share a writer.
    static func == (lhs: LibraryHome, rhs: LibraryHome) -> Bool { lhs === rhs }

    /// Machine-local caches use book IDs. Give each private reader its own
    /// folders beside the package, where a shared sweep cannot reach them.
    func localFolder(_ usual: URL) -> URL {
        directory?.appendingPathComponent(usual.lastPathComponent, isDirectory: true) ?? usual
    }

    /// Preserve the reader's size limit and format when moving its chapter cache.
    func readingTexts(_ cache: ReadingTextCache = .shared) -> ReadingTextCache {
        guard self != .shared else { return cache }
        return ReadingTextCache(
            folder: localFolder(MachineLocalPaths.readingTextCache), producer: cache.producer,
            minimumContentByteCount: cache.minimumContentByteCount, lifetime: cache.lifetime
        )
    }

    /// The reader and picture export use the same chapter map.
    func documentMaps(_ maps: FormattedDocumentMapCache = .shared) -> FormattedDocumentMapCache {
        self == .shared ? maps : FormattedDocumentMapCache(folder: localFolder(MachineLocalPaths.formattedDocumentMaps))
    }

    /// In the listener's home keep the existing index and checkpoint schedule.
    /// A private book needs just its record. Queue the value, never its model.
    func save(_ library: Library, updating book: Book? = nil, checkpoint: Bool = false, index: BookContentIndex? = nil) {
        if self == .shared {
            // The library is the listener's whatever `book` is, and is always saved. The journal of checkpoints takes
            // only an ID, which a private book can share with one of theirs.
            if checkpoint, let book, book.belongsToSharedLibrary {
                LibraryPersistenceService.saveReadingCheckpoint(library, of: book.id)
            } else {
                LibraryPersistenceService.save(library)
            }
            if let book { LibraryPersistenceService.saveBookInfo(for: book, contentIndex: index) }
            return
        }
        guard let row = library.books.first else { return }
        guard library.home == self, library.books.count == 1, row.home == self,
              book.map({ $0.home == self && $0.id == row.id }) ?? true else {
            DiagnosticLog.event(.storage, "Refused a record from another library") // l10n: no (a log line)
            writes.async { [self] in lastSave.withLock { $0 = .failure(CocoaError(.fileWriteNoPermission)) } }
            return
        }
        writes.async { [self] in
            let result = Result { try row.saveBookInfoThrowing(contentIndex: index) }
            if case .failure = result {
                DiagnosticLog.event(.storage, "Could not save a private book") // l10n: no (a log line)
            }
            lastSave.withLock { $0 = result }
        }
    }

    /// Wait before taking the package away, and surface any outstanding failure.
    func waitForSaves() throws {
        try writes.sync { try lastSave.withLock { try $0.get() } }
    }

    /// Writes `library` and waits for it: the listener's to its index, a private one to the record of its one book.
    /// - Returns: Whether the disk holds it now.
    func saveAndWait(_ library: Library) -> Bool {
        guard self != .shared else { return LibraryPersistenceService.saveAndWait(library) }
        save(library)
        return (try? waitForSaves()) != nil
    }

    /// Writes the record of `book` after every save of it that waits, and returns once the disk has it or the write has
    /// failed. Who has to know which reads the record. The content index stays as it is unless `index` takes its place.
    func saveRecordNow(_ book: Book, index: BookContentIndex? = nil) {
        guard self != .shared else {
            LibraryPersistenceService.saveBookInfo(for: book, contentIndex: index)
            LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
            return
        }
        save(Library(books: [book], home: self), updating: book, index: index)
        writePendingRecord(of: book.id)
    }

    /// Returns once the disk has the record of the book `bookID` as it was last saved, or that write has failed.
    func writePendingRecord(of bookID: UUID) {
        self == .shared ? LibraryPersistenceService.writePendingBookInfoNow(bookID: bookID) : writes.sync {}
    }

    /// Runs `body` while no record of this home is being written (`LibraryPersistenceService.betweenWrites(_:)`).
    func betweenWrites(_ body: () -> Void) {
        self == .shared ? LibraryPersistenceService.betweenWrites(body) : writes.sync(execute: body)
    }

    /// Reject the call before it can displace a pending save. Log no titles or paths.
    static func acceptsSharedWrite(_ allowed: Bool, from caller: StaticString = #function) -> Bool {
        guard !allowed else { return true }
        let message = "Refused private data in the shared writer at \(caller)" // l10n: no (a log line)
        DiagnosticLog.event(.storage, message)
        #if DEBUG
        if !TextMouthRuntime.current.isHostedTest { assertionFailure(message) }
        #endif
        return false
    }

    /// Never put temporary text in a moved library, a redirected folder or a backup.
    /// A fresh URL checks the exclusion from disk before we make even the package.
    static func temporary(exclude: (URL) throws -> Void = FolderContents.excludeFromBackup) throws -> LibraryHome {
        let files = FileManager.default
        let parent = MachineLocalPaths.temporaryBooks
        let location = DataDirectoryLocation(parent)
        let user = DataDirectoryLocation(TextMouthRuntime.current.homeDirectory)
        guard location.real.path == user.relocating(location.named.path, to: user.real),
              DataDirectoryOverlap(source: DataDirectoryLocation(TextMouthPaths.root), destination: location) == nil
        else { throw CocoaError(.fileWriteNoPermission) }

        let mode: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: mode)
        // One that was there keeps the mode it has, and would refuse every book from now on.
        try files.setAttributes(mode, ofItemAtPath: parent.path)
        // Out of backups as a whole, so that nothing in it depends on an exclusion of its own.
        try FolderContents.excludeFromBackup(parent)
        try checkOwner(of: parent)
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: mode)
        do {
            try exclude(directory)
            let identity = try privateIdentity(of: directory)
            let home = LibraryHome(directory: directory, identity: identity)
            if let package = home.package {
                try files.createDirectory(at: package, withIntermediateDirectories: false, attributes: mode)
            }
            return home
        } catch {
            // We own only this newly created, still empty folder.
            FolderContents.removeIfEmpty(directory)
            throw error
        }
    }

    /// What the disk knows `directory` as, once it has shown to be a private home: the owner's alone, on this device, and
    /// out of every backup and of iCloud. A fresh URL asks the disk, not what an earlier look remembers.
    private static func privateIdentity(of directory: URL) throws -> FileIdentity {
        try checkOwner(of: directory)
        let fresh = URL(fileURLWithPath: directory.path, isDirectory: true)
        let status = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey, .volumeIsLocalKey])
        guard status.isExcludedFromBackup == true, status.volumeIsLocal == true,
              !FileManager.default.isUbiquitousItem(at: fresh) else { throw CocoaError(.fileWriteNoPermission) }
        guard let identity = FileIdentity(itemAt: directory) else { throw CocoaError(.fileReadUnknown) }
        return identity
    }

    /// The home that an earlier run made in `directory`, for the start that opens its book again (FR131). It has to be a
    /// folder directly among the temporary books that passes every check of a new home, with its package in it.
    /// Nothing is made or changed on the disk.
    static func reopened(at directory: URL) throws -> LibraryHome {
        guard directory.deletingLastPathComponent().standardizedFileURL.path
                == MachineLocalPaths.temporaryBooks.standardizedFileURL.path else { throw CocoaError(.fileReadNoPermission) }
        let identity = try privateIdentity(of: directory)
        let home = LibraryHome(directory: directory, identity: identity)
        guard let package = home.package, FolderContents.isFolder(package) else { throw CocoaError(.fileReadNoSuchFile) }
        return home
    }

    /// What the name of a home on its way out starts with. A stop can leave such a folder, which holds nobody's book.
    static let removalPrefix = ".removing-" // l10n: no (a folder's name on disk)

    /// Takes a private home off the disk, with its book, its caches and all that an import left in it, once its last save is over.
    ///
    /// Nothing tells it a path. It takes the one folder that temporary() made for this home, and only while that is still the
    /// folder there: a link or another folder that has the name by now stays as it is, and so does all that a link inside leads
    /// to. The folder is renamed first. So nothing can slip into its place between the look and the removal, and what a stop
    /// leaves can't pass for a book. The listener's own home never goes.
    ///
    /// An empty file keeps the folder's name until the next start (`removeLeftovers(madeBefore:keeping:)`). Whatever still
    /// works on the book, a cache that is written late or a job that hears of the end too late, makes the folders it needs,
    /// and would make this one again with the book's words in it. Under a file nothing can be made. Should one be made in the
    /// instant before the file, it has no mark of a changed book, and the next start clears it.
    /// - Returns: Whether this call took it away.
    @discardableResult
    func remove() -> Bool {
        guard let directory, let identity else { return false }
        writes.sync {}
        return Self.remove(directory, known: identity, keepingName: true)
    }

    /// Takes `directory` off the disk while it is still the item that `identity` names, by the steps that `remove()` describes.
    private static func remove(_ directory: URL, known identity: FileIdentity, keepingName: Bool) -> Bool {
        let leaving = directory.deletingLastPathComponent()
            .appendingPathComponent(Self.removalPrefix + UUID().uuidString, isDirectory: true)
        guard FileIdentity(itemAt: directory) == identity,
              SavedFile.renameWithoutReplacing(directory.path, leaving.path) == 0 else { return false }
        guard FileIdentity(itemAt: leaving) == identity else {
            // Another took the name between the look and the rename, and gets it back.
            _ = SavedFile.renameWithoutReplacing(leaving.path, directory.path)
            return false
        }
        if keepingName {
            try? Data().write(to: URL(fileURLWithPath: directory.path, isDirectory: false), options: .withoutOverwriting)
        }
        // A failure would be logged with the name of a file, which can be the book's title.
        return DiagnosticLog.$protectedBookID.withValue(UUID()) { ImportStaging.removeStagedPackage(at: leaving) }
    }

    /// Takes off the disk the folders that earlier runs of TextMouth left among the temporary books and that hold nothing
    /// the listener would miss (FR131): one on its way out (`removalPrefix`), and one that `keeps` doesn't vouch for, such
    /// as the book of an import that was cut off or a book that nobody changed.
    ///
    /// Only real folders directly in `MachineLocalPaths.temporaryBooks` that were made before `launch` go: a link stays,
    /// with what it leads to, and so does the folder of an import that this run has begun. The empty files that kept the
    /// names of homes go with them (`remove()`). Call it as the app starts.
    /// - Returns: How many folders went.
    @discardableResult
    static func removeLeftovers(madeBefore launch: Date, keeping keeps: (URL) -> Bool) -> Int {
        let files = FileManager.default
        let parent = MachineLocalPaths.temporaryBooks
        var removed = 0
        for name in (try? files.contentsOfDirectory(atPath: parent.path)) ?? [] {
            let directory = parent.appendingPathComponent(name, isDirectory: true)
            // Read without following a link, so a link is no folder here.
            guard let attributes = try? files.attributesOfItem(atPath: directory.path),
                  let made = attributes[.creationDate] as? Date, made < launch else { continue }
            switch attributes[.type] as? FileAttributeType {
            case .typeRegular? where attributes[.size] as? Int == 0 && UUID(uuidString: name) != nil:
                try? files.removeItem(at: directory)
            case .typeDirectory? where name.hasPrefix(removalPrefix) || !keeps(directory):
                if let identity = FileIdentity(itemAt: directory), remove(directory, known: identity, keepingName: false) {
                    removed += 1
                }
            default: continue
            }
        }
        return removed
    }

    /// Creation attributes do not change an existing folder.
    private static func checkOwner(of directory: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? NSNumber == NSNumber(value: geteuid()),
              attributes[.posixPermissions] as? NSNumber == 0o700 else { throw CocoaError(.fileWriteNoPermission) }
    }

    /// A relocated source can supply its name, never a path outside our package.
    func sourcePath(_ path: String) -> String {
        guard let package else { return path }
        let name = (path as NSString).lastPathComponent
        guard !["", ".", "..", "/"].contains(name) else { return package.path }
        return package.appendingPathComponent(name).path
    }
}
