import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers
import TextMouthSearch

// MARK: - A Library Row as Search Library Reads It

extension LibrarySearchBook {
    /// Download Now would reload the original address. Search Library
    /// can only explain why it cannot get this text on its own.
    var awaitsWebText: Bool {
        guard let packageURL else { return false }
        return DatalessFiles.withoutDownloading { SyncPlaceholder.awaitsWebLoad(packageURL) }
    }

    /// A sync can replace the pointer without changing the library row.
    /// Recheck the two local files after a wait or a scan without decoding
    /// the same pointer again. A newly arrived local text takes precedence.
    func stillNeedsText(for version: ContentFileIdentity) -> Bool {
        guard let packageURL else { return false }
        return DatalessFiles.withoutDownloading {
            ContentFileIdentity(of: packageURL.appendingPathComponent(StorePointer.fileName)) == version
                && ContentFileIdentity(of: contentURL) == nil
        }
    }

    /// The pointer is written atomically. Take its identity on both sides
    /// of the read so no search can put yesterday's text under today's key.
    /// Ignore a replaced book's old pointer and a deliberate deletion.
    func searchPointer() -> (pointer: StorePointer, version: ContentFileIdentity)? {
        guard let packageURL else { return nil }
        let url = packageURL.appendingPathComponent(StorePointer.fileName)
        return DatalessFiles.withoutDownloading {
            guard let version = ContentFileIdentity(of: url),
                  let pointer = StoreFetch.storedPointer(in: packageURL),
                  pointer.bookID == id, pointer.formatVersion == SyncFormats.currentVersion,
                  pointer.recording == nil, pointer.arriving == nil,
                  pointer.deleted?[contentURL.lastPathComponent] == nil,
                  pointer.files.isEmpty || pointer.files.contains(where: { !$0.onThisDevice }),
                  version == ContentFileIdentity(of: url) else { return nil }
            return (pointer, version)
        }
    }

    /// The search's view of `book`, a library row: its content.md and its
    /// package, where the reader finds them. It is the app's, beside the
    /// search engine rather than in it, since only the app knows `Book`.
    init(_ book: Book) {
        let package = book.tmbDirectory
        self.init(
            id: book.id,
            title: book.title,
            author: book.briefAuthor,
            contentURL: TextMouthPaths.contentMarkdownPath(in: package),
            packageURL: book.tmbDirectoryName.isEmpty ? nil : package,
            isAudiobook: book.format.isAudio
        )
        tableReading = book.tableReading
        // Where a transcript's audio is looked at before its matches are
        // given times (DR04). An explicit directory hint avoids a file
        // lookup per audiobook on the main actor. The index later tells
        // TranscriptionPlan when to treat this path as a folder.
        audioURL = book.format.isAudio ? URL(fileURLWithPath: book.filePath, isDirectory: false) : nil
        // The same, with no file lookup, to say a password is why a book
        // has no text (FU10).
        ownFileURL = book.format.isAudio ? nil : URL(fileURLWithPath: book.filePath, isDirectory: false)
        ownFormat = book.format
    }
}

// MARK: - Text alone, on request (FR44)

/// A search never calls Download Now. A sync folder has separate blobs,
/// and an older cloud library may let the provider fetch a single file.
/// Neither path writes a book, a pointer, or the listener's reading dates.
struct LibrarySearchCloud: Sendable {
    /// Three transfers can overlap a provider's wait, without asking it
    /// for the whole library. Only one of the three parses at a time.
    static let width = 3
    static let maximumBytes: Int64 = 32 * 1_048_576
    static let wait: Duration = .seconds(60)

    /// To time real searches on either device, launch a Debug build
    /// with TEXTMOUTH_MEASURE_CLOUD_SEARCH set to 1 or 3. Use comparable
    /// uncached selections. Never evict a real book to repeat a trial.
    static func measurementWidth(_ environment: [String: String]) -> Int? {
        guard let value = environment["TEXTMOUTH_MEASURE_CLOUD_SEARCH"],
              let count = Int(value), count == 1 || count == width else { return nil }
        return count
    }

    /// Keep only the identity and the file to fetch, never a library's
    /// worth of manifests or the bytes of a book on the main actor.
    struct Item: Sendable {
        let book: LibrarySearchBook
        let order: Int
        let version: ContentFileIdentity?
        var bytes: Int64?
        var file: StoreManifest.File?
    }

    /// What the search left for the listener to choose.
    struct Offer: Sendable {
        var items: [Item] = []
        var failures: Set<Failure> = []

