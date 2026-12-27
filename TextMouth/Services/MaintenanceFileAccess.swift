import CryptoKit
import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

// MARK: - Reaching a Cloud Library's Files

/// How the background maintenance passes and the startup repair reach a
/// book's files, in a data directory that may be in a cloud folder (FR02).
///
/// There any of a book's files can be dataless: only its metadata is on
/// this Mac, and a read downloads it first, waiting on the network (Apple
/// TN3150, "Getting ready for dataless files"). Routine maintenance must
/// never pull the library back down, so it asks which of a book's files are
/// in the cloud before it reads the book (`fileInCloud(of:reading:)`), reads
/// through `read(_:_:)`, which leaves dataless files in the cloud, and
/// decides nothing from a check it could not make (`presence(of:)`). Every
/// "is this file dataless" question goes to `isDataless`.
///
/// The app uses `live`. Only a sync service makes dataless files, so a
/// hosted test passes an access of its own instead: one that names the
/// items it pretends are dataless, and the reads it refuses with `EDEADLK`,
/// as the system refuses the read of a dataless file inside
/// `DatalessFiles.withoutDownloading`.
struct MaintenanceFileAccess: Sendable {
    /// Whether the item at a URL is dataless. Answering reads nothing.
    let isDataless: @Sendable (URL) -> Bool
    /// Whether a read of the item at a URL is refused before it starts,
    /// as the system refuses the read of a dataless file. The app refuses
    /// nothing here: its refusals come from the system itself.
    let refusesRead: @Sendable (URL) -> Bool

    /// An access answering with `isDataless`, and refusing the reads
    /// `refusesRead` names: by default none.
    init(
        isDataless: @escaping @Sendable (URL) -> Bool,
        refusesRead: @escaping @Sendable (URL) -> Bool = { _ in false }
    ) {
        self.isDataless = isDataless
        self.refusesRead = refusesRead
    }

    /// The access the app uses: `DatalessFiles.isDataless`, and only the
    /// system's own refusals.
    static let live = MaintenanceFileAccess(isDataless: { DatalessFiles.isDataless($0) })

    // MARK: Reading

    /// Runs `body`, which reads the item at `url` or what is inside it, on
    /// this thread with dataless files left in the cloud
    /// (`DatalessFiles.withoutDownloading`), and returns what it returns: a
    /// read of a dataless file fails at once with `EDEADLK` instead of
    /// downloading it. A read this access refuses throws that error before
    /// it starts. `DatalessFiles.isDownloadRefusal` recognizes both.
    func read<Value>(_ url: URL, _ body: () throws -> Value) throws -> Value {
        try DatalessFiles.withoutDownloading {
            if refusesRead(url) {
                throw Self.refusal(of: url)
            }
            return try body()
        }
    }

    /// The error a read of the dataless file at `url` meets when dataless
    /// files are left in the cloud: `EDEADLK`, naming the file.
    static func refusal(of url: URL) -> POSIXError {
        POSIXError(.EDEADLK, userInfo: [NSFilePathErrorKey: url.path])
    }

    /// The hasher maintenance fingerprints with: MD5, as
    /// `FingerprintHasher.md5` computes it, with every file read for its
    /// digest read through `read(_:_:)`, so a dataless file is never
    /// downloaded for a digest and a refused read reaches digests too.
    var hasher: FingerprintHasher {
        FingerprintHasher(
            digestOfFile: { url in
                try read(url) { try FingerprintHasher.md5.digestOfFile(url) }
            },
            digestOfData: FingerprintHasher.md5.digestOfData
        )
    }

    // MARK: Checking Without Reading

    /// What is at `url`, following symbolic links as
    /// `FileManager.fileExists(atPath:)` does, checked with dataless files
    /// left in the cloud. An item that is there counts even when it is
    /// dataless: it is there, only not downloaded.
    ///
    /// A check that would have to look inside a dataless folder is
    /// `.inCloud`, never `.absent`, so nothing is decided from it: the
    /// system refuses such a lookup (`EDEADLK`), and an item missing from a
    /// folder this access calls dataless may only be missing from what this
    /// Mac knows of it. Any other failure is `.absent`, as
    /// `fileExists(atPath:)` has it.
    func presence(of url: URL) -> ItemPresence {
        let failure: Int32? = DatalessFiles.withoutDownloading {
            var status = stat()
            return url.withUnsafeFileSystemRepresentation { path -> Int32? in
                guard let path else { return ENOENT }
                return stat(path, &status) == 0 ? nil : errno
            }
        }
        guard let failure else { return .present }
        if failure == EDEADLK || hasDatalessFolder(above: url) {
            return .inCloud
        }
        return .absent
    }

