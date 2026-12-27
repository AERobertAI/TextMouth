import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - Fetching a Web Address as a Book's File (FR67)

/// Why a web address could not be added or reloaded (FR67), in sentences a
/// listener reads. The network's own failures keep the feed engine's one
/// wording (`FeedFetchError.message(for:isPhone:)`, FU19).
enum WebFetchError: Error, Equatable, Sendable {
    /// The request failed as any fetch of the feed engine's can.
    case fetch(FeedFetchError)
    /// The address answered with a kind of file TextMouth does not read;
    /// `kind` names it (a MIME type, or an extension), when anything does.
    case unreadableKind(String?)
    /// The address answered with a file (not a web page) larger than
    /// TextMouth reads (`WebFetcher.maximumFileBytes`), at `host` (B45).
    case fileTooLarge(host: String)
    /// The disk lacks room for the file, naming its size in bytes when known (B45).
    case noRoom(bytes: Int64?)

    /// The sentence the sheet shows and VoiceOver speaks; `name` is what a
    /// sentence calls what was being fetched (the book's title, or the
    /// address's host).
    func message(about name: String) -> String {
        switch self {
        case .fetch(let error):
            return error.message(for: .address(name: name))
        case .unreadableKind(let kind):
            return WebSourceWording.unreadableKind(kind)
        case .fileTooLarge(let host):
            return WebSourceWording.fileTooLarge(host: host)
        case .noRoom(let bytes):
            return WebSourceWording.noRoom(bytes: bytes)
        }
    }

    /// Whether the failure only puts a scheduled reload off (FR69), by the
    /// feed engine's own rule for a scheduled refresh
    /// (`FeedRefreshError.isPostponement`, and offline): nothing is wrong
    /// with the address, so nothing is recorded against the book.
    var postponesScheduledWork: Bool {
        guard case .fetch(let error) = self else { return false }
        return FeedRefreshError.fetch(error).isPostponement || error == .offline
    }

    /// The failure in English, for the debug log.
    var logName: String {
        switch self {
        case .fetch(let error): return error.logName
        case .unreadableKind(let kind): return "a kind TextMouth does not read (\(kind ?? "unnamed"))" // l10n: no (debug log text)
        case .fileTooLarge(let host): return "\(host): the file is too large" // l10n: no (debug log text)
        case .noRoom(let bytes):
            if let bytes, bytes > 0 {
                return "no room for \(bytes) bytes" // l10n: no (debug log text)
            }
            return "no room" // l10n: no (debug log text)
        }
    }
}

/// A file fetched from a web address, waiting in a folder of its own for
/// its import, with what was learnt of it.
struct WebDownload: Equatable, Sendable {
    /// The file, named for the book it becomes, under the extension its
    /// kind is imported by.
    var file: URL
    /// The folder made for this download alone, removed once the file is
    /// imported or given up (`WebFetcher.discard(_:)`).
    var folder: URL
    /// The address with what the server said of this copy: its validators,
    /// its digest, and when it was fetched.
    var source: WebSource
    /// Whether the file is a web page, which is read in reader mode and
    /// compared by its text.
    var isPage: Bool
    /// Whether the file is an archive. Each book in it is imported for
    /// itself, and records its path there (`WebSource.archiveMember`).
    var isArchive: Bool
    /// The page read for its digest, kept through a reload's confirmation.
    var page: WebPageText.Reading?

    /// A page is compared by its text. A failed read clears the digest so
    /// the next copy counts as changed. Other files keep their byte digest.
    func readingPage(as reading: HTMLReading) -> Self {
        guard isPage else { return self }
        var copy = self
        copy.page = try? WebPageText.read(pageAt: file, reading: reading, sourceURL: source.address)
        copy.source.digest = copy.page?.digest
        return copy
    }
}

/// What asking a web address found.
enum WebFetchResult: Equatable, Sendable {
    /// The server says the copy the book holds has not changed (304), at
    /// the address every redirect led to when all were permanent.
    case notModified(permanentURL: URL?)
    /// A copy, fetched.
    case download(WebDownload)
}

