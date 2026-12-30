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
    let writes = DispatchQueue(label: "com.textmouth.privateBook", qos: .utility)
    private let lastSave = OSAllocatedUnfairLock(initialState: Result<Void, Error>.success(()))

    /// Only temporary() may supply a directory.
    private init(directory: URL? = nil) {
        self.directory = directory
        package = directory?.appendingPathComponent("Book.tmb", isDirectory: true)
    }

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
            guard let book else { return }
            if let index { LibraryPersistenceService.saveBookInfo(for: book, contentIndex: index) }
            else { LibraryPersistenceService.saveBookInfo(for: book) }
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
    static func temporary(exclude: (URL) throws -> Void = excludeFromBackup) throws -> LibraryHome {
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
        try checkOwner(of: parent)
        let directory = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: mode)
        do {
            try exclude(directory)
            try checkOwner(of: directory)
            let fresh = URL(fileURLWithPath: directory.path, isDirectory: true)
            let status = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey, .volumeIsLocalKey])
            guard status.isExcludedFromBackup == true, status.volumeIsLocal == true,
                  !files.isUbiquitousItem(at: fresh) else { throw CocoaError(.fileWriteNoPermission) }
            let home = LibraryHome(directory: directory)
            if let package = home.package {
                try files.createDirectory(at: package, withIntermediateDirectories: false, attributes: mode)
            }
            return home
        } catch {
            // We own only this newly created, still empty folder.
            _ = rmdir(directory.path)
            throw error
        }
    }

    /// Protect all children, including files made later by the reader.
    private static func excludeFromBackup(_ directory: URL) throws {
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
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