    /// Whether the item at `url` is certainly gone, so that another may take
    /// its place: stricter than `presence(of:)`, whose `.absent` is every
    /// failure but the cloud's.
    ///
    /// Only ENOENT says that nothing is there, asked of the item itself: no
    /// permission, a read error, and a link leading nowhere leave it open. An
    /// item below such a link, as in a library folder on a disk that isn't
    /// connected, is answered with ENOENT as well, so the nearest folder above
    /// it that is there must be one that can be looked into. And while the
    /// data directory isn't there, as on a disk that was ejected, nothing in
    /// it is gone.
    func isGone(_ url: URL) -> Bool {
        isGone(url, dataDirectory: TextMouthPaths.root)
    }

    /// Losing a DAISY or BARD entry file leaves the tracks or volumes
    /// beside it. A text edit may also outlive its source, even before
    /// the edit was recorded. Only the row and its index can stand alone.
    func mayLoseLocalContent(of book: Book) -> Bool {
        if !book.filePath.isEmpty, !isGone(book.bookFileURL) { return true }
        guard !book.tmbDirectoryName.isEmpty else { return false }
        return DatalessFiles.withoutDownloading {
            guard let package = try? FileImportService.managedPackageURLForDeletion(book) else { return true }
            // Look beyond a missing source only. An unreadable package
            // can still hold the only copy, unlike one known to be gone.
            guard let paths = try? FolderContents.allRegularFilePaths(in: package) else { return !isGone(package) }
            return paths.contains { $0 != PackageFileNames.bookInfoFileName && $0 != PackageFileNames.contentIndexFileName }
        }
    }

    /// `isGone(_:)`, where the data directory is `root`.
    func isGone(_ url: URL, dataDirectory root: URL) -> Bool {
        guard presence(of: url) == .absent, !Self.isItem(url, inside: root) || Self.hasItem(at: root) else { return false }
        return DatalessFiles.withoutDownloading {
            var place = url.standardizedFileURL
            guard Self.lookupFailure(at: place) == ENOENT else { return false }
            repeat {
                place.deleteLastPathComponent()
            } while place.path.count > 1 && Self.lookupFailure(at: place) == ENOENT
            return place.isFolder
        }
    }

    /// Whether the item at `url` is in the cloud: dataless itself, or behind
    /// a dataless folder, so that looking at it would download something.
    func isInCloud(_ url: URL) -> Bool {
        isDataless(url) || presence(of: url) == .inCloud
    }

