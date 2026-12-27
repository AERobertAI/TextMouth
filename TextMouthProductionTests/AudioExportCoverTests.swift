import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// FR124 on both platforms. Read the finished files with Apple's audio
/// readers, independently of TextMouth's writers. No sound is played.
final class AudioExportCoverTests: XCTestCase {
    /// A single silent track below the book's package and a picture at its root.
    private func book(cover: Data, trackCover: Data? = nil) throws -> AudioExportSource {
        let package = try makeSandboxDirectory("Book with cover").appendingPathComponent("Recordings.tmb")
        let folder = package.appendingPathComponent("Tracks")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try cover.write(to: package.appendingPathComponent("Cover.PNG"))
        try trackCover?.write(to: folder.appendingPathComponent("folder.jpg"))
        try ToneWriting.writeWAVE([.silence(1)], to: folder.appendingPathComponent("01.wav"), sampleRate: 44_100)
        return BookExportService.folderSource(
            at: folder, listed: .init(["01.wav"]), index: nil, title: "Recordings", details: NamedDetails()
        )
    }

    /// Make the file a joined or separate export hands to delivery.
    private func export(_ source: AudioExportSource, as format: AudioExportFormat) throws -> URL {
        let folder = try makeSandboxDirectory("Converted recording")
        let file = folder.appendingPathComponent("Recordings").appendingPathExtension(format.fileExtension)
        let loss = try AudioExportJob.run(
            source, as: format, author: nil, to: file, room: .init(target: folder, copies: false),
            cancellation: BookExportCancellation(), progress: { _ in }
        )
        XCTAssertNil(loss)
        return file
    }

    /// The package's cover overrides a track folder's own file. Even a
    /// separate conversion gets the cover. An MP3's gapless rewrite and an
    /// MPEG-4 file's chapter track must not drop, duplicate or change it.
    func testAppleReadsExactlyOneUnchangedCoverFromMP3M4AAndM4B() async throws {
        let png = try Data(contentsOf: requireFile("format-samples/png/page-one.png"))
        let source = try book(cover: png, trackCover: ExportPictureFixtures.jpeg)
        let separate = try XCTUnwrap(source.separateTracks().first)
        for format in [AudioExportFormat.mp3, .m4a, .m4b, .appleLossless] {
            let file = try export(separate, as: format)
            // Count the frames or atoms and the pictures on disk. The
            // next export asks the system for just the first picture.
            let marker = Data((format == .mp3 ? "APIC" : "covr").utf8)
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(bytes.ranges(of: marker).count, 1, format.rawValue)
            XCTAssertEqual(bytes.ranges(of: png).count, 1, format.rawValue)
            let base = try await AudioEditBase.load(file, name: file.lastPathComponent)
            let picture = await AudioExportCover.read([], in: base, for: format)
            XCTAssertEqual(picture?.bytes, png, format.rawValue)
            if format == .m4a {
                let saved = try await rendered(base, with: .init(title: "Saved", author: nil))
                // No replacement, as when the embedded picture is too
                // large to select. An export must keep it just as a save does.
                let exported = try await rendered(base, with: .init(title: "Export", author: nil, cover: nil))
                for kept in [saved, exported] {
                    XCTAssertEqual(kept.ranges(of: marker).count, 1)
                    XCTAssertNotNil(kept.range(of: png))
                }
                let jpeg = try Data(contentsOf: requireFile("format-samples/jpeg/page-one.jpg"))
                let cover = try XCTUnwrap(AudioExportCover(jpeg))
                let replaced = try await rendered(base, with: .init(title: "Changed", author: nil, cover: cover))
                XCTAssertEqual(replaced.ranges(of: marker).count, 1)
                XCTAssertNotNil(replaced.range(of: jpeg))
                XCTAssertNil(replaced.range(of: png))
            }
        }
    }

