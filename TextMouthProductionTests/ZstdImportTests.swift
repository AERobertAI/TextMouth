#if os(macOS)
import XCTest
@testable import TextMouth

/// Zstandard in the app (FMT62): the decoder's refusals in words, and
/// Zstandard files on the paths tar archives and compressed files take: a
/// .tar.zst batch of books, a .tzst of tracks as one audiobook, a .txt.zst
/// alone as its book, and the refusals through the import, each in its own
/// words with nothing added to the library. The samples are Python's
/// (`Scripts/make-tar-samples.py`, `Scripts/make-zstd-samples.py`), since
/// TextMouth never runs zstd.
final class ZstdImportTests: XCTestCase {

    // MARK: - Helpers

    /// `bytes` written as `name` in a new sandbox folder.
    private func write(_ bytes: [UInt8], named name: String) throws -> URL {
        let url = try makeSandboxDirectory("ZstdImport").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// A folder of the library for one import of its own, removed when the
    /// test ends.
    private func libraryFolder(_ name: String) -> String {
        let folder = "\(name) \(UUID().uuidString)"
        addTeardownBlock {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folder, isDirectory: true))
        }
        return folder
    }

    // MARK: - Words

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [ZstdError] = [
            .notZstandard, .damaged(.offset), .damaged(.trailingData), .truncated, .checksumMismatch,
            .needsDictionary, .oldFormat, .tooLarge(.window), .tooLarge(.output)
        ]
        for refusal in refusals {
            XCTAssertFalse((refusal.errorDescription ?? "").isEmpty, "\(refusal)")
            XCTAssertTrue(refusal.logDescription.hasPrefix("Zstandard stream: "), "\(refusal)")
        }
        // Damage and size say what a compressed file's refusals say.
        XCTAssertEqual(ZstdError.checksumMismatch.errorDescription, TarWording.compressedDamaged)
        XCTAssertEqual(ZstdError.truncated.errorDescription, "The compressed file is damaged or incomplete.")
        XCTAssertEqual(ZstdError.tooLarge(.window).errorDescription, "The file is too large for TextMouth to open.")
        // What only Zstandard refuses has its own sentences.
        XCTAssertEqual(ZstdError.needsDictionary.errorDescription, "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
        XCTAssertEqual(
            ZstdError.oldFormat.errorDescription, "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
    }

    // MARK: - tar's Paths

    func testATarZstOfBooksImportsAsAZIPOfThemDoes() throws {
        // One frame with its size; two frames after skippable ones, as pzstd writes; and the short name.
        for (sample, name) in [("books.tar.zst", "Two Books.tar.zst"), ("two-frames.tar.zst", "Two Books.tar.zst"),
                               ("books.tar.zst", "Two Books.tzst")] {
            let batch = try copyOfFormatSample("tar/\(sample)", named: name)
            XCTAssertTrue(ArchiveInspection.isArchive(named: name), name)
            let collection = try CollectionArchive(of: batch, questions: nil, isCancelled: { false })
            defer { collection.remove() }
            // The stand-in is named for the archive, less both its extensions.
            XCTAssertEqual(try XCTUnwrap(collection.zipURL).lastPathComponent, "Two Books.zip", name)
            let result = try XCTUnwrap(try importedBatch(collection, chosen: batch), name)
            XCTAssertEqual(result.books.map(\.title).sorted(), ["first", "second"], name)
            XCTAssertEqual(result.nonBookFiles.countsByExtension, ["dat": 1], name)
        }
    }

    func testATzstOfTracksImportsAsOneAudiobook() throws {
        // Written as a stream, as tar --zstd writes: its frame declares no size.
        let url = try copyOfFormatSample("tar/tracks.tzst", named: "Harbour Talks.tzst")
        let collection = try CollectionArchive(of: url, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let imported = try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })
        guard case .book(let book) = imported else { return XCTFail("the tracks are one audiobook") }
        addTeardownBlock { try? FileManager.default.removeItem(at: book.book.tmbDirectory) }
        XCTAssertEqual(book.book.title, "Harbour Talks")
        XCTAssertEqual(book.book.format, .audio)
        XCTAssertEqual(book.book.sourceFilePath, url.path)
    }

    func testATextFileCompressedAloneImportsAsTheBookItHolds() throws {
        let text = try TarSamples.decoded(TarSamples.bytes("story.txt.zst")).bytes
        let plain = try makeSandboxDirectory("ZstdPlainStory").appendingPathComponent("story.txt")
        try Data(text).write(to: plain)
        let source = try copyOfFormatSample("tar/story.txt.zst")
        XCTAssertFalse(ArchiveInspection.isArchive(named: source.lastPathComponent))
        XCTAssertTrue(FileImportService.isCompressedFile(source))
        let imported = try importedForTest(source)
        XCTAssertEqual(imported.book.title, "story")
        XCTAssertEqual(imported.book.format, .txt)
        // The book's source is the compressed file, and it is known by the text's own checksum.
        XCTAssertEqual(imported.book.sourceFilePath, source.path)
        XCTAssertEqual(imported.book.md5Hash, try FileImportService.md5Hash(of: plain))
    }

    func testARefusedZstandardFileAddsNothingToTheLibraryAndSaysWhy() throws {
        // A wrong checksum in the frame's last bytes, a frame that needs a dictionary, a window past the Mac's cap,
        // and an early Zstandard's frame: each is refused while its file is listed, before anything is extracted or
        // added to the library, in its own words.
        var checksum = try TarSamples.bytes("story.txt.zst")
        checksum[checksum.count - 1] ^= 0x01
        var old = try TarSamples.bytes("story.txt.zst")
        old[0] = 0x27
        let cases: [(bytes: [UInt8], error: TarError, sentence: String)] = [
            (checksum, .damaged(.zstandardChecksum), "The compressed file is damaged or incomplete."),
            (try ZstdSamples.bytes("dictionary.zst"), .unsupported(.zstandard(.needsDictionary)),
             "The file needs a Zstandard dictionary, which TextMouth doesn't have."),
            (try ZstdSamples.bytes("window-log-31.zst"), .tooLarge(.dictionary), "The file is too large for TextMouth to open."),
            (old, .unsupported(.zstandard(.oldFormat)), "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
        ]
        for refused in cases {
            let source = try write(refused.bytes, named: "story.txt.zst")
            let folder = libraryFolder("ZstdRefused")
            XCTAssertThrowsError(try FileImportService.importFileWithReport(from: source, toFolder: folder)) { error in
                let failure = error as? ImportFailure
                XCTAssertEqual(failure?.underlying as? TarError, refused.error, "\(error)")
                XCTAssertEqual(failure?.fileName, "story.txt.zst")
                XCTAssertEqual(failure?.step, .extractingArchive)
                XCTAssertTrue(failure?.reason.hasSuffix(refused.sentence) == true, failure?.reason ?? "\(error)")
            }
            let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folder, isDirectory: true)
            let added = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
            XCTAssertEqual(added, [], "nothing of \(refused.error) is added")
        }
    }
}
#endif
