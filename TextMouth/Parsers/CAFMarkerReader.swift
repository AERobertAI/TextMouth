import Foundation

/// Reads a Core Audio Format (CAF) file's markers and length from its own
/// bytes (DR29), following Apple's CAF specification (`CAFFile.h`): the
/// `mark` chunk's markers, each named by the `strg` chunk's string of the
/// same ID, the sample rate from the `desc` chunk, and the length in frames
/// from the `pakt` chunk, or from the `data` chunk's size for audio of a
/// fixed packet size; and what a copy of the file must say otherwise for
/// FFmpeg to read it (`Contents.headerChanges`).
///
/// No Apple audio API is used: the chunks are walked by their headers on a
/// `FileHandle`, never reading the audio, so a CAF from outside, which the
/// import converts and no decoder of the app may open
/// (`AudioFormatExtensions.isNeverDecodedInApp`), is read as safely as
/// TextMouth's own. The chunks are bounded by the file's own length before
/// they are read; the chunks walked, the markers read, and the bytes of each
/// marker's name are capped (`maxChunks`, `maxMarkChunkLength`,
/// `maxNameLength`); and a damaged file, or one whose `mark` chunk is
/// damaged, is read as nothing at all: nothing here may trap, or take time
/// or memory without a bound.
package enum CAFMarkerReader {
    /// What a CAF file's own chunks say of its audio and its markers.
    package struct Contents: Equatable, Sendable {
        /// The audio's sample rate, from the `desc` chunk.
        package let sampleRate: Double
        /// The audio's length in sample frames; nil when the chunks don't
        /// say (a packet size that varies, with no packet table).
        package let frames: Double?
        /// The markers, in the chunk's order, each named by its string
        /// (empty without one); none without a `mark` chunk.
        package let markers: [AudioMarkerList.Marker]
        /// What a copy of the file says otherwise for FFmpeg; none for most:
        /// - The count of packets the `pakt` chunk leaves out, for audio whose
        ///   packets are all of one size: afconvert states none there for IMA4
        ///   and iLBC (it describes no packet of such audio), and afinfo
        ///   counts them by the `data` chunk's bytes. Not when the chunk
        ///   states a count, when the packets vary in size, and with no `pakt`
        ///   chunk or no whole packet of audio.
        /// - The depth of whole numbers that don't fill the bytes each takes
        ///   up (`AudioSampleForm.depthForFFmpeg(bits:bytes:)`).
        /// - The generic AAC name for AAC-ELD, and the cookie's prefix
        ///   when a low-delay stream puts its decoder at another offset.
        package let headerChanges: [AudioHeaderChange]
        /// A low-delay AAC variant for which the iPhone must still suggest
        /// adding the book on a Mac, even if a decoder accepts the packets.
        package let requiresAppleAAC: Bool
        /// Text from the file's information chunk, for the converted file's tags.
        package var tags = OwnAudioTags()
        /// How the samples are stored, from the `desc` chunk; nil for coded
        /// audio, and for a description that names no form
        /// (`AudioSampleForm.init(bits:isFloat:bytesPerFrame:channels:interleaved:)`).
        package let sampleForm: AudioSampleForm?

        /// The audio's length in seconds, or 0 when it isn't known (a length
        /// `NeroChapterReader.bookChapters(from:fileDuration:)` makes no
        /// chapters of).
        package var duration: TimeInterval {
            frames.map { $0 / sampleRate } ?? 0
        }
    }

    // MARK: - Limits

    /// The most chunks walked in one file.
    package static let maxChunks = 10_000
    /// The bytes of one marker in the `mark` chunk: its type (4), frame
    /// position (8), ID (4), SMPTE time (8), and channel (4).
    private static let markerLength = 28
    /// The bytes of the `mark` chunk before its markers: the SMPTE time
    /// type (4) and the number of markers (4).
    private static let markChunkHeaderLength = 8
    /// The most bytes of a `mark` chunk read: its header and the most
    /// markers read from one file (`AudioMarkerList.maximumMarkers`). Of a
    /// longer chunk the first markers are read, as Core Audio's path keeps
    /// the first of a WAVE or AIFF file's (`AudioMarkerList.read(at:)`).
    package static let maxMarkChunkLength = markChunkHeaderLength + AudioMarkerList.maximumMarkers * markerLength
    /// The largest `strg` chunk read; a larger one is passed over, and its
    /// markers keep no names.
    private static let maxStringsChunkLength = 4_194_304
    /// The most bytes of one marker's name read: a chapter's title, which no
    /// writer makes this long. Only the markers' own names are read, so the
    /// bytes read for them all are no more than `AudioMarkerList.maximumMarkers`
    /// times this (10 MB), however a damaged table points at the strings;
    /// decoded, each is at most three times its bytes (U+FFFD for each
    /// byte that isn't UTF-8).
    package static let maxNameLength = 1_024
    /// The bytes of one entry in the `strg` chunk's table: a string's ID (4)
    /// and its offset (8).
    private static let stringEntryLength = 12
    /// The bytes of the `desc` chunk (CAFAudioDescription) and of the
    /// `pakt` chunk's header (CAFPacketTableHeader).
    private static let descriptionLength = 32
    private static let packetTableHeaderLength = 24
    /// The bytes of the `data` chunk's edit count, before the audio.
    private static let editCountLength: UInt64 = 4

    /// The chunk types read, as the big-endian number their four letters make.
    private enum ChunkType {
        static let description = fourCharacterCode("desc")
        static let data = fourCharacterCode("data")
        static let markers = fourCharacterCode("mark")
        static let strings = fourCharacterCode("strg")
        static let information = fourCharacterCode("info")
        static let packetTable = fourCharacterCode("pakt")
        static let cookie = fourCharacterCode("kuki")
        static let file = fourCharacterCode("caff")
    }

    /// The codec of the `desc` chunk that is none: linear PCM.
    private static let linearPCM = fourCharacterCode("lpcm")
    /// A low-delay stream may use the generic AAC name too. The last two
    /// names use spectral band replication (SBR) and may say ELD instead.
    private static let aac = fourCharacterCode("aac ")
    private static let aacLD = fourCharacterCode("aacl")
    private static let aacELD = fourCharacterCode("aace")
    private static let aacFormats: Set<UInt32> = [aac, aacLD, aacELD, fourCharacterCode("aacf"), fourCharacterCode("aacg")]
    /// The cookies afconvert wrote for these profiles took 40 to 49 bytes.
    private static let maxCookieLength: UInt64 = 4_096

    // MARK: - Reading a file

    /// Whether `url`'s extension (in any case) names a CAF file.
    package static func mayHold(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "caf"
    }

    /// The contents of the CAF file at `url`; nil when it is not a CAF file
    /// of version 1, its chunks cannot be walked (one runs past the file's
    /// end, or its size is negative but for a last `data` chunk's -1), it has
    /// no usable `desc` chunk, or its `mark` chunk is damaged. For conversion,
    /// skip tags and markers. A bad marker must never hide an AAC profile
    /// the decoder reads as silence, even if the marker runs past the end.
    package static func read(at url: URL, includingMetadata: Bool = true) -> Contents? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileEnd = try? handle.seekToEnd(),
              let header = handle.exactBytes(at: 0, count: 8),
              BigEndianBytes.uint32(header, at: 0) == ChunkType.file, BigEndianBytes.uint16(header, at: 4) == 1 else { return nil }

        var sampleRate: Double?
        var sampleForm: AudioSampleForm?
        var headerChanges: [AudioHeaderChange] = []
        var bytesPerPacket: UInt32 = 0
        var framesPerPacket: UInt32 = 0
        var aacDescription: (codec: UInt32, offset: UInt64, channels: UInt32)?
        var cookie: (offset: UInt64, bytes: [UInt8])?
        var validFrames: Int64?
        // Where the packet table's count of packets is, and the count it states.
        var statedPackets: (offset: UInt64, count: Int64)?
        var audioBytes: UInt64?
        // The mark chunk's first bytes (`maxMarkChunkLength` at most) and
        // its whole length, which says how many markers it may hold.
        var markChunk: (bytes: [UInt8], length: UInt64)?
        var stringsChunk: [UInt8]?
        var tags: OwnAudioTags?
        var position: UInt64 = 8
        for _ in 0..<maxChunks {
            // A header that doesn't fit in what remains ends the walk.
            guard fileEnd - position >= 12, let chunkHeader = handle.exactBytes(at: position, count: 12) else { break }
            let type = BigEndianBytes.uint32(chunkHeader, at: 0)
            let size = Int64(bitPattern: BigEndianBytes.uint64(chunkHeader, at: 4))
            let body = position + 12
            // A negative size means the audio runs to the file's end, and
            // only the last `data` chunk may say so (-1); any other is damage.
            let length: UInt64
            if type == ChunkType.data, size == -1 {
                length = fileEnd - body
            } else if size >= 0, UInt64(size) <= fileEnd - body {
                length = UInt64(size)
            } else if !includingMetadata, aacDescription != nil {
                break
            } else {
                return nil
            }

            switch type {
            case ChunkType.description where includingMetadata || sampleRate == nil:
                guard length >= UInt64(descriptionLength),
                      let chunk = handle.exactBytes(at: body, count: descriptionLength) else { return nil }
                let rate = Double(bitPattern: BigEndianBytes.uint64(chunk, at: 0))
                guard rate.isFinite, rate > 0 else { return nil }
                sampleRate = rate
                sampleForm = self.sampleForm(inDescription: chunk)
                headerChanges = depthChanges(inDescription: chunk, at: body, form: sampleForm)
                bytesPerPacket = BigEndianBytes.uint32(chunk, at: 16)
                framesPerPacket = BigEndianBytes.uint32(chunk, at: 20)
                let codec = BigEndianBytes.uint32(chunk, at: 8)
                aacDescription = aacFormats.contains(codec) ? (codec, body + 8, BigEndianBytes.uint32(chunk, at: 24)) : nil
            case ChunkType.cookie where aacDescription != nil:
                // The descriptors must fit in the prefix. Room left after
                // them is harmless. Two cookies can contradict one another.
                if cookie == nil {
                    cookie = (body, handle.exactBytes(at: body, count: Int(min(length, maxCookieLength))) ?? [])
                } else {
                    cookie = (body, [])
                }
            case ChunkType.packetTable:
                if length >= UInt64(packetTableHeaderLength),
                   let chunk = handle.exactBytes(at: body, count: packetTableHeaderLength) {
                    statedPackets = (body, Int64(bitPattern: BigEndianBytes.uint64(chunk, at: 0)))
                    validFrames = Int64(bitPattern: BigEndianBytes.uint64(chunk, at: 8))
                }
            case ChunkType.data:
                audioBytes = length >= editCountLength ? length - editCountLength : 0
            case ChunkType.markers where includingMetadata:
                guard let chunk = handle.exactBytes(at: body, count: Int(min(length, UInt64(maxMarkChunkLength)))) else { return nil }
                markChunk = (chunk, length)
            case ChunkType.strings where includingMetadata && length <= UInt64(maxStringsChunkLength):
                stringsChunk = handle.exactBytes(at: body, count: Int(length))
            case ChunkType.information where includingMetadata && tags == nil:
                // The chunk may reserve space after its entries. Read only a bounded prefix.
                let count = Int(min(length, UInt64(OwnAudioTagReader.maximumTagBytes)))
                tags = handle.exactBytes(at: body, count: count).map(information)
            default:
                break
            }
            position = body + length
            // A `data` chunk of size -1 is the file's last.
            if size < 0 { break }
        }
        guard let sampleRate else { return nil }

        var markers: [AudioMarkerList.Marker] = []
        if let markChunk {
            guard let places = self.places(inMarkChunk: markChunk.bytes, length: markChunk.length) else { return nil }
            let names = stringsChunk.map { self.names(inStringsChunk: $0, for: Set(places.map(\.id))) } ?? [:]
            markers = places.map { AudioMarkerList.Marker(name: names[$0.id] ?? "", frame: $0.frame) }
        }
        // The packet table's count of valid frames is the length of audio of
        // a size that varies; of a fixed size, the data chunk's bytes give it.
        var frames: Double?
        if let validFrames, validFrames >= 0 {
            frames = Double(validFrames)
        } else if let audioBytes, bytesPerPacket > 0, framesPerPacket > 0 {
            frames = Double(audioBytes / UInt64(bytesPerPacket)) * Double(framesPerPacket)
        }
        // A table that states no packets of audio of one packet size leaves
        // out the count its data chunk's bytes give, 8 bytes at its start.
        if let statedPackets, statedPackets.count == 0, let audioBytes, bytesPerPacket > 0, framesPerPacket > 0,
           audioBytes >= UInt64(bytesPerPacket) {
            let packets = Int64(clamping: audioBytes / UInt64(bytesPerPacket))
            headerChanges.append(AudioHeaderChange(offset: statedPackets.offset, bytes: withUnsafeBytes(of: packets.bigEndian, Array.init)))
        }
        var requiresAppleAAC = false
        if let description = aacDescription {
            let config = cookie.flatMap { MPEG4SoundTracks.audioSpecificConfig(in: $0.bytes) }
            switch aacProfile(description.codec, rate: sampleRate, channels: description.channels,
                              frames: framesPerPacket, config: config?.bytes) {
            case .ordinary: break
            case .requiresMac: requiresAppleAAC = true
            case .lowDelay:
                // FFmpeg 9.0.2 knows aacl. Any of the names can come with
                // an unprefixed cookie that needs its descriptor moved.
                if description.codec == aacELD {
                    headerChanges.append(AudioHeaderChange(offset: description.offset, bytes: Array("aac ".utf8)))
                }
                if let cookie, let prefix = config?.prefix {
                    headerChanges.append(AudioHeaderChange(offset: cookie.offset, bytes: prefix))
                }
            }
        }
        return Contents(sampleRate: sampleRate, frames: frames, markers: markers, headerChanges: headerChanges,
                        requiresAppleAAC: requiresAppleAAC, tags: tags ?? OwnAudioTags(), sampleForm: sampleForm)
    }

    // MARK: - Reading the chunks

    /// The tested low-delay rates and the channel configurations the
    /// FFmpeg 9.0.2 error-resilient frame decoder reads (ISO/IEC 14496-3).
    /// Configuration zero puts a program config element in the LD header.
    /// The decoder reads that header but gives silence for every packet.
    private static let rates: [Int: Double] = [3: 48_000, 4: 44_100, 5: 32_000, 6: 24_000, 7: 22_050]
    private static let channelCounts: [Int: UInt32] = [1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 6: 6, 7: 8, 11: 7, 12: 8]

    /// A generic AAC name can hold ordinary AAC or either low-delay kind.
    private enum AACProfile { case ordinary, lowDelay, requiresMac }

    /// Check only low-delay AudioSpecificConfig records (B363). Leave
    /// ordinary AAC to the decoder even when its cookie isn't understood.
    private static func aacProfile(
        _ codec: UInt32, rate: Double, channels: UInt32, frames: UInt32, config: [UInt8]?
    ) -> AACProfile {
        let other: AACProfile = codec == aac ? .ordinary : .requiresMac
        guard let config else { return other }
        var bit = 0
        /// The next field, most significant bit first. Check the end
        /// after every variable-length part before indexing the cookie.
        func take(_ count: Int) -> Int? {
            guard bit + count <= config.count * 8 else { return nil }
            var value = 0
            for _ in 0..<count {
                value = value << 1 | Int(config[bit / 8] >> (7 - bit % 8) & 1)
                bit += 1
            }
            return value
        }
        // LD is object 23. ELD is object 39, escaped as 31 then 39 - 32.
        let object = take(5)
        let ld = object == 23
        guard ld || (object == 31 && take(6) == 7) else { return other }
        guard codec == aac || codec == (ld ? aacLD : aacELD),
              let index = take(4), rates[index] == rate, let layout = take(4), channelCounts[layout] == channels,
              let short = take(1), frames == 0 || frames == (short == 0 ? 512 : 480) else { return .requiresMac }
        if ld {
            // LD with 480 frames gave noise. GASpecificConfig may put a
            // core coder delay before its extension and resilience flags.
            guard short == 0, let depends = take(1) else { return .requiresMac }
            if depends == 1 { bit += 14 }
            guard let extended = take(1) else { return .requiresMac }
            if extended == 1 {
                guard take(3) == 0 else { return .requiresMac }
                bit += 1 // extensionFlag3
            }
        } else {
            // ELD puts its three resilience flags and ldSbrPresentFlag
            // first. Each optional extension states its length in bytes.
            guard take(4) == 0 else { return .requiresMac }
            while take(4) != 0 {
                guard var length = take(4) else { return .requiresMac }
                if length == 15 {
                    guard let more = take(8) else { return .requiresMac }
                    length += more
                    if more == 255 {
                        guard let extra = take(16) else { return .requiresMac }
                        length += extra
                    }
                }
                bit += length * 8
            }
        }
        // Neither profile's decoder supports error protection.
        return take(2) == 0 ? .lowDelay : .requiresMac
    }

    /// The form of the samples `chunk`, a `desc` chunk's `descriptionLength`
    /// bytes, describes, or nil when they are coded or it names no form. The
    /// lowest of the codec's flags says that linear PCM is floating-point
    /// (CAF specification, Audio Description chunk), and a packet of it is
    /// one frame.
    private static func sampleForm(inDescription chunk: [UInt8]) -> AudioSampleForm? {
        guard BigEndianBytes.uint32(chunk, at: 8) == linearPCM else { return nil }
        return AudioSampleForm(
            bits: Int(BigEndianBytes.uint32(chunk, at: 28)), isFloat: BigEndianBytes.uint32(chunk, at: 12) & 1 == 1,
            bytesPerFrame: Int(BigEndianBytes.uint32(chunk, at: 16)), channels: Int(BigEndianBytes.uint32(chunk, at: 24))
        )
    }

    /// The depth that a copy must state in place of the one in `chunk`, a
    /// `desc` chunk's `descriptionLength` bytes, which start at `offset` in the
    /// file: that of samples of `form` that are whole numbers and don't fill
    /// their bytes. None for any other, and where the packet of one frame is
    /// not made of as many bytes for each channel, 16 at most.
    private static func depthChanges(inDescription chunk: [UInt8], at offset: UInt64, form: AudioSampleForm?) -> [AudioHeaderChange] {
        let bytes = BigEndianBytes.uint32(chunk, at: 16), channels = BigEndianBytes.uint32(chunk, at: 24)
        guard let form, !form.isFloat, BigEndianBytes.uint32(chunk, at: 20) == 1, channels > 0, bytes % channels == 0,
              bytes / channels <= AudioSampleForm.deepestBelievedBits / 8,
              let depth = AudioSampleForm.depthForFFmpeg(bits: form.bits, bytes: Int(bytes / channels)) else { return [] }
        return [AudioHeaderChange(offset: offset + 28, bytes: withUnsafeBytes(of: UInt32(depth).bigEndian, Array.init))]
    }

    /// A big-endian count, then zero-terminated UTF-8 key and value pairs (CAF specification, Information
    /// chunk). A missing terminator ends the list. Bound the number of entries and the text kept from each.
    private static func information(_ chunk: [UInt8]) -> OwnAudioTags {
        guard chunk.count >= 4 else { return OwnAudioTags() }
        var bytes = chunk.dropFirst(4)
        /// Takes the next string, preserving empty fields so the following keys stay in place.
        func next() -> String? {
            guard let end = bytes.firstIndex(of: 0) else { return nil }
            defer { bytes = bytes[(end + 1)...] }
            // Back up to the start of a split scalar. An invalid field is empty,
            // so its terminator still leads to the next pair.
            var cut = min(end, bytes.startIndex + OwnAudioTagReader.maximumFieldBytes)
            while cut > bytes.startIndex, bytes[cut] & 0xC0 == 0x80 { cut -= 1 }
            return String(bytes: bytes[..<cut], encoding: .utf8) ?? ""
        }
        var fields: [String: String] = [:]
        for _ in 0..<min(512, Int(BigEndianBytes.uint32(chunk, at: 0))) {
            guard let key = next()?.lowercased(), let value = next() else { break }
            if !key.isEmpty, fields[key] == nil, !value.isEmpty { fields[key] = value }
        }
        return OwnAudioTags(fields: fields)
    }

    /// The places a `mark` chunk's markers mark, in their order, each with
    /// the ID of the string that names it; nil when the chunk is damaged:
    /// shorter than its header, or its count of markers more than its
    /// `length` holds. `chunk` is the chunk's first bytes, no more than
    /// `maxMarkChunkLength`, so no more than the first
    /// `AudioMarkerList.maximumMarkers` markers are read. A marker whose
    /// place is not a finite number of frames from the start is left out.
    private static func places(inMarkChunk chunk: [UInt8], length: UInt64) -> [(frame: Double, id: UInt32)]? {
        guard chunk.count >= markChunkHeaderLength else { return nil }
        let count = Int(BigEndianBytes.uint32(chunk, at: 4))
        // `length` is at least the bytes read, so at least the header.
        guard UInt64(count) <= (length - UInt64(markChunkHeaderLength)) / UInt64(markerLength) else { return nil }
        let read = min(count, (chunk.count - markChunkHeaderLength) / markerLength)
        return (0..<read).compactMap { index in
            let start = markChunkHeaderLength + index * markerLength
            let frame = Double(bitPattern: BigEndianBytes.uint64(chunk, at: start + 4))
            guard frame.isFinite, frame >= 0 else { return nil }
            return (frame: frame, id: BigEndianBytes.uint32(chunk, at: start + 12))
        }
    }

    /// The strings a `strg` chunk's bytes give the IDs in `ids`: a count, a
    /// table of each string's ID and its offset from the end of the table,
    /// then the strings, each ended by a zero byte (UTF-8). A string whose
    /// offset lies outside the chunk is left out, one with no end takes the
    /// chunk's end, and the first of a repeated ID is the one kept. A chunk
    /// whose count is more than its bytes hold has no strings.
    ///
    /// Only the strings of `ids`, the markers' own, are read, each cut to
    /// `maxNameLength` bytes at the end of a character: a damaged table can
    /// point thousands of entries at one long string without an end, which
    /// read whole for each would take 366 GB from the largest chunk read
    /// (174,762 entries beside a 2 MB string of letters). Internal so that
    /// tests can assert which strings are read.
    static func names(inStringsChunk chunk: [UInt8], for ids: Set<UInt32>) -> [UInt32: String] {
        guard !ids.isEmpty, chunk.count >= 4 else { return [:] }
        let count = Int(BigEndianBytes.uint32(chunk, at: 0))
        guard count <= (chunk.count - 4) / stringEntryLength else { return [:] }
        let textStart = 4 + count * stringEntryLength
        var names: [UInt32: String] = [:]
        for index in 0..<count {
            let entry = 4 + index * stringEntryLength
            let id = BigEndianBytes.uint32(chunk, at: entry)
            let offset = Int64(bitPattern: BigEndianBytes.uint64(chunk, at: entry + 4))
            guard ids.contains(id), names[id] == nil, offset >= 0, offset < Int64(chunk.count - textStart) else { continue }
            let start = textStart + Int(offset)
            var end = min(chunk.count, start + maxNameLength)
            // A cut inside a character (before a continuation byte, 10xxxxxx)
            // moves back to the character's first byte, so none is halved.
            while end > start, end < chunk.count, chunk[end] & 0xC0 == 0x80 { end -= 1 }
            names[id] = String(decoding: chunk[start..<end].prefix { $0 != 0 }, as: UTF8.self)
        }
        return names
    }

    // MARK: - Bytes

    /// A four-letter chunk type as the big-endian number its bytes make.
    private static func fourCharacterCode(_ code: String) -> UInt32 {
        code.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