    /// The first of `book`'s files that a pass reading its `files` would
    /// find in the cloud, or nil when every one it reads is on this Mac.
    /// Answering reads no file: it lists the book's package with dataless
    /// files left in the cloud and asks each item `isDataless`. A package
    /// that is itself in the cloud, or that cannot be listed without
    /// downloading, is the answer. A missing file is in the cloud only when
    /// the sync still has to fetch it here (FR115): Remove Download leaves
    /// nothing in its place, and a book read without some of its files would
    /// lose their text.
    func fileInCloud(of book: Book, reading files: MaintainedFiles) -> URL? {
        let source = book.bookFileURL
        guard !book.tmbDirectoryName.isEmpty else {
            // An old book without a package has only its own file to read.
            return files.contains(.content) ? itemInCloud(source) : nil
        }
        let package = book.tmbDirectory
        if isInCloud(package) {
            return package
        }
        var namedFiles: [URL] = []
        if files.contains(.record) {
            namedFiles.append(TextMouthPaths.bookInfoPath(in: package))
            namedFiles.append(TextMouthPaths.contentIndexPath(in: package))
        }
        if files.contains(.textCache) {
            namedFiles.append(TextMouthPaths.contentMarkdownPath(in: package))
        }
        if let file = namedFiles.first(where: isInCloud) {
            return file
        }
        guard files.contains(.content) else { return nil }
        if let file = SyncPlaceholder.missingContent(at: package, contentFile: source) {
            return file
        }
        // The book's own content: its file wherever it is, and every content
        // file its package holds, which reading the book can open (a DAISY
        // book's many files, or a folder of audio tracks).
        if !Self.isItem(source, inside: package), let file = itemInCloud(source) {
            return file
        }
        // A Kindle page file can't be the book, but extraction reads it. If it
        // is away, rebuilding now would replace the cached text without pages.
        // Compare names here since KindlePageFile.companion skips dataless files.
        let pageName = book.format == .mobi
            ? CompanionFiles.caseFolded(source.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension).lastPathComponent)
            : nil
        return firstItemInCloud(inside: package) { name in
            if PackageFileNames.isPackageContentName(name, source: source.lastPathComponent) { return true }
            guard let pageName else { return false }
            return CompanionFiles.caseFolded(name) == pageName
        }
    }

    /// Throws the refusal of the first of `book`'s files that a pass reading
    /// its `files` would find in the cloud (`fileInCloud(of:reading:)`), as
    /// a read of it would, so a pass stops before it reads a book, or before
    /// it commits what it read from files that went to the cloud meanwhile.
    func requireOnThisMac(_ book: Book, reading files: MaintainedFiles) throws {
        if let file = fileInCloud(of: book, reading: files) {
            throw Self.refusal(of: file)
        }
    }

    /// Why a command that reads `book`'s files can't go on now, for the
    /// listener who chose it, or nil while they are all here (FR115). Files
    /// that Download Now brings aren't downloaded, as the library says it;
    /// where nothing here could download them, as with sync off, or a file
    /// deleted in Finder that no sync has, they just aren't on this device.
    func missingFileRefusal(of book: Book) -> String? {
        let away = fileInCloud(of: book, reading: .all)
        if let away, canBeDownloaded(away) {
            return LibraryCloudWording.notDownloaded(titles: [book.title])
        }
        return away != nil || isGone(book.bookFileURL) ? SavedTextWording.fileIsNotHere() : nil
    }

    /// Whether Download Now can bring `file`, which `fileInCloud(of:reading:)`
    /// found: with sync off, nothing brings one that only the sync has.
    func canBeDownloaded(_ file: URL) -> Bool {
        SyncActivity.isOn || isInCloud(file)
    }

    /// The item at `url` when it is in the cloud, or else the first item in
    /// the cloud inside it, when it is a folder; nil when none is. For a
    /// repair that copies or moves a whole package, every item counts.
    func itemInCloud(_ url: URL) -> URL? {
        if isInCloud(url) {
            return url
        }
        let isFolder = DatalessFiles.withoutDownloading { FolderContents.isFolder(url) }
        return isFolder ? firstItemInCloud(inside: url) : nil
    }

    /// The first item inside `folder`, at any depth, that is dataless, or
    /// the folder whose listing was refused; nil when there is none. Only
    /// the folder's own entries that `includes` accepts by name count, with
    /// everything inside them. Hidden items never count: no pass reads them.
    ///
    /// The folders are listed with dataless files left in the cloud, so the
    /// listing of a dataless folder is refused instead of downloaded; a
    /// folder whose reads this access refuses is refused the same way.
    private func firstItemInCloud(
        inside folder: URL,
        includingEntriesNamed includes: (String) -> Bool = { _ in true }
    ) -> URL? {
        if refusesRead(folder) {
            return folder
        }
        return DatalessFiles.withoutDownloading { () -> URL? in
            let refused = RefusedListing()
            guard let items = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles],
                errorHandler: { url, error in
                    // Stop at a refused listing, which needed a download;
                    // pass over anything else, which is no cloud matter.
                    guard DatalessFiles.isDownloadRefusal(error) else { return true }
                    refused.note(url)
                    return false
                }
            ) else { return nil }
            for case let item as URL in items {
                if items.level == 1, !includes(item.lastPathComponent) {
                    // Only a folder's contents are skipped: on a file the
                    // call skips the next folder listed beside it, so a
                    // package whose contentIndex.json is listed before its
                    // audio folder would never have its tracks visited.
                    if FolderContents.isFolder(item) {
                        items.skipDescendants()
                    }
                    continue
                }
                if isDataless(item) {
                    return item
                }
            }
            return refused.url
        }
    }

    /// Whether the item at `url` lies in a folder this access calls
    /// dataless, up to the data directory (or, for an item outside it, up to
    /// the volume's root). An item missing from such a folder may only be
    /// missing from what this Mac knows of it.
    ///
    /// The walk ends at the first folder that is there and is not dataless
    /// (PERF13): with dataless files left in the cloud, looking a folder up
    /// through a dataless one is refused, so a folder found there lies in
    /// none. For a file missing from its package, as a removal marker almost
    /// always is, that is the package itself, one folder up, where the walk
    /// used to ask every folder up to the data directory, for every book at
    /// launch.
    private func hasDatalessFolder(above url: URL) -> Bool {
        let dataDirectory = TextMouthPaths.root.standardizedFileURL.path
        let stopsAtDataDirectory = Self.isItem(url, inside: TextMouthPaths.root)
        var folder = url.standardizedFileURL.deletingLastPathComponent()
        return DatalessFiles.withoutDownloading {
            while folder.path.count > 1 {
                if isDataless(folder) {
                    return true
                }
                if Self.hasItem(at: folder) {
                    return false
                }
                if stopsAtDataDirectory && folder.path == dataDirectory {
                    return false
                }
                folder.deleteLastPathComponent()
            }
            return false
        }
    }

    /// Whether something is at `url`, downloaded or not, asked of its
    /// metadata alone with one lstat(2), which reads no content and follows
    /// no link.
    static func hasItem(at url: URL) -> Bool {
        lookupFailure(at: url) == nil
    }

    /// Why lstat(2) finds nothing at `url`, as its `errno`; nil when something
    /// is there, a link leading nowhere included.
    private static func lookupFailure(at url: URL) -> Int32? {
        var status = stat()
        return url.withUnsafeFileSystemRepresentation { path -> Int32? in
            guard let path else { return EINVAL }
            return lstat(path, &status) == 0 ? nil : errno
        }
    }

    /// A file strictly below `folder`. The Inbox checks where a link leads.
    /// Maintenance normally checks where the link itself is stored.
    static func isItem(_ url: URL, inside folder: URL, resolvingSymlinks: Bool = false) -> Bool {
        guard url.isFileURL, folder.isFileURL else { return false }
        // The Inbox has always standardized before following links.
        func path(of url: URL) -> String {
            let standard = url.standardizedFileURL
            return (resolvingSymlinks ? standard.resolvingSymlinksInPath() : standard).path
        }
        let item = path(of: url)
        let parent = path(of: folder)
        // Compare complete components without building two arrays per book.
        // The slash must be a whole Character even before a combining mark.
        // The root already supplies its slash and cannot be its own child.
        if parent == "/" { return item != "/" && item.hasPrefix("/") }
        return !parent.isEmpty && item.hasPrefix(parent + "/")
    }
}

