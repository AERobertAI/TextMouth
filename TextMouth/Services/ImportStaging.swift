import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// A package an import builds under a hidden name, `.import-<UUID>.tmb`,
/// before publishing it in a folder of the library (TODO S02).
///
/// It is built in this Mac's Import Staging folder
/// (`MachineLocalPaths.importStaging`) while the data directory is on that
/// folder's volume, and otherwise beside its destination, in the folder it
/// will be published in (FR02, `ImportScratchSpace`). A data directory in a
/// cloud folder then never uploads a package that is still being built, and
/// publishing is one rename on one volume either way.
///
/// Nothing in TextMouth treats a hidden directory as a book or a folder:
/// orphan adoption, folder adoption, and empty-folder cleanup all skip
/// hidden names. So every step of an import that can fail (copying, reading
/// the book's text or audio, writing bookInfo.json and reading it back)
/// works on a package no one else can see, and `publish()` renames it to
/// its final name, the single step that makes the book exist. `discard()`
/// removes it after a failure. A staged package that an interrupted import
/// (a crash or a forced quit) left behind is removed by the next import
/// that stages in the same folder; one that an earlier version left in a
/// library folder is removed by the next import into that folder.
///
/// While an import stages a book, the book's package name is the staged
/// package's name, and its `tmbDirectory` is the staged package, wherever
/// that is (`directory(ofStagedPackage:)`).
final class ImportStaging {
    /// What every staged package's name starts with (`PackageFileNames.stagedPackageNamePrefix`).
    static let namePrefix = PackageFileNames.stagedPackageNamePrefix
    /// What every staged package's name ends with.
    private static let nameSuffix = PackageFileNames.stagedPackageNameSuffix

    /// The staged package.
    let directory: URL
    /// Where `publish()` puts it: the package's final location.
    let destination: URL
    /// The home of the finished book: the listener's, or a private one with this book alone (FR131).
    private let finalHome: LibraryHome
    /// The home of the book while it is built here (`LibraryHome.staged(at:)`).
    let home: LibraryHome
    /// Whether `publish()` has renamed the package; `discard()` then does
    /// nothing.
    private(set) var isPublished = false

    /// The packages imports in this process are staging, by name, which the
    /// cleanup of abandoned ones leaves alone and through which a staged
    /// book finds its package. Imports normally run one at a time on the
    /// import queue, but tests and other callers can run them on other
    /// threads, so the record is locked.
    private static let inUse = NamesInUse()

    /// A staging location in `folder`, with a name no other import can
    /// choose, for a package to be published at `destination`.
    private init(destination: URL, folder: URL, home: LibraryHome) {
        self.destination = destination
        directory = folder.appendingPathComponent(Self.freshName(), isDirectory: true)
        finalHome = home
        self.home = home.staged(at: directory)
    }

    /// A staged package's name no other can have: `.import-`, a new UUID with
    /// this device's mark (`ImportScratchSpace.freshUUID()`), then `.tmb`.
    /// Replace Existing sets a replaced package aside under one before
    /// deleting it (ST04, `DuplicateReplacement`), so that a deletion stopped
    /// partway leaves only what every walk of the library passes over and the
    /// next import into its folder removes (`removeAbandoned(in:)`).
    static func freshName() -> String {
        "\(namePrefix)\(ImportScratchSpace.freshUUID())\(nameSuffix)"
    }

    /// The staged package's directory name, which a staged `Book` uses as
    /// its package name so that its `tmbDirectory` is this directory.
    var name: String { directory.lastPathComponent }

    // MARK: - Staging

    /// Stages an empty package for a book of `home` to be published at `destination`.
    /// The folder `destination` is in must already exist.
    static func makeEmpty(publishingTo destination: URL, in home: LibraryHome = .shared) throws -> ImportStaging {
        try reserve(publishingTo: destination, of: home) { staged in
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        }
    }

