import Foundation
import TextMouthBase
import TextMouthParsers

/// Central path manager for the ~/.TextMouth directory structure.
/// The location is configurable — stored in the preferences as the bootstrap
/// source (since we need to know where to look before we can read
/// config.json). The default is .TextMouth in the home directory that
/// `TextMouthRuntime` supplies: the user's real home in the app, and the
/// process's sandbox under hosted tests.
enum TextMouthPaths {

    /// Name of the data directory inside a home directory.
    static let dataDirectoryName = ".TextMouth"

    /// The default data directory inside `home`.
    static func defaultRoot(in home: URL) -> URL {
        #if os(iOS)
        // On iOS, `home` is the app's container, whose top level is not a
        // place to write: Apple documents Documents, Library, and tmp. The
        // library goes in Library/Application Support, backed up and hidden
        // from the Files app, so library.json and the book packages cannot be
        // touched by a stray flick there. The folder keeps its name with the
        // dot: `legacyApplicationSupportDirectory(in:)` names
        // Library/Application Support/TextMouth, without it, and the legacy
        // migration would read a library there as an old one.
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(dataDirectoryName, isDirectory: true)
        #else
        home.appendingPathComponent(dataDirectoryName, isDirectory: true)
        #endif
    }

    /// The default location: .TextMouth in this process's home directory,
    /// which is the user's real home in the app and the sandbox under
    /// hosted tests.
    static var defaultRoot: URL {
        defaultRoot(in: TextMouthRuntime.current.homeDirectory)
    }

    // MARK: - Root

    /// The data directory a process with `runtime` starts with: the custom
    /// location when one is in use (see `customRootPath(for:)`), otherwise
    /// the default location in the runtime's home.
    ///
    /// The storage generation's first root comes from here
    /// (`StorageBoundary.shared`), so this is where a custom location that
    /// moved is found again, before anything reads or writes the data
    /// directory (FR02): when its path is missing but its bookmark leads to
    /// a folder holding this library under another path, as after a rename
    /// or a remount under another name, that folder is the data directory,
    /// and the preferences name it from now on. Whether the library there
    /// can be used is the library model's launch check.
    static func root(for runtime: TextMouthRuntime) -> URL {
        guard let customPath = customRootPath(for: runtime) else {
            return defaultRoot(in: runtime.homeDirectory)
        }
        // Named as a folder, so no lstat(2) decides it: a folder above the library
        // may be dataless, and a stat on the main thread would download it.
        let named = URL(fileURLWithPath: customPath, isDirectory: true)
        let check = DataDirectoryCheck.of(root: named, preferences: runtime.preferences, runtime: runtime)
        guard let relocated = check.relocatedLibrary()?.folder else { return named }
        #if os(macOS)
        // Terminal may follow the bookmark, but only an app launch may
        // update the location in preferences or log the move.
        if TextMouthRuntime.isTerminalCommand { return relocated }
        #endif
        let line = recordRelocation(from: named, to: relocated, in: runtime.preferences)
        // Logged on a later turn of the main queue: a log line names paths
        // relative to the data directory, and the storage generation that
        // knows the data directory may be resolving its root right now.
        DispatchQueue.main.async {
            DiagnosticLog.event(.storage, line)
        }
        return relocated
    }

    /// Makes `newRoot`, where the bookmark found the data directory last
    /// named `oldRoot`, the data directory the preferences name, with a
    /// fresh bookmark of it (FR02). Returns the debug log line saying so,
    /// for the caller to write when it safely can.
    static func recordRelocation(from oldRoot: URL, to newRoot: URL, in preferences: UserDefaults) -> String {
        DataDirectoryPreferences.customPath.write(newRoot.path, to: preferences)
        DataDirectoryPreferences.bookmark.write(DataDirectoryPreferences.makeBookmark(of: newRoot), to: preferences)
        return "DATA_DIRECTORY_FOUND: \(DataDirectoryPaths.shortName(of: oldRoot)) was missing; its bookmark " // l10n: no (debug log text)
            + "found the library at \(DataDirectoryPaths.shortName(of: newRoot)), which is the data directory now" // l10n: no (debug log text)
    }

    /// The active data directory of this process: the root of the current
    /// storage generation (TODO S04). It starts where `root(for:)` says and
    /// changes only when a data-directory move publishes its copy
    /// (`moveDataDirectory`), never because the preference changed.
    static var root: URL {
        StorageBoundary.shared.current.root
    }