/// What a check found at a path without reading what is there
/// (`MaintenanceFileAccess.presence(of:)`).
enum ItemPresence: Equatable, Sendable {
    /// Something is there, downloaded or dataless.
    case present
    /// Nothing is there.
    case absent
    /// The answer is in the cloud: the check would have had to look inside
    /// a dataless folder. Nothing may be decided from it.
    case inCloud
}

/// The listing a directory enumeration was refused, noted by its error
/// handler, which runs while the enumeration does.
private final class RefusedListing {
    /// The item whose listing was refused first, if any.
    private(set) var url: URL?

    /// Notes that the listing of `url` was refused, unless one already was.
    func note(_ url: URL) {
        if self.url == nil {
            self.url = url
        }
    }
}

// MARK: - Search Library's Access

/// Search Library reaches books' files as maintenance does: it asks which
/// are in the cloud (`isInCloud(_:)`) and reads through `read(_:_:)`, so a
/// search never downloads a book. Each app installs `live` as its access at
/// launch (`LibrarySearchFiles.install(_:)`).
extension MaintenanceFileAccess: LibrarySearchFileAccess {
    /// A missing file in a synced library can be a placeholder with no
    /// dataless flag. Never ask a library without sync for a pointer.
    func placeholder(of book: LibrarySearchBook) -> LibrarySearchPlaceholder? {
        guard SyncActivity.isOn else { return nil }
        if book.awaitsWebText { return .noSeparateText }
        return book.searchPointer().map { .pointer($0.version) }
    }
}

