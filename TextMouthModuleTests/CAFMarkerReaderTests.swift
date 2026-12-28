import XCTest
@testable import TextMouthParsers

/// A CAF file's markers and length, read from its own bytes
/// (`CAFMarkerReader`, DR29), and the chapters they make a book
/// (`FileChapterReaders.bookChapters(ofCAF:leadingTitle:)`). Every file is
/// built here, chunk by chunk, from Apple's CAF specification, and written
/// to a sandbox folder: no Core Audio API runs, no sound plays, and the
/// tests need nothing of the Mac's, so the iPhone's unit bundle runs them too.
final class CAFMarkerReaderTests: XCTestCase {
    // MARK: - Building a CAF file

    /// A CAF file's bytes, built chunk by chunk, every number big-endian.
    private enum CAF {
        /// `value`'s bytes, most significant first.
        static func big<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
            (0..<(Value.bitWidth / 8)).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }

        /// A chunk: its four-letter type, its size (`size` when a test
        /// says a wrong one), then `body`.
        static func chunk(_ type: String, _ body: [UInt8], size: Int64? = nil) -> [UInt8] {
            Array(type.utf8) + big(size ?? Int64(body.count)) + body
        }

        /// The file header: "caff", a version, and no flags.
        static func header(version: UInt16 = 1) -> [UInt8] {
            Array("caff".utf8) + big(version) + big(UInt16(0))
        }

        /// A `desc` chunk of 16-bit mono PCM unless told otherwise. Of the
        /// codec's `flags`, 1 says floating-point and 2 little-endian.
        static func description(
            rate: Double = 8_000, bytesPerPacket: UInt32 = 2, framesPerPacket: UInt32 = 1,
            codec: String = "lpcm", flags: UInt32 = 2, channels: UInt32 = 1, bits: UInt32 = 16
        ) -> [UInt8] {
            chunk("desc", joinedBytes(
                big(rate.bitPattern), Array(codec.utf8), big(flags),
                big(bytesPerPacket), big(framesPerPacket), big(channels), big(bits)
            ))
        }

        /// A `data` chunk holding `bytes` bytes of silence after its edit
        /// count; `size` gives a size of its own (-1 for "to the file's end").
        static func data(bytes: Int, size: Int64? = nil) -> [UInt8] {
            chunk("data", big(UInt32(0)) + [UInt8](repeating: 0, count: bytes), size: size)
        }

        /// A `mark` chunk of generic markers at `frames`, the first with ID 1,
        /// saying `count` markers when a test wants it wrong.
        static func marks(_ frames: [Double], count: UInt32? = nil) -> [UInt8] {
            var body = big(UInt32(0)) + big(count ?? UInt32(frames.count))
            for (index, frame) in frames.enumerated() {
                // Type, frame, ID, an empty SMPTE time (8 bytes), and channel.
                body += joinedBytes(big(UInt32(0)), big(frame.bitPattern), big(UInt32(index + 1)), [UInt8](repeating: 0, count: 8), big(UInt32(0)))
            }
            return chunk("mark", body)
        }

        /// A `strg` chunk of `strings` (an ID and its text), laid out as the
        /// specification has it: the count, a table of IDs and offsets, then
        /// the zero-ended UTF-8 strings.
        static func strings(_ strings: [(id: UInt32, text: String)]) -> [UInt8] {
            var table = big(UInt32(strings.count))
            var text: [UInt8] = []
            for entry in strings {
                table += big(entry.id) + big(Int64(text.count))
                text += Array(entry.text.utf8) + [0]
            }
            return chunk("strg", table + text)
        }

        /// A `pakt` chunk giving `validFrames`, with no packet descriptions,
        /// stating `count` packets (none unless told: afconvert's form for
        /// audio of one packet size).
        static func packets(validFrames: Int64, count: Int64 = 0) -> [UInt8] {
            chunk("pakt", joinedBytes(big(count), big(validFrames), big(Int32(0)), big(Int32(0))))
        }

        /// An MPEG-4 elementary stream descriptor as afconvert writes it in
        /// a CAF cookie. Each length may take one byte or all four.
        static func cookie(_ config: [UInt8], padded: Bool = false, flags: UInt8 = 0, options: [UInt8] = []) -> [UInt8] {
            /// Put a short payload inside its descriptor.
            func descriptor(_ tag: UInt8, _ payload: [UInt8]) -> [UInt8] {
                joinedBytes([tag], padded ? [0x80, 0x80, 0x80] : [], [UInt8(clamping: payload.count)], payload)
            }
            // Object 0x40, an audio stream, buffer size and two bit rates.
            let decoder = joinedBytes([0x40, 0x14], Array(repeating: 0, count: 11), descriptor(5, config))
            return descriptor(3, joinedBytes([0, 0, flags], options, descriptor(4, decoder), descriptor(6, [2])))
        }