    /// Read back the file a save or export actually writes.
    private func rendered(_ base: AudioEditBase, with metadata: AudioRenderMetadata) async throws -> Data {
        let folder = base.url.deletingLastPathComponent()
        let file = folder.appendingPathComponent(metadata.title + ".m4a")
        _ = try await AudioEditRenderer.render(
            base.timeline, sources: .init(base: base, package: folder, scratch: folder),
            to: file, format: .aacM4A, metadata: metadata
        )
        return try Data(contentsOf: file)
    }

    /// The FLAC decoder exposes a PICTURE as album artwork. A second
    /// conversion without the separate file must carry those bytes on.
    func testFLACCoverIsAlsoTheNextExportsArtwork() async throws {
        let jpeg = try Data(contentsOf: requireFile("format-samples/jpeg/page-one.jpg"))
        let source = try book(cover: ExportPictureFixtures.gif, trackCover: jpeg)
        let file = try export(source, as: .flac)
        let bytes = try Data(contentsOf: file)
        XCTAssertNotNil(bytes.range(of: Data("image/jpeg".utf8)))
        let base = try await AudioEditBase.load(file, name: file.lastPathComponent)
        let embedded = await AudioExportCover.read([], in: base, for: .mp3)
        XCTAssertEqual(embedded?.bytes, jpeg)
        XCTAssertEqual(embedded?.width, 1_224)
        XCTAssertEqual(embedded?.height, 1_584)
        XCTAssertEqual(embedded?.depth, 24)
    }

