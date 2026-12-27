import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The question asked of every file before an Apple framework opens it:
/// whether it holds Ogg, Opus, or Vorbis (`XiphAudio`, B06, B88). The files
/// are a few bytes of a format's start, with no sound in them.
final class XiphAudioTests: XCTestCase {
    /// Writes `bytes` to a new file named `name` in `folder`.
    private func write(_ bytes: [UInt8], named name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// The start of a CAF file whose sound is in the codec `codec`, which its
    /// first chunk, of the type `chunk`, names.
    private func caf(_ codec: String, chunk: String = "desc") -> [UInt8] {
        joinedBytes(
            Array("caff".utf8), [0, 1, 0, 0], Array(chunk.utf8), MPEG4TestFile.words(0, 32), MPEG4TestFile.words(0x40E7_7000, 0),
            Array(codec.utf8), [UInt8](repeating: 0, count: 20)
        )
    }

    /// An ID3v2 tag of `size` empty bytes with the flags `flags`.
    private func tag(_ size: UInt8, flags: UInt8 = 0) -> [UInt8] {
        Array("ID3".utf8) + [4, 0, flags, 0, 0, 0, size] + [UInt8](repeating: 0, count: Int(size))
    }

    /// What a file holds decides, under any name: Ogg, a CAF file or a track
    /// of an MPEG-4 file in Opus or Vorbis, and WebM, which only FFmpeg
    /// reads. Other sound, text, and an empty file are none of it.
    func testWhatAFileHoldsDecidesUnderAnyName() throws {
        let folder = try makeSandboxDirectory("xiph-audio")
        let files: [(name: String, bytes: [UInt8], holds: Bool)] = [
            ("ogg", Array("OggS".utf8) + [UInt8](repeating: 0, count: 60), true),
            ("caf-opus", caf("opus"), true), ("caf-vorbis", caf("vorb"), true), ("caf-aac", caf("aac "), false),
            ("caf-of-no-codec", caf("aac ", chunk: "free"), true), ("caf-cut-off", Array("caff".utf8) + [0, 1, 0, 0], true),
            ("m4a-opus", MPEG4TestFile.header(MPEG4TestFile.opus()), true),
            ("m4a-opus-second", MPEG4TestFile.header(MPEG4TestFile.mp4a(), MPEG4TestFile.opus()), true),
            ("3gp-vorbis", MPEG4TestFile.header(MPEG4TestFile.mp4a(object: 0xDD), brand: "3gp5"), true),
            ("m4a-aac", MPEG4TestFile.header(MPEG4TestFile.mp4a()), false),
            ("webm", [0x1A, 0x45, 0xDF, 0xA3, 0x9F] + [UInt8](repeating: 0, count: 59), true),
            ("mp3", [0xFF, 0xFB, 0x90, 0x64] + [UInt8](repeating: 0, count: 60), false),
            ("wave", Array("RIFF".utf8) + [36, 0, 0, 0] + Array("WAVEfmt ".utf8), false),
            ("text", Array("The mark OggS is not at the start.".utf8), false),
            ("short", Array("Ogg".utf8), false), ("empty", [], false),
        ]
        for file in files {
            for suffix in ["m4a", "mp3", "wav", "book"] {
                XCTAssertEqual(XiphAudio.isIn(try write(file.bytes, named: "\(file.name).\(suffix)", in: folder)), file.holds, "\(file.name).\(suffix)")
            }
        }
    }

    /// Audio is looked for past every ID3v2 tag at the file's start, as
    /// AVFoundation looks for it: a tag that says a footer follows has none
    /// there. A file of nothing but tags for as far as is looked is not taken
    /// for a harmless one.
    func testAudioIsLookedForPastID3Tags() {
        let ogg = Array("OggS".utf8) + [UInt8](repeating: 0, count: 60)
        let mp3: [UInt8] = [0xFF, 0xFB, 0x90, 0x64] + [UInt8](repeating: 0, count: 60)
        for tags in [tag(0), tag(100), tag(9) + tag(0) + tag(60), tag(20, flags: 0x10)] {
            XCTAssertTrue(XiphAudio.holds(OwnAudioBytes(tags + ogg)), "\(tags.count) bytes of tags")
            XCTAssertFalse(XiphAudio.holds(OwnAudioBytes(tags + mp3)), "\(tags.count) bytes of tags")
        }
        XCTAssertTrue(XiphAudio.holds(OwnAudioBytes(Array(Array(repeating: tag(0), count: 200).joined()) + mp3)))
        XCTAssertFalse(XiphAudio.holds(OwnAudioBytes(Array(tag(100).prefix(40)))), "a tag that runs past the file's end")
    }

    /// A file is looked into once, whatever address it is asked about by, and
    /// again only when it has changed.
    func testAFileIsLookedIntoOnceUntilItChanges() throws {
        let folder = try makeSandboxDirectory("xiph-audio-once")
        let file = try write(MPEG4TestFile.header(MPEG4TestFile.opus()), named: "book.m4b", in: folder)
        var looks = 0
        /// The answer about `url`, counting each look into a file.
        func ask(_ url: URL) -> Bool? {
            XiphAudio.isIn(url, look: { looks += 1; return XiphAudio.holds($0) })
        }
        for _ in 0..<3 { XCTAssertEqual(ask(file), true) }
        let link = folder.appendingPathComponent("link.m4b")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(ask(link), true)
        XCTAssertEqual(looks, 1, "an answer is kept")

        // Another file in its place, as a conversion leaves one, is asked about again.
        try Data(MPEG4TestFile.header(MPEG4TestFile.mp4a())).write(to: file, options: .atomic)
        for _ in 0..<3 { XCTAssertEqual(ask(file), false) }
        XCTAssertEqual(looks, 2)
    }

    /// A file whose bytes can't be read now is not taken for a harmless one:
    /// one only in the cloud, one that can't be opened, and one cut short
    /// while it is looked into. No reader may open it, no conversion is asked
    /// for it, and it is looked into again once its bytes are there.
    func testAFileThatCannotBeReadIsNotTakenForHarmless() throws {
        let folder = try makeSandboxDirectory("xiph-audio-unreadable")
        let aac = MPEG4TestFile.header(MPEG4TestFile.mp4a())
        let file = try write(aac, named: "book.m4b", in: folder)
        XCTAssertNil(XiphAudio.isIn(file, isDataless: { $0 == file }), "only in the cloud")

        XCTAssertEqual(chmod(file.path, 0), 0)
        XCTAssertNil(XiphAudio.isIn(file), "closed to TextMouth")
        XCTAssertTrue(AudioFormatExtensions.isNeverDecodedInApp(file))
        XCTAssertFalse(AudioFormatExtensions.mustBeConverted(file))
        XCTAssertEqual(chmod(file.path, 0o644), 0)

        let cutShort = XiphAudio.isIn(file, look: { bytes in
            XCTAssertEqual(truncate(file.path, 8), 0)
            return XiphAudio.holds(bytes)
        })
        XCTAssertNil(cutShort, "cut short while it was looked into")

        try Data(aac).write(to: file)
        XCTAssertEqual(XiphAudio.isIn(file), false)
        XCTAssertFalse(AudioFormatExtensions.isNeverDecodedInApp(file))
    }

    /// Hours of plain samples are not taken for the boxes of an MPEG-4 file,
    /// of which they could spell more than one reading looks at: a WAVE file
    /// whose first word, read as a box's size, ends where such samples start.
    /// The file is all hole but for its header and those samples.
    func testPlainSamplesAreNotReadAsBoxes() throws {
        let folder = try makeSandboxDirectory("xiph-audio-samples")
        let file = try write(Array("RIFF".utf8) + [36, 0, 0, 0] + Array("WAVEfmt ".utf8), named: "long.wav", in: folder)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: 0x5249_4646)
        try handle.write(contentsOf: Data(Array(repeating: MPEG4TestFile.box("free"), count: MPEG4Boxes.mostBoxes + 1).joined()))
        XCTAssertEqual(XiphAudio.isIn(file), false)
    }

    /// Nothing but a regular file is looked into: a folder and a missing file
    /// give no answer to keep, and a pipe is not waited on.
    func testOnlyARegularFileIsLookedInto() throws {
        let folder = try makeSandboxDirectory("xiph-audio-pipe")
        let pipe = folder.appendingPathComponent("pipe.m4a")
        XCTAssertEqual(mkfifo(pipe.path, 0o644), 0, "could not make the pipe")
        for url in [folder, pipe, folder.appendingPathComponent("missing.m4a")] {
            let isIn = XiphAudio.isIn(url, look: { _ in
                XCTFail("\(url.lastPathComponent) was looked into")
                return true
            })
            XCTAssertEqual(isIn, false, url.lastPathComponent)
        }
    }
}