    /// Set a custom data directory path. Pass nil to reset to default.
    ///
    /// Beside the path it records a bookmark of the folder, which finds the
    /// folder again after it is renamed or its drive mounts under another
    /// name, and the identity of the library the folder holds, so a folder
    /// that only has the right name is never taken for this library (FR02).
    /// A custom location always exists before it is set: a move publishes
    /// its copy first, and choosing a library points at an existing one. A
    /// folder holding no identity yet leaves none expected; the library
    /// model records it when the library opens.
    /// - Parameters:
    ///   - url: The new data directory, or nil for the default location.
    ///   - preferences: The store holding the setting: this process's
    ///     preferences unless a test passes its own.
    static func setCustomRoot(_ url: URL?, in preferences: UserDefaults = TextMouthRuntime.current.preferences) {
        DataDirectoryPreferences.customPath.write(url?.path, to: preferences)
        DataDirectoryPreferences.bookmark.write(url.flatMap(DataDirectoryPreferences.makeBookmark), to: preferences)
        let identity = DataDirectoryPreferences.identity(in: url ?? defaultRoot)
        DataDirectoryPreferences.expectedIdentity.write(identity?.id, to: preferences)
    }

    /// The currently configured path as a string (for display)
    static var rootPath: String {
        root.path
    }

    /// Whether this process uses a custom (non-default) data directory.
    static var isCustomPath: Bool {
        customRootPath(for: .current) != nil
    }

    /// The custom data directory a process with `runtime` uses, or nil when
    /// it uses the default location.
    ///
    /// The app uses the location the user chose, when the preferences hold
    /// one; an empty path counts as none, as it always has. A process
    /// hosting tests always starts at the default location in its sandbox
    /// and ignores a custom one, even one a test sets through
    /// `setCustomRoot`, so hosted startup, migrations, cache maintenance,
    /// and the background saves and logs that follow the root never leave
    /// the sandbox. Only a move a test publishes, into a folder of its own,
    /// takes the root elsewhere, until the test puts it back.
    private static func customRootPath(for runtime: TextMouthRuntime) -> String? {
        guard !runtime.isHostedTest,
              let path = DataDirectoryPreferences.customPath.read(from: runtime.preferences),
              !path.isEmpty else {
            return nil
        }
        return path
    }

    // MARK: - Subdirectories

    /// The name of the folder of books inside the data directory.
    static let libraryFolderName = "Library" // l10n: no (a folder's name on disk)

    static var libraryDir: URL {
        root.appendingPathComponent(libraryFolderName, isDirectory: true)
    }

    /// The name of the folder inside the data directory that holds this
    /// device's own sync files (FR43): its device file, clock, registers,
    /// baseline, and outbox, in a folder per store.
    static let syncFolderName = "Sync" // l10n: no (a folder's name on disk)

    /// The folder of this device's own sync files, in the data directory;
    /// nothing is made there until a sync folder is chosen (rule R1).
    static var syncDir: URL {
        root.appendingPathComponent(syncFolderName, isDirectory: true)
    }

    /// The name of the folder of logs inside the data directory.
    static let logsFolderName = "Logs" // l10n: no (a folder's name on disk)

    /// The folder the diagnostic logs are written to now (`logDestination`):
    /// the data directory's Logs folder, or this Mac's
    /// ~/Library/Logs/TextMouth.
    static var logsDir: URL {
        logDestination.folder
    }

    static var configFile: URL {
        root.appendingPathComponent("config.json")
    }

    /// The person's own interface lines (FR39), beside config.json: written only by Edit Interface Text… on the Mac
    /// (and by the person), never by a launch, a sync, or a move of the data directory.
    static var interfaceTextFile: URL {
        root.appendingPathComponent(interfaceTextFileName)
    }

    /// The file of own interface lines' name in the data directory.
    static let interfaceTextFileName = "interface_text.json" // l10n: no (a file's name on disk)

    static var libraryIndexFile: URL {
        root.appendingPathComponent("library.json")
    }

    /// The books whose package records hold reading checkpoints newer than
    /// library.json (PERF15): written while library.json waits to take a
    /// checkpoint, removed once it has, and read at launch to take those
    /// positions from the records after a crash.
    static var readingCheckpointsFile: URL {
        root.appendingPathComponent("reading-checkpoints.json")
    }

    static var substitutionsFile: URL {
        root.appendingPathComponent("substitutions.json")
    }

    static var readingStatsFile: URL {
        root.appendingPathComponent("reading_stats.json")
    }

