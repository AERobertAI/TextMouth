import XCTest
@testable import TextMouthParsers

/// An AIFF or AIFF-C file's markers and sample rate, read from its own bytes
/// (`AIFFMarkerReader`, FMT55), which the iPhone's import keeps as the
/// chapters of the file it converts, as the Mac has them from afinfo. Every
/// file is built here, chunk by chunk, from Apple's AIFF specification, and
/// written to a sandbox folder: no Core Audio API runs, no sound plays, and
/// the tests need nothing of the Mac's, so the iPhone's unit bundle runs them
/// too. (`AppleConvertedImportTests` checks the reader against afinfo itself,
/// on the Mac.)
final class AIFFMarkerReaderTests: XCTestCase {
    // MARK: - Building an AIFF file

    /// An AIFF file's bytes, built chunk by chunk, every number big-endian.
    private enum AIFF {
        /// `value`'s bytes, most significant first.
        static func big<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
            (0..<(Value.bitWidth / 8)).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }

        /// A chunk: its four letters, its size (`size` when a test says a
        /// wrong one), `body`, and the byte of padding an odd body takes.
        static func chunk(_ type: String, _ body: [UInt8], size: UInt32? = nil) -> [UInt8] {
            joinedBytes(Array(type.utf8), big(size ?? UInt32(body.count)), body, (body.count % 2 == 0 ? [] : [0]))
        }

        /// The ten bytes of an 80-bit extended number holding the whole
        /// number `value` (above zero): an exponent biased by 16,383 and a
        /// mantissa whose top bit is the number's highest.
        static func extended(_ value: UInt64) -> [UInt8] {
            let shift = value.leadingZeroBitCount
            return big(UInt16(16_383 + 63 - shift)) + big(value << UInt64(shift))
        }

        /// A `COMM` chunk of sound of `bits` bits (16 unless given) at `rate`,
        /// in one channel unless `channels` says more, with the compression
        /// type AIFF-C adds, `codec`, when `compressed`.
        static func common(
            rate: UInt64 = 8_000, frames: UInt32 = 16_000, compressed: Bool = false, codec: String = "NONE", channels: UInt16 = 1,
            bits: UInt16 = 16
        ) -> [UInt8] {
            // The channels, the sample frames, the sample size, and the rate; then AIFF-C's type and its name.
            let body = joinedBytes(big(channels), big(frames), big(bits), extended(rate))
            return chunk("COMM", body + (compressed ? Array(codec.utf8) + [0, 0] : []))
        }

        /// A `SSND` chunk of `bytes` bytes of silence after its offset and
        /// block size; the offset passes over `passingOver` further bytes.
        static func sound(bytes: Int, passingOver: UInt32 = 0) -> [UInt8] {
            chunk("SSND", joinedBytes(big(passingOver), big(UInt32(0)), [UInt8](repeating: 0, count: Int(passingOver) + bytes)))
        }

        /// One marker's bytes: its ID, its place, and its name as a Pascal
        /// string padded to an even count of bytes.
        static func marker(id: UInt16, frame: UInt32, name: [UInt8]) -> [UInt8] {
            joinedBytes(big(id), big(frame), [UInt8(name.count)], name, (name.count % 2 == 0 ? [0] : []))
        }

        /// A `MARK` chunk of `markers` (a name and a place), the first with
        /// ID 1, saying `count` markers when a test wants it wrong.
        static func marks(_ markers: [(name: String, frame: UInt32)], count: UInt16? = nil) -> [UInt8] {
            var body = big(count ?? UInt16(markers.count))
            for (index, entry) in markers.enumerated() {
                body += marker(id: UInt16(index + 1), frame: entry.frame, name: Array(entry.name.utf8))
            }
            return chunk("MARK", body)
        }

