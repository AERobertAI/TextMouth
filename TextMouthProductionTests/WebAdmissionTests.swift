import XCTest
@testable import TextMouth
@testable import TextMouthFeeds
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What Add from URL admits of an answer before its body comes, and how it
/// words a refusal. No server is needed, so this class runs on the iPhone too,
/// which WebFetcherTests, with its stub server, does not.
final class WebAdmissionTests: XCTestCase {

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
            ("application/epub+zip", 5_000_000, -1_000_000, nil, .noRoom(bytes: 5_000_000)),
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

    /// A size refusal names a web page as a page and any other file as a file
    /// (B45), and a lack of room names the size only when it is known.
    func testARefusalNamesWhatItKnows() {
        let host = "books.example"
        XCTAssertEqual(
            WebFetchError.fetch(.tooLarge(host: host)).message(about: host),
            "The page at books.example is larger than TextMouth reads."
        )
        XCTAssertEqual(
            WebFetchError.fileTooLarge(host: host).message(about: host),
            "The file at books.example is larger than TextMouth reads."
        )
        let size = ByteCountFormatter.string(fromByteCount: 5_000_000, countStyle: .file)
        XCTAssertEqual(
            WebFetchError.noRoom(bytes: 5_000_000).message(about: "x"),
            "There isn't enough free storage for this file (\(size))."
        )
        XCTAssertEqual(WebFetchError.noRoom(bytes: nil).message(about: "x"), "There isn't enough free storage for this file.")
        XCTAssertEqual(WebSourceWording.noRoom(bytes: 0), "There isn't enough free storage for this file.")
    }
}