        /// A whole file: the header, then `chunks`.
        static func file(_ chunks: [UInt8]...) -> [UInt8] {
            header() + Array(chunks.joined())
        }
    }

    /// Writes `bytes` to a new file named `name` in a sandbox folder and
    /// gives its address.
    private func write(_ bytes: [UInt8], named name: String = "book.caf") throws -> URL {
        let url = try makeSandboxDirectory("caf-markers").appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    /// Two seconds of 16-bit mono audio at 8,000 frames a second.
    private let twoSeconds = 32_000

    // MARK: - Low-delay AAC (B363)

    /// FFmpeg knows the LD name. Only ELD needs the four letters at byte
    /// 28 changed. The packet length and valid frames stay as written.
    func testLowDelayAACNeedsItsCookieAndAMatchingPacketSize() throws {
        /// A description followed by the given cookies and two fixed packets.
        func read(_ codec: String, _ frames: UInt32, _ cookies: [UInt8]?...) throws -> CAFMarkerReader.Contents {
            let description = CAF.description(
                rate: 48_000, bytesPerPacket: 100, framesPerPacket: frames, codec: codec, flags: 0, bits: 0)
            let bytes = CAF.file(
                description, cookies.compactMap { $0 }.flatMap { CAF.chunk("kuki", $0) },
                CAF.packets(validFrames: 400, count: 2), CAF.data(bytes: 200))
            return try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))
        }
        // AudioSpecificConfig bytes from the 48 kHz mono sweeps.
        let ld = CAF.cookie([0xB9, 0x89, 0], padded: true)
        let eld = CAF.cookie([0xF8, 0xE6, 0x20, 0], padded: true)
        let shortELD = CAF.cookie([0xF8, 0xE6, 0x30, 0], padded: true)
        let change = AudioHeaderChange(offset: 28, bytes: Array("aac ".utf8))
        for (codec, frames, cookie) in [("aacl", UInt32(512), ld), ("aace", 512, eld), ("aace", 480, shortELD),
                                       ("aacl", 512, ld + Array(repeating: 0, count: 4_096))] {
            let file = try read(codec, frames, cookie)
            XCTAssertEqual(file.headerChanges, codec == "aacl" ? [] : [change], codec)
            XCTAssertFalse(file.requiresAppleAAC, codec)
            XCTAssertEqual(file.frames, 400)
            XCTAssertNil(file.sampleForm)
        }
        // A short AAC-LD packet decodes to noise. Both SBR encoders can
        // say "aace" in desc, even with the plain ELD packet length.
        let sbr = CAF.cookie([0xF8, 0xE6, 0x21, 0x32, 0xE0, 0])
        let unsupported: [(String, UInt32, [UInt8]?)] = [
            ("aacl", 480, CAF.cookie([0xB9, 0x8D, 0])), ("aacl", 512, CAF.cookie([0xB9, 0x8D, 0])),
            ("aace", 512, sbr), ("aacf", 512, eld), ("aacg", 512, eld),
            ("aacl", 512, eld), ("aace", 512, ld), ("aace", 480, eld), ("aace", 512, shortELD),
            ("aace", 512, CAF.cookie([0xF8, 0xF0, 0x20, 0])), ("aacl", 512, CAF.cookie([0xBC, 9, 0])),
            ("aace", 512, nil), ("aacl", 512, []), ("aacl", 512, Array(ld.dropLast(4))),
            ("aacl", 512, Array(repeating: 0, count: 4_096) + ld),
            ("aacl", 512, [3, 0x80, 0x80, 0x80, 0x80] + ld), ("aace", 512, CAF.cookie([0xF8, 0xE6, 0x20])),
        ]
        for (codec, frames, cookie) in unsupported {
            let file = try read(codec, frames, cookie)
            XCTAssertEqual(file.headerChanges, [], codec)
            XCTAssertTrue(file.requiresAppleAAC, codec)
        }
        XCTAssertTrue(try read("aace", 512, eld, sbr).requiresAppleAAC)
        XCTAssertTrue(try read("aace", 512, sbr, eld).requiresAppleAAC)
        let ordinary = try read("aac ", 1_024, CAF.cookie([0x11, 0x88]))
        XCTAssertEqual(ordinary.headerChanges, [])
        XCTAssertFalse(ordinary.requiresAppleAAC)
    }

    /// The stream may name a dependency, a URL and a clock before it
    /// describes the decoder. Only an unprefixed cookie that puts the
    /// decoder at the wrong offset needs the prefix afconvert writes.
    func testLowDelayCookiesWithShortLengthsAndOptionalFields() throws {
        let config: [UInt8] = [0xB9, 0x89, 0]
        let options: [UInt8] = [0, 1, 3, 97, 98, 99, 0, 1]
        let optional = CAF.cookie(config, padded: true, flags: 0xE0, options: options)
        /// Read just the profile, as in the converter, without decoding.
        func read(_ cookie: [UInt8], as codec: String = "aacl") throws -> CAFMarkerReader.Contents {
            let description = CAF.description(rate: 48_000, bytesPerPacket: 100, framesPerPacket: 512, codec: codec, flags: 0, bits: 0)
            let bytes = CAF.file(description, CAF.chunk("kuki", cookie), CAF.data(bytes: 100))
            return try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))
        }
        for cookie in [optional, CAF.cookie(config), CAF.cookie(config, flags: 0xE0, options: options)] {
            let file = try read(cookie)
            XCTAssertFalse(file.requiresAppleAAC)
            XCTAssertEqual(file.headerChanges.count, 1)
            let change = try XCTUnwrap(file.headerChanges.first)
            XCTAssertEqual(change.offset, 64)
            XCTAssertEqual(try read(cookie, as: "aac ").headerChanges, [change])
            XCTAssertLessThanOrEqual(change.bytes.count, cookie.count)
            let rewritten = change.bytes + cookie.dropFirst(change.bytes.count)
            XCTAssertEqual(MPEG4SoundTracks.audioSpecificConfig(in: rewritten)?.bytes, config)
            XCTAssertEqual(try read(rewritten).headerChanges, [])
        }
        let prefixed = try read([0, 0, 0, 0] + optional)
        XCTAssertFalse(prefixed.requiresAppleAAC)
        XCTAssertEqual(prefixed.headerChanges, [])
        let ordinary = try read(CAF.cookie([0x11, 0x88], flags: 0xE0, options: options), as: "aac ")
        XCTAssertFalse(ordinary.requiresAppleAAC)
        XCTAssertEqual(ordinary.headerChanges, [])
        XCTAssertTrue(try read(CAF.cookie(config, flags: 0x40, options: [255])).requiresAppleAAC)
        XCTAssertTrue(try read(Array(optional.dropLast(8))).requiresAppleAAC)
    }

    /// Zero in desc leaves the frame counts to pakt. Here both packets
    /// give 512 as two groups of seven bits. LD 480 still needs the Mac.
    func testLowDelayPacketTableCanGiveTheFrameCounts() throws {
        let description = CAF.description(rate: 48_000, bytesPerPacket: 100, framesPerPacket: 0, codec: "aacl", flags: 0, bits: 0)
        let table = CAF.chunk("pakt", joinedBytes(
            CAF.big(Int64(2)), CAF.big(Int64(1_024)), Array(repeating: 0, count: 8), [0x84, 0, 0x84, 0]))
        for (lengthFlag, needsMac) in [(UInt8(0x89), false), (0x8D, true)] {
            let cookie = CAF.chunk("kuki", CAF.cookie([0xB9, lengthFlag, 0], padded: true))
            let bytes = CAF.file(description, cookie, table, CAF.data(bytes: 200))
            let file = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))
            XCTAssertEqual(file.requiresAppleAAC, needsMac)
            XCTAssertEqual(file.frames, 1_024)
            XCTAssertEqual(file.headerChanges, [])
        }
    }

    /// A damaged marker used to bypass the LD refusal. Reading the sound
    /// alone must still find the 480-frame profile that gives noise.
    func testBadMetadataDoesNotHideTheLowDelayProfile() throws {
        let description = CAF.description(rate: 48_000, bytesPerPacket: 100, framesPerPacket: 480, codec: "aacl", flags: 0, bits: 0)
        let cookie = CAF.chunk("kuki", CAF.cookie([0xB9, 0x8D, 0], padded: true))
        for marker in [CAF.marks([], count: 1), CAF.chunk("mark", [], size: 100)] {
            let url = try write(CAF.file(description, cookie, CAF.data(bytes: 100), marker))
            XCTAssertNil(CAFMarkerReader.read(at: url))
            let file = try XCTUnwrap(CAFMarkerReader.read(at: url, includingMetadata: false))
            XCTAssertTrue(file.requiresAppleAAC)
            XCTAssertEqual(file.headerChanges, [])
        }
    }

    /// A mono program config element in place of layout 1 made FFmpeg
    /// return success but all zeros on the very same LD packets. Both
    /// spellings of AAC must catch it. A channel layout is four bits even
    /// for ELD, whose field crosses the boundary between bytes 2 and 3.
    func testLowDelayChannelLayoutsAndExtensions() throws {
        /// Ask the reader about a 48 kHz cookie independently of the decoder.
        func accepts(_ codec: String, _ channels: UInt32, _ config: [UInt8]) throws -> Bool {
            let description = CAF.description(
                rate: 48_000, bytesPerPacket: 100, framesPerPacket: 512, codec: codec, flags: 0, channels: channels, bits: 0)
            let cookie = CAF.chunk("kuki", CAF.cookie(config, padded: true))
            let file = try write(CAF.file(description, cookie, CAF.data(bytes: 100)))
            return try !XCTUnwrap(CAFMarkerReader.read(at: file)).requiresAppleAAC
        }
        let monoPCE: [UInt8] = [0xB9, 0x81, 0x04, 0xC4, 0, 0, 0, 0, 0]
        for codec in ["aacl", "aac "] {
            XCTAssertFalse(try accepts(codec, 1, monoPCE))
            XCTAssertTrue(try accepts(codec, 2, [0xB9, 0x91, 0]))
            XCTAssertTrue(try accepts(codec, 6, [0xB9, 0xB1, 0]))
            XCTAssertFalse(try accepts(codec, 1, [0xB9, 0x91, 0]), "channel count disagrees")
            XCTAssertFalse(try accepts(codec, 1, [0xBA, 0x09, 0]), "rate disagrees")
            XCTAssertFalse(try accepts(codec, 1, [0xB9, 0x8D, 0]), "480-frame LD")
        }
        XCTAssertTrue(try accepts("aace", 6, [0xF8, 0xE6, 0xC0, 0]))
        XCTAssertTrue(try accepts("aace", 8, [0xF8, 0xE6, 0xE0, 0]))
        XCTAssertTrue(try accepts("aace", 7, [0xF8, 0xE7, 0x60, 0]))
        XCTAssertFalse(try accepts("aace", 1, [0xF8, 0xE6, 0, 0]))
        XCTAssertFalse(try accepts("aace", 8, [0xF8, 0xE7, 0, 0]))
        XCTAssertFalse(try accepts("aace", 8, [0xF8, 0xE7, 0xC0, 0]))

        // A 14-bit core coder delay, without and with an extension. The
        // two epConfig bits move with those fields, as in ISO/IEC 14496-3.
        XCTAssertTrue(try accepts("aacl", 1, [0xB9, 0x8A, 0x03, 0xD8]))
        XCTAssertTrue(try accepts("aacl", 1, [0xB9, 0x8A, 0x03, 0xDC, 0]))
        XCTAssertFalse(try accepts("aacl", 1, [0xB9, 0x8A, 0x03, 0xDC, 0x10]))
        XCTAssertFalse(try accepts("aacl", 1, [0xB9, 0x89, 0x80]), "resilience")
        XCTAssertFalse(try accepts("aacl", 1, [0xB9, 0x88, 0x40]), "epConfig")
        XCTAssertFalse(try accepts("aacl", 1, [0xB9, 0x8B, 0]), "short delay")
        XCTAssertTrue(try accepts("aace", 2, [0xF8, 0xE6, 0x40, 0x11, 1, 0]))
        XCTAssertFalse(try accepts("aace", 2, [0xF8, 0xE6, 0x40, 0x11]), "short extension")
        XCTAssertFalse(try accepts("aace", 2, [0xF8, 0xE6, 0x40, 0x1F, 255]), "short extended length")
        XCTAssertFalse(try accepts("aace", 2, [0xF8, 0xE6, 0x40, 4]), "epConfig")
    }

    // MARK: - The Form of the Samples

    /// The `desc` chunk names the form of linear PCM's samples, whichever
    /// byte comes first, those that no decoder reads too; none is named for
    /// coded audio, and none from a depth that its frame can't hold or that
    /// no file has.
    func testTheDescriptionNamesTheFormOfTheSamples() throws {
        func form(_ bits: UInt32, bytes: UInt32, flags: UInt32, channels: UInt32 = 1, codec: String = "lpcm") throws -> AudioSampleForm? {
            let description = CAF.description(bytesPerPacket: bytes, codec: codec, flags: flags, channels: channels, bits: bits)
            return try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(description, CAF.data(bytes: twoSeconds))))).sampleForm
        }
        XCTAssertEqual(try form(16, bytes: 2, flags: 2), AudioSampleForm(bits: 16, isFloat: false))
        XCTAssertEqual(try form(64, bytes: 16, flags: 0, channels: 2), AudioSampleForm(bits: 64, isFloat: false))
        XCTAssertEqual(try form(8, bytes: 1, flags: 1), AudioSampleForm(bits: 8, isFloat: true))
        XCTAssertEqual(try form(128, bytes: 16, flags: 3), AudioSampleForm(bits: 128, isFloat: true))
        XCTAssertNil(try form(16, bytes: 2, flags: 0, codec: "alac"), "coded audio")
        XCTAssertNil(try form(128, bytes: 16, flags: 1, channels: 2), "two channels of 128 bits need 32 bytes")
        XCTAssertNil(try form(0, bytes: 2, flags: 1))
        XCTAssertNil(try form(.max, bytes: .max, flags: 1, channels: .max))
    }

    /// Whole numbers that don't fill the bytes each takes up are read as if
    /// they did from a copy that states the depth of all those bytes: the
    /// reader says which it is, and where it goes, whichever byte comes first
    /// (FU58). Nothing changes where they fill them, for floating-point
    /// numbers and coded audio, nor for a packet that isn't made of samples of
    /// a size that a file can have.
    func testNumbersThatDontFillTheirBytesNeedAnotherDepth() throws {
        func changes(
            _ bits: UInt32, bytes: UInt32, flags: UInt32 = 0, channels: UInt32 = 1, frames: UInt32 = 1, codec: String = "lpcm"
        ) throws -> [AudioHeaderChange] {
            let description = CAF.description(
                bytesPerPacket: bytes, framesPerPacket: frames, codec: codec, flags: flags, channels: channels, bits: bits)
            return try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(description, CAF.data(bytes: twoSeconds))))).headerChanges
        }
        /// The change to a depth of `bits` bits: after the file's header (8 bytes), the chunk's own (12), and all that
        /// comes first in it (28).
        func depth(_ bits: UInt32) -> [AudioHeaderChange] { [AudioHeaderChange(offset: 48, bytes: CAF.big(bits))] }
        XCTAssertEqual(try changes(24, bytes: 4), depth(32))
        XCTAssertEqual(try changes(24, bytes: 8, flags: 2, channels: 2), depth(32))
        XCTAssertEqual(try changes(16, bytes: 3), depth(24))
        XCTAssertEqual(try changes(8, bytes: 2), depth(16))
        XCTAssertEqual(try changes(1, bytes: 16), depth(128))

        XCTAssertEqual(try changes(20, bytes: 3), [], "20 bits fill 3 bytes")
        XCTAssertEqual(try changes(32, bytes: 8, channels: 2), [])
        XCTAssertEqual(try changes(32, bytes: 8, flags: 1), [], "floating-point numbers")
        XCTAssertEqual(try changes(16, bytes: 34, frames: 64, codec: "ima4"), [], "coded audio")
        XCTAssertEqual(try changes(16, bytes: 34, frames: 64), [], "a packet of many frames")
        XCTAssertEqual(try changes(16, bytes: 9, channels: 2), [], "bytes left over")
        XCTAssertEqual(try changes(16, bytes: 17), [], "more bytes than a sample has")
        XCTAssertEqual(try changes(16, bytes: .max), [])
        XCTAssertEqual(try changes(16, bytes: 4, channels: 0), [])
    }

    // MARK: - Reading Markers

    /// A field ending halfway through a UTF-8 scalar at the byte limit must
    /// keep its whole characters and leave later fields and markers readable.
    func testLongCAFFieldsDoNotHideTheRemainingTags() throws {
        let prefix = String(repeating: "a", count: OwnAudioTagReader.maximumFieldBytes - 1)
        var info = CAF.big(UInt32(3)) + Array("title\0\(prefix)é\0comments\0".utf8)
        info += [0xFF, 0] + Array("narrator\0Ö. Pál\0".utf8)
        let bytes = CAF.file(CAF.description(), CAF.chunk("info", info), CAF.marks([5]), CAF.data(bytes: twoSeconds))
        let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))
        XCTAssertEqual(read.tags.title, prefix)
        XCTAssertEqual(read.tags.details.narrator, "Ö. Pál")
        XCTAssertEqual(read.markers.map(\.frame), [5])
    }

    /// CAF allows a writer to reserve extra space after the declared
    /// entries. The cap applies to the read, even for a large reservation.
    func testInformationWithRoomToGrowKeepsItsFirstEntries() throws {
        var info = CAF.big(UInt32(1)) + Array("title\0Départ\0".utf8)
        info += [UInt8](repeating: 0, count: OwnAudioTagReader.maximumTagBytes)
        let file = CAF.file(CAF.description(), CAF.chunk("info", info), CAF.data(bytes: twoSeconds))
        let read = try XCTUnwrap(CAFMarkerReader.read(at: write(file)))
        XCTAssertEqual(read.tags.title, "Départ")
    }

    /// The last pair has no terminator, and the count claims far more pairs than fit. Complete fields
    /// keep their names even after an empty one, and neither fault costs the audio or its markers.
    func testBrokenInformationKeepsWholePairsAndMarkers() throws {
        let fields = Array("artist\0\0TiTle\0A lecture\0narrator\0P. Hall\0series\0Unfinished".utf8)
        let info = CAF.chunk("info", CAF.big(UInt32.max) + fields)
        let bytes = CAF.file(CAF.description(), info, CAF.marks([1]), CAF.data(bytes: twoSeconds))
        let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))
        XCTAssertEqual(read.tags, OwnAudioTags(title: "A lecture", details: NamedDetails(narrators: ["P. Hall"])))
        XCTAssertEqual(read.markers.map(\.frame), [1])
        XCTAssertEqual(read.duration, 2)
    }

    /// The markers come back in their order with their names, at their
    /// frames, and the file's rate and length: the strings chunk may follow
    /// the markers or come first, the audio sitting between.
    func testMarkersAreReadWithTheirNames() throws {
        let strings = CAF.strings([(1, "Opening"), (2, "Middle, part 2"), (3, "Zażółć — é")])
        let marks = CAF.marks([0, 4_000, 10_000])
        for (order, bytes) in [
            "strings first": CAF.file(CAF.description(), strings, marks, CAF.data(bytes: twoSeconds)),
            "marks first": CAF.file(CAF.description(), marks, CAF.data(bytes: twoSeconds), strings),
        ] {
            let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)), order)

            XCTAssertEqual(read.sampleRate, 8_000, order)
            XCTAssertEqual(read.frames, 16_000, order)
            XCTAssertEqual(read.duration, 2, order)
            XCTAssertEqual(read.markers, [
                AudioMarkerList.Marker(name: "Opening", frame: 0),
                AudioMarkerList.Marker(name: "Middle, part 2", frame: 4_000),
                AudioMarkerList.Marker(name: "Zażółć — é", frame: 10_000),
            ], order)
        }
    }

    /// A marker's string is the one with its ID, wherever it sits in the
    /// table: the first of a repeated ID wins, a marker with no string, or
    /// one whose offset is outside the chunk, has an empty name, and a string
    /// with no end takes the chunk's end.
    func testStringsAreFoundByTheirIDs() throws {
        // Hand-made, so the table can lie: IDs 3, 2, 2 (repeated), and 9 with
        // an offset past the end; marker 1 has none, and marker 2's string
        // is the first of the two.
        let table: [UInt8] = joinedBytes(
            CAF.big(UInt32(4)),
            CAF.big(UInt32(3)), CAF.big(Int64(0)),
            CAF.big(UInt32(2)), CAF.big(Int64(4)),
            CAF.big(UInt32(2)), CAF.big(Int64(0)),
            CAF.big(UInt32(9)), CAF.big(Int64(500))
        )
        let text = Array("End".utf8) + [0] + Array("Second".utf8) // the last has no zero byte
        let bytes = CAF.file(
            CAF.description(), CAF.chunk("strg", table + text), CAF.marks([0, 100, 200, 300]), CAF.data(bytes: 400)
        )

        let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))

        XCTAssertEqual(read.markers.map(\.name), ["", "Second", "End", ""])
    }

    /// Only the strings of the markers' own IDs are read from the table
    /// (`CAFMarkerReader.names(inStringsChunk:for:)`), so the rest cost
    /// nothing, and none are read for no markers.
    func testOnlyTheMarkersOwnStringsAreRead() {
        // The chunk's body, after its 12-byte header.
        let chunk = Array(CAF.strings([(1, "Opening"), (2, "Middle"), (3, "End")]).dropFirst(12))

        XCTAssertEqual(CAFMarkerReader.names(inStringsChunk: chunk, for: [2]), [2: "Middle"])
        XCTAssertEqual(CAFMarkerReader.names(inStringsChunk: chunk, for: [3, 1, 9]), [1: "Opening", 3: "End"])
        XCTAssertEqual(CAFMarkerReader.names(inStringsChunk: chunk, for: []), [:])
    }

    /// A name is cut to `CAFMarkerReader.maxNameLength` bytes, at the end
    /// of a character, so a table that points many IDs at one long string
    /// without an end costs no more than its markers' names: here 2,000
    /// IDs at 64 KB of letters, which read whole for each would be 128 MB.
    func testANameIsCutToItsLimitAtTheEndOfACharacter() throws {
        // "€" is 3 bytes, so the cut at 1,024 falls inside the 342nd.
        let euros = CAF.file(CAF.description(), CAF.strings([(1, String(repeating: "€", count: 1_000))]), CAF.marks([0]), CAF.data(bytes: 400))
        var table = CAF.big(UInt32(2_000))
        for id in 1...2_000 { table += CAF.big(UInt32(id)) + CAF.big(Int64(0)) }
        let letters = [UInt8](repeating: UInt8(ascii: "a"), count: 65_536)
        let pointed = CAF.file(CAF.description(), CAF.chunk("strg", table + letters), CAF.marks([0, 100]), CAF.data(bytes: 400))

        let cut = try XCTUnwrap(CAFMarkerReader.read(at: write(euros)))
        let bounded = try XCTUnwrap(CAFMarkerReader.read(at: write(pointed)))

        XCTAssertEqual(cut.markers.map(\.name), [String(repeating: "€", count: 341)])
        // The lengths first, so a failure names them rather than printing 64 KB names.
        XCTAssertEqual(bounded.markers.map(\.name.utf8.count), [CAFMarkerReader.maxNameLength, CAFMarkerReader.maxNameLength])
        XCTAssertTrue(bounded.markers.allSatisfy { marker in marker.name.utf8.allSatisfy { $0 == UInt8(ascii: "a") } }, "each name is letters only")
    }

    /// A file with no strings chunk, or one too large to read, has markers
    /// that are unnamed, and a file with no mark chunk has none, its rate and
    /// length read all the same.
    func testMissingStringsAndMarkersLeaveThemEmpty() throws {
        let unnamed = try XCTUnwrap(CAFMarkerReader.read(at: write(
            CAF.file(CAF.description(), CAF.marks([0, 2_000]), CAF.data(bytes: 8_000))
        )))
        XCTAssertEqual(unnamed.markers.map(\.name), ["", ""])
        XCTAssertEqual(unnamed.markers.map(\.frame), [0, 2_000])

        let none = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(CAF.description(), CAF.data(bytes: 8_000)))))
        XCTAssertEqual(none.markers, [])
        XCTAssertEqual(none.sampleRate, 8_000)
        XCTAssertEqual(none.frames, 4_000)

        let empty = try XCTUnwrap(CAFMarkerReader.read(at: write(
            CAF.file(CAF.description(), CAF.marks([]), CAF.data(bytes: 8_000))
        )))
        XCTAssertEqual(empty.markers, [])
    }

    /// A place that isn't a finite number of frames from the start is left
    /// out, and the others kept.
    func testMarkersAtNoPlaceAreLeftOut() throws {
        let bytes = CAF.file(
            CAF.description(), CAF.marks([.nan, 100, -5, .infinity, 200]), CAF.data(bytes: 1_000)
        )

        let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)))

        XCTAssertEqual(read.markers.map(\.frame), [100, 200])
    }

    // MARK: - The Length

    /// Audio of a size that varies has its length in the packet table, and
    /// audio of a fixed size in its data chunk, which may say it runs to
    /// the file's end.
    func testTheLengthComesFromThePacketTableOrTheDataChunk() throws {
        // 1024 frames to a packet, a size that varies: the table's count of valid frames.
        let packetised = CAF.file(
            CAF.description(rate: 44_100, bytesPerPacket: 0, framesPerPacket: 1_024),
            CAF.packets(validFrames: 44_100), CAF.data(bytes: 500)
        )
        let table = try XCTUnwrap(CAFMarkerReader.read(at: write(packetised)))
        XCTAssertEqual(table.frames, 44_100)
        XCTAssertEqual(table.duration, 1, accuracy: 1e-9)

        // The same file with no table: the length can't be known.
        let noTable = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(
            CAF.description(rate: 44_100, bytesPerPacket: 0, framesPerPacket: 1_024), CAF.data(bytes: 500)
        ))))
        XCTAssertNil(noTable.frames)
        XCTAssertEqual(noTable.duration, 0)

        // A last data chunk of size -1 runs to the file's end: 4 bytes of edit count, then 1,000 of audio.
        let toTheEnd = try XCTUnwrap(CAFMarkerReader.read(at: write(
            CAF.file(CAF.description(), CAF.marks([0]), CAF.data(bytes: 1_000, size: -1))
        )))
        XCTAssertEqual(toTheEnd.frames, 500)
        XCTAssertEqual(toTheEnd.markers.count, 1)
    }

    // MARK: - The Packet Count

    /// A packet table that states no packets of audio of one packet size, as
    /// afconvert writes IMA4 and iLBC, leaves out the count its data chunk's
    /// whole packets give, which a reader that trusts the table needs (FMT55):
    /// the reader says where the count's 8 bytes go and what they are.
    /// A table that states a count, audio whose packets vary in size, a file
    /// with no table, and less audio than one packet leave nothing out.
    func testAPacketCountTheTableLeavesOutIsTheDataChunks() throws {
        // IMA4's shape: 34 bytes and 64 frames to a packet; 10 whole packets, then half of one.
        let oneSize = CAF.description(rate: 22_050, bytesPerPacket: 34, framesPerPacket: 64)
        let unstated = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(
            oneSize, CAF.packets(validFrames: 640), CAF.data(bytes: 357)
        ))))
        // The header (8 bytes) and the desc chunk (12 and 32) come first, then the pakt chunk's own header (12).
        XCTAssertEqual(unstated.headerChanges, [AudioHeaderChange(offset: 64, bytes: CAF.big(Int64(10)))])
        XCTAssertEqual(unstated.frames, 640, "the table's valid frames are still the length")

        let cases: [String: [UInt8]] = [
            "a stated count": CAF.file(oneSize, CAF.packets(validFrames: 640, count: 10), CAF.data(bytes: 357)),
            "packets that vary": CAF.file(
                CAF.description(rate: 44_100, bytesPerPacket: 0, framesPerPacket: 1_024),
                CAF.packets(validFrames: 44_100), CAF.data(bytes: 500)
            ),
            "no table": CAF.file(oneSize, CAF.data(bytes: 357)),
            "less than a packet": CAF.file(oneSize, CAF.packets(validFrames: 0), CAF.data(bytes: 33)),
        ]
        for (name, bytes) in cases {
            let read = try XCTUnwrap(CAFMarkerReader.read(at: write(bytes)), name)
            XCTAssertEqual(read.headerChanges, [], name)
        }
        // A file can need both: whole numbers of 16 bits in 4 bytes, and a table that states none of its 5 packets.
        let both = CAF.file(CAF.description(bytesPerPacket: 4), CAF.packets(validFrames: 5), CAF.data(bytes: 20))
        XCTAssertEqual(try XCTUnwrap(CAFMarkerReader.read(at: write(both))).headerChanges, [
            AudioHeaderChange(offset: 48, bytes: CAF.big(UInt32(32))), AudioHeaderChange(offset: 64, bytes: CAF.big(Int64(5))),
        ])
    }

    // MARK: - Damage

    /// A mark chunk that says more markers than its bytes hold, even more
    /// than any file's could, or is shorter than its header, damages the
    /// file: it reads as nothing, and no marker is made of what is there.
    func testADamagedMarkChunkReadsAsNothing() throws {
        let strings = CAF.strings([(1, "Opening")])
        let cases: [String: [UInt8]] = [
            "more markers than bytes": CAF.file(CAF.description(), strings, CAF.marks([0, 100], count: 3), CAF.data(bytes: 400)),
            "a count past any size": CAF.file(CAF.description(), strings, CAF.marks([0], count: .max), CAF.data(bytes: 400)),
            "shorter than its header": CAF.file(CAF.description(), CAF.chunk("mark", [0, 0, 0]), CAF.data(bytes: 400)),
        ]
        for (name, bytes) in cases {
            XCTAssertNil(CAFMarkerReader.read(at: try write(bytes)), name)
            XCTAssertEqual(AudioMarkerList.chapters(at: try write(bytes)), [], name)
        }
    }

    /// The most markers read from one file (`AudioMarkerList.maximumMarkers`)
    /// are read whole; of a chunk of more, the first that many are, as Core
    /// Audio's path keeps a WAVE or AIFF file's first, and a chunk padded
    /// past that size keeps its markers.
    func testTheMostMarkersAreRead() throws {
        let frames = (0..<AudioMarkerList.maximumMarkers).map { Double($0) }

        let most = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(CAF.description(), CAF.marks(frames), CAF.data(bytes: 400)))))
        let more = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(CAF.description(), CAF.marks(frames + [20_000]), CAF.data(bytes: 400)))))
        // Two markers (the body of their chunk, after its 12-byte header),
        // then zero bytes that take the chunk past the bytes read of it.
        let twoMarkers = Array(CAF.marks([100, 200]).dropFirst(12))
        let padded = CAF.chunk("mark", twoMarkers + [UInt8](repeating: 0, count: CAFMarkerReader.maxMarkChunkLength))
        let roomy = try XCTUnwrap(CAFMarkerReader.read(at: write(CAF.file(CAF.description(), padded, CAF.data(bytes: 400)))))

        XCTAssertEqual(most.markers.map(\.frame), frames)
        XCTAssertEqual(more.markers.count, AudioMarkerList.maximumMarkers, "the first 10,000 of 10,001")
        XCTAssertEqual(more.markers.last?.frame, frames.last)
        XCTAssertEqual(roomy.markers.map(\.frame), [100, 200])
    }

    /// A chunk that runs past the file's end, a negative size on any chunk
    /// but a last data chunk's -1, a file that isn't a version 1 CAF, and a
    /// description without a rate all read as nothing.
    func testAFileThatCannotBeWalkedReadsAsNothing() throws {
        let cases: [String: [UInt8]] = [
            "a chunk past the end": CAF.file(CAF.description(), CAF.marks([0], count: 1), CAF.data(bytes: 100, size: 5_000)),
            "a mark chunk past the end": CAF.file(CAF.description(), CAF.chunk("mark", CAF.big(UInt32(0)), size: 9_000)),
            "a negative size on a mark chunk": CAF.file(CAF.description(), CAF.chunk("mark", [0, 0, 0, 0, 0, 0, 0, 0], size: -1)),
            "any other negative size": CAF.file(CAF.description(), CAF.chunk("free", [0, 0], size: -7)),
            "a size too large for a number": CAF.file(CAF.description(), CAF.chunk("free", [0], size: .max)),
            "another version": CAF.header(version: 2) + CAF.description() + CAF.data(bytes: 100),
            "no description": CAF.file(CAF.marks([0]), CAF.data(bytes: 100)),
            "a zero rate": CAF.file(CAF.description(rate: 0), CAF.data(bytes: 100)),
            "a rate that is no number": CAF.file(CAF.description(rate: .nan), CAF.data(bytes: 100)),
            "a short description": CAF.file(CAF.chunk("desc", [0, 0, 0, 0])),
            "not a CAF": Array("RIFF....WAVEfmt ".utf8),
            "only a header": CAF.header(),
            "nothing": [],
        ]
        for (name, bytes) in cases {
            XCTAssertNil(CAFMarkerReader.read(at: try write(bytes)), name)
        }
        XCTAssertNil(CAFMarkerReader.read(at: try makeSandboxDirectory("caf-markers").appendingPathComponent("absent.caf")))
    }

    /// A file cut off anywhere, in its header, its table, its names, or its
    /// markers, reads as something or as nothing and never traps: the walk
    /// is bounded by the file's own length.
    func testAFileCutOffAnywhereNeverTraps() throws {
        let whole = CAF.file(
            CAF.description(), CAF.strings([(1, "Opening"), (2, "End")]), CAF.marks([0, 4_000]), CAF.packets(validFrames: 100), CAF.data(bytes: 40)
        )
        let url = try write(whole)
        for length in 0...whole.count {
            try Data(whole.prefix(length)).write(to: url)
            // Only that it returns: a cut at a chunk's end is a shorter file.
            let read = CAFMarkerReader.read(at: url)
            if length == whole.count { XCTAssertEqual(read?.markers.map(\.name), ["Opening", "End"]) }
        }
    }

    // MARK: - Chapters

    /// A CAF's markers are its chapters: each lasting until the next, the
    /// last to the end of the audio, as a WAVE or AIFF file's are. The sound
    /// before the first marker, when it isn't at the start, is a chapter
    /// titled as the book is.
    func testTheMarkersAreTheBooksChapters() async throws {
        let bytes = CAF.file(
            CAF.description(), CAF.strings([(1, "Crossing"), (2, "Return")]), CAF.marks([4_000, 12_000]), CAF.data(bytes: twoSeconds)
        )

        let listed = try await FileChapterReaders.bookChapters(ofCAF: write(bytes)) { "The Book" }
        let chapters = try XCTUnwrap(listed)

        XCTAssertEqual(chapters.map(\.title), ["The Book", "Crossing", "Return"])
        XCTAssertEqual(chapters.map(\.startTime), [0, 0.5, 1.5])
        XCTAssertEqual(chapters.map(\.duration), [0.5, 1, 0.5])
    }

    /// A file whose markers make one chapter, or none, or are damaged, has
    /// no chapters, so the book keeps its title; the title is asked only
    /// when there are markers; a file of another extension is not asked.
    func testOneChapterOrNoneAndOtherFiles() async throws {
        let one = CAF.file(CAF.description(), CAF.strings([(1, "Only")]), CAF.marks([0]), CAF.data(bytes: twoSeconds))
        let oneChapters = try await FileChapterReaders.bookChapters(ofCAF: write(one)) { "The Book" }
        XCTAssertEqual(oneChapters?.count, 0)

        let none = CAF.file(CAF.description(), CAF.data(bytes: twoSeconds))
        let damaged = CAF.file(CAF.description(), CAF.marks([0, 100], count: 9), CAF.data(bytes: twoSeconds))
        for (name, bytes) in ["none": none, "damaged": damaged] {
            let chapters = try await FileChapterReaders.bookChapters(ofCAF: write(bytes)) {
                XCTFail("\(name): there are no markers, so no title is asked")
                return ""
            }
            XCTAssertEqual(chapters?.count, 0, name)
        }

        let wave = try write(CAF.file(CAF.description(), CAF.marks([0, 100]), CAF.data(bytes: 400)), named: "book.wav")
        let other = await FileChapterReaders.bookChapters(ofCAF: wave) { "" }
        XCTAssertNil(other)
    }

    /// A file of a length that can't be known makes no chapters: the last
    /// one's end would be a guess.
    func testAnUnknownLengthMakesNoChapters() async throws {
        let bytes = CAF.file(
            CAF.description(bytesPerPacket: 0, framesPerPacket: 1_024), CAF.marks([0, 100]), CAF.data(bytes: 400)
        )

        let chapters = try await FileChapterReaders.bookChapters(ofCAF: write(bytes)) { "The Book" }

        XCTAssertEqual(chapters?.count, 0)
    }
}
