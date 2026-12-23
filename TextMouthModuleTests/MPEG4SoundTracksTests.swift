import Compression
import XCTest
@testable import TextMouthParsers

/// What an MPEG-4 or QuickTime file's sound tracks are coded in, read from
/// its own bytes (`MPEG4SoundTracks`, B88). Every file is built here
/// (`MPEG4TestFile`), a header alone or with empty frames of MPEG audio, and
/// only the reader sees it: no Apple audio framework opens one, and nothing
/// plays.
final class MPEG4SoundTracksTests: XCTestCase {
    /// What the reader makes of the file `bytes`.
    private func read(_ bytes: [UInt8]) -> MPEG4SoundTracks? {
        MPEG4SoundTracks(OwnAudioBytes(bytes))
    }

    /// The codecs' names in the file `bytes`, a list for each sound track.
    private func names(_ bytes: [UInt8]) -> [[String]]? {
        read(bytes)?.tracks.map { $0.map(\.formatID) }
    }

    /// AAC, which most of these tests put beside the sound they are about.
    private let aac = MPEG4TestFile.mp4a()

    // MARK: - Opus and Vorbis

    /// Every form a file can name Opus or Vorbis in is told, in the first
    /// track or a later one: by their codes; by Xiph's QuickTime components';
    /// by an MPEG-4 object type; in an encrypted file or QuickTime's `wave`,
    /// which name the codec in a `frma` box; and by Opus's configuration box
    /// under a code no reader knows.
    func testOpusAndVorbisAreToldInAnyTrack() throws {
        typealias File = MPEG4TestFile
        let wave = File.box("wave", File.box("frma", Array("vorb".utf8)), File.words(8, 0))
        let forms: [(name: String, entry: [UInt8], codec: String)] = [
            ("Opus", File.opus(), "opus"),
            ("Opus without its configuration", File.sound("Opus"), "opus"),
            ("Vorbis", File.sound("vorb"), "vorbis"),
            ("Xiph's Vorbis", File.sound("XiVs"), "vorbis"),
            ("Xiph's Vorbis in Ogg pages", File.sound("XoVs"), "vorbis"),
            ("Opus by its object type", File.mp4a(object: 0xAD), "opus"),
            ("Vorbis by its object type", File.mp4a(object: 0xDD), "vorbis"),
            ("encrypted Opus", File.sound("enca", config: File.box("sinf", File.box("frma", Array("Opus".utf8)))), "opus"),
            ("QuickTime's wave", File.sound("mp4a", config: [UInt8](repeating: 0, count: 16) + wave), "vorbis"),
            ("an unknown code with Opus's box", File.sound("zzzz", config: File.box("dOps", [0, 1])), "opus"),
        ]
        for form in forms {
            let first = try XCTUnwrap(read(File.header(form.entry)), form.name)
            XCTAssertEqual(first.tracks.map { $0.map(\.formatID) }, [[form.codec]], form.name)
            XCTAssertTrue(first.mustNotReachApple, form.name)
            let second = try XCTUnwrap(read(File.header(aac, form.entry)), form.name)
            XCTAssertEqual(second.tracks.map { $0.map(\.formatID) }, [["aac"], [form.codec]], form.name)
            XCTAssertTrue(second.isWhole && second.mustNotReachApple, form.name)
        }
        // A track may hold several sample descriptions, each its own codec.
        let both = File.box("moov", File.track(id: 1, media: File.media(aac, File.opus())))
        XCTAssertEqual(names(File.fileType() + both), [["aac", "opus"]])
    }