    /// Re-reading a sealed book always uses private device storage, which
    /// the `home` of a private book is already (FR131). A replacement must
    /// instead sit beside its original for an atomic swap.
    static func forProtection(of package: URL, in home: LibraryHome = .shared, reading: Bool) throws -> ImportStaging {
        let folder = reading && home == .shared ? MachineLocalPaths.importStaging : package.deletingLastPathComponent()
        return try reserve(publishingTo: package, in: folder, of: home) { staged in
            try FileManager.default.createDirectory(
                at: staged, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
        }
    }

    /// Copies every item the package at `source` holds, hidden ones
    /// included, into this staged package, as made by `makeEmpty`, so the
    /// staged package holds what a copy of the whole package would. The
    /// staged package exists before anything is copied, so the import
    /// names it to the step that copies, as every other import's copy is
    /// named (REV13). A copy that fails partway leaves what it copied for
    /// `discard()`; the source is never changed. What is locked or read-only
    /// in it is not in the staged package (B205, B340).
    func copyContents(of source: URL) throws {
        let items = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: [])
        for item in items {
            try FileManager.default.copyItem(at: item, to: directory.appendingPathComponent(item.lastPathComponent))
        }
        SavedFile.unlockAll(in: directory)
    }

    /// Copies the plain files of the package at `source` for a private home, and nothing else (FR131): no link, which could
    /// lead anywhere, and not the sync's pointer, by which the copy would pass for a book that the sync knows. Cancel is
    /// heard between two files. What is locked or read-only in it is not in the staged package.
    func copyPlainFiles(of source: URL) throws {
        for path in try FolderContents.allRegularFilePaths(in: source, keepsHidden: { $0 != StorePointer.fileName }) {
            try ImportCancellation.throwIfCancelled()
            let copy = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source.appendingPathComponent(path), to: copy)
        }
        SavedFile.unlockAll(in: directory)
    }

    /// Creates a staged package with `create`, in the folder
    /// `ImportScratchSpace` stages in, after removing any that interrupted
    /// imports left there. When that is this Mac's folder, the packages an
    /// earlier version left in the destination's own folder go too; that
    /// folder is listed with dataless files left in the cloud. The new name
    /// is marked in use before anything exists under it, so no other
    /// import's cleanup can take it. When `create` fails, whatever it made
    /// is removed.
    private static func reserve(
        publishingTo destination: URL,
        in chosen: URL? = nil,
        of home: LibraryHome = .shared,
        create: (URL) throws -> Void
    ) throws -> ImportStaging {
        let destinationFolder = destination.deletingLastPathComponent()
        let folder = chosen ?? ImportScratchSpace.stagingFolder(publishingTo: destination)
        if folder.standardizedFileURL.path != destinationFolder.standardizedFileURL.path {
            try ImportScratchSpace.prepareFolder(folder)
            DatalessFiles.withoutDownloading {
                _ = removeAbandoned(in: destinationFolder)
            }
        }
        let staging = ImportStaging(destination: destination, folder: folder, home: home)
        removeAbandoned(in: folder)
        inUse.insert(staging.name, at: staging.directory)
        do {
            try create(staging.directory)
        } catch {
            staging.discard()
            throw error
        }
        return staging
    }

    /// The package an import in this process is staging under the name
    /// `name`, wherever it is building it; nil for any other name. A staged
    /// book's `tmbDirectory` is found this way.
    static func directory(ofStagedPackage name: String) -> URL? {
        guard name.hasPrefix(namePrefix) else { return nil }
        return inUse.directory(named: name)
    }

    // MARK: - Finishing

    /// `book`, a book whose package is copied here to be changed, as it is in
    /// the copy, with its file `file`, a path inside the package. The reverse
    /// of `published(_:)`.
    func staged(_ book: Book, file: String) -> Book {
        var staged = book.inHome(home)
        staged.tmbDirectoryName = name
        staged.filePath = directory.appendingPathComponent(file).path
        return staged
    }

    /// `book`, described as it is inside this staged package, as it will be
    /// once published: named after the destination, with a file path inside
    /// the staged package moved to the same place inside the destination,
    /// and in the finished book's own home.
    func published(_ book: Book) -> Book {
        var published = book.inHome(finalHome)
        published.tmbDirectoryName = destination.lastPathComponent
        let stagedPrefix = directory.path + "/"
        if book.filePath.hasPrefix(stagedPrefix) {
            published.filePath = destination.path + "/" + book.filePath.dropFirst(stagedPrefix.count)
        }
        return published
    }

    /// Renames the staged package to its destination, which publishes the
    /// book. It never replaces anything: an item already at the destination
    /// makes it throw, and the staged package then stays for `discard()`.
    /// Its files are on the disk first, so a power cut leaves no book of
    /// empty files, which the sync would send to every device (B174).
    /// Only the empty package that a private home begins with makes way.
    func publish() throws {
        guard !isPublished else { return }
        try SavedFile.flushAllToDisk(at: directory)
        if finalHome != .shared { FolderContents.removeIfEmpty(destination) }
        try FileManager.default.moveItem(at: directory, to: destination)
        isPublished = true
        Self.inUse.remove(name)
    }

    /// Removes the staged package after a failure. Does nothing once the
    /// package is published, so callers can defer it unconditionally.
    func discard() {
        guard !isPublished else { return }
        Self.removeStagedPackage(at: directory)
        Self.inUse.remove(name)
    }

    /// A failed return swap can leave the only copy of a late save
    /// here. The password journal takes over the stage and its cleanup.
    func leaveForRecovery() {
        isPublished = true
        Self.inUse.remove(name)
    }

    // MARK: - Abandoned Packages

    /// Whether `name` is one an import gives its staged package:
    /// `.import-`, a UUID, then `.tmb` (`PackageFileNames.isStagedPackageName(_:)`).
    static func isStagedPackageName(_ name: String) -> Bool {
        PackageFileNames.isStagedPackageName(name)
    }

    /// Removes the staged packages interrupted imports left directly in
    /// `folder`: directories named as staged packages that no import in
    /// this process is building, and that no other Mac sharing the library
    /// may be building either (`ImportScratchSpace.isAbandoned(_:now:)`,
    /// B253). Only an import names a directory that way,
    /// and an interrupted import can never be resumed, so each is removed
    /// with everything inside it and the removal is logged, naming it by its
    /// path inside this Mac's TextMouth folder or the data directory
    /// (`ImportScratchSpace.loggablePath`). Returns how many were removed.
    @discardableResult
    static func removeAbandoned(in folder: URL, now: Date = Date()) -> Int {
        let fileManager = FileManager.default
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        var removed = 0
        for name in names where isStagedPackageName(name) && !inUse.contains(name) {
            let leftover = folder.appendingPathComponent(name, isDirectory: true)
            let values = try? leftover.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true,
                  ImportScratchSpace.isAbandoned(leftover, now: now),
                  !PasswordChangeJournal.awaitsCheck(name) else { continue }
            if removeStagedPackage(at: leftover) {
                removed += 1
                DiagnosticLog.event(
                    .import,
                    "IMPORT_STAGING_REMOVED: \(ImportScratchSpace.loggablePath(leftover)): left by an interrupted import"
                )
            }
        }
        return removed
    }

    /// Removes the staged package at `directory` with everything inside it,
    /// and reports whether it is gone. A package that lost its write
    /// permission partway (its folder or volume made read-only, or a test
    /// simulating one) would keep its files, so write permission is then
    /// given back to every directory in it, all of which an import created,
    /// locked files are unlocked, and the removal is tried once more.
    @discardableResult
    static func removeStagedPackage(at directory: URL) -> Bool {
        let fileManager = FileManager.default
        // A removal that succeeds, or finds nothing to remove, is done.
        if (try? fileManager.removeItem(at: directory)) != nil { return true }
        guard fileManager.fileExists(atPath: directory.path) else { return true }
        // Something inside refused to go: make everything removable, the
        // package itself first so that it can be listed, and try once more.
        SavedFile.unlock(directory)
        SavedFile.unlockAll(in: directory)
        do {
            try fileManager.removeItem(at: directory)
            return true
        } catch {
            DiagnosticLog.event(
                .import,
                "IMPORT_STAGING_LEFT: \(ImportScratchSpace.loggablePath(directory)): could not be removed: "
                    + error.localizedDescription
            )
            return false
        }
    }
}

/// The names, with their directories, shared by every thread that imports:
/// the staged packages (`ImportStaging`) or the extraction directories
/// (`ArchiveExtractionDirectory`) this process's imports are using, which
/// the cleanup of abandoned ones leaves alone.
final class NamesInUse: Sendable {
    /// Each name in use, with the directory it names.
    private let directories = OSAllocatedUnfairLock(initialState: [String: URL]())

    /// Marks `name`, the name of `directory`, in use.
    func insert(_ name: String, at directory: URL) {
        directories.withLock { $0[name] = directory }
    }

    /// Marks `name` no longer in use.
    func remove(_ name: String) {
        directories.withLock { $0[name] = nil }
    }

    /// Whether `name` is in use.
    func contains(_ name: String) -> Bool {
        directory(named: name) != nil
    }

    /// The directory `name` names while it is in use; nil otherwise.
    func directory(named name: String) -> URL? {
        directories.withLock { $0[name] }
    }
}