        /// Nil asks for permission to read manifests before offering text.
        var bytes: Int64? {
            var sum: Int64 = 0
            for item in items {
                guard let size = item.bytes else { return nil }
                sum += size
            }
            return sum
        }
    }

    /// A failure is reported once per kind. A full disk or no network
    /// ends the batch too, so the next book doesn't meet the same problem.
    enum Failure: Error, Hashable {
        case noText, changed, offline, stalled, full, damaged, unavailable, tooLarge
        case busy, missingFolder, laterVersion, syncOff

        /// Don't keep trying the same unavailable folder for every book.
        var stopsBatch: Bool {
            switch self {
            case .offline, .stalled, .full, .busy, .missingFolder, .laterVersion, .syncOff: true
            case .noText, .changed, .damaged, .unavailable, .tooLarge: false
            }
        }

        /// Don't pass a provider's file names, or a device ID, to speech.
        static func reason(_ error: Error) -> Self {
            if let failure = error as? Self { return failure }
            if ErrorLogDescription.isOutOfSpace(error) || error is LibrarySearchTextStore.StoreError { return .full }
            switch error {
            case SyncProblem.offline: return .offline
            case let url as URLError where url.code == .notConnectedToInternet: return .offline
            case SyncProblem.outOfSpace, SyncProblem.deviceFull: return .full
            case SyncProblem.notDownloaded: return .stalled
            case SyncProblem.folderBusy: return .busy
            case SyncProblem.folderMissing: return .missingFolder
            case SyncProblem.laterVersion: return .laterVersion
            case SyncProblem.damaged: return .damaged
            default: return .unavailable
            }
        }
    }

    let store: LibrarySearchTextStore
    let storeID: UUID?
    let access: (any SyncFolderAccess)?
    /// A standalone test drive has no SyncCenter. The app checks its
    /// current store before each read through the batch's saved bookmark.
    var activeStoreID: (@MainActor @Sendable () -> UUID?)?

    /// Turning off sync or joining another folder ends the old batch.
    private func requireActiveStore() async throws {
        guard let activeStoreID else { return }
        guard let current = await activeStoreID() else { throw Failure.syncOff }
        guard current == storeID else { throw Failure.missingFolder }
    }

    /// The usual sweep has already checked openings, plays, the date
    /// removals began and the protected books. Count the cache write as
    /// arrival. Reading it again never extends the stay. Only the search
    /// cache is disposable, even if the book has since changed.
    static func expire(_ ids: [UUID], days: Int, now: Date, store: LibrarySearchTextStore = .shared) {
        for id in ids {
            let url = store.url(for: id)
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  SyncSpacePolicy.isDue(lastInUse: date, days: days, now: now) else { continue }
            store.remove(bookID: id)
        }
    }

    /// Resolve the current bookmark only on an explicit request, once
    /// for the batch. The factory supplies the iPhone's scoped access.
    @MainActor static func live() -> Self {
        let id = SyncCenter.shared.storeID
        let bookmark = id == nil ? nil : SyncPreferences.bookmark.read(from: TextMouthRuntime.current.preferences)
        return Self(store: .shared, storeID: id, access: bookmark.map { SyncFolderAccessFactory.make($0) },
                    activeStoreID: { SyncCenter.shared.storeID })
    }

    /// Inspect local metadata only, after a search that skipped cloud
    /// books. A package the provider handles as one unit stays untouched.
    static func offer(
        for books: [LibrarySearchBook], skipped: [Int],
        files: any LibrarySearchFileAccess, stopped: () -> Bool
    ) -> Offer {
        var offer = Offer()
        for order in skipped where books.indices.contains(order) {
            if stopped() { break }
            let book = books[order]
            guard let package = book.packageURL else {
                offer.failures.insert(.noText)
                continue
            }
            if files.isInCloud(package) || book.awaitsWebText {
                offer.failures.insert(.noText)
            } else if files.isInCloud(book.contentURL) {
                let size = DatalessFiles.withoutDownloading { ContentFileIdentity(of: book.contentURL)?.byteCount }
                guard let size, size > 0 else {
                    offer.failures.insert(.noText)
                    continue
                }
                guard size <= maximumBytes else {
                    offer.failures.insert(.tooLarge)
                    continue
                }
                offer.items.append(Item(book: book, order: order, version: nil, bytes: size))
            } else if SyncActivity.isOn, ContentFileIdentity(of: book.contentURL) == nil,
                      let known = book.searchPointer() {
                let text = known.pointer.files.first { $0.path == PackageFileNames.contentMarkdownFileName }
                // A new placeholder knows only the manifest name. A
                // partial fetch can know the size but still hold an old
                // digest. Always verify against the named manifest.
                if let text, text.size > maximumBytes {
                    offer.failures.insert(.tooLarge)
                } else if text == nil && !known.pointer.files.isEmpty {
                    offer.failures.insert(.noText)
                } else {
                    let size = text.flatMap { $0.size > 0 ? $0.size : nil }
                    offer.items.append(Item(book: book, order: order, version: known.version, bytes: size))
                }
            } else {
                offer.failures.insert(.changed)
            }
        }
        return offer
    }