    /// An `esds` box is read past what may come before the object type: a
    /// length of several bytes, the stream it depends on, a web address, and
    /// a clock's number; and with the outer descriptor left out.
    func testTheObjectTypeIsFoundPastTheDescriptorsOptions() throws {
        let decoder: [UInt8] = [4, 0x80, 0x80, 0x80, 13, 0xAD, 0x15]
        let forms: [[UInt8]] = [
            decoder,
            [3, 0x80, 0x80, 0x80, 40, 0, 1, 0] + decoder,
            [3, 40, 0, 1, 0b1110_0000, 0, 2, 3, 9, 9, 9, 0, 5] + decoder,
        ]
        for form in forms {
            let entry = MPEG4TestFile.sound("mp4a", config: MPEG4TestFile.box("esds", MPEG4TestFile.words(0), form))
            XCTAssertEqual(names(MPEG4TestFile.header(entry)), [["opus"]], "\(form)")
        }
        // Cut off before the object type, it may be any codec.
        for form in forms {
            for length in 0...(form.count - 2) {
                let entry = MPEG4TestFile.sound("mp4a", config: MPEG4TestFile.box("esds", MPEG4TestFile.words(0), Array(form.prefix(length))))
                let file = try XCTUnwrap(read(MPEG4TestFile.header(entry, aac)))
                XCTAssertEqual(file.tracks.map { $0.map(\.formatID) }, [[], ["aac"]], "\(form.prefix(length))")
                XCTAssertTrue(file.mustNotReachApple, "\(form.prefix(length))")
            }
        }
    }

    // MARK: - Other Codecs

    /// Every other codec has the name afinfo gives it, which the import goes
    /// by, or its own code; Apple Lossless says its bits, in its MPEG-4 form
    /// and in QuickTime's, whose `frma` names it a second time.
    func testOtherCodecsHaveTheNamesTheImportGoesBy() throws {
        typealias File = MPEG4TestFile
        let quickTimeLossless = File.sound("alac", config: [UInt8](repeating: 0, count: 16) + File.box(
            "wave", File.box("frma", Array("alac".utf8)), File.box("alac", File.words(0, 4_096), [0, 20, 40, 10, 14, 1, 0, 255], File.words(0, 0, 48_000))
        ))
        let forms: [(entry: [UInt8], codec: String, bits: Int?)] = [
            (aac, "aac", nil), (File.sound("mp4a"), "aac", nil), (File.mp4a(object: 0x67), "aac", nil),
            (File.mp4a(object: 0x6B), ".mp3", nil), (File.mp4a(object: 0x69), ".mp3", nil), (File.sound(".mp3"), ".mp3", nil),
            (File.sound("ms\0U"), ".mp3", nil), (File.sound("ms\0P"), ".mp2", nil), (File.sound(".mp2"), ".mp2", nil), (File.sound("ac-3"), "ac-3", nil), (File.sound("ec-3"), "ec-3", nil),
            (File.mp4a(object: 0xA5), "ac-3", nil), (File.mp4a(object: 0xA6), "ec-3", nil), (File.sound("fLaC"), "flac", nil),
            (File.sound("sowt"), "sowt", nil), (File.sound("raw "), "raw ", nil),
            (File.appleLossless(bits: 16), "alac", 16), (File.appleLossless(bits: 20), "alac", 20), (quickTimeLossless, "alac", 20),
            (File.sound("alac"), "alac", nil),
        ]
        for (index, form) in forms.enumerated() {
            let file = try XCTUnwrap(read(File.header(form.entry)), "form \(index), \(form.codec)")
            XCTAssertEqual(file.tracks, [[MPEG4SoundTracks.Codec(formatID: form.codec, bitsPerSample: form.bits)]], "form \(index)")
            XCTAssertFalse(file.mustNotReachApple, "form \(index), \(form.codec)")
        }
    }

    /// A track of pictures is no sound track, whatever its code; one that
    /// doesn't say what it holds is taken for sound.
    func testOnlySoundTracksAreRead() throws {
        typealias File = MPEG4TestFile
        let picture = File.track(id: 1, media: File.media(File.sound("Opus"), kind: "vide"))
        let sound = File.track(id: 2, media: File.media(aac))
        XCTAssertEqual(names(File.fileType() + File.box("moov", picture, sound)), [["aac"]])

        let unnamed = File.box("trak", File.box("mdia", File.box("minf", File.box("stbl", File.box("stsd", File.words(0, 1), File.opus())))))
        XCTAssertEqual(names(File.fileType() + File.box("moov", unnamed)), [["opus"]])

        // One that names no codec may hold any.
        for empty in [File.box("trak"), File.track(id: 3, media: File.media())] {
            let file = try XCTUnwrap(read(File.fileType() + File.box("moov", sound, empty)))
            XCTAssertEqual(file.tracks.map { $0.map(\.formatID) }, [["aac"], []])
            XCTAssertTrue(file.mustNotReachApple)
        }
    }