        /// A whole file of `type` ("AIFF" or "AIFC"): the FORM header, whose
        /// size counts everything after it, then `chunks`.
        static func file(type: String = "AIFF", _ chunks: [UInt8]...) -> [UInt8] {
            let body = Array(type.utf8) + Array(chunks.joined())
            return Array("FORM".utf8) + big(UInt32(body.count)) + body
        }
    }

    /// Writes `bytes` to a new file named `name` in a sandbox folder and
    /// gives its address.
    private func write(_ bytes: [UInt8], named name: String = "book.aifc") throws -> URL {
        let url = try makeSandboxDirectory("aiff-markers").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// Three markers: an ASCII name of an odd count of bytes, one that is
    /// not ASCII, and one with no name.
    private let three: [(name: String, frame: UInt32)] = [("Opening", 0), ("Zażółć — é", 4_000), ("", 10_000)]

    // MARK: - Reading Markers

    /// Name and author are available even without markers or a readable ID3 tag.
    func testAIFCTextChunksSurviveATruncatedID3Tag() throws {
        let bytes = AIFF.file(type: "AIFC", AIFF.common(compressed: true), AIFF.chunk("NAME", Array("Essai".utf8)),
                              AIFF.chunk("AUTH", Array("P. Noël".utf8)), AIFF.chunk("ID3 ", Array("ID3".utf8)))
        let read = try XCTUnwrap(AIFFMarkerReader.read(at: write(bytes)))
        XCTAssertEqual(read.tags, OwnAudioTags(title: "Essai", artist: "P. Noël"))
    }

    /// Padding or a cover can take the ID3 chunk past the read limit.
    /// Text frames wholly before the cut still override the AIFF fields.
    func testAIFCKeepsTheTitleBeforeALargeID3PaddingArea() throws {
        let size = OwnAudioTagReader.maximumTagBytes
        // ID3v2.3 counts the body in four seven-bit bytes. TIT2 holds Latin-1.
        var tag = Array("ID3".utf8) + [3, 0, 0] + [21, 14, 7, 0].map { UInt8((size >> $0) & 127) }
        let frame = joinedBytes(Array("TIT2".utf8), AIFF.big(UInt32(6)), [0, 0, 0], Array("Title".utf8))
        tag += frame + [UInt8](repeating: 0, count: max(0, size - frame.count))
        let file = AIFF.file(type: "AIFC", AIFF.common(compressed: true), AIFF.chunk("NAME", Array("Old".utf8)),
                             AIFF.chunk("ID3 ", tag), AIFF.marks(three))
        let read = try XCTUnwrap(AIFFMarkerReader.read(at: write(file)))
        XCTAssertEqual(read.tags.title, "Title")
        XCTAssertEqual(read.markers.map(\.name), three.map(\.name))
    }

    /// The markers come back in their order with their names, at their
    /// frames, with the file's rate, from an AIFF file and an AIFF-C file,
    /// whether the MARK chunk comes before the sound or after it.
    func testMarkersAreReadWithTheirNames() throws {
        let files: [String: [UInt8]] = [
            "AIFF, marks first": AIFF.file(AIFF.common(), AIFF.marks(three), AIFF.sound(bytes: 32_000)),
            "AIFF, marks last": AIFF.file(AIFF.common(), AIFF.sound(bytes: 32_000), AIFF.marks(three)),
            "AIFF-C": AIFF.file(type: "AIFC", AIFF.common(compressed: true), AIFF.sound(bytes: 32_000), AIFF.marks(three)),
            "an odd-sized chunk first": AIFF.file(AIFF.chunk("NAME", Array("Tones".utf8)), AIFF.common(), AIFF.marks(three)),
        ]
        for (order, bytes) in files {
            let contents = try XCTUnwrap(AIFFMarkerReader.read(at: try write(bytes)), order)
            XCTAssertEqual(contents.sampleRate, 8_000, order)
            XCTAssertEqual(contents.markers.map(\.name), ["Opening", "Zażółć — é", ""], order)
            XCTAssertEqual(contents.markers.map(\.frame), [0, 4_000, 10_000], order)
        }
    }

    /// A file without a MARK chunk has no markers and still says its rate;
    /// an empty MARK chunk is no markers either.
    func testAFileWithoutMarkersHasNone() throws {
        let plain = try XCTUnwrap(AIFFMarkerReader.read(at: try write(AIFF.file(AIFF.common(rate: 22_050), AIFF.sound(bytes: 100)))))
        let form = AudioSampleForm(bits: 16, isFloat: false)
        XCTAssertEqual(plain, AIFFMarkerReader.Contents(sampleRate: 22_050, markers: [], sampleForm: form))
        let empty = try XCTUnwrap(AIFFMarkerReader.read(at: try write(AIFF.file(AIFF.common(), AIFF.marks([])))))
        XCTAssertEqual(empty.markers, [])
    }

    /// A name that is not UTF-8 is read as Mac OS Roman, the encoding of the
    /// Macs the format was made for: 0x8E is "é" there.
    func testANameThatIsNotUTF8IsReadAsMacRoman() throws {
        let marks = AIFF.chunk("MARK", AIFF.big(UInt16(1)) + AIFF.marker(id: 1, frame: 80, name: [0x43, 0x61, 0x66, 0x8E]))
        let contents = try XCTUnwrap(AIFFMarkerReader.read(at: try write(AIFF.file(AIFF.common(), marks))))
        XCTAssertEqual(contents.markers, [AudioMarkerList.Marker(name: "Café", frame: 80)])
    }

    /// The sample rate is an 80-bit extended number: each common rate is
    /// read exactly, and one that is no number above zero is refused.
    func testTheSampleRateIsReadFromItsEightyBits() throws {
        for rate: UInt64 in [8_000, 11_025, 22_050, 44_100, 48_000, 96_000, 192_000, 1] {
            XCTAssertEqual(AIFFMarkerReader.extended(AIFF.extended(rate), at: 0), Double(rate), "\(rate)")
        }
        // 44,100 as Apple's own files write it, and a half, which no whole number holds.
        XCTAssertEqual(AIFFMarkerReader.extended([0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0], at: 0), 44_100)
        XCTAssertEqual(AIFFMarkerReader.extended([0x3F, 0xFE, 0x80, 0, 0, 0, 0, 0, 0, 0], at: 0), 0.5)
        XCTAssertEqual(AIFFMarkerReader.extended([0xC0, 0x00, 0x80, 0, 0, 0, 0, 0, 0, 0], at: 0), -2)
        XCTAssertEqual(AIFFMarkerReader.extended([UInt8](repeating: 0, count: 10), at: 0), 0)
        XCTAssertEqual(AIFFMarkerReader.extended([0x7F, 0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0], at: 0), .infinity)
        XCTAssertEqual(AIFFMarkerReader.extended([0x7F, 0xFF, 0xC0, 0, 0, 0, 0, 0, 0, 0], at: 0)?.isNaN, true)
        // Bytes that end before the number's ten are no number, never a read past their end.
        XCTAssertNil(AIFFMarkerReader.extended([0x40, 0x0E, 0xAC, 0x44], at: 0))
        XCTAssertNil(AIFFMarkerReader.extended(AIFF.extended(8_000), at: 1))
        XCTAssertNil(AIFFMarkerReader.extended(AIFF.extended(8_000), at: -1))

        /// A file whose COMM chunk holds these ten bytes as its rate.
        func file(rate: [UInt8]) -> [UInt8] {
            AIFF.file(AIFF.chunk("COMM", joinedBytes(AIFF.big(UInt16(1)), AIFF.big(UInt32(100)), AIFF.big(UInt16(16)), rate)), AIFF.marks(three))
        }
        let refused: [String: [UInt8]] = [
            "zero": [UInt8](repeating: 0, count: 10), "infinity": [0x7F, 0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0],
            "not a number": [0x7F, 0xFF, 0xC0, 0, 0, 0, 0, 0, 0, 0], "negative": [0xC0, 0x0B, 0xFA, 0, 0, 0, 0, 0, 0, 0],
        ]
        for (name, rate) in refused {
            XCTAssertNil(AIFFMarkerReader.read(at: try write(file(rate: rate))), name)
        }
        // The same chunk with a good rate is read, so each refusal above is the rate's.
        XCTAssertNotNil(AIFFMarkerReader.read(at: try write(file(rate: AIFF.extended(8_000)))))
    }

    // MARK: - iLBC

    /// The packets of an iLBC AIFF-C file are found where its sound starts,
    /// of 20 milliseconds or of 30 by the size that takes up the sound's
    /// bytes, beside the markers (FU58). Nothing is found in sound of two
    /// channels, of another codec, or in plain AIFF, nor where the count and
    /// the bytes don't agree, so FFmpeg is then given the file as it is.
    func testILBCPacketsAreFoundByTheirSize() throws {
        /// The packets read of an AIFF-C file whose `COMM` chunk is `common`, followed by `chunks`.
        func packets(_ common: [UInt8], _ chunks: [UInt8]..., type: String = "AIFC") throws -> AIFFMarkerReader.ILBCSound? {
            try XCTUnwrap(AIFFMarkerReader.read(at: try write(AIFF.file(type: type, common, Array(chunks.joined()))))).ilbcSound
        }
        /// The `COMM` chunk of `count` packets of iLBC.
        func ilbc(_ count: UInt32, codec: String = "ilbc", channels: UInt16 = 1) -> [UInt8] {
            AIFF.common(frames: count, compressed: true, codec: codec, channels: channels)
        }
        // The file's header, the COMM chunk, and the SSND chunk's letters, size, offset, and block size.
        let start = UInt64(12 + ilbc(3).count + 16)
        XCTAssertEqual(try packets(ilbc(3), AIFF.sound(bytes: 114)),
                       AIFFMarkerReader.ILBCSound(offset: start, length: 114, bytesPerPacket: 38, framesPerPacket: 160))
        XCTAssertEqual(try packets(ilbc(2), AIFF.sound(bytes: 100), AIFF.marks(three)),
                       AIFFMarkerReader.ILBCSound(offset: start, length: 100, bytesPerPacket: 50, framesPerPacket: 240))
        XCTAssertEqual(try packets(ilbc(2), AIFF.sound(bytes: 100, passingOver: 6)),
                       AIFFMarkerReader.ILBCSound(offset: start + 6, length: 100, bytesPerPacket: 50, framesPerPacket: 240))

        XCTAssertNil(try packets(ilbc(3, channels: 2), AIFF.sound(bytes: 114)), "two channels")
        XCTAssertNil(try packets(ilbc(3, codec: "ima4"), AIFF.sound(bytes: 114)), "another codec")
        XCTAssertNil(try packets(ilbc(3), AIFF.sound(bytes: 114), type: "AIFF"), "plain AIFF")
        XCTAssertNil(try packets(ilbc(3), AIFF.sound(bytes: 113)), "a last packet cut short")
        XCTAssertNil(try packets(ilbc(0), AIFF.sound(bytes: 0)), "no packets")
        XCTAssertNil(try packets(ilbc(.max), AIFF.sound(bytes: 114)), "more packets than the sound holds")
        XCTAssertNil(try packets(ilbc(3)), "no sound")
        XCTAssertNil(try packets(ilbc(3), AIFF.chunk("SSND", [0, 0, 0, 0])), "no whole SSND header")
        XCTAssertNil(try packets(ilbc(3), AIFF.chunk("SSND", [255, 255, 255, 255, 0, 0, 0, 0])), "an offset past the chunk")
        XCTAssertNil(try packets(AIFF.common(frames: 3), AIFF.sound(bytes: 114)), "a COMM chunk that names no codec")
    }

    // MARK: - The Form of the Samples

    /// The `COMM` chunk's depth names the form of plain AIFF's whole numbers
    /// and of those of AIFF-C's types "NONE" and "twos", also where no decoder
    /// reads it (FU58). None is named for a type that says its own form, nor
    /// from a depth that no file has.
    func testTheDepthNamesTheFormOfWholeNumbers() throws {
        /// The form read of a file whose `COMM` chunk states `bits` bits: an AIFF-C file when a type, `codec`, is given.
        func form(_ bits: UInt16, codec: String? = nil) throws -> AudioSampleForm? {
            let common = AIFF.common(compressed: codec != nil, codec: codec ?? "", bits: bits)
            let file = AIFF.file(type: codec == nil ? "AIFF" : "AIFC", common, AIFF.sound(bytes: 96))
            return try XCTUnwrap(AIFFMarkerReader.read(at: try write(file))).sampleForm
        }
        for bits: UInt16 in [12, 16, 40, 64, 128] {
            let wanted = AudioSampleForm(bits: Int(bits), isFloat: false)
            XCTAssertEqual(try form(bits), wanted)
            XCTAssertEqual(try form(bits, codec: "NONE"), wanted)
            XCTAssertEqual(try form(bits, codec: "twos"), wanted)
        }
        for codec in ["sowt", "in32", "fl64", "ulaw", "ilbc"] {
            XCTAssertNil(try form(64, codec: codec), codec)
        }
        for bits: UInt16 in [0, 129, .max] {
            XCTAssertNil(try form(bits), "\(bits) bits")
        }
    }

    // MARK: - Damage

    /// A file that is not AIFF, has no COMM chunk, or whose chunk runs past
    /// its end is read as nothing; so is a missing file.
    func testADamagedFileIsReadAsNothing() throws {
        let good = AIFF.file(AIFF.common(), AIFF.marks(three), AIFF.sound(bytes: 100))
        let cases: [(String, [UInt8])] = [
            ("empty", []),
            ("a short header", Array(good.prefix(11))),
            ("another FORM", Array("FORM".utf8) + AIFF.big(UInt32(4)) + Array("8SVX".utf8)),
            ("not a FORM", Array("RIFF".utf8) + Array(good.dropFirst(4))),
            ("no COMM chunk", AIFF.file(AIFF.marks(three), AIFF.sound(bytes: 100))),
            ("a COMM chunk cut short", AIFF.file(AIFF.chunk("COMM", [0, 1, 0, 0]), AIFF.marks(three))),
            ("a chunk past the file's end", AIFF.file(AIFF.common(), AIFF.chunk("MARK", [0, 0], size: 4_000))),
            ("a chunk of the largest size", AIFF.file(AIFF.common(), AIFF.chunk("SSND", [0, 0], size: .max))),
        ]
        for (name, bytes) in cases {
            XCTAssertNil(AIFFMarkerReader.read(at: try write(bytes)), name)
        }
        XCTAssertNil(AIFFMarkerReader.read(at: try makeSandboxDirectory("aiff-missing").appendingPathComponent("gone.aifc")))
    }

    /// A MARK chunk that counts more markers than it holds, or ends inside
    /// a marker or its name, is damage: the file is read as nothing, never
    /// as some of its markers.
    func testADamagedMarkChunkIsReadAsNothing() throws {
        let one = AIFF.marker(id: 1, frame: 100, name: Array("Opening".utf8))
        let cases: [(String, [UInt8])] = [
            ("one byte", [0]),
            ("a count of three, and one marker", AIFF.big(UInt16(3)) + one),
            ("a count past what the chunk could hold", AIFF.big(UInt16(60_000)) + one),
            ("a marker cut inside its place", AIFF.big(UInt16(1)) + Array(one.prefix(4))),
            ("a name longer than the chunk", joinedBytes(AIFF.big(UInt16(1)), AIFF.big(UInt16(1)), AIFF.big(UInt32(5)), [200, 0x41, 0x42])),
        ]
        for (name, body) in cases {
            XCTAssertNil(AIFFMarkerReader.read(at: try write(AIFF.file(AIFF.common(), AIFF.chunk("MARK", body)))), name)
            XCTAssertNil(AIFFMarkerReader.markers(inMarkChunk: body, length: UInt64(body.count)), name)
        }
    }

    /// No more markers are read than the most a file may hold
    /// (`AudioMarkerList.maximumMarkers`), and of a chunk longer than the
    /// bytes read the first markers are kept: a huge chunk costs a bounded
    /// read, and is not called damaged for the cut.
    func testTheMarkersReadAreCapped() throws {
        let many = (0..<(AudioMarkerList.maximumMarkers + 50)).map { (name: "M\($0)", frame: UInt32($0)) }
        let contents = try XCTUnwrap(AIFFMarkerReader.read(at: try write(AIFF.file(AIFF.common(), AIFF.marks(many)))))
        XCTAssertEqual(contents.markers.count, AudioMarkerList.maximumMarkers)
        XCTAssertEqual(contents.markers.first, AudioMarkerList.Marker(name: "M0", frame: 0))
        XCTAssertEqual(contents.markers.last?.frame, Double(AudioMarkerList.maximumMarkers - 1))

        // A chunk that says it is longer than the bytes at hand (cut by the cap): the whole markers before the cut are kept.
        let body = AIFF.big(UInt16(3)) + AIFF.marker(id: 1, frame: 7, name: Array("One".utf8)) + [0, 2, 0, 0]
        XCTAssertEqual(
            AIFFMarkerReader.markers(inMarkChunk: body, length: UInt64(body.count) + 1_000),
            [AudioMarkerList.Marker(name: "One", frame: 7)]
        )
        XCTAssertNil(AIFFMarkerReader.markers(inMarkChunk: body, length: UInt64(body.count)), "the same bytes, whole, are damage")
    }
}
