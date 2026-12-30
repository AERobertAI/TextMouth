import CryptoKit
import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Backing a Book Up Into the Store (FR43, section 8)

/// What a book's backup found or made.
struct StoreBackupResult: Equatable, Sendable {
    /// The manifest's file name in `Books/<id>/`.
    var manifestName: String
    /// The manifest as written, for this device's pointer. It marks a
    /// checked source even where the written one must not (B141).
    var manifest: StoreManifest
    /// How many bytes of blobs this run copied into the folder (blobs already there aren't copied again).
    var bytesCopied: Int64
    /// The blobs' and manifest's names in `Books/<id>/`, which the upload check reads.
    var uploadNames: [String]
    /// Each file's modification time in milliseconds as it was before it was copied (or as the pointer had it, for a
    /// file not read again), by path: the pointer takes these once the copy is recorded (`markUploaded`), so an edit
    /// made while the copy uploaded is still found, even one that kept the file's size.
    var modified: [String: Int64] = [:]
}

/// A book candidate for the backup's order.
struct StoreBackupCandidate: Equatable, Sendable {
    var bookID: UUID
    /// Whether the book is a text book (an audiobook is large and goes after).
    var isText: Bool
    /// The size of the book's files in bytes.
    var bytes: Int64
}

/// What the backup's scan finds of a book whose content is recorded (B37, `StoreBackup.look(at:)`).
enum StoreBackupLook: Equatable, Sendable {
    /// Nothing to upload: the book is as its pointer says, or not this device's to upload now.
    case unchanged
    /// The book's own files, descriptions, or transcript changed on this device since the version it holds:
    /// they go up as the book's next version.
    case changed
    /// The package holds another version than the one recorded, though this device is known to hold that one,
    /// as an older TextMouth leaves it, or its row doesn't name what opens it (`StorePointer.nameMissed`): it takes
    /// the recorded version (`StoreFetch.update`), and uploads nothing. So does one whose damaged pointer doesn't say which
    /// it holds, once its files have told that (`StoreFetch.mendPointer`, FU80).
    case holdsAnotherVersion
    /// The package's pointer names this book of the same store: the two share the package, or that one has left it, and
    /// then the pointer is this book's to have (`StoreFetch.handOver`, B328).
    case namesAnotherBook(UUID)
}

/// How much the backup may hold copied but not yet evicted, so a first
/// backup of a large library doesn't fill the disk (section 8): 2 GB, or the
/// free space less 1 GB if that is smaller. The spike may raise it.
struct StoreBackupBudget: Equatable, Sendable {
    static let ceiling: Int64 = 2_000_000_000
    static let reserve: Int64 = 1_000_000_000

    /// The most bytes not yet evicted, for `freeSpace` bytes free on this device.
    static func limit(freeSpace: Int64) -> Int64 {
        max(0, min(ceiling, freeSpace - reserve))
    }
}

/// Copies a book's files into the store as blobs named by their SHA-256,
/// and writes the manifest and the pointer (section 3). A blob already
/// there isn't copied again, a file is hashed once, and nothing is ever
/// written over a file (R4) but a damaged copy (`sendDamagedFilesAgain`,
/// B259). A package holding a symbolic link isn't backed up.
struct StoreBackup: Sendable {
    /// The folder backed up into.
    let folder: SyncFolder
    /// The store's ID, for the pointer.
    let storeID: UUID
    /// This device's `Staging/`, where each file is cloned and hashed before it is moved in.
    let staging: URL

    /// Names that never belong to a manifest: the pointer, Finder's debris, and the temporary
    /// file of a save the app was stopped in, which bookInfo.json's name makes a file of the book.
    /// The cachedAudio folder is left out too, as a cache that is made again, and so are the
    /// copies a device keeps for itself (`isDeviceCopy(_:)`).
    static func isLeftOut(_ relativePath: String, source: String? = nil) -> Bool {
        let top = PackageFileNames.topLevelName(relativePath)
        let name = (relativePath as NSString).lastPathComponent
        // The plain copy a password removal is writing (or a crash left) holds the book
        // without its password: it never goes to the sync folder (FR41).
        return name == StorePointer.fileName || name == ".DS_Store" || SaveTemporaryNames.isTemporary(name)
            || top.hasPrefix(ProtectionRemoval.temporaryPrefix) || name.hasPrefix(ProtectionRemoval.temporaryPrefix)
            || isHalfWritten(name)
            || top == TextMouthPaths.cachedAudioFolderName
            || top == TextMouthPaths.removedFromLibraryMarkerName
            || isDeviceCopy(relativePath, source: source)
    }

    /// Whether `name` is a hidden file named by a UUID, as TextMouth names the audio that an edit's render or a
    /// conversion is still writing beside a track, and an EPUB whose metadata it is saving. A stop leaves it there, as
    /// large as the book.
    static func isHalfWritten(_ name: String) -> Bool {
        name.hasPrefix(".") && UUID(uuidString: String(name.dropFirst().prefix(36))) != nil
    }

    /// Whether the file at `relativePath` is a copy this device keeps for itself beside a file of the
    /// book, which stays where it was made: the descriptions a Describe Pictures run replaced (question 53
    /// of November 30), and a copy kept of a transcript, of picture descriptions, or of an audio edit
    /// history this device could not use (`SavedFile.preserveUnusable`). No device reads another's, and
    /// each describing run would otherwise upload the old descriptions with the new. The transcript kept
    /// before a cleanup is no such copy: Undo Cleanup reads it wherever the cleaned transcript went.
    static func isDeviceCopy(_ relativePath: String, source: String? = nil) -> Bool {
        let unusable = LibraryIndexQuarantine.nameMarker
        return relativePath == TextMouthPaths.pictureDescriptionsBeforeDescribingFileName
            || relativePath.hasPrefix(TextMouthPaths.pictureDescriptionsFileName + unusable)
            || relativePath.hasPrefix(TextMouthPaths.transcriptFileName + unusable)
            || PackageFileNames.isKeptCopy(relativePath, source: source)
            || relativePath.hasPrefix(AudioEditPackage.historyPath + unusable)
    }