    // MARK: - The Layers of MPEG Audio (B204)

    /// A track of MPEG audio whose chunks each hold two frames of the layer
    /// that `layers` gives for it.
    private func mpegTrack(_ layers: [UInt8], entry: [UInt8] = MPEG4TestFile.mp4a(object: 0x6B)) -> MPEG4TestFile.SoundTrack {
        MPEG4TestFile.SoundTrack(entry: entry, chunks: layers.map { Array(repeating: MPEG4TestFile.mpegFrame(layer: $0), count: 2) })
    }

    /// The codec the import goes by for the file `bytes`.
    private func firstCodec(_ bytes: [UInt8]) -> String? {
        let file = OwnAudioBytes(bytes)
        return MPEG4SoundTracks(file)?.firstCodec(in: file)?.formatID
    }

    /// MP1, MP2, and MP3 are told apart by their frames, of each version of
    /// MPEG, under each name a header has for them all, and wherever the sound
    /// lies: before the header or after it, in places of four or eight bytes,
    /// and in fragments, whatever their places count from.
    func testTheLayersOfMPEGAudioAreToldByTheirFrames() {
        typealias File = MPEG4TestFile
        for layer: UInt8 in 1...3 {
            for version: UInt8 in [3, 2, 0] {
                let chunks = Array(repeating: Array(repeating: File.mpegFrame(layer: layer, version: version), count: 3), count: 10)
                for (name, entry) in [("0x69", File.mp4a(object: 0x69)), ("0x6B", File.mp4a(object: 0x6B)), (".mp3", File.sound(".mp3")), ("ms", File.sound("ms\0U"))] {
                    let track = File.SoundTrack(entry: entry, chunks: chunks)
                    var files = [
                        ("header last", File.file([track])), ("header first", File.file([track], headerFirst: true)),
                        ("eight bytes", File.file([track], index: .eightBytes)),
                    ]
                    files += File.FragmentBase.allCases.map { ("fragments, \($0)", File.fragmented(track, base: $0)) }
                    files.append(("fragments, long times", File.fragmented(track, longTimes: true)))
                    for (form, bytes) in files {
                        XCTAssertEqual(firstCodec(bytes), ".mp\(layer)", "layer \(layer), version \(version), \(name), \(form)")
                    }
                }
            }
        }
    }

    /// The first sound track decides, as for every codec: not the pictures
    /// before it, nor the sound after it, though their chunks take turns with
    /// its own. In a fragment, another track's part is passed over.
    func testTheFirstSoundTracksFramesAreRead() {
        typealias File = MPEG4TestFile
        let (mp2, mp3) = (mpegTrack([2, 2, 2]), mpegTrack([3, 3, 3]))
        var pictures = mpegTrack([3, 3], entry: File.sound("avc1"))
        pictures.kind = "vide"
        XCTAssertEqual(firstCodec(File.file([pictures, mp2, mp3])), ".mp2")
        XCTAssertEqual(firstCodec(File.file([pictures, mp3, mp2])), ".mp3")
        XCTAssertEqual(firstCodec(File.file([mpegTrack([2], entry: aac), mp2])), "aac")

        /// A track's part whose sound is the frame of a box that `others` starts with, 32 bytes into the fragment.
        func part(ofTrack number: UInt32) -> [UInt8] {
            File.box("traf", File.box("tfhd", File.words(0x02_0000, number)), File.box("trun", File.words(1, 1, 32)))
        }
        // The other track's part gives a place that holds MP3.
        let other = File.box("free", File.mpegFrame(layer: 3)) + part(ofTrack: 9)
        XCTAssertEqual(firstCodec(File.fragmented(mp2, after: other)), ".mp2")
        XCTAssertEqual(firstCodec(File.fragmented(mp2, base: .stated, after: other)), ".mp2")
        // Without a flag, its own part counts from the end of the other's sound, which isn't worked out.
        XCTAssertEqual(firstCodec(File.fragmented(mp2, base: .unsaid, after: other)), ".mp3")

        // Eight frames are read, however many places one fragment gives: the ninth here is MP3.
        let eight = File.box("free", File.mpegFrame(layer: 2)) + Array(repeating: part(ofTrack: 1), count: 8).joined()
        XCTAssertEqual(firstCodec(File.fragmented(mpegTrack([3]), after: eight)), ".mp2")
    }