extension MachineLocalPaths {
    /// Files fetched from web addresses waiting to be imported (FR67), each
    /// in a folder of its own, on this device's own disk beside the feeds'
    /// (`feedDownloads`). A folder an interrupted import left is removed
    /// when the next fetch begins (`WebFetcher.sweepStaleDownloads(now:)`).
    static var webDownloads: URL {
        root.appendingPathComponent("Web Downloads", isDirectory: true)
    }
}

/// Fetches a web address into a file ready for `FileImportService` (FR67),
/// on the feed engine's network (`FeedNetwork.fetchFile`): one GET, with the
/// validators of the copy a book holds when it is a reload, no cookie, no
/// cache, no Referer, and TextMouth's own User-Agent.
///
/// The kind is decided from the answer (`WebContentType`), and a kind
/// TextMouth does not read, a page over a feed's size limit, a file over
/// `maximumFileBytes`, and a disk without room are refused before the body
/// is downloaded, wherever the answer's headers already say so, and while
/// it comes otherwise (`admission(of:savingIn:limits:)`).
enum WebFetcher {
    /// The largest file fetched from the web: past it the fetch stops,
    /// whatever the disk holds. A web page is held to a feed's limit
    /// (`FeedParser.maximumBytes`).
    static let maximumFileBytes: Int64 = 2 * 1_024 * 1_024 * 1_024

    /// How long a download's folder may wait before the next fetch removes
    /// it: longer than any import, password question included.
    static let staleAfter: TimeInterval = 24 * 3_600

    /// What a request says it takes: web pages and books first, then
    /// anything, since the kind is decided from the answer.
    static let acceptHeader = "text/html,application/xhtml+xml,application/epub+zip,application/pdf;q=0.9,*/*;q=0.8" // l10n: no (an HTTP header's value)

    /// Fetches what `source` names: with `conditional`, sending the
    /// validators `source` holds, so an unchanged copy answers
    /// `.notModified`; otherwise always the copy. The download's record is
    /// `source` brought up to date: the address every permanent redirect led
    /// to, the last answer's address, its validators and digest, and `now`
    /// as when it was checked. A `discretionary` fetch, a scheduled
    /// reload's (FR69), waits for a network without data limits, as a
    /// scheduled refresh of a feed does.
    /// - Throws: `WebFetchError`; nothing is left on disk then.
    static func fetch(
        _ source: WebSource,
        conditional: Bool,
        discretionary: Bool = false,
        network: FeedNetwork = .app,
        now: Date = Date()
    ) async throws -> WebFetchResult {
        sweepStaleDownloads(now: now)
        let folder = MachineLocalPaths.webDownloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let body = folder.appendingPathComponent("download") // l10n: no (a working file's name)
        let host = FeedHost.of(source.address)
        // Read here, in the fetch's own task: the limits are task-local, and
        // the answer is admitted on URLSession's queue.
        let limits = ArchiveLimits.current
        do {
            let result = try await network.fetchFile(
                source.address,
                etag: conditional ? source.etag : nil,
                lastModified: conditional ? source.lastModified : nil,
                // What TextMouth reads, in the interface's language.
                headers: ["Accept": acceptHeader, "Accept-Language": InterfaceLanguage.current.language], // l10n: no (HTTP header names)
                discretionary: discretionary,
                to: body,
                limit: maximumFileBytes,
                admit: { response in admission(of: response, savingIn: folder, limits: limits) }
            )
            switch result {
            case .notModified(let permanentURL):
                discard(folder)
                return .notModified(permanentURL: permanentURL)
            case .file(let fetched):
                return .download(try download(from: fetched, in: folder, source: source, now: now))
            }
        } catch {
            discard(folder)
            if let known = error as? WebFetchError {
                throw known
            }
            if let fetchError = error as? FeedFetchError {
                throw WebFetchError.fetch(fetchError)
            }
            throw WebFetchError.fetch(.from(error, host: host))
        }
    }