    /// A file's role in the manifest: the book's own files are content,
    /// bookInfo.json the record, and the rest other.
    static func role(of relativePath: String, source: String? = nil) -> String {
        let top = PackageFileNames.topLevelName(relativePath)
        if relativePath == TextMouthPaths.bookInfoFileName { return "record" }
        // A peer can keep a prior content.md.* file when a replacement
        // arrives under a new name. Never open or remove that loose file as
        // the book once the row names its replacement.
        if PackageFileNames.hasTextCachePrefix(top), let source, source != SyncPlaceholder.defaultContentName,
           !PackageFileNames.isSource(top, of: source) { return "other" }
        return PackageFileNames.isPackageContentName(top, source: source) ? "content" : "other"
    }

    /// The conservative rule without a book's record. A content.md.* file
    /// may hold plain text from a protected book. Only the source the
    /// record names can override this rule (B141).
    static func isDerivedText(_ relativePath: String) -> Bool {
        derivedTextNames.contains(relativePath) || PackageFileNames.hasTextCachePrefix(relativePath)
    }

    /// Only a possible book file needs the extra mark. The kept-copy
    /// spellings already have their own rule (`reservedContent`, B135).
    static func couldBeCacheNamedSource(_ path: String) -> Bool {
        PackageFileNames.hasTextCachePrefix(path) && role(of: path) == "content"
    }

    /// A replacement can change both name and format. Only an ordinary
    /// top-level book file can take the place of a cache-named source.
    static func isOrdinarySource(_ path: String) -> Bool {
        path != SyncPlaceholder.defaultContentName && !path.contains("/") && role(of: path) == "content" && travels(path)
    }

    /// The row, record or incoming manifest identifies the replacement.
    /// Never retire a file because its own name differs only in case.
    static func isReplacedSource(_ path: String, by source: String?) -> Bool {
        guard let source, isOrdinarySource(source), !path.contains("/"), couldBeCacheNamedSource(path) else { return false }
        return !PackageFileNames.isSource(path, of: source)
    }

    /// Whether the file at `relativePath` is the text or the index a device reads from the book's own file,
    /// which another device's reading can stand in for when that file changes. A copy Edit Text kept is a
    /// person's, and stays on the device that made it.
    static func isReadFromContent(_ relativePath: String) -> Bool {
        derivedTextNames.contains(relativePath)
    }

    /// Whether a change to the file at `relativePath` is a change to the book that other devices take (B37):
    /// every file but the device's own record, the text each device reads for itself, and the copies a
    /// device keeps for itself (`isDeviceCopy(_:)`), so one that a manifest of an earlier TextMouth lists is
    /// neither fetched over this device's own nor removed from it. The book's own files, its picture
    /// descriptions, and its transcript travel.
    static func travels(_ relativePath: String) -> Bool {
        relativePath != TextMouthPaths.bookInfoFileName && !isDerivedText(relativePath) && !isDeviceCopy(relativePath)
    }

    /// Compare only traveling paths and digests, in a fixed order.
    static func travelingVersion(_ files: [StoreManifest.File]) -> [String] {
        files.filter(\.travels).map { "\($0.path)\u{0}\($0.sha256)" }.sorted()
    }

    /// The order books are backed up in: text books first, then smaller first
    /// (ties by ID, so the order is the same every run).
    static func order(_ candidates: [StoreBackupCandidate]) -> [StoreBackupCandidate] {
        candidates.sortedStably {
            if $0.isText != $1.isText { return $0.isText }
            if $0.bytes != $1.bytes { return $0.bytes < $1.bytes }
            return $0.bookID.uuidString < $1.bookID.uuidString
        }
    }

    /// The name a manifest has in the store: the SHA-256 of its bytes, so a reader can check it.
    static func manifestName(for data: Data) -> String {
        SyncNames.manifestName(sha256: SHA256.hash(data: data).lowercaseHex)
    }

    /// The backup would copy more than the local budget allows: a result of its own, not the drive's "full".
    enum BudgetError: Error, Equatable {
        case overBudget
    }

    /// Some of the book's files are not on this device, so it is not backed up from here now: the package's pointer
    /// says so, one is gone that TextMouth didn't delete, or one went as it was about to be copied.
    struct FilesAreAway: Error, Equatable {}

    // MARK: Listing a package

    /// One file of a package: its path from the package, and its URL.
    struct PackageFile: Equatable, Sendable {
        var path: String
        var url: URL
        var role: String

        /// Only the source confirmed by the row or record can be sent
        /// under a name older devices mistake for derived text.
        var cacheNamedSource: Bool

        /// The source was identified while listing the package.
        var confirmedSource: Bool { cacheNamedSource || (role == "content" && PackageFileNames.isKeptCopy(path)) }

        /// A reserved source is distinct from the text read out of it.
        var travels: Bool { confirmedSource || StoreBackup.travels(path) }

        /// Preserve the distinction whether the blob was reused or copied.
        func entry(digest: String, blob: String, size: Int64) -> StoreManifest.File {
            StoreManifest.File(path: path, sha256: digest, blob: blob, role: role, size: size,
                               cacheNamedSource: cacheNamedSource ? true : nil)
        }
    }

    /// Every file of the package at `package` that the manifest holds, by path. Throws
    /// `SyncProblem.damaged` when it holds a symbolic link, so such a book isn't backed up.
    static func files(of package: URL, source: String? = nil) throws -> [PackageFile] {
        guard !DataDirectoryLocation(package).overlapsTemporaryBooks else { throw CocoaError(.fileReadNoPermission) }
        return withoutDerivedText(ofProtectedBookIn: try listedFiles(of: package, source: source)).sortedStably { $0.path < $1.path }
    }