    /// Each pixel uses an eight-bit index, but the PNG has only three
    /// colors. The count is unknown to the header reader.
    func testFLACDoesNotGuessThePaletteSizeFromBitDepth() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAMAAAAsPuSGAAAACVBMVEUAAAD///9gYGATXkKuAAAADElEQVR4nGNgYGQCAAAIAAQ24LCmAAAAAElFTkSuQmCC"
        ))
        let bytes = try Data(contentsOf: export(book(cover: png), as: .flac))
        let type = try XCTUnwrap(bytes.range(of: Data("image/png".utf8)))
        // Skip the empty description's length, width, height and bit depth.
        let count = bytes.dropFirst(type.upperBound + 16).prefix(4)
        XCTAssertEqual(Data(count), Data(count: 4))
        XCTAssertNotNil(bytes.range(of: png))
    }

    /// A multi-megabyte picture still fits. APIC names the actual type,
    /// front cover (3) and an empty description, followed by the whole file.
    func testLargeCoverIsNeitherReducedNorMistakenForText() throws {
        let original = try Data(contentsOf: requireFile("format-samples/jpeg/page-one.jpg"))
        var jpeg = Data(original.prefix(2))
        // JPEG comments, each length including the two length bytes.
        for _ in 0..<80 {
            jpeg += Data([0xFF, 0xFE, 0xFF, 0xFF]) + Data(repeating: 65, count: 65_533)
        }
        jpeg += original.dropFirst(2)
        let cover = try XCTUnwrap(AudioExportCover(jpeg))
        let tag = MP3Tag(cover: cover).encoded()
        XCTAssertTrue(tag.dropFirst(10).starts(with: "APIC".utf8))
        let expected = Data([0]) + Data("image/jpeg".utf8) + Data([0, 3, 0]) + jpeg
        XCTAssertTrue(tag.dropFirst(20).elementsEqual(expected))
        let output = try export(book(cover: jpeg), as: .mp3)
        XCTAssertNotNil(try Data(contentsOf: output).range(of: expected))
        jpeg += Data(count: max(0, AudioExportCover.maximumBytes + 1 - jpeg.count))
        XCTAssertNil(AudioExportCover(jpeg))
    }

    /// The cover of a short preface and a long recording takes the same
    /// space in each. Only the audio grows with the length of a track.
    func testCoverSpaceCountsOncePerFollowingFile() throws {
        let book = try book(cover: ExportPictureFixtures.png)
        let second = book.folder.appendingPathComponent("02.wav")
        try Data(count: 500).write(to: second)
        let source = BookExportService.folderSource(
            at: book.folder, listed: .init(["01.wav", "02.wav"]), index: nil, title: "Recordings", details: NamedDetails()
        )
        XCTAssertEqual(source.separateTracks().map(\.tracksToFollow), [1, 0])
        let bytes = AudioExportJob.estimatedBytes(for: 1_000_000, growingFrom: 1_000, to: 500,
                                                  coverBytes: 5_000_000, tracks: 2)
        XCTAssertEqual(bytes, 10_500_000)
    }

    /// A foreign image format, damaged data, and a link outside the book
    /// never become part of a file sent to another person.
    func testUnsupportedAndLinkedFilesAreLeftOutOfTheAudio() throws {
        XCTAssertNil(AudioExportCover(ExportPictureFixtures.gif))
        XCTAssertNil(AudioExportCover(Data(ExportPictureFixtures.png.prefix(12))))
        let source = try book(cover: ExportPictureFixtures.png)
        let offered = try XCTUnwrap(source.coverFiles.first)
        let cover = offered.package.appendingPathComponent(offered.path)
        let outside = try makeSandboxDirectory("Other book").appendingPathComponent("cover.png")
        try FileManager.default.moveItem(at: cover, to: outside)
        try FileManager.default.createSymbolicLink(at: cover, withDestinationURL: outside)
        let bytes = try Data(contentsOf: export(source, as: .mp3))
        XCTAssertNil(bytes.range(of: ExportPictureFixtures.png))
        XCTAssertNil(bytes.range(of: Data("APIC".utf8)))
    }

    /// Checking the last directory alone would still open Tracks through
    /// a link in place of the package. Check at offer and again at use.
    func testATrackCoverCannotBeReadThroughALinkedPackage() async throws {
        let png = try Data(contentsOf: requireFile("format-samples/png/page-one.png"))
        let source = try book(cover: ExportPictureFixtures.gif, trackCover: png)
        let track = try XCTUnwrap(source.tracks.first)
        let base = try await AudioEditBase.load(source.url(of: track), name: track.name)
        let offered = await AudioExportCover.read(source.coverFiles, in: base, for: .mp3)
        XCTAssertEqual(offered?.bytes, png)

        let package = source.folder.deletingLastPathComponent()
        let moved = package.deletingLastPathComponent().appendingPathComponent("Moved.tmb")
        try FileManager.default.moveItem(at: package, to: moved)
        try FileManager.default.createSymbolicLink(at: package, withDestinationURL: moved)
        XCTAssertTrue(AudioExportCover.files(in: source.folder).isEmpty)
        let linked = await AudioExportCover.read(source.coverFiles, in: base, for: .mp3)
        XCTAssertNil(linked)
    }

    /// A sync replacement between opening the panel and pressing Export
    /// must not put an unchosen picture into the listener's single recording.
    func testASingleRecordingSkipsAReplacedCover() throws {
        let source = try book(cover: ExportPictureFixtures.png)
        let package = source.folder.deletingLastPathComponent()
        let track = try XCTUnwrap(source.tracks.first)
        let file = package.appendingPathComponent(track.path)
        try FileManager.default.moveItem(at: source.url(of: track), to: file)
        let single = Book(title: "Lecture", format: .audio, filePath: file.path, md5Hash: "",
                          folderPath: package.deletingLastPathComponent().path, tmbDirectoryName: package.lastPathComponent)
        let chosen = BookExportService.offer(for: single)
        let jpeg = try Data(contentsOf: requireFile("format-samples/jpeg/page-one.jpg"))
        try jpeg.write(to: package.appendingPathComponent("Cover.PNG"), options: .atomic)
        let result = BookExportService.export(
            [BookExportService.offer(for: single)], kinds: [.audio],
            conversions: [.audio: .audio(AudioExportConversion(format: .mp3, joinsTracks: true))],
            to: try makeSandboxDirectory("Export after replacement"), asOffered: [chosen]
        )
        XCTAssertEqual(result.failures, [])
        let bytes = try Data(contentsOf: XCTUnwrap(result.exported.first))
        XCTAssertNil(bytes.range(of: Data("APIC".utf8)))
        XCTAssertNil(bytes.range(of: jpeg))
    }
}