    /// What becomes of the answer `response` before its body comes:
    /// - refused, when its headers already say it is a kind TextMouth does
    ///   not read, or it declares a size the disk holding `folder` has no
    ///   room for, the reserve every import keeps free left free (`limits`,
    ///   the imports' own), or it declares no size while the disk has no
    ///   room left at all;
    /// - otherwise admitted up to a web page's size (a feed's,
    ///   `FeedParser.maximumBytes`) when its headers name a page, or any
    ///   file's (`maximumFileBytes`), before it comes and while it comes,
    ///   past which a file that is no page is refused as a file
    ///   (`WebFetchError.fileTooLarge`); and a body whose size is not
    ///   declared up to the room on the disk too, so it can never fill the
    ///   disk, past which it is refused for want of room with no size named,
    ///   since the room left is not the file's size (B45).
    static func admission(of response: HTTPURLResponse, savingIn folder: URL, limits: ArchiveLimits) -> FeedFileAdmission {
        let headers = headers(of: response)
        if WebContentType.isKnownUnreadable(headers) {
            return .refuse(WebFetchError.unreadableKind(WebContentType.describedKind(of: headers)))
        }
        let isPage = WebContentType.extensionFromHeaders(headers) == "html"
        let kindLimit = isPage ? Int64(FeedParser.maximumBytes) : maximumFileBytes
        // A non-page file past its limit names itself as a file, not a web page (B45).
        let overKindLimit: (any Error & Sendable)? = isPage ? nil : WebFetchError.fileTooLarge(host: FeedHost.of(headers.finalURL))
        let expected = response.expectedContentLength
        // A body declared larger than its kind's limit is refused as too large, by the fetch.
        guard expected <= kindLimit,
              let available = limits.freeSpace(folder.deletingLastPathComponent().deletingLastPathComponent()) else {
            return .admit(limit: kindLimit, overLimit: overKindLimit)
        }
        let room = max(available - limits.freeSpaceReserve, 0)
        if expected > 0 {
            return expected > room ? .refuse(WebFetchError.noRoom(bytes: expected)) : .admit(limit: kindLimit, overLimit: overKindLimit)
        }
        // A body of no declared size has no size to name when the room runs
        // out: the room left is not the file's size, so the refusal names
        // none, not "(Zero KB)" or the room as if it were the file's (B45).
        let noRoom = WebFetchError.noRoom(bytes: nil)
        if room == 0 {
            // Already inside the free-space reserve: refused before any of it comes.
            return .refuse(noRoom)
        }
        return room < kindLimit ? .admit(limit: room, overLimit: noRoom) : .admit(limit: kindLimit, overLimit: overKindLimit)
    }

    /// What `response` says of itself, for `WebContentType`.
    private static func headers(of response: HTTPURLResponse) -> WebContentType.Headers {
        WebContentType.Headers(
            mimeType: response.mimeType,
            suggestedFilename: response.suggestedFilename,
            contentDisposition: response.value(forHTTPHeaderField: "Content-Disposition"),
            finalURL: response.url ?? URL(fileURLWithPath: "/")
        )
    }

    /// The download `fetched` is, once its kind is decided from its headers
    /// and first bytes and its file is renamed for it in `folder`.
    /// - Throws: `WebFetchError.unreadableKind` for a kind TextMouth does
    ///   not read, `.fetch(.tooLarge)` for a page over a feed's limit, and
    ///   `.fetch(.connectionFailed)`, with the system's reason, when the
    ///   file can't be renamed or read.
    private static func download(
        from fetched: FeedFetchedFile, in folder: URL, source: WebSource, now: Date
    ) throws -> WebDownload {
        let headers = WebContentType.Headers(
            mimeType: fetched.mimeType,
            suggestedFilename: fetched.suggestedFilename,
            contentDisposition: fetched.contentDisposition,
            finalURL: fetched.finalURL
        )
        let firstBytes = AudioContentSniffer.firstBytes(of: fetched.file, upTo: WebContentType.sniffLength) ?? []
        guard let fileExtension = WebContentType.fileExtension(headers: headers, firstBytes: firstBytes) else {
            throw WebFetchError.unreadableKind(WebContentType.describedKind(of: headers))
        }
        let isPage = fileExtension == "html"
        if isPage, fetched.byteCount > Int64(FeedParser.maximumBytes) {
            throw WebFetchError.fetch(.tooLarge(host: FeedHost.of(fetched.finalURL)))
        }
        let name = fileName(headers: headers, fileExtension: fileExtension)
        let file = folder.appendingPathComponent(name)
        var updated = source
        do {
            try FileManager.default.moveItem(at: fetched.file, to: file)
            updated.digest = try isPage ? nil : digest(ofFileAt: file)
        } catch {
            throw WebFetchError.fetch(.connectionFailed(host: FeedHost.of(fetched.finalURL), reason: error.localizedDescription))
        }
        // The address every permanent redirect led to is the book's from now on.
        if let permanent = fetched.permanentURL {
            updated.address = permanent
        }
        updated.finalAddress = fetched.finalURL == updated.address ? nil : fetched.finalURL
        updated.etag = fetched.etag
        updated.lastModified = fetched.lastModified
        updated.lastChecked = now
        updated.lastProblem = nil
        return WebDownload(
            file: file,
            folder: folder,
            source: updated,
            isPage: isPage,
            isArchive: ArchiveInspection.isArchive(named: name)
        )
    }