    /// Every regular file of the package at `package` but the ones left out, found without reading any of
    /// them. Throws `SyncProblem.damaged` when the package holds a symbolic link, and the file system's error when a
    /// folder in it can't be read: its files would pass for deleted, and a version would go up without them.
    private static func listedFiles(of package: URL, source: String?) throws -> [PackageFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        var failure: Error?
        guard let walker = FileManager.default.enumerator(at: package, includingPropertiesForKeys: keys, errorHandler: { folder, error in
            // One deleted as the package is listed has no files left to miss.
            if FileManager.default.fileExists(atPath: folder.path) { failure = error }
            return failure == nil
        }) else { return [] }
        let base = package.standardizedFileURL.path
        // The live scan supplies the row. Package-only callers read a
        // record at most once and only when a reserved name occurs.
        lazy var original = StoreFetch.sourceName(in: package, recorded: source ?? StoredBookRecord.sourceName(in: package))
        var found: [PackageFile] = []
        var loose: [PackageFile] = []
        for case let url as URL in walker {
            let values = try url.resourceValues(forKeys: Set(keys))
            let path = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            if values.isSymbolicLink == true { throw SyncProblem.damaged(file: path) }
            let candidate = couldBeCacheNamedSource(path)
            let bookFile = candidate || PackageFileNames.isKeptCopy(path) ? original : nil
            if isLeftOut(path, source: bookFile) {
                if values.isDirectory == true { walker.skipDescendants() }
                continue
            }
            if values.isRegularFile == true {
                let named = candidate && PackageFileNames.isSource(PackageFileNames.topLevelName(path), of: bookFile)
                let file = PackageFile(path: path, url: url, role: role(of: path, source: bookFile), cacheNamedSource: named)
                if candidate, isReplacedSource(path, by: bookFile) { loose.append(file) } else { found.append(file) }
            }
        }
        if let failure { throw failure }
        // A loose predecessor must not go into every subsequent
        // download as "other". Never delete it during a scan. Beside
        // several book files (DAISY) it can be one of the book's own.
        let books = Set(found.lazy.filter { $0.role == "content" }.map { PackageFileNames.topLevelName($0.path) })
        return books.count > 1 ? found + loose : found
    }

    /// Whether the package at `package` holds a file of the book's own, by its names, with anything in it (B174). One
    /// that can't be listed is taken to hold one.
    static func holdsBookFile(_ package: URL) -> Bool {
        guard let files = try? listedFiles(of: package, source: nil) else { return true }
        return files.contains { $0.role == "content" && (try? isRemnant($0.url)) != true }
    }

    /// Whether the book at `package` has files of its own, by their names, and none holds anything (B174). No import
    /// makes such a book of a text: a power cut left it so. Nothing is downloaded to look.
    static func isEmptiedBook(_ package: URL) -> Bool {
        DatalessFiles.withoutDownloading {
            let own = ((try? listedFiles(of: package, source: nil)) ?? []).filter { $0.role == "content" }
            return !own.isEmpty && own.allSatisfy { (try? isRemnant($0.url)) == true }
        }
    }

    /// The names of a package's files that hold a book's words in plain text.
    private static let derivedTextNames: Set<String> = [TextMouthPaths.contentIndexFileName, "content.md"]

    /// `files`, less the derived files that would copy the words of a book
    /// protected by a password (its headings, a text cache) out of the
    /// library (FR41). A package whose own file has no password is whole.
    private static func withoutDerivedText(ofProtectedBookIn files: [PackageFile]) -> [PackageFile] {
        guard isProtected(files) else { return files }
        // A wrapper already holds all the source files. An older device
        // may still have separate copies of the text or its companions.
        let wrapped = files.contains { $0.role == "content" && !$0.path.contains("/") && SealedFile.recognizes($0.url) }
        return files.filter { file in
            if !file.confirmedSource && isDerivedText(file.path) { return false }
            if wrapped {
                return file.role == "record" || file.path == SealedText.name || file.path == SealedText.optOut
                    || (file.role == "content" && !file.path.contains("/") && SealedFile.recognizes(file.url))
            }
            return file.path != EditedTextTravel.fileName && !PackageFileNames.isPictureDescriptionsFile(file.path)
                && !PackageFileNames.isTranscriptFile(file.path)
        }
    }

    /// Whether the book's own file among `files` has a password.
    private static func isProtected(_ files: [PackageFile]) -> Bool {
        files.contains { !$0.path.contains("/") && !derivedTextNames.contains($0.path) && isProtected($0.url) }
    }

    /// Whether the book file at `url` has a password.
    static func isProtected(_ url: URL) -> Bool {
        // A folder publication can have a name with no extension. Its
        // contents no longer identify its format after protection.
        BookFormat.detect(from: url).map { ProtectionDetector.isProtected(fileAt: url, format: $0) }
            ?? SealedFile.recognizes(url)
    }

    /// The bytes of the files of the package at `package`, for the backup's order; 0 when it can't be read.
    static func bytes(of package: URL, source: String? = nil) -> Int64 {
        ((try? files(of: package, source: source)) ?? []).reduce(Int64(0)) { $0 + size(of: $1.url) }
    }

    // MARK: Backing up

