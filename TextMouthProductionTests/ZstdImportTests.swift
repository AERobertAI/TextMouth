#if os(macOS)
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Zstandard in the app (FMT62): the decoder's refusals in words, and
/// Zstandard files on the paths tar archives and compressed files take: a
/// .tar.zst batch of books, a .tzst of tracks as one audiobook, a .txt.zst
/// alone as its book, a 7z archive of Zstandard members, and the refusals
/// through the import, each in its own words with nothing added to the
/// library. The samples are Python's (`Scripts/make-tar-samples.py`,
/// `Scripts/make-zstd-samples.py`); the 7z archive is made here
/// (`SevenZipBuilder`), since TextMouth never runs zstd or 7-Zip.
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

    /// `bytes` in one Zstandard frame of one raw block, with its size and its
    /// checksum, as 7-Zip-zstd writes a small file's stream.
    private func rawFrame(_ bytes: [UInt8]) -> [UInt8] {
        var frame = ZstdTestBytes.frameHeader(contentSize: UInt64(bytes.count), singleSegment: true, checksum: true)
        frame += ZstdTestBytes.block(type: 0, last: true, bytes)
        var hash = ZstdXXHash64()
        bytes.withUnsafeBytes { hash.update($0) }
        frame += ZstdTestBytes.littleEndian(hash.digest(), count: 4)
        return frame
    }

    /// A 7z folder of `files` whose one coder is Zstandard's
    /// (`SevenZipBuilder.Coder.zstandard`), reading `packed`.
    private func zstandardFolder(_ files: [(name: String, data: [UInt8])], packed: [UInt8]) -> SevenZipBuilder.Folder {
        SevenZipBuilder.Folder(coders: [.zstandard], packed: packed, files: files.map { SevenZipBuilder.File($0.name, $0.data) })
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
        var old: [UInt8] = [0x27]
        old += try TarSamples.bytes("story.txt.zst").dropFirst()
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

    // MARK: - 7z

    func testA7zArchiveOfZstandardMembersImportsAsAZIPOfThemDoes() throws {
        // Two folders packed by 7-Zip-zstd's method: the story, as Python's zstd packed it, and two books in one
        // frame made here, solid.
        let story = try TarSamples.decoded(TarSamples.bytes("story.txt.zst")).bytes
        let books: [(name: String, data: [UInt8])] = [
            ("Books/first.txt", Array("The first book.\n\nIt has two paragraphs.\n".utf8)),
            ("Books/second.md", Array("# The second book\n\nIt has a heading.\n".utf8))
        ]
        let archive = SevenZipBuilder.archive([
            zstandardFolder([("story.txt", story)], packed: try TarSamples.bytes("story.txt.zst")),
            zstandardFolder(books, packed: rawFrame(books.flatMap(\.data)))
        ])
        let url = try write(archive, named: "Shelf.7z")
        let collection = try CollectionArchive(of: url, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertEqual(try importedBatch(collection, chosen: url)?.books.map(\.title).sorted(), ["first", "second", "story"])
    }

    func testA7zZstandardCoderIsHeldToItsDeclaredSizeAndItsFramesChecks() throws {
        let text = Array("A file of twenty-six bytes".utf8)
        /// The one file of a 7z archive of one Zstandard folder, whose stream
        /// is `packed` and whose file is `file`, unpacked within `limits`;
        /// with the pieces given to the sink.
        func unpacked(
            _ packed: [UInt8], file: (name: String, data: [UInt8]), limits: ArchiveReaderLimits = .standard
        ) throws -> [UInt8] {
            let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([zstandardFolder([file], packed: packed)]), limits: limits)
            var given: [UInt8] = []
            do {
                try archive.unpack(memberAt: 0) { given += $0 }
            } catch {
                // Nothing of a file that fails is given.
                XCTAssertEqual(given, [], "\(error)")
                throw error
            }
            return given
        }
        XCTAssertEqual(try unpacked(rawFrame(text), file: ("text.txt", text)), text)
        // A stream that decodes past the size its coder declares is damage.
        XCTAssertThrowsError(try unpacked(rawFrame(text), file: ("text.txt", Array(text.prefix(5))))) {
            XCTAssertEqual($0 as? SevenZipError, .damaged(.zstandard))
        }
        // A stream that ends before the size its coder declares, at a frame's end or inside a block, is cut short:
        // the file is refused, and nothing waits for bytes that never come. A whole frame's bytes may be given
        // first, as any coder's are before a file's own CRC32 is read; the error is what discards them.
        let longer = text + Array(" and more".utf8)
        for cut in [rawFrame(text), Array(rawFrame(longer).dropLast(12))] {
            let archive = try SevenZipSamples.open(bytes: SevenZipBuilder.archive([zstandardFolder([("text.txt", longer)], packed: cut)]))
            XCTAssertThrowsError(try archive.unpack(memberAt: 0) { _ in }) {
                XCTAssertEqual($0 as? SevenZipError, .truncated)
            }
        }
        // A wrong checksum at the frame's end: the end is read before the file's last bytes are given.
        var checksum = rawFrame(text)
        checksum[checksum.count - 1] ^= 0x01
        XCTAssertThrowsError(try unpacked(checksum, file: ("text.txt", text))) {
            XCTAssertEqual($0 as? SevenZipError, .damaged(.zstandard))
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The 7z archive is damaged or incomplete.")
        }
        // A frame that needs a dictionary, in Zstandard's own words.
        XCTAssertThrowsError(try unpacked(ZstdSamples.bytes("dictionary.zst"), file: ("notes.txt", text))) {
            XCTAssertEqual($0 as? SevenZipError, .unsupported(.zstandard(.needsDictionary)))
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
        }
        // A 2 GB window for this small file needs no more than the file: it decodes within the iPhone's cap.
        let phone = ArchiveReaderLimits(memory: 256 << 20, members: 100_000, volumes: 1_000)
        var wide = ZstdTestBytes.frameHeader(windowLog: 31)
        wide += ZstdTestBytes.block(type: 0, last: true, text)
        XCTAssertEqual(try unpacked(wide, file: ("text.txt", text), limits: phone), text)
        // A window the file can use past the cap is refused before it is allocated: 2 MB within 1 MB.
        let small = ArchiveReaderLimits(memory: 1 << 20, members: 100_000, volumes: 1_000)
        let large = [UInt8](repeating: 0x2A, count: 2 << 20)
        var twoMegabytes = ZstdTestBytes.frameHeader(windowLog: 21)
        twoMegabytes += ZstdTestBytes.block(type: 1, last: true, [0x2A], size: ZstdDecoder.maxBlockSize)
        XCTAssertThrowsError(try unpacked(twoMegabytes, file: ("large.bin", large), limits: small)) {
            XCTAssertEqual($0 as? SevenZipError, .tooLarge(.dictionary))
        }
    }

    func testAnEncrypted7zFolderOfZstandardDecodesThroughTheAESPadding() throws {
        // 7-Zip compresses, then encrypts: the AES stage's last block is padded with zeros, which reach the Zstandard
        // coder after its last frame. A frame of 39 bytes leaves 9 of them; one of 48 leaves none.
        let password = "tide tables"
        for length in [26, 35] {
            let text = Array(String(repeating: "A file of twenty-six bytes", count: 2).utf8.prefix(length))
            let frame = rawFrame(text)
            XCTAssertEqual(frame.count, length + 13)
            let folder = try SevenZipBuilder.Folder.encrypted([("text.txt", text)], packedBy: [.zstandard], as: frame, password: password)
            let bytes = SevenZipBuilder.archive([folder])
            var given: [UInt8] = []
            try SevenZipSamples.open(bytes: bytes, password: password).unpack(memberAt: 0) { given += $0 }
            XCTAssertEqual(given, text, "\(length) bytes")
            // A wrong password decrypts to no frame: refused as a wrong password or damage, with nothing given.
            given = []
            XCTAssertThrowsError(try SevenZipSamples.open(bytes: bytes, password: "not it").unpack(memberAt: 0) { given += $0 }) {
                XCTAssertEqual($0 as? SevenZipError, .wrongPasswordOrDamaged)
            }
            XCTAssertEqual(given, [])
        }
    }

    func testA7zZstandardCoderReservesItsWindowAndABlockWithinTheCap() {
        let source = SevenZipPackStream(volume: ArchiveMemoryVolume(data: []), offset: 0, size: 0)
        XCTAssertEqual(SevenZipZstdStream(source: source, unpackedSize: 100, memoryLimit: 1 << 20).reservedMemory,
                       100 + Int64(ZstdDecoder.maxBlockSize))
        XCTAssertEqual(SevenZipZstdStream(source: source, unpackedSize: 4 << 20, memoryLimit: 1 << 20).reservedMemory, 1 << 20)
        // A header may declare any size: the sum saturates, and the cap holds.
        XCTAssertEqual(SevenZipZstdStream(source: source, unpackedSize: .max, memoryLimit: 1 << 20).reservedMemory, 1 << 20)
    }
}
#endif