    /// The most bytes of UTF-8 the name of a downloaded file keeps before
    /// its extension: a file name may hold 255, and one character can take
    /// many (a letter under a pile of marks), so 80 characters alone do not
    /// keep a name a server suggests short enough.
    static let longestNameStemBytes = 200

    /// The name the downloaded file gets, which names its book until its
    /// own title is read: the stem of the file name its answer suggests
    /// (its Content-Disposition's, else the last part of its address),
    /// else its server's host; made a plain file name
    /// (`plainFileNameStem(_:before:)`), then `fileExtension`.
    static func fileName(headers: WebContentType.Headers, fileExtension: String) -> String {
        let suggested = WebContentType.dispositionFilename(headers.contentDisposition)
            ?? headers.finalURL.lastPathComponent.removingPercentEncoding
            ?? ""
        let suffix = "." + fileExtension
        var stem = plainFileNameStem((suggested as NSString).deletingPathExtension, before: suffix)
        if stem.isEmpty {
            stem = plainFileNameStem(headers.finalURL.host ?? "Web Page", before: suffix) // l10n: no (a file name made when an address names none)
        }
        return stem + suffix
    }

    /// `name` as the stem of a file name that ends in `suffix`: without what
    /// a file name can't hold (control and format characters, slashes,
    /// colons, backslashes, and marks past the most it holds in a row, B44),
    /// the white space around it, or the dots it starts with (a hidden file,
    /// which a package's reader passes over, and "." and ".."), and cut, at
    /// whole characters, to 80 characters, `longestNameStemBytes` bytes, and
    /// what `suffix` leaves of a file name's limit (`FileNameLength`), which
    /// only a name its decomposition lengthens can reach. Empty when nothing
    /// is left.
    private static func plainFileNameStem(_ name: String, before suffix: String) -> String {
        var kept = String(String.UnicodeScalarView(name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !"/:\\".unicodeScalars.contains($0)
        })).droppingMarksAFileNameRefuses().trimmingCharacters(in: .whitespaces)
        while kept.hasPrefix(".") {
            kept.removeFirst()
        }
        var room = FileNameLength.limit - FileNameLength(of: suffix)
        room.bytes = min(room.bytes, longestNameStemBytes)
        return kept.prefix(80).fileNamePrefix(within: room).trimmingCharacters(in: .whitespaces)
    }

    /// The SHA-256 digest of the file at `url`, in hexadecimal, read in
    /// pieces so a large file is never held in memory.
    static func digest(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
            hasher.update(data: piece)
        }
        return hasher.finalize().lowercaseHex
    }

    /// The SHA-256 digest of `text`, in hexadecimal: what a web page is
    /// compared by, the text it reads as.
    static func digest(ofText text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).lowercaseHex
    }

    /// Removes the folder of a download that was imported or given up.
    static func discard(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Removes the download `download`'s folder.
    static func discard(_ download: WebDownload) {
        discard(download.folder)
    }

    /// Removes the download folders older than `staleAfter` at `now`: what a
    /// quit or a crash left between a fetch and its import.
    static func sweepStaleDownloads(now: Date) {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: MachineLocalPaths.webDownloads, includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        for folder in folders {
            let made = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
            if now.timeIntervalSince(made) > staleAfter {
                discard(folder)
            }
        }
    }
}