    /// Backs the book at `package` up into `Books/<bookID>/`, and writes its
    /// pointer, with every file `onThisDevice`. A book whose files are all
    /// there already copies nothing new, and writes the manifest only if it
    /// is not there. `budget` is how many blob bytes may be copied this call;
    /// a book that doesn't fit throws `.outOfSpace` before copying anything.
    ///
    /// A book backed up before (B37) costs only its change:
    /// - a file the pointer recorded with this size and time, whose blob is in the folder, is neither
    ///   copied nor hashed again;
    /// - when no traveling file differs from the pointer's (`travels(_:)`), the result names the pointer's
    ///   manifest, nothing is copied, and the pointer only takes the files' times. So a record or a text
    ///   cache that changed alone never makes a new version of the book.
    ///
    /// Only a book's first copy writes its pointer here. A pointer this store has for the book names the
    /// version this device holds, and stays so until the new copy is recorded (`markUploaded`): while the
    /// copy uploads, and when another device's version wins the race to the registers, the pointer is what
    /// an update (`StoreFetch.update`) tells this device's own changes by.
    ///
    /// `changesKind` is true where the book has turned from a text into a recording or back since the version the pointer
    /// names. It is a new version then, also with the same files: only so do the other devices hear of it (B250).
    func back(
        up package: URL, bookID: UUID, source: String? = nil, changesKind: Bool = false, budget: Int64 = .max
    ) throws -> StoreBackupResult {
        guard !DataDirectoryLocation(package).overlapsTemporaryBooks else { throw CocoaError(.fileReadNoPermission) }
        // Every file listed below is copied, or the copy isn't made. What TextMouth deletes from here on, this copy may
        // list all the same, so its pointer has to say so (B38), and only that.
        StoreFetch.forgetUndoneDeletions(in: package)
        let files = try Self.files(of: package, source: source)
        // A book whose pointer says a file is away has a copy already, and what is here is not the whole book: a
        // manifest made from it would leave out the file that is away, and be taken for the book's copy everywhere.
        // Asked after the listing, so one that went missing before it is found missing here (B203).
        if StoreFetch.isMissingFiles(package) { throw FilesAreAway() }
        // An older device may have taken only the manifest's name.
        // Never stamp its stale digest as a change made here, even if
        // the package was swapped between the scan and this copy.
        let pointer = StoreFetch.pointer(in: package).flatMap { $0.storeID == storeID && $0.bookID == bookID ? $0 : nil }
        if pointer?.needsSourceCheck(in: package, source: source) == true { throw FilesAreAway() }
        // Never publish an omission as a deletion on a 0.6.9 peer.
        // An unavailable legacy source must wait for a complete listing.
        if let source, PackageFileNames.isKeptCopy(source) || Self.couldBeCacheNamedSource(source),
           !files.contains(where: { $0.confirmedSource }) { throw FilesAreAway() }
        // Nor does a version go up with none of the book's own files, even when the last went a moment ago: every
        // other device would take its own for deleted (B38).
        if let pointer, pointer.files.contains(where: { $0.role == "content" }), !files.contains(where: { $0.role == "content" }) {
            throw FilesAreAway()
        }
        // Of a package that went since the scan, not even the pointer is left to say so, and its placeholder may come back
        // at this very moment. It would then name a version without a file, and no download could bring the book back (B173).
        if files.isEmpty { throw FilesAreAway() }
        let bookFolder = folder.bookFolder(bookID)
        // Half-made blobs that a crash left beside the book's own are cleared (FU87).
        folder.access.sweepPartialFiles(in: bookFolder)
        let present = Set(((try? folder.access.list(bookFolder)) ?? []).map(\.name))
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        // Clone each file into staging first and hash that copy, so the digest is of exactly the bytes copied
        // even if the book changes meanwhile.
        let recorded = (pointer?.files ?? []).dictionaryKeepingFirst { ($0.path, $0) }
        var entries: [StoreManifest.File] = []
        var staged: [(blob: String, url: URL, size: Int64)] = []
        var modified: [String: Int64] = [:]
        var emptied: Set<String> = []
        // Nothing stays in staging, however this ends.
        defer { for item in staged { try? FileManager.default.removeItem(at: item.url) } }
        for file in files {
            let pathExtension = (file.path as NSString).pathExtension
            // A file as the pointer recorded it, whose blob the folder holds, is the same bytes: not read again.
            if let known = recorded[file.path], Self.isAsRecorded(file.url, by: known) {
                let blob = SyncNames.blobName(sha256: known.sha256, pathExtension: pathExtension)
                if present.contains(blob) {
                    entries.append(file.entry(digest: known.sha256, blob: blob, size: known.size))
                    modified[file.path] = known.modified
                    continue
                }
            }
            // The time is read before the bytes: an edit made while the file is copied leaves a later time, which
            // the next look finds changed, never one that passes for the bytes copied.
            modified[file.path] = StoreFetch.modified(file.url)
            let copy = staging.appendingPathComponent(UUID().uuidString.lowercased())
            // One that isn't to be sent goes at once: on a drive that can't clone, it is a whole copy of the file.
            var isToBeSent = false
            defer { if !isToBeSent { try? FileManager.default.removeItem(at: copy) } }
            do {
                try FileManager.default.copyItem(at: file.url, to: copy)
                // The copy of a locked file could be neither moved into the sync folder nor deleted here (B205).
                SavedFile.unlock(copy)
            } catch {
                // Deleted since the package was listed: the next backup lists it as it is then (B38).
                guard FileManager.default.fileExists(atPath: file.url.path) else { throw FilesAreAway() }
                throw error
            }
            let digest = try FileDigest.sha256(of: copy)
            // One that a power cut emptied never goes up over the good copies (B174). The text a device reads for itself
            // is only left out. One that always was only zeros is as it was.
            if let known = recorded[file.path], digest != known.sha256, Self.isEmptied(copy, size: known.size) {
                if file.travels { emptied.insert(file.path) }
                continue
            }
            let size = (try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let blob = SyncNames.blobName(sha256: digest, pathExtension: pathExtension)
            entries.append(file.entry(digest: digest, blob: blob, size: size))
            isToBeSent = !present.contains(blob) && !staged.contains { $0.blob == blob }
            if isToBeSent { staged.append((blob, copy, size)) }
        }

        // It counts as away instead, so the next download brings it back.
        if var pointer, !emptied.isEmpty {
            for index in pointer.files.indices where emptied.contains(pointer.files[index].path) { pointer.files[index].onThisDevice = false }
            try StoreFetch.write(pointer, in: package)
            DiagnosticLog.event(.storage, "SYNC_BACKUP: files of a book hold nothing (\(emptied.count)), so they count as away") // l10n: no (debug log text)
            throw FilesAreAway()
        }

        // Before the copying, which may need their room. The package or the sync folder holds each of these blobs whole.
        removeLockedCopies(of: present.union(entries.map(\.blob)), in: bookFolder)

        // The same book as the pointer names (no traveling file differs): its manifest stands, and nothing goes up. But
        // where the pointer names words that the package doesn't hold, somebody put back the ones they went on from. Then a
        // version says so with the same files, or a device that has those words would send them again. So it is with the
        // book's own file (B370), unless that is another device's, taken after all in the place of one made here (FU104).
        let isPutBack = pointer?.carriedFrom?.contains { path, waiting in
            entries.contains { $0.path == path && $0.sha256 != waiting.sha256 && !($0.isBookFile && pointer?.setsBookAside == true) }
        } == true
        if !changesKind, !isPutBack, let pointer, present.contains(pointer.manifest),
           pointer.files.filter(\.travels).map({ "\($0.path)\u{0}\($0.sha256)" }).sorted() == Self.travelingVersion(entries) {
            return try unchangedResult(for: pointer, in: package, times: modified, files: files)
        }

        // The files of the book that this volume can't hold beside another name weren't deleted here (B176).
        if let unheld = pointer?.unheld {
            let listed = Set(entries.map(\.path))
            entries = (entries + unheld.filter { !listed.contains($0.path) }).sortedStably { $0.path < $1.path }
        }

        let needed = staged.reduce(Int64(0)) { $0 + $1.size }
        guard needed <= budget else { throw BudgetError.overBudget }
        for item in staged {
            // `copyIn` never writes over a file; one that appeared meanwhile is the same blob.
            do { try folder.access.copyIn(item.url, to: bookFolder.appendingPathComponent(item.blob)) } catch SyncProblem.exists {}
        }

        // It says which versions it was made from, so that a device holding another one, made meanwhile, can tell (B161).
        // Of those, it says which its book's file was made without, so that a device holding one keeps its own (FU104).
        let versions = pointer?.versionsSoFar ?? [StoreManifest.beginning]
        var manifest = StoreManifest(
            formatVersion: SyncFormats.currentVersion, bookID: bookID, files: entries,
            madeFrom: versions, madeWithout: pointer?.madeWithout(among: versions)
        )
        // A carried correction may have been corrected again, or an earlier wording put back. Its history goes on while the
        // file stays (B366). A version with none says so too, which tells it from an older TextMouth's (B369).
        let histories = entries.compactMap { entry in
            pointer.flatMap { $0.carriedFrom?[entry.path] == nil ? nil : (entry.path, $0.textChanged(at: entry.path, to: entry.sha256)) }
        }
        manifest.carriedFrom = Dictionary(uniqueKeysWithValues: histories)
        // Of several files that could open the book, the others are told which one does here (B237).
        let names = manifest.rowNames(in: package)
        if names.count > 1 { manifest.opens = names.first { $0 == source } }
        // An older TextMouth left a protected source out of its copies and
        // of this pointer. Another device can have removed the password
        // since, so send the file as that version would, without the mark:
        // a device with another edition keeps its own (B141). The result
        // keeps the mark, for the pointer of this device.
        var sent = manifest
        if let pointer, !pointer.files.contains(where: { $0.role == "content" }),
           files.contains(where: { $0.cacheNamedSource && recorded[$0.path] == nil }), Self.isProtected(files) {
            for index in sent.files.indices { sent.files[index].cacheNamedSource = nil }
        }
        let manifestData = try SyncFormats.encode(sent)
        let manifestName = Self.manifestName(for: manifestData)
        if !present.contains(manifestName) {
            do { try folder.access.write(manifestData, to: bookFolder.appendingPathComponent(manifestName), replacing: false) } catch SyncProblem.exists {}
        }
        // A first copy names itself at once, so a stop before its record finds it again without hashing it. A book
        // this store tracks keeps the pointer of the version it holds until this copy is recorded (`markUploaded`).
        if pointer == nil {
            try writePointer(in: package, bookID: bookID, manifest: manifestName, contents: manifest, files: files, times: modified, uploaded: nil)
        }
        return StoreBackupResult(
            manifestName: manifestName, manifest: manifest, bytesCopied: needed,
            uploadNames: Array(Set(entries.map(\.blob))).sorted() + [manifestName], modified: modified
        )
    }

    /// Removes the copies that an older TextMouth left of a file locked in the Finder, one in `Staging/` and one in
    /// `bookFolder` at every launch, since it could neither move nor delete them (B205). Only a locked copy goes whose bytes
    /// one of `blobs` has by its name. Any other stays, and so does a blob that is locked.
    private func removeLockedCopies(of blobs: Set<String>, in bookFolder: URL) {
        DatalessFiles.withoutDownloading {
            for folder in [staging, bookFolder] {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                    let copy = folder.appendingPathComponent(name)
                    // Such a copy's name ends with a UUID in both folders, and a blob's never does.
                    guard UUID(uuidString: String(name.suffix(36))) != nil, SavedFile.isLocked(copy),
                          let digest = try? FileDigest.sha256(of: copy), blobs.contains(where: { $0.hasPrefix(digest) }) else { continue }
                    SavedFile.unlock(copy)
                    try? FileManager.default.removeItem(at: copy)
                }
            }
        }
    }