    // MARK: - Where the Logs Go

    /// The main diagnostic log (`DiagnosticLog.File.debug`), which names
    /// every log file, in the folder lines go to now.
    static var debugLogFile: URL {
        DiagnosticLog.File.debug.url
    }

    /// Where the diagnostic logs are written now, and why there: under
    /// Storage settings' choice, in the data directory in use, as the app's
    /// log writer resolves it for every line (`LogWriter.Environment.app`).
    static var logDestination: LogDestination {
        LogWriter.Environment.app.destination
    }

    /// Where the logs would go under `location`, with the data directory in
    /// use and this Mac's Logs folder as they are now: what Storage settings
    /// show for the choice on screen.
    static func logDestination(for location: LogLocation) -> LogDestination {
        LogWriter.Environment.app.destination(for: location)
    }

    /// The folder Storage settings' Show Logs in Finder opens under
    /// `location`: the one lines go to now, this Mac's Logs folder made
    /// first when it is missing, as before the first line written there. A
    /// folder in the data directory is never made: the resolution names the
    /// data directory's Logs folder only while it is there.
    static func preparedLogsFolder(for location: LogLocation) -> URL {
        let destination = logDestination(for: location)
        if destination.reason.isThisMac {
            // A folder that can't be made is reported when Finder can't open it.
            try? LogWriter.makeThisMacsFolder(destination.folder)
        }
        return destination.folder
    }

    /// The one resolution of the logs' folder (the user's decision of
    /// October 3), with everything it depends on given, so tests can give
    /// their own; every log line's folder is resolved here.
    ///
    /// - `machine`: this Mac's Logs folder, `thisMacsFolder`.
    /// - `dataDirectory`: the Logs folder inside `dataDirectory`, while the
    ///   library model has not found the data directory unavailable
    ///   (`isUnavailable`) and that folder is there. Otherwise this Mac's
    ///   Logs folder, with the reason, until the data directory's can take
    ///   lines again. Nothing is made here: the data directory's Logs folder
    ///   is made with its other folders (`ensureDirectoryStructure`), so a
    ///   line never brings back a data directory that is gone (FR02).
    ///
    /// Reads metadata only, never downloading anything, since it runs for
    /// every line and on the main thread for Storage settings.
    static func logDestination(
        for location: LogLocation,
        dataDirectory: URL,
        thisMacsFolder: URL,
        isUnavailable: (URL) -> Bool
    ) -> LogDestination {
        guard location == .dataDirectory else {
            return LogDestination(folder: thisMacsFolder, reason: .thisMac)
        }
        let fallback = { (why: LogFallback) in LogDestination(folder: thisMacsFolder, reason: .fallback(why)) }
        guard !isUnavailable(dataDirectory) else {
            return fallback(.libraryUnavailable)
        }
        let logs = dataDirectory.appendingPathComponent(logsFolderName, isDirectory: true)
        switch DatalessFiles.withoutDownloading({ FolderState(of: logs) }) {
        case .folder:
            return LogDestination(folder: logs, reason: .dataDirectory)
        case .missing:
            // Either the Logs folder or the data directory itself is gone.
            let isDataDirectoryThere = DatalessFiles.withoutDownloading { FolderState(of: dataDirectory).isFolder }
            return fallback(isDataDirectoryThere ? .logsFolderMissing : .dataDirectoryMissing)
        case .notAFolder:
            return fallback(.logsFolderUnusable("it is a file, not a folder"))
        case .unreadable(let reason):
            return fallback(.logsFolderUnusable(reason))
        case .onlyInCloud:
            return fallback(.logsFolderUnusable("it is only in the cloud"))
        }
    }

    // MARK: - TMB Package Helpers

    /// Generate a collision-resistant .tmb package name,
    /// `<title>-<author>-<timestamp>-<uuid>.tmb`.
    /// The UUID prevents same-title imports created within the same second from
    /// sharing a directory and silently pointing at one another's book file.
    ///
    /// The name stays within one file name's limit (`FileNameLength.limit`,
    /// B44) whatever the title and author. Its ending, the timestamp and UUID
    /// that keep it unique, is never cut; the title and author share what the
    /// ending and the hyphen between them leave (`nameParts(title:author:sharing:)`),
    /// 202 bytes and units with a ten-digit timestamp. Sixty characters of ASCII
    /// each, the most `sanitizeForFilename` keeps of a part, take 120 of them,
    /// so such a name is never cut and comes out as it always has.
    static func tmbName(title: String, author: String, dateAdded: Date, bookID: UUID) -> String {
        let ending = "-\(Int(dateAdded.timeIntervalSince1970))-\(bookID.uuidString.lowercased()).tmb"
        let parts = nameParts(
            title: sanitizeForFilename(title),
            author: sanitizeForFilename(author),
            sharing: FileNameLength.limit - FileNameLength(of: "-" + ending)
        )
        return "\(parts.title)-\(parts.author)\(ending)"
    }