    /// One damaged frame doesn't matter while others can be read. Where they
    /// don't agree, or none can be read, the header's word stands, and the
    /// file is treated as any MP3: cut off before its sound, with places past
    /// its end, or with something else where its frames should be.
    func testFramesThatDoNotTellLeaveTheHeadersWord() throws {
        typealias File = MPEG4TestFile
        let frame = File.mpegFrame(layer: 2)
        /// A file whose chunks hold these samples, one each.
        func file(_ samples: [UInt8]...) -> [UInt8] {
            File.file([File.SoundTrack(entry: File.mp4a(object: 0x6B), chunks: samples.map { [$0] })], headerFirst: true)
        }
        let empty = [UInt8](repeating: 0, count: 64)
        XCTAssertEqual(firstCodec(file(empty, frame, empty)), ".mp2")

        XCTAssertEqual(firstCodec(File.file([mpegTrack([2, 2, 3])])), ".mp3")
        XCTAssertEqual(firstCodec(File.file([mpegTrack([])])), ".mp3")
        let freeFormat = Array(frame.prefix(2)) + [0x00, 0xC0] + empty
        let adts: [UInt8] = [0xFF, 0xF1, 0x50, 0x80, 0x0B, 0x1F, 0xFC] + empty
        for (name, sample) in [("nothing", []), ("zeros", empty), ("two bytes", Array(frame.prefix(2))), ("free format", freeFormat), ("ADTS", adts)] {
            XCTAssertEqual(firstCodec(file(sample)), ".mp3", name)
        }

        let whole = file(frame, frame)
        let sound = try XCTUnwrap(whole.firstRange(of: Array("mdat".utf8))).upperBound
        XCTAssertEqual(firstCodec(Array(whole.prefix(sound))), ".mp3", "cut off before the sound")
        XCTAssertEqual(firstCodec(Array(whole.prefix(sound + 4))), ".mp2", "cut off after the first header")
        // A count that lies takes no reader past the list, and a place past the file's end holds nothing.
        let list = try XCTUnwrap(whole.firstRange(of: Array("stco".utf8))).upperBound
        var lying = whole
        lying.replaceSubrange(list + 4..<list + 8, with: File.words(.max))
        XCTAssertEqual(firstCodec(lying), ".mp2")
        lying.replaceSubrange(list + 8..<list + 16, with: File.words(.max, .max))
        XCTAssertEqual(firstCodec(lying), ".mp3")
        // What follows the last place counted is no place.
        var short = file(frame, File.mpegFrame(layer: 3))
        short.replaceSubrange(list + 4..<list + 8, with: File.words(1))
        XCTAssertEqual(firstCodec(short), ".mp2")
    }