    /// The result for a book whose traveling files are the ones `pointer` names: the pointer's manifest and
    /// its files as the store holds them, with nothing copied. The pointer takes the time each traveling file
    /// had before it was read (`times`), so the next look finds the book unchanged without reading it, and an
    /// edit made while it was read is still found; it is written only when a time differs.
    private func unchangedResult(for pointer: StorePointer, in package: URL, times: [String: Int64], files: [PackageFile]) throws -> StoreBackupResult {
        let traveling = Set(files.lazy.filter(\.travels).map(\.path))
        var refreshed = pointer.listingFilesThatWaited(in: package)
        refreshed.files = refreshed.files.map { entry in
            guard traveling.contains(entry.path), let time = times[entry.path] else { return entry }
            var entry = entry
            entry.modified = time
            return entry
        }
        // The book's file is that version's after all, so it wasn't made without it (FU104), and no other waits.
        refreshed.madeWithout = refreshed.madeWithout(among: refreshed.madeFrom ?? [])
        for file in refreshed.files where file.role == "content" && refreshed.hasWaiting(file.path) { refreshed.carriedFrom?[file.path] = nil }
        if refreshed != pointer { try StoreFetch.write(refreshed, in: package) }
        let stored = refreshed.contents
        return StoreBackupResult(
            manifestName: pointer.manifest, manifest: stored,
            bytesCopied: 0, uploadNames: Array(Set(stored.files.map(\.blob))).sorted() + [pointer.manifest],
            modified: refreshed.files.dictionaryKeepingFirst { ($0.path, $0.modified) }
        )
    }

    /// Whether a new manifest is needed: the traveling files' digests differ from `existing`'s
    /// (`travels(_:)`), so a change to bookInfo.json, or to the text a device reads for itself, makes none.
    static func needsNewManifest(existing: StoreManifest?, files: [StoreManifest.File]) -> Bool {
        guard let existing else { return true }
        return travelingVersion(existing.files) != travelingVersion(files)
    }

    // MARK: A change since the copy (B37)