    /// The name of `book`'s own package in the library folder at `folder`:
    /// the one that an earlier run left there, or else the one `tmbName`
    /// gives. An older TextMouth cut a long title and author elsewhere (B44),
    /// so a package it left half-made is known by its ending, the book's ID,
    /// which no other book's has (B84); never `shared`, a package that several
    /// books use. A folder that can't be listed without a download, or at
    /// all, gives the usual name.
    static func ownTMBName(of book: Book, in folder: URL, besides shared: String? = nil) -> String {
        let usual = tmbName(title: book.title, author: book.author, dateAdded: book.dateAdded, bookID: book.id)
        let names = DatalessFiles.withoutDownloading { try? FileManager.default.contentsOfDirectory(atPath: folder.path) } ?? []
        guard !names.contains(usual) else { return usual }
        return names.filter { $0 != shared && $0.hasSuffix("-\(book.id.uuidString.lowercased()).tmb") }.min() ?? usual
    }

    /// Full path to a .tmb package in a given folder of the library at `library`, this one's own if none is named.
    /// The top level adds no part of its own: an empty one would double the slash in a path that a row keeps.
    static func tmbPath(folderPath: String, tmbName: String, in library: URL = libraryDir) -> URL {
        let folder = folderPath.isEmpty ? library : library.appendingPathComponent(folderPath, isDirectory: true)
        return folder.appendingPathComponent(tmbName, isDirectory: true)
    }

    /// Path to the book file inside a .tmb package
    static func bookFilePath(in tmbDir: URL, originalFileName: String) -> URL {
        tmbDir.appendingPathComponent(originalFileName)
    }

    /// `PackageFileNames.bookInfoFileName`.
    static let bookInfoFileName = PackageFileNames.bookInfoFileName