    /// In a size check the only read is the manifest. A download reads
    /// just its content.md entry, never another file as a substitute.
    func process(_ item: Item, checking: Bool) async throws -> Item {
        try Task.checkCancellation()
        guard let version = item.version else {
            if !checking { try await bringDatalessFile(item) }
            return item
        }
        try await requireActiveStore()
        guard let access, let storeID else { throw Failure.missingFolder }
        let book = item.book
        guard let current = book.searchPointer(), current.version == version,
              current.pointer.storeID == storeID, ContentFileIdentity(of: book.contentURL) == nil else {
            throw Failure.changed
        }
        // A previous request may have stopped between the atomic write
        // and the search. The engine will reopen this same checked file.
        if !checking, FileManager.default.fileExists(atPath: store.url(for: book.id).path),
           case .stored(let cached, let key) = store.lookUp(book, fileAccess: MaintenanceFileAccess.live) {
            cached.close()
            guard key.content == version else { throw Failure.changed }
            return item
        }
        let name = current.pointer.manifest
        let digest = String(name.prefix(64))
        guard SyncNames.isDigest(digest), SyncNames.manifestName(sha256: digest) == name else { throw Failure.damaged }
        return try await access.withFolder { root in
            let folder = SyncFolder(root: root, access: access)
            let temporary = store.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let fetch = StoreFetch(folder: folder, storeID: storeID, staging: temporary, perFile: Self.wait)
            var result = item
            if result.file == nil {
                let manifest = try await fetch.storedManifest(named: name, of: book.id)
                let texts = manifest.files.filter { $0.path == PackageFileNames.contentMarkdownFileName }
                guard let file = texts.first, texts.count == 1, file.role == "other",
                      file.size > 0 else { throw Failure.noText }
                // The general manifest check permits any safe extension.
                // A text-only request must never ask for an audio blob.
                guard file.blob == SyncNames.blobName(sha256: file.sha256, pathExtension: "md") else {
                    throw Failure.damaged
                }
                guard file.size <= Self.maximumBytes else { throw Failure.tooLarge }
                guard checking || item.bytes == file.size else { throw Failure.changed }
                guard book.stillNeedsText(for: version) else { throw Failure.changed }
                result.bytes = file.size
                result.file = file
            }
            guard !checking, let file = result.file else { return result }
            // A manifest read may itself have waited for a minute.
            try await requireActiveStore()
            try Task.checkCancellation()
            // Reserve for both the provider's copy and staging. The
            // search store separately charges its finished file.
            guard store.space.take(2 * file.size, in: store.folder) else { throw Failure.full }
            defer { try? FileManager.default.removeItem(at: temporary) }
            let url = try await fetch.stage(file, from: folder.bookFolder(book.id))
            try await Parser.shared.keep(url, for: book, version: version, in: store)
            return result
        }
    }

    /// A provider-managed content.md already has its final place. Never
    /// ask to bring a package back, even if it was evicted since the offer.
    private func bringDatalessFile(_ item: Item) async throws {
        let book = item.book
        guard let package = book.packageURL, !MaintenanceFileAccess.live.isInCloud(package),
              let size = item.bytes, ContentFileIdentity(of: book.contentURL)?.byteCount == size else { throw Failure.changed }
        guard store.space.take(size, in: package) else { throw Failure.full }
        try await SyncFolderIO.waitUntilHere(
            book.contentURL, within: Self.wait, items: UbiquitousItemStatusProvider(),
            reachability: .system, pollInterval: .milliseconds(500)
        )
        if MaintenanceFileAccess.live.isInCloud(book.contentURL) { throw Failure.noText }
    }

    /// Serialize the memory-intensive parse across transfers and across
    /// a cancelled search winding down as another starts.
    private actor Parser {
        static let shared = Parser()

        /// A deletion or a new version during the wait invalidates the
        /// offer. A later change makes this cache key unusable too.
        func keep(_ url: URL, for book: LibrarySearchBook, version: ContentFileIdentity, in store: LibrarySearchTextStore) throws {
            try Task.checkCancellation()
            guard book.stillNeedsText(for: version) else { throw Failure.changed }
            try store.cacheDownload(at: url, for: book, version: version)
        }
    }
}