    /// A file's size in bytes, 0 when it can't be told.
    static func size(of url: URL) -> Int64 {
        // A URL remembers its last answer, as it does the date (`StoreFetch.modified`).
        var url = url
        url.removeAllCachedResourceValues()
        return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    /// Whether the file at `url` is, by its size and modification time, the one `entry` recorded on this device.
    /// No byte is read: an unchanged book is never hashed again.
    static func isAsRecorded(_ url: URL, by entry: StorePointer.File) -> Bool {
        entry.onThisDevice && size(of: url) == entry.size && StoreFetch.modified(url) == entry.modified
    }

    /// Whether the file at `url`, which should have `size` bytes, holds nothing: it is empty, or only zeros (B174). A power
    /// cut leaves it so when its bytes never reached the disk. One that can't be read is taken to hold something.
    static func isEmptied(_ url: URL, size: Int64) -> Bool {
        size > 0 && (try? isRemnant(url)) == true
    }

    /// Whether the file at `url`, which can be a remnant going by itself (`canBeRemnant`), is what a power cut leaves of the
    /// one at `whole` (B174): each block is that one's or only zeros. A change that a person made is neither, save by the
    /// rarest chance. With no `whole`, whether it holds nothing at all.
    static func isRemnant(_ url: URL, of whole: URL? = nil) throws -> Bool {
        let good = try whole.map { try FileHandle(forReadingFrom: $0) }
        defer { try? good?.close() }
        return try allBlocks(of: url) { block, isZeros in
            let expected = try good?.read(upToCount: block.count)
            return isZeros || block == expected
        }
    }

    /// Whether the file at `url`, which has changed since it had `size` bytes and the time `modified`, can be what a power
    /// cut left of it, going by itself alone. It is no newer, though one that never was whole here has no time to go by
    /// (0); and it ends with a block, before that size, or has that size and a block of zeros. Hardly any change a person
    /// makes is so, and each of the others needs no look at the whole copy (`isRemnant`), which can be a long download.
    static func canBeRemnant(_ url: URL, size: Int64, modified: Int64) throws -> Bool {
        guard modified == 0 || StoreFetch.modified(url) <= modified else { return false }
        let length = self.size(of: url)
        guard length == size else { return length < size && length.isMultiple(of: Int64(blockSize)) }
        return try !allBlocks(of: url) { _, isZeros in !isZeros }
    }

    /// The bytes of a file that a power cut keeps or loses together.
    private static let blockSize = 4_096

    /// Whether `holds` is true of each block of the file at `url`, and of whether it is only zeros. It stops at the first
    /// that fails.
    private static func allBlocks(of url: URL, _ holds: (_ block: Data, _ isZeros: Bool) throws -> Bool) throws -> Bool {
        let zeros = Data(count: blockSize), file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        while true {
            // Each read runs in its own autorelease pool, as in `FileDigest`.
            let answer = try autoreleasepool { () -> Bool? in
                guard let block = try file.read(upToCount: blockSize), !block.isEmpty else { return nil }
                return try holds(block, block == zeros.prefix(block.count))
            }
            guard answer == true else { return answer == nil }
        }
    }

    /// Whether the traveling files of the package at `package` look changed since `pointer` was written: one
    /// was added or removed, or has another size or modification time. No file is read. A package that
    /// can't be listed (it holds a symbolic link, or a folder that can't be read) reads as unchanged, since it is
    /// not backed up.
    static func looksChanged(_ package: URL, since pointer: StorePointer, source: String? = nil) -> Bool {
        guard let listed = try? listedFiles(of: package, source: source) else { return false }
        let local = listed.filter { $0.travels }
        let recorded = pointer.files.filter { $0.travels && $0.onThisDevice }.dictionaryKeepingFirst { ($0.path, $0) }
        guard local.count == recorded.count else { return true }
        return local.contains { file in recorded[file.path].map { !isAsRecorded(file.url, by: $0) } ?? true }
    }

    /// What the backup's scan finds of the book at `package`, whose content is recorded (B37). `recorded` is the
    /// manifest the registers name for it, and `held` the one this device is known to hold (the baseline's).
    ///
    /// - While `held` is not `recorded`, another device's version waits for the apply to take it
    ///   (`SyncApplication.contentUpdates`), so nothing is uploaded over it.
    /// - A book with no pointer, or a pointer of another store, is left alone: what is here is not a copy this
    ///   store tracks. One whose pointer names another book is only told of (B328), and a damaged pointer is written anew.
    /// - An older TextMouth could leave the package on another version or take the manifest's name
    ///   without the source it mistook for derived text. Check that version before uploading either.
    /// - A placeholder, or a book with a file away, is not whole here, and has nothing to upload.
    /// - A whole book whose row, `source`, names something else is given its name before anything goes up.
    /// - Otherwise the files are compared with the pointer by size and time (`looksChanged`).
    /// - A row of the other kind, text or audio, than the recorded version is given that version's where the package holds
    ///   that kind, as TextMouth was stopped before the row said so. Else the new kind has never gone up (B250).
    /// - Parameter rowIsAudio: whether the row's file is audio, where the recorded version's isn't of that kind; nil where
    ///   they agree.
    static func look(
        at package: URL, bookID: UUID, storeID: UUID, recorded: String, held: String?, source: String? = nil, rowIsAudio: Bool? = nil
    ) -> StoreBackupLook {
        guard held == recorded else { return .unchanged }
        guard let pointer = StoreFetch.pointer(in: package), pointer.storeID == storeID else {
            return StoreFetch.isPointerDamaged(in: package) ? .holdsAnotherVersion : .unchanged
        }
        guard pointer.bookID == bookID else { return .namesAnotherBook(pointer.bookID) }
        guard pointer.manifest == recorded, !pointer.needsSourceCheck(in: package, source: source) else { return .holdsAnotherVersion }
        guard !pointer.files.isEmpty, pointer.files.allSatisfy(\.onThisDevice) else { return .unchanged }
        guard pointer.nameMissed(by: source, in: package) == nil else { return .holdsAnotherVersion }
        if looksChanged(package, since: pointer, source: source) { return .changed }
        guard let rowIsAudio else { return .unchanged }
        return isTurned(package, holding: pointer, isAudio: !rowIsAudio, source: source) ? .holdsAnotherVersion : .changed
    }

    /// An older backup can have the archive's checksum even after the
    /// duplicate check repaired the local row (B269). Only the device
    /// that made this exact, unchanged backup can vouch for the edit.
    static func needsAudioCorrection(_ content: SyncContent, of book: Book, held: String?, storeID: UUID) -> Bool {
        guard book.belongsToSharedLibrary, book.format.isAudio, content.format.isAudio, content.audioImportHash == nil,
              content.md5Hash != book.md5Hash, !content.md5Hash.isEmpty, !book.md5Hash.isEmpty,
              held == content.manifest, let pointer = StoreFetch.pointer(in: book.tmbDirectory),
              pointer.storeID == storeID, pointer.bookID == book.id, pointer.madeHere == true,
              pointer.manifest == held, pointer.files.allSatisfy(\.onThisDevice),
              BookFileReading.editedTracks(in: book)?.isEmpty == false else { return false }
        // B269 used to keep only the corrected checksum. Confirm it from
        // the actual tracks before associating it with the archive.
        if let original = book.audioImportHash { return original == content.md5Hash }
        guard case .read(let files) = try? BookFileReading.read(book) else { return false }
        return files.checksum == book.md5Hash
    }

    /// Whether the package at `package` holds the version `pointer` names, of the kind `isAudio` says, while the book's row
    /// is still of the other kind: TextMouth was stopped before the row said so (B250). Not so where the file that Replace
    /// Existing put there hasn't gone up. What was read from the files tells the kind, since a narrated EPUB can be either.
    static func isTurned(_ package: URL, holding pointer: StorePointer, isAudio: Bool, source: String?) -> Bool {
        guard pointer.files.contains(where: { $0.onThisDevice && $0.role == "content" }) else { return true }
        let index = (try? BookInfo.load(from: package))?.contentIndex
        return !looksChanged(package, since: pointer, source: source)
            && (index?.chapters.contains { $0.audio != nil } ?? false) == isAudio
    }

    // MARK: The pointer

    /// Writes `.storeCopy.json` in the package, atomically: the manifest it
    /// names and which files are on this device (those in `files`).
    ///
    /// A file of the manifest that isn't found went while the copy uploaded, and is still listed as on this device. If
    /// TextMouth deleted it, the pointer notes that (`StoreFetch.write`), so the next look finds the deletion and uploads
    /// it (`looksChanged`, B38). Any other counts as away (`StorePointer.markingMissingFilesAway`). One that is away
    /// already, as after Remove Download, stays so.
    /// - Parameter times: each file's modification time in milliseconds when it was copied, which tells a later
    ///   edit from the copy made; a file with none is read again at the next look.
    private func writePointer(
        in package: URL, bookID: UUID, manifest: String, contents: StoreManifest,
        files: [PackageFile], times: [String: Int64], uploaded: String?
    ) throws {
        let found = Set(files.map(\.path))
        let previous = StoreFetch.pointer(in: package)?.listingFilesThatWaited(in: package)
        // Those stay in the sync folder only, and another store's folder lacks them.
        let unheld = previous?.storeID == storeID ? previous?.unheld?.filter { !found.contains($0.path) } : nil
        let entries = contents.files.filter { entry in unheld?.contains { $0.path == entry.path } != true }
        let away = Set((previous?.files ?? []).filter { !$0.onThisDevice }.map(\.path))
        // A file the copy leaves out, which an older TextMouth downloaded, is still known by its digest.
        let unlisted = previous?.entriesToKeep(besides: Set(entries.map(\.path))) ?? []
        // A replacement carries its predecessor's pointer, but its package
        // need not contain the predecessor's content.md.* file.
        let retained = unlisted.filter { $0.cacheNamedSource != false || found.contains($0.path) }
        let pointer = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: bookID,
            manifest: manifest, uploaded: uploaded,
            files: entries.map { entry in
                entry.pointerEntry(here: found.contains(entry.path) || !away.contains(entry.path), modified: times[entry.path] ?? 0)
            } + retained,
            // Of a deletion made before TextMouth was last started, only this tells (`StoreFetch.afterStop`).
            deleted: previous?.deleted,
            // A restored library's copy, which didn't change, stays the version of the device that made it.
            madeFrom: contents.madeFrom, madeWithout: contents.madeWithout, carriedFrom: contents.carriedFrom,
            madeHere: previous?.manifest == manifest ? previous?.madeHere : true,
            unheld: unheld
        )
        try StoreFetch.write(pointer, in: package)
    }