    /// Path to bookInfo.json inside a .tmb package
    static func bookInfoPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(bookInfoFileName)
    }

    /// `PackageFileNames.contentIndexFileName`.
    static let contentIndexFileName = PackageFileNames.contentIndexFileName

    /// Path to the content index inside a .tmb package
    static func contentIndexPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(contentIndexFileName)
    }

    /// `PackageFileNames.removedFromLibraryMarkerName`.
    static let removedFromLibraryMarkerName = PackageFileNames.removedFromLibraryMarkerName

    /// Path to that removal marker inside a .tmb package
    static func removedFromLibraryMarkerPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(removedFromLibraryMarkerName)
    }

    /// `PackageFileNames.contentMarkdownFileName`.
    static let contentMarkdownFileName = PackageFileNames.contentMarkdownFileName

    /// Path to the cached Markdown content file inside a .tmb package
    static func contentMarkdownPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(contentMarkdownFileName)
    }

    /// `PackageFileNames.transcriptFileName`.
    static let transcriptFileName = PackageFileNames.transcriptFileName

    /// `PackageFileNames.keptTextCopyMarker`.
    static let keptTextCopyMarker = PackageFileNames.keptTextCopyMarker

    /// `PackageFileNames.isKeptTextCopy(_:)`.
    static func isKeptTextCopy(_ name: String) -> Bool {
        PackageFileNames.isKeptTextCopy(name)
    }

    /// Path to the transcript inside a .tmb package
    static func transcriptPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(transcriptFileName)
    }

    /// `PackageFileNames.transcriptBeforeCleanupFileName`.
    static let transcriptBeforeCleanupFileName = PackageFileNames.transcriptBeforeCleanupFileName

    /// Path to the transcript kept before a cleanup inside a .tmb package
    static func transcriptBeforeCleanupPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(transcriptBeforeCleanupFileName)
    }

    /// `PackageFileNames.pictureDescriptionsFileName`.
    static let pictureDescriptionsFileName = PackageFileNames.pictureDescriptionsFileName

    /// Path to the picture descriptions inside a .tmb package
    static func pictureDescriptionsPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(pictureDescriptionsFileName)
    }

    /// `PackageFileNames.pictureDescriptionsBeforeDescribingFileName`.
    static let pictureDescriptionsBeforeDescribingFileName = PackageFileNames.pictureDescriptionsBeforeDescribingFileName

    /// Path to the picture descriptions kept before the book was described
    /// again inside a .tmb package
    static func pictureDescriptionsBeforeDescribingPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(pictureDescriptionsBeforeDescribingFileName)
    }

    /// `PackageFileNames.isPictureDescriptionsFile(_:)`.
    static func isPictureDescriptionsFile(_ name: String) -> Bool {
        PackageFileNames.isPictureDescriptionsFile(name)
    }

    /// `PackageFileNames.isTranscriptFile(_:)`.
    static func isTranscriptFile(_ name: String) -> Bool {
        PackageFileNames.isTranscriptFile(name)
    }

    /// `PackageFileNames.podcastChaptersFileName`.
    static let podcastChaptersFileName = PackageFileNames.podcastChaptersFileName

    /// Path to a podcast episode's chapters inside a .tmb package
    static func podcastChaptersPath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(podcastChaptersFileName)
    }

    /// Name of the podcast chapters set aside while edits of the episode's
    /// audio are saved in its file, whose times the chapters no longer fit.
    /// Undoing every edit and saving brings the original audio back, and
    /// the chapters come back with it (`LibraryViewModel.restorePodcastChapters`).
    /// Hidden, so it is never taken for the book's own content
    /// (`FileImportService.isPackageContentName`), and removed with the
    /// audio that made it, as the chapters are
    /// (`FeedItemPackage.removeWhatTheFileMade`).
    static let podcastChaptersSetAsideFileName = ".podcastChapters.unedited.json"

    /// Path to the podcast chapters set aside inside a .tmb package
    /// (`podcastChaptersSetAsideFileName`).
    static func podcastChaptersSetAsidePath(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(podcastChaptersSetAsideFileName)
    }

    /// `PackageFileNames.cachedAudioFolderName`.
    static let cachedAudioFolderName = PackageFileNames.cachedAudioFolderName

    /// Path to the per-book cached audio directory inside a .tmb package
    static func cachedAudioDir(in tmbDir: URL) -> URL {
        tmbDir.appendingPathComponent(cachedAudioFolderName, isDirectory: true)
    }

    // MARK: - Directory Setup

    /// Creates the data directory's folders where that is safe; every writer
    /// of the data directory's own files calls it first. Safe to call any
    /// number of times.
    ///
    /// - The default location is created when missing, with its folders, as
    ///   on a first launch, and the library created there is given its
    ///   identity at once (`LibraryIdentity`).
    /// - A custom location is never created, nor any folder above it (FR02).
    ///   It always exists before it is set: a move publishes its folder
    ///   first, and choosing a library points at an existing one. A missing
    ///   one is an unplugged drive, a signed-out cloud service, or a folder
    ///   that was removed, and creating it would make a new, empty library
    ///   in its place. Only folders inside it are created.
    /// - Nothing is created while the library model has found the data
    ///   directory unavailable (`DataDirectoryGate`).
    /// - Throws: `DataDirectoryUnavailableError` when the data directory
    ///   can't be written into now, or the file system's error.
    static func ensureDirectoryStructure() throws {
        let root = self.root
        try ensureDirectoryStructure(at: root, isDefaultLocation: isDefaultLocation(root))
    }

    /// `ensureDirectoryStructure()` for the data directory at `root`, which
    /// is the default location when `isDefaultLocation`: separate so tests
    /// can lay out folders of their own.
    static func ensureDirectoryStructure(at root: URL, isDefaultLocation: Bool) throws {
        let fileManager = FileManager.default
        if isDefaultLocation {
            guard !DataDirectoryGate.isClosed(root) else { throw DataDirectoryUnavailableError(root: root) }
            if !fileManager.fileExists(atPath: root.path) {
                try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
                // A new library: it is given its identity as it is created.
                _ = try? LibraryIdentity.adopt(in: root)
            }
        } else {
            try requireExistingDataDirectory(root)
        }
        // The data directory's own folders, each directly inside it: its
        // books, and its logs, which the log writer never makes itself.
        for name in [libraryFolderName, logsFolderName] {
            try createFolders([name], inside: root)
        }
    }

    /// Creates the library subfolder `folderPath`, with any folder above it
    /// inside the data directory, which must exist already (FR02): nothing
    /// is created outside it, and nothing while the library model has found
    /// it unavailable.
    /// Set `followingLinks` to false for folder names from an outside
    /// source, such as a feed title or a group in an OPML file.
    /// - Throws: `DataDirectoryUnavailableError` when the data directory is
    ///   missing or unavailable, or the file system's error.
    static func ensureLibrarySubfolder(_ folderPath: String, followingLinks: Bool = true) throws {
        guard BookFolder.isValidLibraryPath(folderPath) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        guard !folderPath.isEmpty else { return }
        let root = self.root
        try requireExistingDataDirectory(root)
        // A name starting with a combining mark can turn a slash into
        // part of a longer Character. The file system always splits on
        // the slash byte. Visit every directory, including its link check.
        let components = folderPath.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
        try createFolders([libraryFolderName] + components, inside: root, followingLinks: followingLinks)
    }

    /// Creates the folders named by `components`, each inside the one
    /// before, inside the existing folder `base`, one level at a time: a
    /// `base` that vanishes meanwhile, as an unplugged drive does, makes
    /// this fail instead of reappearing, with nothing created above it. A
    /// folder already there, or made by another writer first, is kept; a
    /// file with a folder's name fails with the file system's reason.
    private static func createFolders(_ components: [String], inside base: URL, followingLinks: Bool = true) throws {
        var folder = base
        for component in components {
            folder.appendPathComponent(component, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Check before descending, including a folder another
                // process just made. A linked leaf is unsafe too, since
                // a download could later be written through it.
                if followingLinks {
                    guard folder.isFolder else { throw error }
                } else {
                    var status = stat()
                    guard lstat(folder.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else { throw error }
                }
            }
        }
    }

    /// Whether the data directory at `root` is the default location.
    static func isDefaultLocation(_ root: URL) -> Bool {
        root.standardizedFileURL.path == defaultRoot.standardizedFileURL.path
    }

    /// Whether the data directory in use is one the library model found
    /// unavailable, so nothing may be read from it or written into it (FR02).
    static var isDataDirectoryUnavailable: Bool {
        DataDirectoryGate.isClosed(root)
    }

    /// Throws unless the data directory at `root` is an existing folder whose
    /// gate is open: the condition for creating anything inside it.
    private static func requireExistingDataDirectory(_ root: URL) throws {
        guard !DataDirectoryGate.isClosed(root), root.isFolder else {
            throw DataDirectoryUnavailableError(root: root)
        }
    }

    /// Renames a library folder's directory to another spelling of the same
    /// name: a capitalization change on a case-insensitive volume, or a
    /// Unicode normalization change. Only the last component may differ, so
    /// both paths share a parent. Returns false when the folder has no
    /// directory yet and there is nothing to rename.
    ///
    /// A direct rename works on APFS, but some Foundation versions refuse a
    /// case-only move because the destination "already exists", and some
    /// file systems accept one without changing the stored name. The parent
    /// listing is therefore checked afterwards, and the rename falls back to
    /// two steps through a hidden temporary sibling, which a stop between
    /// them leaves for the next launch (`undoStoppedRespellings(in:)`).
    /// Tests pass false for `tryingDirectRenameFirst` to exercise that
    /// fallback on volumes where the direct rename always works.
    @discardableResult
    static func respellLibrarySubfolder(
        from oldPath: String,
        to newPath: String,
        tryingDirectRenameFirst: Bool = true
    ) throws -> Bool {
        guard !oldPath.isEmpty, !newPath.isEmpty,
              BookFolder.isValidLibraryPath(oldPath),
              BookFolder.isValidLibraryPath(newPath) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let fileManager = FileManager.default
        let source = libraryDir.appendingPathComponent(oldPath, isDirectory: true)
        let destination = libraryDir.appendingPathComponent(newPath, isDirectory: true)
        guard fileManager.fileExists(atPath: source.path) else { return false }

        let parent = destination.deletingLastPathComponent()
        let newName = destination.lastPathComponent
        // Swift's == is case-sensitive but ignores normalization form, which
        // is exactly the difference a listing may legitimately keep.
        let listingShowsNewName = {
            (try? fileManager.contentsOfDirectory(atPath: parent.path))?.contains(newName) ?? false
        }

        if tryingDirectRenameFirst,
           (try? fileManager.moveItem(at: source, to: destination)) != nil,
           listingShowsNewName() {
            return true
        }

        let temporary = parent.appendingPathComponent(respellingPrefix + source.lastPathComponent, isDirectory: true)
        try fileManager.moveItem(at: source, to: temporary)
        do {
            try fileManager.moveItem(at: temporary, to: destination)
        } catch {
            // Restore the original name before reporting the failure.
            try? fileManager.moveItem(at: temporary, to: source)
            throw error
        }
        return true
    }

    /// What the hidden name begins with that a folder has between the two
    /// steps of `respellLibrarySubfolder(from:to:)`. Its own name follows.
    private static let respellingPrefix = ".textmouth-rename-"

    /// Gives every library folder that a stop left under such a hidden name
    /// its own name back, in each of the folders `parentPaths` (FU87). The
    /// index still lists it by that name, since a rename changes the disk
    /// first; one that an older version hid gets the UUID it was hidden
    /// under. Where a folder of the name is there again, both stay, and the
    /// debug log says so.
    static func undoStoppedRespellings(in parentPaths: Set<String>, libraryDirectory: URL = libraryDir) {
        let fileManager = FileManager.default
        for parentPath in parentPaths.sorted() {
            let parent = libraryDirectory.appendingPathComponent(parentPath, isDirectory: true)
            let names = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
            for name in names where name.hasPrefix(respellingPrefix) {
                let hidden = parent.appendingPathComponent(name, isDirectory: true)
                let folder = parent.appendingPathComponent(String(name.dropFirst(respellingPrefix.count)), isDirectory: true)
                do {
                    try fileManager.moveItem(at: hidden, to: folder)
                    DiagnosticLog.event(.storage, "FOLDER_NAME_RESTORED: \(DiagnosticLog.loggablePath(folder.path)): left hidden by a stopped rename")
                } catch {
                    DiagnosticLog.event(.storage, "FOLDER_NAME_NOT_RESTORED: \(DiagnosticLog.loggablePath(hidden.path)): \(error.localizedDescription)")
                }
            }
        }
    }

    /// Check if the .TextMouth directory exists at the current root
    static var directoryExists: Bool {
        FileManager.default.fileExists(atPath: root.path)
    }

    // MARK: - Move Directory

    /// Move the entire data directory from the current location to a new one.
    /// Updates the custom path setting, starts the next storage generation,
    /// and rewrites file paths in the library.
    ///
    /// All three change only once the copy is published. A migration refused
    /// or stopped before then (TODO S10) throws with the data directory in
    /// use, its setting, and `library` as they were. From the publication on,
    /// `root` and every path built from it name the new location (TODO S04).
    /// - Parameter fileManager: The file manager the migration works with;
    ///   tests pass one that changes the new location while it copies.
    static func moveDataDirectory(
        to newRoot: URL,
        library: inout Library,
        fileManager: FileManager = .default
    ) throws {
        let oldRoot = root
        guard oldRoot.path != newRoot.path else { return }
        var stagedIndex: Data?
        let migratedLibrary = try DataDirectoryMigrator.prepareMigration(
            from: oldRoot,
            to: newRoot,
            library: library,
            fileManager: fileManager,
            stagedIndex: { stagedIndex = $0 }
        )

        // Update the path setting, and use the new location from now on,
        // spelled exactly as `root(for:)` will read it at the next launch.
        let publishedRoot: URL
        if newRoot.path == defaultRoot.path {
            setCustomRoot(nil) // Reset to default
            publishedRoot = defaultRoot
        } else {
            setCustomRoot(newRoot)
            publishedRoot = URL(fileURLWithPath: newRoot.path)
        }
        // Between the persistence queues' writes, so none of them resolves
        // its file under the old root and writes it after this.
        LibraryPersistenceService.betweenWrites {
            StorageBoundary.shared.publish(root: publishedRoot)
            // A provider may already have replaced the file by now.
            // Trust the staged bytes, never an identity sampled here.
            if let stagedIndex {
                LibraryPersistenceService.rememberLibraryIndex(stagedIndex, readFrom: libraryIndexFile, identity: nil)
            }
        }

        library = migratedLibrary
    }

    // MARK: - Old Path Helpers (for migration)

    /// Where a sandboxed release of TextMouth kept its data directory, in
    /// `home`: the .TextMouth folder in the app's container, which such a
    /// release saw as its home directory.
    static func sandboxContainerRoot(in home: URL) -> URL {
        home.appendingPathComponent("Library/Containers/com.textmouth.TextMouth/Data", isDirectory: true)
            .appendingPathComponent(dataDirectoryName, isDirectory: true)
    }

    /// The Application Support folder in `home` where the oldest releases of
    /// TextMouth kept their library index and books.
    static func legacyApplicationSupportDirectory(in home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent("TextMouth", isDirectory: true)
    }

    /// The oldest releases' Application Support folder in this process's home.
    ///
    /// It lies outside the data root, so only the runtime's home keeps it
    /// apart from the user's: under hosted tests it is inside the sandbox,
    /// where the test host's startup cannot migrate, quarantine, or delete a
    /// developer's real legacy library, and legacy-location tests can run
    /// safely. Never nil; it stays optional for its callers.
    static var oldAppSupportDir: URL? {
        legacyApplicationSupportDirectory(in: TextMouthRuntime.current.homeDirectory)
    }

    static var oldBooksDir: URL? {
        oldAppSupportDir?.appendingPathComponent("Books", isDirectory: true)
    }

    static var oldLibraryFile: URL? {
        oldAppSupportDir?.appendingPathComponent("library.json")
    }

    // MARK: - Writing Logs

    /// Size at which a log file is rotated. `DiagnosticLog` keeps routine
    /// chatter out unless tracing is on, but events accumulate for as long as
    /// the app is used, and tracing writes many lines a minute, so every log
    /// is capped.
    static let maxLogFileSize: UInt64 = 2 * 1024 * 1024

    /// Path extension of the single retained older generation of a log file,
    /// e.g. `textmouth_debug.log.previous`.
    static let rotatedLogExtension = "previous"

    /// Appends a timestamped line to the log `file`, through the app's log
    /// writer (`LogWriter.shared`), which resolves the log's folder as it
    /// writes the line, on a queue of its own. Safe to call from any thread:
    /// it never waits for the write.
    ///
    /// This is the writer beneath `DiagnosticLog`, which decides what a line
    /// may say and whether it is written at all; log through that, not here.
    static func appendLog(to file: DiagnosticLog.File, message: String) {
        LogWriter.shared.append(message, to: file)
    }

    /// Blocks until every log line queued so far has been written, or
    /// dropped. A data-directory move calls this before it copies anything,
    /// and tests before they read a log.
    static func flushLogs() {
        LogWriter.shared.flush()
    }

    // MARK: - Private

    /// What a package name holds for a title or author with nothing in it a
    /// file name keeps.
    private static let unknownNamePart = "Unknown" // l10n: no (a file name written on disk)

    /// `str` as a part of a package name: only its letters, marks (no more in
    /// a row than a file name takes, B44), digits, spaces, underscores, and
    /// hyphens, trimmed, its spaces made underscores, and cut to its first 60
    /// characters; "Unknown" when nothing is left.
    private static func sanitizeForFilename(_ str: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-"))
        let result = str.unicodeScalars.filter { allowed.contains($0) }.map { Character($0) }
        var s = String(result).droppingMarksAFileNameRefuses()
        s = s.trimmingCharacters(in: .whitespaces)
        s = nonEmptyNamePart(s)
        s = s.replacingOccurrences(of: " ", with: "_")
        if s.count > 60 { s = String(s.prefix(60)) }
        return s
    }

    /// `part`, or `unknownNamePart` when it is empty.
    private static func nonEmptyNamePart(_ part: String) -> String {
        part.isEmpty ? unknownNamePart : part
    }

    /// `title` and `author`, each as `sanitizeForFilename` made it, cut
    /// between whole characters to share `room` (B44). When both fit, both stay
    /// whole, so a name that fit before is unchanged. Otherwise neither is cut
    /// below half the room (101 bytes and units with a ten-digit timestamp)
    /// while it needs more, the even split their 60 characters each always
    /// gave them: the author is promised as much of itself as the name can
    /// hold, up to half the room; the title takes what that promise leaves; and
    /// the author then takes all the title left. A part with no whole
    /// character left is "Unknown", as an empty one is.
    private static func nameParts(
        title: String, author: String, sharing room: FileNameLength
    ) -> (title: String, author: String) {
        // As much of the author as the name could hold at all, measured no
        // further, so a letter under thousands of marks stays cheap.
        let fullAuthor = nonEmptyNamePart(author.fileNamePrefix(within: room))
        let authorPromise = FileNameLength(of: fullAuthor).atMost(room.half)
        let keptTitle = nonEmptyNamePart(title.fileNamePrefix(within: room - authorPromise))
        let keptAuthor = nonEmptyNamePart(fullAuthor.fileNamePrefix(within: room - FileNameLength(of: keptTitle)))
        return (keptTitle, keptAuthor)
    }
}