    /// Sound more than 4 GB into a file is found by its eight-byte place, and
    /// nothing before it is read. The file is all but empty: it takes a few
    /// kilobytes of the disk.
    func testSoundPastFourGigabytesIsFound() throws {
        typealias File = MPEG4TestFile
        let place: UInt64 = 5 << 30
        var bytes = File.file([mpegTrack([3])], index: .eightBytes, headerFirst: true)
        let list = try XCTUnwrap(bytes.firstRange(of: Array("co64".utf8))).upperBound
        bytes.replaceSubrange(list + 8..<list + 16, with: File.words(UInt32(place >> 32), UInt32(truncatingIfNeeded: place)))
        let url = try makeSandboxDirectory("mpeg4-long").appendingPathComponent("Long.mp4")
        try Data(bytes).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: place)
        try handle.write(contentsOf: File.mpegFrame(layer: 2))
        try handle.close()

        let file = try XCTUnwrap(OwnAudioBytes(path: url.path))
        XCTAssertEqual(MPEG4SoundTracks(file)?.firstCodec(in: file)?.formatID, ".mp2")
    }

    // MARK: - Where the Header Lies

    /// The header is found whatever box the file starts with, as
    /// AVFoundation finds it (FU69), after a box with a 64-bit size, and when
    /// it says it runs to the file's end or past it.
    func testTheHeaderIsFoundBehindAnyBox() {
        typealias File = MPEG4TestFile
        let movie = File.movie([File.opus()])
        for type in ["pnot", "uuid", "junk", "udta", "free", "skip", "wide", "mdat", "PICT", "\0\0\0\0"] {
            XCTAssertEqual(names(File.box(type, [1, 2, 3, 4]) + movie), [["opus"]], type)
        }
        let long = File.words(1) + Array("mdat".utf8) + File.words(0, 24) + [UInt8](repeating: 7, count: 8)
        XCTAssertEqual(names(File.fileType() + long + movie), [["opus"]])
        XCTAssertEqual(names(movie), [["opus"]], "a file may start with its header")
        let content = Array(movie.dropFirst(8))
        for size: UInt32 in [0, .max] {
            XCTAssertEqual(names(File.fileType() + File.box("moov", content, size: size)), [["opus"]], "a header that says it takes \(size) bytes")
        }
    }

    /// Only the first header counts, as for Apple's readers, and what follows
    /// it is never looked at, however much there is: a fragmented book of ten
    /// hours is told by its first boxes.
    func testNothingAfterTheFirstHeaderIsRead() throws {
        typealias File = MPEG4TestFile
        let fragments = Array(Array(repeating: File.box("moof"), count: MPEG4Boxes.mostBoxes).joined())
        let file = try XCTUnwrap(read(File.header(aac) + File.movie([File.opus()]) + fragments))
        XCTAssertEqual(file.tracks.map { $0.map(\.formatID) }, [["aac"]])
        XCTAssertTrue(file.isWhole)
        XCTAssertFalse(file.mustNotReachApple)
    }

    /// Files Apple's frameworks find no header in have no tracks here either:
    /// other formats, a file cut before its header, and one with a box of an
    /// impossible size before it (each measured with an AAC header). They are
    /// not refused for it.
    func testAFileWithNoHeaderHasNoTracks() {
        typealias File = MPEG4TestFile
        let movie = File.movie([aac])
        let files: [(String, [UInt8])] = [
            ("nothing", []), ("three bytes", [0, 0, 0]), ("text", Array("The harbour wall, chapter one.".utf8)),
            ("WAVE", Array("RIFF".utf8) + [36, 0, 0, 0] + Array("WAVEfmt ".utf8) + [UInt8](repeating: 0, count: 64)),
            ("a type box", File.fileType()), ("zeros", [UInt8](repeating: 0, count: 64)),
            ("a size of 4", File.fileType() + File.box("free", size: 4) + movie),
            ("a size of 7", File.fileType() + File.box("free", size: 7) + movie),
            ("a 64-bit size of 8", File.fileType() + File.words(1) + Array("free".utf8) + File.words(0, 8) + movie),
            ("a box past the end", File.fileType() + File.box("mdat", size: 0x7FFF_FFFF) + movie),
        ]
        for (name, bytes) in files {
            XCTAssertNil(read(bytes), name)
        }
    }

    // MARK: - A Compressed Header

    /// The box in which QuickTime keeps the header `movie` compressed: the
    /// method, then the size once unpacked (`size` when a test says a wrong
    /// one), and the zlib stream.
    private func packed(_ movie: [UInt8], size: UInt32? = nil) -> [UInt8] {
        let stream = [UInt8](unsafeUninitializedCapacity: movie.count + 1_024) { stream, count in
            count = stream.baseAddress.map { compression_encode_buffer($0, movie.count + 1_024, movie, movie.count, nil, COMPRESSION_ZLIB) } ?? 0
        }
        // zlib's two bytes of header, and its checksum, which the reader doesn't check.
        let zlib: [UInt8] = [0x78, 0x9C] + stream + [0, 0, 0, 0]
        return MPEG4TestFile.box(
            "cmov", MPEG4TestFile.box("dcom", Array("zlib".utf8)),
            MPEG4TestFile.box("cmvd", MPEG4TestFile.words(size ?? UInt32(movie.count)), zlib)
        )
    }

    /// A compressed header is unpacked and read, which AVFoundation does; a
    /// track that lies beside it is read too.
    func testACompressedHeaderIsRead() throws {
        typealias File = MPEG4TestFile
        let file = try XCTUnwrap(read(File.box("moov", packed(File.movie([aac, File.opus()])))))
        XCTAssertEqual(file.tracks.map { $0.map(\.formatID) }, [["aac"], ["opus"]])
        XCTAssertTrue(file.isWhole)
        let plain = try XCTUnwrap(read(File.box("moov", packed(File.movie([aac])))))
        XCTAssertFalse(plain.mustNotReachApple)
        let beside = File.box("moov", packed(File.movie([aac])), File.track(id: 9, media: File.media(File.sound("vorb"))))
        XCTAssertEqual(names(beside), [["aac"], ["vorbis"]])
    }

    /// A compressed header that can't be read is not taken for a harmless
    /// one: damaged, of another size than it says, over the limit, or packed
    /// twice, which nothing writes.
    func testACompressedHeaderThatCannotBeReadKeepsAppleOut() throws {
        typealias File = MPEG4TestFile
        let movie = File.movie([aac])
        var damaged = packed(movie)
        damaged.replaceSubrange((damaged.count - 40)..<damaged.count, with: [UInt8](repeating: 0xFF, count: 40))
        let headers: [(String, [UInt8])] = [
            ("damaged", damaged), ("shorter than it says", packed(movie, size: UInt32(movie.count + 1))),
            ("longer than it says", packed(movie, size: UInt32(movie.count - 1))), ("of no size", packed(movie, size: 0)),
            ("over the limit", packed(movie, size: UInt32(MPEG4SoundTracks.mostHeaderBytes + 1))),
            ("packed twice", packed(File.box("moov", packed(movie)))), ("empty", File.box("cmov", File.box("cmvd"))),
        ]
        for (name, header) in headers {
            let file = try XCTUnwrap(read(File.box("moov", header)), name)
            XCTAssertFalse(file.isWhole, name)
            XCTAssertTrue(file.mustNotReachApple, name)
        }
    }

    // MARK: - Limits and Damage

    /// A header past the reader's limits is not taken for a harmless one: a
    /// sample description over the bytes read of one, and more boxes than one
    /// reading looks at, before the header or in it.
    func testAHeaderPastTheLimitsKeepsAppleOut() throws {
        typealias File = MPEG4TestFile
        let long = File.sound("mp4a", config: [UInt8](repeating: 0, count: MPEG4SoundTracks.mostDescriptionBytes) + File.box("dOps", [0]))
        let filler = Array(Array(repeating: File.box("free"), count: MPEG4Boxes.mostBoxes).joined())
        for (name, bytes) in [
            ("a long description", File.header(long)),
            ("boxes before the header", File.fileType() + filler + File.movie([aac])),
            ("boxes in the header", File.fileType() + File.movie([aac], rest: filler)),
        ] {
            let file = try XCTUnwrap(read(bytes), name)
            XCTAssertFalse(file.isWhole, name)
            XCTAssertTrue(file.mustNotReachApple, name)
        }
    }

    /// A header cut off anywhere, and one with a box that says it is longer
    /// than what holds it, is not taken for a harmless one, though its AAC can
    /// be told: Core Audio opens many such files, and AVFoundation plays none
    /// (each measured with AAC). A file's last box may be cut, as a download
    /// that broke off leaves it.
    func testAHeaderThatIsCutOffOrLiesKeepsAppleOut() throws {
        typealias File = MPEG4TestFile
        let whole = File.header(aac)
        for length in (File.fileType().count + 8)..<whole.count {
            let file = try XCTUnwrap(read(Array(whole.prefix(length))), "cut after \(length) bytes")
            XCTAssertTrue(file.mustNotReachApple, "cut after \(length) bytes")
        }
        for type in ["mvhd", "trak", "tkhd", "mdia", "mdhd", "hdlr", "minf", "stbl", "stsd", "mp4a"] {
            let size = try XCTUnwrap(whole.firstRange(of: Array(type.utf8)), type).lowerBound - 4
            var lying = whole
            lying.replaceSubrange(size..<size + 4, with: File.words(BigEndianBytes.uint32(whole, at: size) + 1))
            let file = try XCTUnwrap(read(lying + File.box("mdat")), type)
            XCTAssertTrue(file.mustNotReachApple, type)
        }
        let brokenOff = try XCTUnwrap(read(whole + File.box("mdat", [1, 2, 3], size: 9_000)))
        XCTAssertFalse(brokenOff.mustNotReachApple)
    }

    /// A QuickTime reference movie names another file, which AVFoundation plays
    /// in its place (measured with AAC), so it is not taken for a harmless one:
    /// alone, beside a track, or compressed.
    func testAHeaderThatPointsAtAnotherFileKeepsAppleOut() throws {
        typealias File = MPEG4TestFile
        let address = Array("Slipway.m4a\0".utf8)
        let other = File.box("rdrf", File.words(0), Array("url ".utf8), File.words(UInt32(address.count)), address)
        let reference = File.box("rmra", File.box("rmda", other))
        for (name, header) in [
            ("alone", File.box("moov", reference)), ("beside a track", File.movie([aac], rest: reference)),
            ("compressed", File.box("moov", packed(File.box("moov", reference)))),
        ] {
            let file = try XCTUnwrap(read(File.fileType("qt  ") + header), name)
            XCTAssertFalse(file.isWhole, name)
            XCTAssertTrue(file.mustNotReachApple, name)
        }
    }

    /// Damage never traps or hangs either reader, nor the look at the first
    /// frames: each file cut at every byte, and with a few bytes changed at
    /// random, 4,000 times.
    func testDamagedFilesAreReadToAnEnd() {
        typealias File = MPEG4TestFile
        /// Has each reader read `bytes`.
        func read(_ bytes: [UInt8]) {
            let file = OwnAudioBytes(bytes)
            _ = (MPEG4SoundTracks(file)?.firstCodec(in: file), MPEG4Tags(file))
        }
        let rest = packed(File.movie([aac])) + File.box("udta", File.box("©nam", [0, 5, 0, 0], Array("Title".utf8)))
        let whole = [
            File.fileType() + File.movie([aac, File.opus(), File.appleLossless(bits: 24)], rest: rest),
            File.file([mpegTrack([2, 2])], index: .eightBytes, headerFirst: true),
            File.fragmented(mpegTrack([2, 2])), File.fragmented(mpegTrack([2, 2]), base: .stated),
        ]
        var generator = SplitMix64(seed: 88)
        for file in whole {
            for length in 0..<file.count { read(Array(file.prefix(length))) }
            for _ in 0..<4_000 {
                var damaged = file
                for _ in 0..<Int.random(in: 1...6, using: &generator) {
                    damaged[Int.random(in: 0..<damaged.count, using: &generator)] = UInt8.random(in: .min ... .max, using: &generator)
                }
                read(damaged)
            }
        }
    }
}