    // MARK: Uploads and eviction

    /// Whether the drive reports every blob and the manifest of `result` uploaded, or, where it
    /// reports nothing, whether they are all copied (they are, once `back(up:)` returned). A
    /// failure is returned as the problem, so the status can say the drive is full.
    func uploadState(of result: StoreBackupResult, bookID: UUID) -> SyncUploadState {
        var anyUploading = false
        var anyReported = false
        for name in result.uploadNames {
            switch folder.access.uploadState(of: folder.bookFolder(bookID).appendingPathComponent(name)) {
            case .uploaded: anyReported = true
            case .uploading: anyUploading = true; anyReported = true
            case .failed(let problem): return .failed(problem)
            case .notReported: break
            }
        }
        if anyUploading { return .uploading }
        return anyReported ? .uploaded : .notReported
    }

    /// Records that the book's copy has uploaded and is recorded: the pointer names its manifest, in `uploaded` too,
    /// with each file's time as it was copied (`StoreBackupResult.modified`), so an edit or a deletion made since is
    /// found.
    func markUploaded(package: URL, bookID: UUID, result: StoreBackupResult) throws {
        let confirmed = result.manifest.files.first { $0.reservedContent || $0.cacheSourceMark == true }
        let original = confirmed.map { PackageFileNames.topLevelName($0.path) }
        let files = try Self.files(of: package, source: original)
        try writePointer(
            in: package, bookID: bookID, manifest: result.manifestName, contents: result.manifest,
            files: files, times: result.modified, uploaded: result.manifestName
        )
    }

    /// Hands the version `result`, just recorded, on to the package at `new`, which Replace Existing has put in the place
    /// of the one it was copied from. Under the version before it, the next sync would take this one for another device's,
    /// and bring the old files back. A package that only moved needs nothing: it holds that version's files, and its
    /// pointer has their times, where a replacement's has none.
    /// One whose files aren't here has no times either, and none of them was replaced: noted as deleted, they would go from
    /// the other devices too. So every file of a replacement is here, as `StoreFetch.carryPointer` leaves it, and there is one.
    func handOn(_ result: StoreBackupResult, bookID: UUID, to new: URL) throws {
        guard !DataDirectoryLocation(new).overlapsTemporaryBooks else { throw CocoaError(.fileWriteNoPermission) }
        guard let carried = StoreFetch.storedPointer(in: new)?.files, !carried.isEmpty,
              carried.allSatisfy({ $0.onThisDevice && $0.modified == 0 }) else { return }
        try StoreFetch.handOn(StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: bookID, manifest: result.manifestName,
            uploaded: result.manifestName, files: result.manifest.files.map { $0.pointerEntry(here: true, modified: 0) },
            madeFrom: result.manifest.madeFrom, madeWithout: result.manifest.madeWithout,
            carriedFrom: result.manifest.carriedFrom, madeHere: true
        ), to: new)
    }

    /// Evicts the local copies of an uploaded book's blobs, so the folder
    /// doesn't keep a second copy on this device; a refusal is a wait, not a
    /// failure. Returns how many it evicted.
    @discardableResult
    func evictBlobs(of result: StoreBackupResult, bookID: UUID) -> Int {
        var evicted = 0
        for name in result.uploadNames {
            if (try? folder.access.evictLocalCopy(of: folder.bookFolder(bookID).appendingPathComponent(name))) != nil { evicted += 1 }
        }
        return evicted
    }
}

