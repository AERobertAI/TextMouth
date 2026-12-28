import Foundation

/// Samples the tests of FMT55 build, which the repository's own lack: an
/// AIFF-C file and a CAF file with markers, a CAF file whose sound is in a
/// codec TextMouth's FFmpeg does not decode, CAF files of many channels,
/// linear PCM of any form in each container, a CAF file with the chunks of an
/// HE-AAC file, and damaged copies of a sample.
/// Each is built by hand from its format's specification, with no Core Audio
/// call, so the iPhone's unit bundle shares the file.
enum AppleConvertedSamples {
    /// `value`'s bytes, most significant first, as AIFF and CAF store numbers.
    static func big<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
        (0..<(Value.bitWidth / 8)).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    /// `value`'s bytes, least significant first, as WAVE and Wave64 store numbers.
    static func little<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] { big(value.byteSwapped) }

    // MARK: - CAF

    /// The low-delay AAC files made with afconvert from 437 ms sweeps.
    /// The last column is the RMS difference between Apple's float decode
    /// and the original sweep, rounded to the nearest thousandth.
    static let lowDelaySweeps: [(sample: String, rate: Double, channels: Int, appleRMS: Double)] = [
        ("format-samples/caf/sweep-aac-ld.caf", 48_000, 1, 0.053),
        // Priming takes a whole 512-frame packet and 17 frames of the next.
        ("format-samples/caf/sweep-aac-ld-24.caf", 24_000, 1, 0.167),
        ("format-samples/caf/sweep-aac-eld.caf", 48_000, 2, 0.048),
        ("format-samples/caf/sweep-aac-eld-480.caf", 32_000, 2, 0.088),
    ]

    /// A CAF chunk: its four-letter type, its size, then `body`.
    private static func cafChunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        Array(type.utf8) + big(Int64(body.count)) + body
    }

    /// The sample rate of the CAF files built here, in hertz: the samples' own.
    static let cafSampleRate: Double = 22_050

    /// A CAF file's header and its `desc` chunk, of sound at `rate`
    /// (`cafSampleRate` unless given) in the codec `format`, with packets of
    /// `bytesPerPacket` bytes (0: each its own size) and `framesPerPacket`
    /// frames, `bits` bits a sample, and `channels` channels (one unless
    /// given). Linear PCM is of whole numbers unless `isFloat`, their most
    /// significant byte first unless `isLittleEndian`.
    private static func cafStart(
        format: String, bytesPerPacket: UInt32, framesPerPacket: UInt32, bits: UInt32, rate: Double = cafSampleRate,
        channels: UInt32 = 1, isFloat: Bool = false, isLittleEndian: Bool = false
    ) -> [UInt8] {
        // "caff", version 1, no flags; then the rate, the codec, its flags (1: floating-point, 2: little-endian),
        // the packet's bytes and frames, the channels, and the bits.
        let flags: UInt32 = (isFloat ? 1 : 0) | (isLittleEndian ? 2 : 0)
        let description = joinedBytes(
            big(rate.bitPattern), Array(format.utf8), big(flags),
            big(bytesPerPacket), big(framesPerPacket), big(channels), big(bits)
        )
        return joinedBytes(Array("caff".utf8), big(UInt16(1)), big(UInt16(0)), cafChunk("desc", description))
    }

    /// A CAF file's `data` chunk: no edits, then `bytes`.
    private static func cafData(_ bytes: [UInt8]) -> [UInt8] {
        cafChunk("data", big(UInt32(0)) + bytes)
    }

    /// The markers `markedCAF(in:)` writes: a name, and a place in sample
    /// frames at `cafSampleRate` (the second at a second and a half).
    static let cafMarkers: [(name: String, frame: Double)] = [("Arrival", 0), ("Départ", 33_075)]

    /// "Harbour Talk.caf" in `folder`: three seconds of 16-bit mono PCM at
    /// `cafSampleRate` (a square wave of 441 Hz, so it is sound and not silence), with
    /// a `mark` chunk of `cafMarkers` and the `strg` chunk that names them
    /// before the audio: what an audio editor writes.
    static func markedCAF(in folder: URL, tags: [(String, String)] = []) throws -> URL {
        var marks = big(UInt32(0)) + big(UInt32(cafMarkers.count))
        var table = big(UInt32(cafMarkers.count))
        var names: [UInt8] = []
        for (index, marker) in cafMarkers.enumerated() {
            // A generic marker: its type, its frame, its ID, no SMPTE time (8 bytes), and its channel.
            marks += big(UInt32(0)) + big(marker.frame.bitPattern) + big(UInt32(index + 1))
            marks += [UInt8](repeating: 0, count: 8) + big(UInt32(0))
            // The string of the same ID, by its offset among the strings, ended by a zero byte.
            table += big(UInt32(index + 1)) + big(Int64(names.count))
            names += Array(marker.name.utf8) + [0]
        }
        // 25 frames up, 25 down: 441 Hz, at an eighth of full scale, for three seconds.
        var samples: [UInt8] = []
        samples.reserveCapacity(132_300)
        for frame in 0..<66_150 {
            samples += big(Int16(frame / 25 % 2 == 0 ? 4_096 : -4_096))
        }
        // The optional information chunk holds a count and pairs of zero-terminated UTF-8 strings.
        let info = tags.isEmpty ? [] : cafChunk("info", big(UInt32(clamping: tags.count)) + tags.flatMap {
            Array("\($0.0)\0\($0.1)\0".utf8)
        })
        let bytes = cafStart(format: "lpcm", bytesPerPacket: 2, framesPerPacket: 1, bits: 16) + info
            + cafChunk("mark", marks) + cafChunk("strg", table + names) + cafData(samples)
        return try write(bytes, named: "Harbour Talk.caf", in: folder)
    }

    /// What a CAF file of many channels says of its loudspeakers: a layout
    /// tag of Core Audio's, and a label for each channel where the tag (0)
    /// says that they follow.
    struct CAFLayout {
        let tag: UInt32
        var labels: [UInt32] = []

        /// The channels are numbered only (`kAudioChannelLayoutTag_DiscreteInOrder`).
        static func discrete(_ channels: Int) -> CAFLayout { CAFLayout(tag: 147 << 16 | UInt32(channels)) }
        /// Each channel is marked, as unknown (`kAudioChannelLabel_Unknown`).
        static func unknown(_ channels: Int) -> CAFLayout {
            CAFLayout(tag: 0, labels: [UInt32](repeating: .max, count: channels))
        }
    }

    /// How loud the tone of each channel of `tones` is, of 1.
    static let channelToneLevel = 0.1

    /// The tone that channel number `channel` of `tones` holds, in hertz: a
    /// whole number of turns a second, each its own.
    static func channelTone(_ channel: Int) -> Double { Double(300 + 110 * channel) }

    /// A second at `cafSampleRate` of `channels` channels, each with a tone of
    /// its own (`channelTone(_:)`), in whole numbers of `bits` bits, 32 at
    /// most: the top ones of `bytes` bytes, whose most significant comes first
    /// unless `isLittleEndian`.
    static func tones(channels: Int, bits: Int = 16, bytes: Int = 2, isLittleEndian: Bool = false) -> [UInt8] {
        let level = channelToneLevel * Double((Int64(1) << (bits - 1)) - 1)
        var samples: [UInt8] = []
        for frame in 0..<Int(cafSampleRate) {
            for channel in 0..<channels {
                let turns = channelTone(channel) * Double(frame) / cafSampleRate
                let value = Int64((level * sin(2 * .pi * turns)).rounded()) << (bytes * 8 - bits)
                let number = big(value).suffix(bytes)
                samples += isLittleEndian ? Array(number.reversed()) : Array(number)
            }
        }
        return samples
    }

    /// "`name`.caf" in `folder`: `tones` of 16 bits in `channels` channels,
    /// that names their loudspeakers as `layout` says, or not at all.
    static func manyChannelCAF(_ name: String, channels: Int, layout: CAFLayout? = nil, in folder: URL) throws -> URL {
        // The tag, no bitmap, the count of descriptions; each a label, flags, and three coordinates.
        let chunk = layout.map { layout in
            cafChunk("chan", big(layout.tag) + big(UInt32(0)) + big(UInt32(layout.labels.count))
                + layout.labels.flatMap { big($0) + [UInt8](repeating: 0, count: 16) })
        }
        let start = cafStart(
            format: "lpcm", bytesPerPacket: UInt32(2 * channels), framesPerPacket: 1, bits: 16, channels: UInt32(channels))
        return try write(start + (chunk ?? []) + cafData(tones(channels: channels)), named: "\(name).caf", in: folder)
    }

    /// "Clip.caf" in `folder`: a CAF file that says its sound is Apple's
    /// positional audio codec ("apac"), which Apple's converter decodes and
    /// TextMouth's FFmpeg does not; its packets are zeros, which nothing
    /// decodes here.
    static func undecodedCAF(in folder: URL) throws -> URL {
        let bytes = cafStart(format: "apac", bytesPerPacket: 1_024, framesPerPacket: 1_024, bits: 0)
            + cafData([UInt8](repeating: 0, count: 4_096))
        return try write(bytes, named: "Clip.caf", in: folder)
    }

    /// The packets and frames of the HE-AAC file `heAACShapedCAF(in:)`
    /// copies the chunks of: three seconds of mono at 22,050 Hz, which
    /// afconvert (`-f caff -d aach`, macOS 27.2) wrote on December 12, 2026
    /// as 35 packets of 1,024 frames at the 11,025 Hz its `desc` chunk
    /// states, the AAC core's rate: 33,075 valid frames, after 2,112 of
    /// priming and before 653 of remainder (afinfo: "33075 valid frames +
    /// 2112 priming + 653 remainder = 35840", "estimated duration: 3.000000
    /// sec").
    static let heAAC = (packets: 35, validFrames: 33_075, priming: 2_112, remainder: 653, rate: 11_025.0)

    /// "Talk.caf" in `folder`: a CAF file with the chunks of an HE-AAC file
    /// afconvert wrote (`heAAC`): a `desc` chunk of AAC at the core's rate,
    /// packets of 1,024 frames each of its own size, and, unless
    /// `withPacketTable` is false, the `pakt` chunk that counts its valid
    /// frames (its header, then each packet's size, 100 bytes); then the
    /// packets, zeros, which no decoder reads here. Without the packet table
    /// nothing in the file says how long it lasts.
    static func heAACShapedCAF(in folder: URL, withPacketTable: Bool = true) throws -> URL {
        let packetBytes = 100
        var bytes = cafStart(format: "aac ", bytesPerPacket: 0, framesPerPacket: 1_024, bits: 0, rate: heAAC.rate)
        if withPacketTable {
            // The packets, the valid frames (64-bit), the priming and remainder frames (32-bit), then each
            // packet's size as a variable-length number (one byte below 128).
            let header = big(Int64(heAAC.packets)) + big(Int64(heAAC.validFrames))
                + big(Int32(heAAC.priming)) + big(Int32(heAAC.remainder))
            bytes += cafChunk("pakt", header + [UInt8](repeating: UInt8(packetBytes), count: heAAC.packets))
        }
        bytes += cafData([UInt8](repeating: 0, count: heAAC.packets * packetBytes))
        return try write(bytes, named: "Talk.caf", in: folder)
    }

    // MARK: - Linear PCM in Each Container

    /// The files of linear PCM built here, one for each container that the
    /// Mac hands to afconvert and the iPhone to FFmpeg.
    enum PCMFile: CaseIterable {
        case caf, littleEndianCAF, wave64, aifc
        /// A WAVE file's bytes under a Wave64 file's name: TextMouth plays
        /// one that is named as what it is, and converts nothing.
        case wave

        /// The file's name.
        var name: String {
            switch self {
            case .caf, .littleEndianCAF: return "Canal Survey.caf"
            case .wave64, .wave: return "Canal Survey.w64"
            case .aifc: return "Canal Survey.aifc"
            }
        }
    }

    /// The file `kind.name` in `folder`: a second at `cafSampleRate` in
    /// `channels` channels, each sample a number of `bits` bits in `bytes`
    /// bytes (the fewest that hold it unless given), whole or, but in AIFF-C,
    /// floating-point if `isFloat`. Whole numbers of 32 bits or fewer hold
    /// `tones`, and all others silence: the file says what it holds, whether
    /// or not a decoder reads it.
    static func pcmFile(
        _ kind: PCMFile, bits: Int, isFloat: Bool = false, bytes: Int? = nil, channels: Int = 1, in folder: URL
    ) throws -> URL {
        let bytes = bytes ?? (bits + 7) / 8
        let isLittleEndian = kind != .caf && kind != .aifc
        let samples = isFloat || bits > 32
            ? [UInt8](repeating: 0, count: Int(cafSampleRate) * bytes * channels)
            : tones(channels: channels, bits: bits, bytes: bytes, isLittleEndian: isLittleEndian)
        let file: [UInt8]
        switch kind {
        case .caf, .littleEndianCAF:
            let start = cafStart(
                format: "lpcm", bytesPerPacket: UInt32(bytes * channels), framesPerPacket: 1, bits: UInt32(bits),
                channels: UInt32(channels), isFloat: isFloat, isLittleEndian: isLittleEndian)
            file = start + cafData(samples)
        case .wave64, .wave:
            // The short header where it can say all, and the extensible one, too, in the WAVE file.
            let format = waveFormat(
                tag: isFloat ? 3 : 1, bits: bits, bytes: bytes, channels: channels, isExtensible: kind == .wave || bits != bytes * 8)
            file = waveFile([("fmt ", format), ("data", samples)], isWave64: kind == .wave64)
        case .aifc:
            // The channels, the frames, the depth, 22,050 Hz in 80 bits, and the type of plain numbers, without a name.
            let common = joinedBytes(
                big(UInt16(channels)), big(UInt32(cafSampleRate)), big(UInt16(bits)),
                [0x40, 0x0D, 0xAC, 0x44, 0, 0, 0, 0, 0, 0], Array("NONE".utf8), [0, 0])
            let chunks = joinedBytes(
                Array("AIFC".utf8), aiffChunk("COMM", common), aiffChunk("SSND", [UInt8](repeating: 0, count: 8) + samples))
            file = joinedBytes(Array("FORM".utf8), big(UInt32(chunks.count)), chunks)
        }
        return try write(file, named: kind.name, in: folder)
    }

    /// The body of a `fmt ` chunk (Microsoft's `WAVEFORMATEX`): sound of the
    /// kind `tag` (1 is whole numbers, 3 floating-point ones), each sample a
    /// number of `bits` bits in `bytes` bytes. Only the extensible header can
    /// say that the bits don't fill the bytes.
    static func waveFormat(tag: UInt16, bits: Int, bytes: Int, channels: Int = 1, isExtensible: Bool) -> [UInt8] {
        let rate = UInt32(cafSampleRate), frame = bytes * channels
        let short = joinedBytes(
            little(isExtensible ? 0xFFFE : tag), little(UInt16(channels)), little(rate), little(rate * UInt32(frame)),
            little(UInt16(frame)), little(UInt16(bytes * 8)))
        guard isExtensible else { return short }
        // 22 further bytes: the bits that are valid, the loudspeakers (the centre, or left and right), and a GUID that begins
        // with the tag meant.
        return joinedBytes(
            short, little(UInt16(22)), little(UInt16(bits)), little(UInt32(channels == 1 ? 4 : 3)), little(tag),
            [0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71])
    }

    /// A WAVE file of `chunks`, or a Wave64 file, which names each by a GUID
    /// that begins with the same four letters, counts a chunk's header in its
    /// size, which has 64 bits, and pads it to 8 bytes, not to 2.
    static func waveFile(_ chunks: [(name: String, body: [UInt8])], isWave64: Bool) -> [UInt8] {
        guard isWave64 else {
            return riff("RIFF", Array("WAVE".utf8) + chunks.flatMap { riff($0.name, $0.body) })
        }
        // What ends the GUID of every chunk, and of the file's type.
        let nameEnd: [UInt8] = [0xF3, 0xAC, 0xD3, 0x11, 0x8C, 0xD1, 0, 0xC0, 0x4F, 0x8E, 0xDB, 0x8A]
        let step = 8
        var content: [UInt8] = []
        for chunk in chunks {
            let size = little(UInt64(24 + chunk.body.count))
            let padding = [UInt8](repeating: 0, count: (step - chunk.body.count % step) % step)
            content += joinedBytes(Array(chunk.name.utf8), nameEnd, size, chunk.body, padding)
        }
        return joinedBytes(
            Array("riff".utf8), [0x2E, 0x91, 0xCF, 0x11, 0xA5, 0xD6, 0x28, 0xDB, 0x04, 0xC1, 0, 0],
            little(UInt64(40 + content.count)), Array("wave".utf8), nameEnd, content)
    }

    /// A WAVE or AVI chunk. Its length excludes the header and the one
    /// padding byte that follows an odd number of payload bytes.
    static func riff(_ name: String, _ body: [UInt8]) -> [UInt8] {
        joinedBytes(Array(name.utf8), little(UInt32(clamping: body.count)), body, body.count.isMultiple(of: 2) ? [] : [0])
    }

    // MARK: - WAVE sound in a film (B362)

    /// Two distinct tones in 24-bit samples at the top of 32-bit words.
    static let filmSound = tones(channels: 2, bits: 24, bytes: 4, isLittleEndian: true)
    static let filmFormat = waveFormat(tag: 1, bits: 24, bytes: 4, channels: 2, isExtensible: true)

    /// One stream header list, with an odd-sized chunk before the format.
    /// A video stream can carry the same bytes there without naming sound.
    static func aviStream(_ type: String, format: [UInt8] = filmFormat) -> [UInt8] {
        let rate = UInt32(cafSampleRate)
        let fields: [UInt32] = [0, 1, rate, 0, rate, UInt32(filmSound.count), .max, 8]
        let header = joinedBytes(
            Array(type.utf8), Array(repeating: 0, count: 12), fields.flatMap { little($0) }, Array(repeating: 0, count: 8))
        return riff("LIST", joinedBytes(
            Array("strl".utf8), riff("strh", header), riff("JUNK", [1, 2, 3]), riff("strf", format)))
    }

    /// One second of stereo in an AVI. In a mixed film the first track
    /// holds the tones in full words and only the silent second needs a copy.
    static func avi(in folder: URL, mixed: Bool = false) throws -> URL {
        let main: [UInt32] = [0, UInt32(filmSound.count), 0, 0, 0, 0, mixed ? 2 : 1, UInt32(filmSound.count), 0, 0, 0, 0, 0, 0]
        var streams = aviStream("auds")
        var blocks = riff("00wb", filmSound)
        if mixed {
            let full = waveFormat(tag: 1, bits: 32, bytes: 4, channels: 2, isExtensible: true)
            streams = aviStream("auds", format: full) + streams
            blocks += riff("01wb", Array(repeating: 0, count: filmSound.count))
        }
        let headers = riff("LIST", joinedBytes(Array("hdrl".utf8), riff("avih", main.flatMap { little($0) }), streams))
        let movie = riff("LIST", Array("movi".utf8) + blocks)
        return try write(riff("RIFF", joinedBytes(Array("AVI ".utf8), headers, movie)), named: "Clip.avi", in: folder)
    }

    // MARK: - AIFF-C

    /// An AIFF-C chunk: its four letters, its size, `body`, and the byte of
    /// padding an odd body takes.
    private static func aiffChunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        joinedBytes(Array(type.utf8), big(UInt32(body.count)), body, (body.count % 2 == 0 ? [] : [0]))
    }

    /// The markers `markedAIFC(in:)` writes: a name, and a place in sample
    /// frames of the 8,000 Hz sample. The second name is not ASCII, and of
    /// an odd count of bytes where the third's is even, so both paddings of
    /// a Pascal string are written.
    static let aifcMarkers: [(name: String, frame: UInt32)] = [("Arrival", 0), ("Départ", 12_000), ("Return", 20_000)]

    /// "Harbour Notes.aifc" in `folder`: the mu-law AIFF-C sample (three
    /// seconds at 8,000 Hz), with a `MARK` chunk of `aifcMarkers` added at
    /// its end and its FORM size made to count it: what an audio editor
    /// writes.
    static func markedAIFC(in folder: URL) throws -> URL {
        var marks = big(UInt16(aifcMarkers.count))
        for (index, marker) in aifcMarkers.enumerated() {
            let name = Array(marker.name.utf8)
            // The ID, the place, then a Pascal string (its length byte and its text) padded to an even count of bytes.
            marks += joinedBytes(big(UInt16(index + 1)), big(marker.frame), [UInt8(name.count)], name, (name.count % 2 == 0 ? [0] : []))
        }
        var bytes = [UInt8](try Data(contentsOf: try requireFile("format-samples/aifc/tones-ulaw.aifc")))
        bytes += aiffChunk("MARK", marks)
        bytes.replaceSubrange(4..<8, with: big(UInt32(bytes.count - 8)))
        return try write(bytes, named: "Harbour Notes.aifc", in: folder)
    }

    // MARK: - Damage

    /// One way a file is damaged.
    enum Damage: String, CaseIterable {
        /// Cut off after its first 200 bytes: a header, and little or no sound.
        case cutShort
        /// Its second half replaced by 0xFF bytes: a good start, then no sound a decoder knows.
        case overwritten
        /// Every byte after the first 16 made random-looking: only its signature is left.
        case scrambled
    }

    /// `bytes`, a whole sample's, damaged as `damage` says. The scramble is
    /// the same every run (a multiplier and an increment, never a random
    /// number), so a failure can be repeated.
    static func damaged(_ bytes: [UInt8], _ damage: Damage) -> [UInt8] {
        switch damage {
        case .cutShort:
            return Array(bytes.prefix(200))
        case .overwritten:
            return Array(bytes.prefix(bytes.count / 2)) + [UInt8](repeating: 0xFF, count: bytes.count - bytes.count / 2)
        case .scrambled:
            var state: UInt32 = 0x1234_5678
            return bytes.enumerated().map { index, byte in
                guard index >= 16 else { return byte }
                state = state &* 1_664_525 &+ 1_013_904_223
                return UInt8(truncatingIfNeeded: state >> 24)
            }
        }
    }

    // MARK: - Writing

    /// Writes `bytes` as the file named `name` in `folder`, and gives its address.
    static func write(_ bytes: [UInt8], named name: String, in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try Data(bytes).write(to: file)
        return file
    }
}