// MARK: - Whether Two Books Are the Same File (B254)

/// What a book's own files hold now, read from the disk. The checksum in a book's row can be another file's: that of the
/// file it had before a sync or a reload, or of the archive its tracks came from. So nothing is removed as a copy, or
/// passed over by an import, by the rows' checksums alone.
struct BookFileReading: Equatable, Sendable {
    /// The size and the time of each file read, by its path in the book's folder; "" is the file of a book of one.
    let stamps: [String: FileStamp]
    /// The MD5 of the book's file, or of the names and bytes of all its files. Two books are the same file when theirs is
    /// the same.
    let digest: String
    /// The checksum an import would note for these files: the digest, except for a DAISY book kept as loose files, whose
    /// checksum goes by the sizes of all but its package file (`DAISYPackageInventory.contentHash()`).
    let checksum: String

    /// How a reading of a book's files ended.
    enum Outcome: Equatable, Sendable {
        case read(BookFileReading)
        /// One of them isn't on this device, and nothing is downloaded for a comparison.
        case inCloud
        /// One is missing or can't be read, or changed meanwhile.
        case unreadable
    }

    /// What a reading says of the checksum in the book's row.
    enum Verdict: Equatable, Sendable {
        /// It is the file's own.
        case isTheFiles
        /// It is certainly another file's.
        case isAnothers
        /// It can't be told: a folder of tracks is known by the archive it came from, and an audiobook converted as it was
        /// imported by the file before the conversion.
        case isUnproven
    }

    /// Reads the files of `book`, which can take seconds for a long audiobook, so never on the main thread.
    /// - Parameter check: Asked before each file, and before each mebibyte of a book of one. What it throws ends the
    ///   reading, and is the only thing thrown.
    static func read(
        _ book: Book, access: MaintenanceFileAccess = .live, check: () throws -> Void = {}
    ) throws -> Outcome {
        try check()
        guard access.fileInCloud(of: book, reading: .content) == nil else { return .inCloud }
        do {
            return try access.read(book.bookFileURL) {
                let files = try Files(of: book)
                guard let stamps = files.stamps else { return .unreadable }
                let digest = try files.digest(check: check)
                let checksum = try files.looseChecksum() ?? digest
                // A file that changed as it was read has a digest of neither.
                guard files.stamps == stamps else { return .unreadable }
                return .read(BookFileReading(stamps: stamps, digest: digest, checksum: checksum))
            }
        } catch {
            try check()
            return DatalessFiles.isDownloadRefusal(error) ? .inCloud : .unreadable
        }
    }

    /// Whether the files of `book` are still the ones read, by their sizes and times. Quick enough for the main thread.
    func isCurrent(for book: Book) -> Bool {
        DatalessFiles.withoutDownloading { (try? Files(of: book))?.stamps == stamps }
    }