// MARK: - A damaged copy (B259)

extension StoreBackup {
    /// Sends each file of the book at `package` again whose copy in the sync folder is damaged, as one is that was cut
    /// short, and the manifest with them (FU128). Nothing else does: a book that didn't change isn't copied, and a copy
    /// leaves out each blob whose name is there. So every other device would find the book damaged for good.
    ///
    /// A copy that isn't damaged is never written over:
    /// - Only a listed size that isn't the file's raises a doubt. A copy that isn't listed, or whose size can't be told, can
    ///   be on its way here from another device, and one that is uploading is on its way from this one.
    /// - The copy's own bytes decide, read once all of them are here (`StoreFetch.stage`). After its upload only iCloud
    ///   Drive has them, so most have to be downloaded. One that can't be read now isn't called damaged.
    /// - What takes its place has the checksum that the copy is named by, and so has every manifest that lists the blob.
    ///   Another device's good copy, come meanwhile, would hold the same bytes.
    ///
    /// The folder's names stay as they are, so another device needs no newer TextMouth to find the file whole. A copy that
    /// was altered and has its full length isn't found: every one would have to be downloaded to look.
    /// - Parameter mayFetch: asked before a doubtful copy is downloaded, with the most bytes it can have.
    /// - Returns: Whether the listed sizes can be relied on: false once a doubtful copy was whole after all. Each further
    ///   doubt could then cost a download, up to the whole library's, so the look ends there.
    /// - Throws: why a doubtful copy can't be read or replaced now. A later look tries again.
    func sendDamagedFilesAgain(of package: URL, bookID: UUID, mayFetch: @Sendable (_ bytes: Int64) -> Bool) async throws -> Bool {
        guard !DataDirectoryLocation(package).overlapsTemporaryBooks else { throw CocoaError(.fileReadNoPermission) }
        let bookFolder = folder.bookFolder(bookID)
        // What a listing leaves behind goes at once: a look over 1,000 books of 20 files held 130 MB more by its end (FU128).
        guard let pointer = StoreFetch.pointer(in: package), pointer.storeID == storeID, pointer.bookID == bookID,
              let listing = try? autoreleasepool(invoking: { try folder.access.list(bookFolder) }) else { return true }
        let listed = listing.dictionaryKeepingFirst { ($0.name, $0) }
        /// Whether the copy of `entry` may be damaged, and can be read now.
        func isDoubtful(_ entry: StoreManifest.File) -> Bool {
            guard let there = listed[entry.blob], let size = there.size, size != entry.size else { return false }
            return folder.access.uploadState(of: bookFolder.appendingPathComponent(entry.blob)) != .uploading
                && (there.isOnThisDevice || mayFetch(max(size, entry.size)))
        }
        // The manifest first: without it, no other device finds any of the files.
        if let (entry, data) = Self.manifestAgain(of: pointer, in: package), isDoubtful(entry),
           try await !sendAgainIfDamaged(entry, in: bookFolder, makeWhole: { try data.write(to: $0) }) { return false }
        for file in pointer.files {
            let entry = file.manifestEntry, own = package.appendingPathComponent(file.path)
            guard isDoubtful(entry), Self.isAsRecorded(own, by: file) else { continue }
            guard try await sendAgainIfDamaged(entry, in: bookFolder, makeWhole: { whole in
                try FileManager.default.copyItem(at: own, to: whole)
                SavedFile.unlock(whole)
            }) else { return false }
        }
        return true
    }

    /// Puts a whole copy of `entry` in the place of the one in `bookFolder` if that one is damaged. `makeWhole` makes it in
    /// staging: a copy is checked and sent, not the package's file itself, which can change meanwhile.
    /// - Returns: False where the copy in the folder was whole after all.
    private func sendAgainIfDamaged(_ entry: StoreManifest.File, in bookFolder: URL, makeWhole: (URL) throws -> Void) async throws -> Bool {
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let whole = staging.appendingPathComponent(UUID().uuidString.lowercased())
        defer { try? FileManager.default.removeItem(at: whole) }
        try makeWhole(whole)
        guard try FileDigest.sha256(of: whole) == entry.sha256 else { return true }
        do {
            let fetch = StoreFetch(folder: folder, storeID: storeID, staging: staging)
            try await FileManager.default.removeItem(at: fetch.stage(entry, from: bookFolder))
            return false
        } catch SyncProblem.damaged {
            try folder.access.copyIn(whole, to: bookFolder.appendingPathComponent(entry.blob), replacing: true)
            DiagnosticLog.event(.storage, "SYNC_BACKUP: the copy of a book's file was damaged, and is sent again") // l10n: no (debug log text)
            return true
        }
    }

    /// The manifest that `pointer`, the one of `package`, names, made again from what the pointer knows of it, with an entry
    /// as a file of the book has one. Nil where these bytes aren't the ones that its name is the checksum of, as of a
    /// manifest in which a later TextMouth said more.
    private static func manifestAgain(of pointer: StorePointer, in package: URL) -> (entry: StoreManifest.File, data: Data)? {
        var version = pointer.contents
        version.files = (version.files + (pointer.unheld ?? [])).sortedStably { $0.path < $1.path }
        // Where several files could open the book, the manifest can say which one does, and the pointer doesn't.
        for opens in [nil] + version.rowNames(in: package).sorted().map(Optional.some) {
            version.opens = opens
            guard let data = try? SyncFormats.encode(version) else { return nil }
            let digest = SHA256.hash(data: data).lowercaseHex, name = SyncNames.manifestName(sha256: digest)
            if name == pointer.manifest {
                return (StoreManifest.File(path: name, sha256: digest, blob: name, role: "manifest", size: Int64(data.count)), data)
            }
        }
        return nil
    }
}
