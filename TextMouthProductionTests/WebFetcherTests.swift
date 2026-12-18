import XCTest
@testable import TextMouth
@testable import TextMouthFeeds
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Fetching a web address as a book's file (FR67, `WebFetcher`): the file
/// is saved under the extension its kind is imported by, whichever of the
/// four ways names the kind; what the server said of it is recorded; and a
/// kind TextMouth does not read, a page too large, and a disk too full are
/// refused. Every request is answered by a stub server: none reaches the
/// network.
final class WebFetcherTests: XCTestCase {
    /// The stub server of one test.
    private var server = FeedStubServer()
    /// A network whose requests the stub servers answer.
    private var network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
    /// The download folders the test's fetches made, removed after it.
    private var folders: [URL] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        server = FeedStubServer()
        network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
        folders = []
    }

    override func tearDownWithError() throws {
        server.stop()
        for folder in folders {
            WebFetcher.discard(folder)
        }
        try super.tearDownWithError()
    }

    /// The download a fetch of `path` brings.
    private func download(_ path: String, from source: WebSource? = nil, conditional: Bool = false) async throws -> WebDownload {
        let result = try await WebFetcher.fetch(source ?? WebSource(address: server.url(path)), conditional: conditional, network: network)
        guard case .download(let download) = result else {
            throw XCTSkip("the server answered that nothing changed")
        }
        folders.append(download.folder)
        return download
    }

    /// The error a fetch of `path` throws, or nil when it throws none.
    private func failure(fetching path: String) async -> WebFetchError? {
        do {
            let fetched = try await download(path)
            XCTFail("\(path) was fetched as \(fetched.file.lastPathComponent)")
            return nil
        } catch {
            return error as? WebFetchError
        }
    }

    /// A small web page.
    private static let page = Data("<!DOCTYPE html><html><head><title>Tide Tables</title></head><body><p>High water at noon.</p></body></html>".utf8)

    // MARK: - The Kind, Each Way

    /// Named by its Content-Type, a page is saved as HTML, named for its
    /// address, with its validators and the time of the check recorded.
    func testAPageIsSavedByItsContentType() async throws {
        server.serve("/essays/tides.php", StubResponse(headers: ["Content-Type": "text/html; charset=utf-8", "ETag": "\"e1\"", "Last-Modified": "Sat, 28 Nov 2026 10:00:00 GMT"], body: Self.page))
        let now = Date(timeIntervalSince1970: 1_796_000_000)

        let result = try await WebFetcher.fetch(WebSource(address: server.url("/essays/tides.php")), conditional: false, network: network, now: now)
        guard case .download(let fetched) = result else { return XCTFail("no download") }
        folders.append(fetched.folder)

        XCTAssertEqual(fetched.file.lastPathComponent, "tides.html")
        XCTAssertTrue(fetched.isPage)
        XCTAssertFalse(fetched.isArchive)
        XCTAssertEqual(try Data(contentsOf: fetched.file), Self.page)
        XCTAssertEqual(fetched.source.address, server.url("/essays/tides.php"))
        XCTAssertNil(fetched.source.finalAddress)
        XCTAssertEqual(fetched.source.etag, "\"e1\"")
        XCTAssertEqual(fetched.source.lastModified, "Sat, 28 Nov 2026 10:00:00 GMT")
        XCTAssertEqual(fetched.source.lastChecked, now)
        XCTAssertNil(fetched.source.digest, "a page's digest is of its text, taken when it is read")
        XCTAssertEqual(fetched.folder.deletingLastPathComponent().lastPathComponent, "Web Downloads")
    }

    /// Named by its Content-Disposition, by its address, and by its first
    /// bytes, when the type says nothing certain; a file's digest is of its
    /// bytes.
    func testAFileIsSavedByItsNameItsAddressOrItsBytes() async throws {
        let pdf = Data("%PDF-1.7\n1 0 obj\n".utf8)
        server.serve("/get", StubResponse(headers: ["Content-Type": "application/octet-stream", "Content-Disposition": "attachment; filename=\"Ledger 1900.epub\""], body: Data([0x50, 0x4B, 0x03, 0x04])))
        server.serve("/files/minutes.rtf", StubResponse(headers: ["Content-Type": "application/octet-stream"], body: Data("{\\rtf1 Minutes}".utf8)))
        server.serve("/download", StubResponse(headers: ["Content-Type": "application/octet-stream"], body: pdf))
        server.serve("/notes", StubResponse(headers: ["Content-Type": "text/plain"], body: Data("Plain notes.".utf8)))

        let byName = try await download("/get")
        XCTAssertEqual(byName.file.lastPathComponent, "Ledger 1900.epub")
        XCTAssertFalse(byName.isPage)
        let byAddress = try await download("/files/minutes.rtf")
        XCTAssertEqual(byAddress.file.lastPathComponent, "minutes.rtf")
        let byBytes = try await download("/download")
        XCTAssertEqual(byBytes.file.lastPathComponent, "download.pdf")
        XCTAssertEqual(byBytes.source.digest, try WebFetcher.digest(ofFileAt: byBytes.file))
        XCTAssertEqual(byBytes.source.digest?.count, 64)
        let plain = try await download("/notes")
        XCTAssertEqual(plain.file.lastPathComponent, "notes.txt")
    }

    /// An archive is marked as one, since its books are imported each for
    /// itself.
    func testAnArchiveIsMarked() async throws {
        server.serve("/shelf.zip", StubResponse(headers: ["Content-Type": "application/zip"], body: Data([0x50, 0x4B, 0x03, 0x04])))
        let archive = try await download("/shelf.zip")
        XCTAssertTrue(archive.isArchive)
        XCTAssertEqual(archive.file.lastPathComponent, "shelf.zip")
    }

    // MARK: - Redirects and Validators

    /// A permanent redirect's target becomes the book's address; a
    /// temporary one keeps the address given and notes where the answer
    /// came from.
    func testAPermanentRedirectMovesTheAddress() async throws {
        server.serve("/old", .redirect(301, to: server.url("/new")))
        server.serve("/tonight", .redirect(302, to: server.url("/new")))
        server.serve("/new", StubResponse(headers: ["Content-Type": "text/html"], body: Self.page))

        let moved = try await download("/old")
        XCTAssertEqual(moved.source.address, server.url("/new"))
        XCTAssertNil(moved.source.finalAddress)
        let lent = try await download("/tonight")
        XCTAssertEqual(lent.source.address, server.url("/tonight"))
        XCTAssertEqual(lent.source.finalAddress, server.url("/new"))
    }

    /// A conditional fetch sends the copy's validators, and a 304 leaves
    /// nothing on disk; an unconditional one sends none.
    func testAConditionalFetchSendsTheCopysValidators() async throws {
        server.serve("/page", StubResponse(status: 304), StubResponse(headers: ["Content-Type": "text/html"], body: Self.page))
        var source = WebSource(address: server.url("/page"))
        source.etag = "\"e1\""
        source.lastModified = "Sat, 28 Nov 2026 10:00:00 GMT"

        let unchanged = try await WebFetcher.fetch(source, conditional: true, network: network)
        XCTAssertEqual(unchanged, .notModified(permanentURL: nil))
        XCTAssertEqual(server.requests(to: "/page").first?.value(forHTTPHeaderField: "If-None-Match"), "\"e1\"")

        _ = try await download("/page", from: source, conditional: false)
        XCTAssertNil(server.requests(to: "/page").last?.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertNil(server.requests(to: "/page").last?.value(forHTTPHeaderField: "If-Modified-Since"))
    }

    // MARK: - Refusals

    /// A kind TextMouth does not read is refused, by its headers or, when
    /// they say nothing, by its bytes; nothing stays on disk.
    func testAnUnreadableKindIsRefused() async {
        server.serve("/setup", StubResponse(headers: ["Content-Type": "application/x-msdownload"], body: Data(count: 2_048)))
        server.serve("/blob", StubResponse(headers: ["Content-Type": "application/octet-stream"], body: Data([0x00, 0x01, 0x02, 0x03])))
        /// The download folders on disk now.
        func foldersOnDisk() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.webDownloads.path)) ?? [])
        }
        let before = foldersOnDisk()

        let byHeaders = await failure(fetching: "/setup")
        XCTAssertEqual(byHeaders, .unreadableKind("application/x-msdownload"))
        let byBytes = await failure(fetching: "/blob")
        XCTAssertEqual(byBytes, .unreadableKind(nil))
        XCTAssertEqual(byBytes?.message(about: "x"), "TextMouth can't read the kind of file at that address.")
        XCTAssertEqual(foldersOnDisk(), before, "a refused download stayed on disk")
    }

    /// The network's own failures come through in the one wording, for an
    /// address.
    func testANetworkFailureIsWordedForAnAddress() async {
        server.serve("/missing", StubResponse(status: 404))
        server.serve("/blocked", StubResponse(status: 403))

        let missing = await failure(fetching: "/missing")
        XCTAssertEqual(missing, .fetch(.notFound))
        XCTAssertEqual(missing?.message(about: server.host), "The server says nothing is at that address (error 404).")
        let blocked = await failure(fetching: "/blocked")
        XCTAssertEqual(blocked, .fetch(.forbidden(host: server.host)))
    }

    /// A web page declared larger than a feed may be is refused before its
    /// body comes as a page, and a non-page file declared larger than
    /// `maximumFileBytes` is refused as a file (B45).
    func testAPageOverAFeedsLimitIsTooLarge() async {
        server.serve("/huge", StubResponse(headers: ["Content-Type": "text/html", "Content-Length": "\(FeedParser.maximumBytes + 1)"], body: Self.page))
        let huge = await failure(fetching: "/huge")
        XCTAssertEqual(huge, .fetch(.tooLarge(host: server.host)))
        XCTAssertEqual(huge?.message(about: server.host), "The page at \(server.host) is larger than TextMouth reads.")

        server.serve("/huge.epub", StubResponse(headers: ["Content-Type": "application/epub+zip", "Content-Length": "\(WebFetcher.maximumFileBytes + 1)"], body: Data(count: 16)))
        let hugeFile = await failure(fetching: "/huge.epub")
        XCTAssertEqual(hugeFile, .fileTooLarge(host: server.host))
        XCTAssertEqual(hugeFile?.message(about: server.host), "The file at \(server.host) is larger than TextMouth reads.")
    }

    /// A file larger than the disk has room for, the imports' reserve left
    /// free, is refused before its body comes, with its size; when the
    /// download's size is unknown and the disk is already inside its reserve,
    /// it is refused before its body comes without a "(Zero KB)" (B45).
    func testADiskWithoutRoomRefusesTheFileBeforeItsBody() async {
        server.serve("/album.mp3", StubResponse(headers: ["Content-Type": "audio/mpeg", "Content-Length": "5000000"], body: Data(count: 16)))
        server.serve("/unknown.epub", StubResponse(headers: ["Content-Type": "application/epub+zip", "Content-Length": "-1"], body: Data(count: 16)))
        var limits = ArchiveLimits.standard
        limits.freeSpace = { _ in 6_000_000 }
        limits.freeSpaceReserve = 2_000_000

        let short = await ArchiveLimits.$current.withValue(limits) { await failure(fetching: "/album.mp3") }

        XCTAssertEqual(short, .noRoom(bytes: 5_000_000))
        XCTAssertEqual(
            short?.message(about: "x"),
            "There isn't enough free storage for this file (\(ByteCountFormatter.string(fromByteCount: 5_000_000, countStyle: .file)))."
        )

        var insideReserve = ArchiveLimits.standard
        insideReserve.freeSpace = { _ in 1_000_000 }
        insideReserve.freeSpaceReserve = 2_000_000

        let unknown = await ArchiveLimits.$current.withValue(insideReserve) { await failure(fetching: "/unknown.epub") }

        XCTAssertEqual(unknown, .noRoom(bytes: nil))
        XCTAssertEqual(unknown?.message(about: "x"), "There isn't enough free storage for this file.")
        XCTAssertFalse(unknown?.message(about: "x").contains("Zero KB") ?? true)
    }

    /// A file of no declared size that grows past the room on the disk is
    /// stopped while it comes, and its refusal names no size: the room left
    /// is not the file's size (B45).
    func testAFileOfNoDeclaredSizeThatOutgrowsTheRoomNamesNoSize() async {
        server.serve("/growing.epub", StubResponse(headers: ["Content-Type": "application/epub+zip", "Content-Length": "-1"], body: Data(count: 6_000)))
        var limits = ArchiveLimits.standard
        // 2,500 bytes of room beyond the reserve, less than the body brings.
        limits.freeSpace = { _ in 2_000_000 + 2_500 }
        limits.freeSpaceReserve = 2_000_000

        let grown = await ArchiveLimits.$current.withValue(limits) { await failure(fetching: "/growing.epub") }

        XCTAssertEqual(grown, .noRoom(bytes: nil))
        XCTAssertEqual(grown?.message(about: "x"), "There isn't enough free storage for this file.")
    }

    /// What an answer is admitted up to before its body comes, row by row:
    /// a page a feed's size and any other file the most a fetch keeps,
    /// while it comes as well as by what it declares; a body of no declared
    /// size no further than the room on the disk, past which it fails for
    /// want of room; and a declared size the disk has no room for, or a kind
    /// TextMouth does not read, refused.
    func testAnAnswerIsAdmittedUpToItsKindsLimitAndTheRoomOnTheDisk() throws {
        let page = Int64(FeedParser.maximumBytes)
        let file = WebFetcher.maximumFileBytes
        let plenty = 10 * file
        let overAPage = page + 1
        let reserve = ArchiveLimits.standard.freeSpaceReserve
        let rows: [(type: String, length: Int64?, room: Int64, limit: Int64?, reason: WebFetchError?)] = [
            ("text/html; charset=utf-8", nil, plenty, page, nil),
            ("application/epub+zip", nil, plenty, file, .fileTooLarge(host: "news.example")),
            ("text/html", overAPage, plenty, page, nil),
            ("application/epub+zip", file + 1, plenty, file, .fileTooLarge(host: "news.example")),
            // The room left is not the file's size: its refusal names no size (B45).
            ("application/epub+zip", nil, 50_000_000, 50_000_000, .noRoom(bytes: nil)),
            ("application/epub+zip", nil, 0, nil, .noRoom(bytes: nil)),
            ("text/html", nil, 0, nil, .noRoom(bytes: nil)),
            ("application/epub+zip", 40_000_000, 50_000_000, file, .fileTooLarge(host: "news.example")),
            ("application/epub+zip", 60_000_000, 50_000_000, nil, .noRoom(bytes: 60_000_000)),
            ("application/x-msdownload", nil, plenty, nil, .unreadableKind("application/x-msdownload")),
        ]
        let address = try XCTUnwrap(URL(string: "https://news.example/harbour/ferry"))
        let folder = MachineLocalPaths.webDownloads.appendingPathComponent("admission", isDirectory: true)
        for row in rows {
            var limits = ArchiveLimits.standard
            let free = row.room + reserve
            limits.freeSpace = { _ in free }
            let headers = ["Content-Type": row.type, "Content-Length": row.length.map { "\($0)" } ?? "-1"]
            let response = try XCTUnwrap(HTTPURLResponse(url: address, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
            let admitted: (limit: Int64?, reason: WebFetchError?)
            switch WebFetcher.admission(of: response, savingIn: folder, limits: limits) {
            case .admit(let limit, let overLimit):
                admitted = (limit, overLimit as? WebFetchError)
            case .refuse(let reason):
                admitted = (nil, reason as? WebFetchError)
            }
            XCTAssertEqual(admitted.limit, row.limit, "\(row)")
            XCTAssertEqual(admitted.reason, row.reason, "\(row)")
        }
    }

    // MARK: - Left on Disk

    /// A download's folder that waited longer than a day is removed when
    /// the next fetch begins; a fresh one stays.
    func testStaleDownloadsAreSwept() throws {
        let root = MachineLocalPaths.webDownloads
        let old = root.appendingPathComponent("old-\(UUID().uuidString)", isDirectory: true)
        let fresh = root.appendingPathComponent("fresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        folders += [old, fresh]

        WebFetcher.sweepStaleDownloads(now: Date().addingTimeInterval(WebFetcher.staleAfter - 60))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        WebFetcher.sweepStaleDownloads(now: Date().addingTimeInterval(WebFetcher.staleAfter + 60))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path), "both were made at the same moment")
    }
}
