import XCTest
import ZIPFoundation
@testable import TextMouthBase
@testable import TextMouthExport

/// The ZIP file that the EPUB, Word (.docx), and OpenDocument text exports each are (FMT29): a file written piece by
/// piece is whole, and a stopped or failed write leaves nothing behind and nothing overwritten.
final class ExportZIPFileTests: XCTestCase {
    /// Pieces of text that differ in size, some empty and some longer than the chunks the ZIP library asks for.
    private struct Pieces: IteratorProtocol {
        /// The sizes, in UTF-8 bytes, of the pieces still to come.
        var sizes: [Int]
        /// How many pieces have been made, which the iterator hands back.
        private(set) var count = 0

        init(sizes: [Int]) { self.sizes = sizes }

        mutating func next() -> String? {
            guard !sizes.isEmpty else { return nil }
            count += 1
            return String(repeating: String(count % 10), count: sizes.removeFirst())
        }
    }

    /// A place for a ZIP that is removed after the test.
    private func newURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ExportZIPFile-\(UUID().uuidString).zip")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Writes a ZIP of what `addFiles` adds.
    private func write(
        to url: URL, cancellation: BookExportCancellation = BookExportCancellation(),
        afterEachFile: (@Sendable (String) throws -> Void)? = nil, _ addFiles: (inout ExportZIPFile) throws -> Void
    ) throws {
        try ExportZIPFile.write(
            to: url, date: Date(timeIntervalSince1970: 1_780_000_000), wording: .document, cancellation: cancellation,
            afterEachFile: afterEachFile, addFiles: addFiles
        )
    }

    /// A file written piece by piece holds its opening, every piece, and its closing, whatever the sizes of the pieces
    /// are beside the ZIP library's chunks of 16 KB; and the opening sees the iterator as the pieces left it.
    func testPiecesAreWrittenWhole() throws {
        for sizes in [[], [0], [5, 0, 7], [16_384], [16_383, 1, 1], [100_000, 3, 0, 40_000], Array(repeating: 700, count: 200)] {
            let url = newURL()
            var handedBack = -1
            try write(to: url) { file in
                try file.add("first.txt", "first")
                let last = try file.add("pieces.txt", opening: { "<\($0.count)>" }, pieces: Pieces(sizes: sizes), closing: "</>")
                handedBack = last.count
                try file.add("last.txt", "last", compressed: false)
            }
            let archive = try Archive(url: url, accessMode: .read)
            XCTAssertEqual(archive.map(\.path), ["first.txt", "pieces.txt", "last.txt"])
            var text = Data()
            _ = try archive.extract(try XCTUnwrap(archive["pieces.txt"])) { text.append($0) }
            var pieces = Pieces(sizes: sizes)
            var expected = "<\(sizes.count)>"
            while let piece = pieces.next() { expected += piece }
            XCTAssertEqual(text, Data((expected + "</>").utf8), "pieces of \(sizes.prefix(6))")
            XCTAssertEqual(handedBack, sizes.count)
        }
    }

    /// An export stopped between two pieces, or one that fails after a file, leaves no file; the error is the one thrown.
    func testAStoppedOrFailedWriteLeavesNothing() throws {
        let stopped = newURL()
        let cancellation = BookExportCancellation()
        XCTAssertThrowsError(try write(to: stopped, cancellation: cancellation) { file in
            try file.add("first.txt", "first")
            cancellation.cancel()
            try file.add("pieces.txt", opening: { _ in "" }, pieces: Pieces(sizes: [10, 10]), closing: "")
        }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stopped.path))

        struct Failure: Error {}
        let failed = newURL()
        XCTAssertThrowsError(try write(to: failed, afterEachFile: { _ in throw Failure() }) { try $0.add("first.txt", "first") }) {
            XCTAssertTrue($0 is Failure, "\($0)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
    }

    /// Foundation can return an NSError that does not cast back to CocoaError.
    /// Both the domain and the code must identify a name already in use.
    private func checkNameTaken(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        let failure = error as NSError
        XCTAssertEqual(failure.domain, NSCocoaErrorDomain, file: file, line: line)
        XCTAssertEqual(failure.code, CocoaError.Code.fileWriteFileExists.rawValue, file: file, line: line)
    }

    /// A file already at the place is an error, and is left as it was.
    func testAFileAlreadyThereIsLeftAlone() throws {
        let url = newURL()
        try Data("the user's own".utf8).write(to: url)
        XCTAssertThrowsError(try write(to: url) { try $0.add("first.txt", "first") }) {
            checkNameTaken($0)
        }
        XCTAssertEqual(try Data(contentsOf: url), Data("the user's own".utf8))
    }

    /// A file that takes the name while a ZIP is being made must survive both
    /// the final move and cleanup after a failed write.
    func testAFileThatAppearsDuringTheWriteIsLeftAlone() throws {
        struct Failure: Error {}
        let other = Data("another file".utf8)
        for fail in [true, false] {
            let url = newURL()
            XCTAssertThrowsError(try write(to: url, afterEachFile: { _ in
                try other.write(to: url, options: .atomic)
                if fail { throw Failure() }
            }) { try $0.add("first.txt", "first") }) { error in
                if fail {
                    XCTAssertTrue(error is Failure, "\(error)")
                } else {
                    checkNameTaken(error)
                }
            }
            XCTAssertEqual(try Data(contentsOf: url), other)
        }
    }

    /// A dangling link has a name even though fileExists(atPath:) follows
    /// the link and sees nothing. The writer may neither use nor remove it.
    func testADanglingLinkIsLeftAlone() throws {
        let url = newURL()
        let missing = newURL()
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: missing)
        XCTAssertThrowsError(try write(to: url) { try $0.add("first.txt", "first") }) {
            checkNameTaken($0)
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), missing.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    /// The sentences of a document that could not be written.
    func testFailureSentences() {
        let wording = ExportZIPFile.FailureWording.document
        XCTAssertEqual(wording.couldNotBeWritten, "The document could not be written.")
        XCTAssertEqual(wording.sentence(errno: EROFS), "The document could not be written: Read-only file system.")
        XCTAssertEqual(wording.sentence(errno: ENOSPC), "The document could not be written, because the disk may be full.")
    }
}