    /// A title, author or ISBN can outlive every file. Count files here or available through Download Now,
    /// without downloading or hashing them. A track folder holding only a manifest or cover is empty too.
    static func hasContent(
        _ book: Book, syncIsOn: Bool = SyncActivity.isOn, storeID: UUID? = nil, in library: Library? = nil
    ) -> Bool {
        DatalessFiles.withoutDownloading {
            guard !book.filePath.isEmpty else { return false }
            let access = MaintenanceFileAccess.live
            let source = book.bookFileURL
            if let away = access.fileInCloud(of: book, reading: .content) {
                // A dataless companion alone cannot bring back a missing book.
                if access.isInCloud(away) { return access.presence(of: source) != .absent }
                let package = book.tmbDirectory
                if SyncPlaceholder.awaitsWebLoad(package) { return book.webSource != nil }
                // A stale pointer can name a different store, a previous
                // edition, or even the book about to be deleted. Only an
                // owner of this same package can supply its files (B342).
                guard syncIsOn, let pointer = StoreFetch.storedPointer(in: package),
                      storeID == nil || pointer.storeID == storeID, !pointer.manifest.isEmpty,
                      pointer.formatVersion == SyncFormats.currentVersion, pointer.recording?.isReplaced != true,
                      pointer.files.isEmpty || pointer.files.contains(where: { $0.role == "content" && $0.size > 0 })
                else { return false }
                return pointer.bookID == book.id || library?.booksInPackage(of: book.id).contains { $0.id == pointer.bookID } == true
            }
            // A link into the package being removed has the target's size
            // now, but would break as soon as that package went. Use the
            // same containment check as Remove, including linked parents.
            if book.tmbDirectoryName.isEmpty {
                guard !FileImportService.isSymbolicLink(source) else { return false }
            } else if (try? FileImportService.managedPackageURLForDeletion(book)) == nil {
                return false
            }
            if book.format == .rtfd {
                // A picture left in the package isn't the document.
                guard let text = try? RTFDocumentReader.documentFile(at: source, as: .rtfd) else { return false }
                return (FileStamp(of: text)?.byteCount ?? 0) > 0
            }
            if FolderContents.isFolder(source) {
                guard book.format.isAudio, let tracks = try? AudioBookParser.audioFiles(in: source, scan: .package) else {
                    return false
                }
                // The manifest can name more tracks than the folder still holds.
                if let location = AudioManifestLocation.find(in: source),
                   (try? AudioManifestCheck.checkedManifest(at: location, audioFolder: source, scan: .package)) == nil {
                    return false
                }
                return !tracks.isEmpty && tracks.allSatisfy { (FileStamp(of: $0)?.byteCount ?? 0) > 0 }
            }
            guard let files = try? Files(of: book) else { return false }
            if case .loose(let package) = files, !package.missingPaths.isEmpty { return false }
            return files.stamps?.values.contains { $0.byteCount > 0 } == true
        }
    }

    /// A book's own files, as its kind keeps them.
    private enum Files {
        case one(URL)
        /// An RTFD, or a folder of tracks.
        case folder(URL, paths: [String])
        /// A DAISY or BARD braille book kept as loose files, whose package file alone says little of its text.
        case loose(DAISYPackageInventory)

        /// The files of `book`.
        ///
        /// The manifest of a folder of tracks is left out: TextMouth writes the listener's titles and chapters there, and
        /// two copies of an audiobook are still the same sound.
        /// - Throws: Also where some of the files can't be looked for, and the rest would pass for the whole book.
        init(of book: Book) throws {
            let file = book.bookFileURL
            if FolderContents.isFolder(file) {
                let isRTFD = FolderContents.isRTFDFolder(file)
                self = .folder(file, paths: try FolderContents.allRegularFilePaths(in: file).filter {
                    isRTFD || ($0 as NSString).lastPathComponent != AudioManifest.fileName
                })
            } else if let package = try FileImportService.daisyPackage(of: file, format: book.format) {
                let missing = package.missingPaths.map { package.root.appendingPathComponent($0) }
                guard missing.allSatisfy(MaintenanceFileAccess.live.isGone) else { throw CocoaError(.fileReadUnknown) }
                self = .loose(package)
            } else {
                self = .one(file)
            }
        }

        /// The size and time of each file, or nil when there is none, or one of them is gone.
        var stamps: [String: FileStamp]? {
            let files: [(path: String, url: URL)] = switch self {
            case .one(let file): [("", file)]
            case .folder(let folder, let paths): paths.map { ($0, folder.appendingPathComponent($0)) }
            case .loose(let package): package.files.map { ($0.path, $0.source) }
            }
            var stamps: [String: FileStamp] = [:]
            for file in files {
                guard let stamp = FileStamp(of: file.url) else { return nil }
                stamps[file.path] = stamp
            }
            return stamps.isEmpty ? nil : stamps
        }

        /// The MD5 of the one file, or of the names and bytes of all of them.
        func digest(check: () throws -> Void) throws -> String {
            switch self {
            case .one(let file):
                return try FileDigest.hex(of: file, using: Insecure.MD5.self) { handle in
                    try check()
                    return try handle.read(upToCount: FileDigest.chunkSize)
                }
            case .folder(let folder, let paths):
                return try ContentChecksum.folderHash(of: paths, in: folder, beforeEachFile: check)
            case .loose(let package):
                return try ContentChecksum.folderHash(of: package.paths, in: package.root, beforeEachFile: check)
            }
        }

        /// What an import notes for a book kept as loose files; nil for any other.
        func looseChecksum() throws -> String? {
            guard case .loose(let package) = self else { return nil }
            return try package.contentHash()
        }
    }

    /// What this reading of `book`, which its row's checksum may describe, says of that checksum. It can read the whole
    /// file again, and what a ZIP holds, so never on the main thread; it downloads nothing.
    /// - Parameters:
    ///   - countsAudioEdits: Whether a folder of tracks that holds saved edits counts as another file than the archive it
    ///     came from. It does for a sync, which would leave the archive's book out (B269). It doesn't for an import: the
    ///     archive imported again still asks whether to replace the edited book, and says that its edits would go.
    ///   - isHeldElsewhere: Whether another book's file has that very checksum, asked only where nothing else
    ///     tells. This one's file then isn't it, whatever it was converted from.
    func verdict(on book: Book, countsAudioEdits: Bool = false, isHeldElsewhere: () -> Bool = { false }) -> Verdict {
        guard checksum != book.md5Hash else { return .isTheFiles }
        let file = book.bookFileURL
        if book.format.isAudio {
            let isAnothers = FolderContents.isFolder(file)
                ? countsAudioEdits && Self.canShowAnothersChecksum(of: book) : isHeldElsewhere()
            return isAnothers ? .isAnothers : .isUnproven
        }
        // A DAISY book or one that came as a folder is known by the checksum of what it was packed from.
        guard let isTheFiles = try? DatalessFiles.withoutDownloading({
            try FileImportService.content(at: file, of: book.format, hasChecksum: book.md5Hash)
        }) else { return .isUnproven }
        return isTheFiles ? .isTheFiles : .isAnothers
    }

    /// Whether the files of `book` can show by themselves that its row has another file's checksum. An audiobook's can't
    /// unless its tracks were edited, and they are too long to be read for nothing.
    static func canShowAnothersChecksum(of book: Book) -> Bool {
        guard book.format.isAudio else { return true }
        guard let edited = editedTracks(in: book), !edited.isEmpty else { return false }
        // The checksum of an edit made here differs from a full reading
        // by design. B269 must not split two copies with the same edits.
        return book.audioImportHash == nil || checksum(of: edited, in: book) != book.md5Hash
    }

    /// The saved list still describes the track from before the render
    /// until the row has been written (B260). Count its new sound once.
    static func checksumOfTracks(in book: Book, after render: AudioEditBookRender.Result) -> String? {
        guard var tracks = editedTracks(in: book) else { return nil }
        tracks.removeAll { $0.path == render.audioFile || $0.path == render.replacedFile }
        if render.appliedEditCount > 0 {
            tracks.append(AudioEditedFile(path: render.audioFile, checksum: render.checksum))
        }
        return checksum(of: tracks, in: book)
    }

    /// The imported archive identifies the unedited tracks. Combine it
    /// with each saved render's path and checksum, in path order (FU126).
    /// Reading every file again would delay Save and let an unreadable
    /// cover stop it after the track was written. Only older edits can
    /// lack a checksum. If one is unavailable, leave the row for B269.
    static func checksum(of tracks: [AudioEditedFile], in book: Book) -> String? {
        if tracks.isEmpty { return book.audioTrackSourceHash }
        var parts = [(path: "", digest: book.audioTrackSourceHash)]
        for track in tracks {
            let hash: String
            if let saved = track.checksum {
                hash = saved
            } else {
                // An old edit list can name a missing track or a link.
                // Never read a different file to fill in its checksum.
                let package = book.tmbDirectory
                guard track.path.hasPrefix(book.fileInPackage + "/"),
                      let file = AudioEditPackage.url(of: track.path, in: package),
                      AudioEditPackage.path(of: file, in: package) == track.path,
                      let read = AudioEditPackage.checksum(of: track.path, in: package) else { return nil }
                hash = read
            }
            parts.append((track.path, hash))
        }
        return ContentChecksum.folderHash(ofDigests: parts)
    }

    /// The tracks with edits on disk. Before 0.6.16 a save left the
    /// archive checksum on these books, which a sync still repairs (B269).
    static func editedTracks(in book: Book) -> [AudioEditedFile]? {
        let package = BookPackage(book)
        guard package.isPackage, FolderContents.isFolder(book.bookFileURL),
              case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: package.url, bookFile: book.fileInPackage)
        else { return nil }
        // Every edit undone and saved, the track is the first one again: the file then holds none of the edits.
        return history.files.compactMap { $0.lastRenderedAt != nil && $0.renderedCursor != 0 ? $0.file : nil }
    }
}

/// What the library's books, looked at as they are on the disk, say of a checksum that an import compares by (B254).
enum LibraryChecksumMatch: Equatable, Sendable {
    /// The caller supplied a known checksum without a library to search.
    case held
    /// This book's file was checked. For a recording, its package can also
    /// show whether the library has the transcript beside the file (B284).
    case verified(Book)
    /// A book's row has the checksum, and its files can't show whether they are that file's: they are in the cloud, can't
    /// be read, or were made from it.
    case unproven
    /// No book has it.
    case none
}

// MARK: - What a Pass Reads

/// The files of a book that a maintenance pass reads (FR02), so the pass
/// can tell, before it reads anything, whether all of them are on this Mac.
struct MaintainedFiles: OptionSet, Sendable {
    let rawValue: Int

    /// The book's own content: its file, and every content file its package
    /// holds beside it, such as a DAISY book's files or a folder of audio
    /// tracks.
    static let content = MaintainedFiles(rawValue: 1 << 0)
    /// The text cache, content.md.
    static let textCache = MaintainedFiles(rawValue: 1 << 1)
    /// The book's record: bookInfo.json, and its content index beside it,
    /// contentIndex.json (PERF15), which a pass reads with the record.
    static let record = MaintainedFiles(rawValue: 1 << 2)
    /// Everything a pass can read of a book.
    static let all: MaintainedFiles = [.content, .textCache, .record]
}

// MARK: - Books Left in the Cloud

/// The maintenance passes, as their log lines name them.
enum MaintenancePass: String, Sendable {
    /// The startup batch that brings every text cache up to date.
    case textCacheUpdate = "text cache update"
    /// Redo Text Extraction, from Storage settings.
    case textReextraction = "Redo Text Extraction" // l10n: no (a pass's log name)
    /// The statistics pass that follows the text caches.
    case statistics = "statistics"
    /// The startup repair of the library and its packages.
    case startupRepair = "startup repair"
    /// The launch pass that reads a book's file again for its author when
    /// an older metadata reader read it.
    case metadataRefresh = "metadata refresh"
}

/// The books a maintenance pass left as they are because their files are in
/// the cloud (FR02), each counted once, for the pass's one log line. A
/// skipped book is caught up the next time its files are on this Mac. The
/// workers of one pass record from several threads, so the tally is locked.
final class CloudSkips: @unchecked Sendable {
    /// The pass the tally belongs to.
    let pass: MaintenancePass
    /// Guards `items`.
    private let lock = NSLock()
    /// What was left in the cloud: books by ID, and packages no row lists by
    /// path.
    private var items: Set<String> = []

    /// An empty tally for `pass`.
    init(_ pass: MaintenancePass) {
        self.pass = pass
    }

    /// Counts `book`, once however often it is recorded.
    func record(_ book: Book) {
        record(item: book.id.uuidString)
    }

    /// Counts the package at `package` once: by `book` when that book's row
    /// names the package, since another step of the pass may have counted the
    /// book, and by its path when no library row lists it.
    func record(package: URL, of book: Book? = nil) {
        record(item: book?.id.uuidString ?? package.standardizedFileURL.path)
    }

    /// How many books the pass left in the cloud.
    var count: Int {
        lock.withLock { items.count }
    }

    /// Writes the pass's one line, for example
    /// `MAINTENANCE_SKIPPED_IN_CLOUD: statistics: skipped 3 books whose
    /// files are not on this Mac`, when it left any book; nothing otherwise.
    func log() {
        let skipped = count
        guard skipped > 0 else { return }
        let books = CountWording.phrase(skipped, singular: "book whose files are", plural: "books whose files are")
        DiagnosticLog.event(
            .storage,
            "MAINTENANCE_SKIPPED_IN_CLOUD: \(pass.rawValue): skipped \(books) not on this Mac"
        )
    }

    /// Adds `item` to the tally.
    private func record(item: String) {
        lock.withLock { _ = items.insert(item) }
    }
}
