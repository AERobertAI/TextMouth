import Compression
import Foundation

/// What the sound tracks of an MPEG-4 or QuickTime file (M4A, M4B, MP4, M4V,
/// MOV) are coded in, read from the file's movie header by hand: so TextMouth
/// knows of Opus or Vorbis in any track before an Apple framework opens the
/// file (B88), and the iPhone, which has no afinfo, decides which files the
/// import converts.
///
/// Both of Apple's readers were asked about the odd forms such a file can
/// take, with AAC and PCM alone (December 21, 2026). AVFoundation opens a
/// file whatever its first box, and one whose header is compressed, where
/// afinfo wants `ftyp` first; both go by the first `moov` alone; and a track
/// with a second `mdia`, `minf`, `stbl`, or `stsd` is read by its first or
/// not at all. This reader takes in every one of those, so nothing Apple
/// would find in a file is missed. A header cut off, or one box of it longer
/// than what holds it, is where the two part: AVFoundation plays no such file,
/// while Core Audio opens most, so what one holds counts as not known. So does
/// what a QuickTime reference movie holds, in whose place AVFoundation plays
/// another file.
package struct MPEG4SoundTracks: Equatable, Sendable {
    /// What one sample description of a sound track names.
    package struct Codec: Equatable, Sendable {
        /// The codec, by the name afinfo gives it where the two differ:
        /// "opus", "vorbis", "aac", ".mp3", "ac-3", "ec-3"; any other by its
        /// four-letter code in lowercase ("alac", "flac", "sowt").
        package let formatID: String
        /// The bits a sample of Apple Lossless holds; nil for any other codec.
        package let bitsPerSample: Int?

        /// Whether Apple's decoder for it must never run in TextMouth.
        package var isOpusOrVorbis: Bool { formatID == "opus" || formatID == "vorbis" }
    }

    /// The codecs of each sound track, in the file's order: one for each of
    /// its sample descriptions, and usually one.
    package let tracks: [[Codec]]
    /// Whether the header was read whole. False when it runs past this
    /// reader's limits, can't be unpacked, is cut off, lies about the size of a
    /// box, or points at another file, and when a sound track doesn't say what
    /// it is coded in: what Apple would play is not known then.
    package let isWhole: Bool

    /// Whether no Apple framework may open the file in TextMouth: a sound
    /// track holds Opus or Vorbis, or what the tracks hold is not known.
    package var mustNotReachApple: Bool {
        !isWhole || tracks.joined().contains(where: \.isOpusOrVorbis)
    }

    // MARK: - Limits

    /// The most bytes read of one sample description: a sound's takes about
    /// a hundred.
    package static let mostDescriptionBytes = 65_536
    /// The largest movie header unpacked: ten hours of audio need about 6 MB.
    package static let mostHeaderBytes = 32 * 1_048_576

    // MARK: - Reading

    /// The sound tracks of the file `bytes`; nil when it has no movie header
    /// (`moov`), so that it is no MPEG-4 file, or one Apple can't open either.
    package init?(_ bytes: OwnAudioBytes) {
        self.init(bytes, mayUnpack: true)
    }

    /// As `init(_:)`. Inside an unpacked header, `mayUnpack` is false: a
    /// header packed twice, which no encoder writes, is not read, so that no
    /// file can keep the reader unpacking.
    private init?(_ bytes: OwnAudioBytes, mayUnpack: Bool) {
        let boxes = MPEG4Boxes(bytes)
        guard let header = boxes.first(["moov"]) else {
            guard boxes.missesBoxes else { return nil }
            self.init(tracks: [], isWhole: false)
            return
        }
        let movie = header.content
        var tracks: [[Codec]] = []
        // `rmra` lists the files a reference movie stands for: AVFoundation
        // follows it to any file of this disk, though tracks lie beside it.
        var isWhole = !header.isCut && boxes.first(["rmra"], in: movie) == nil
        // QuickTime may keep the header compressed inside the `moov`: the
        // unpacked bytes are a whole `moov` of their own.
        if let packed = boxes.first(["cmov", "cmvd"], in: movie)?.content {
            let inside = mayUnpack ? Self.unpacked(packed, of: bytes).flatMap { Self(OwnAudioBytes($0), mayUnpack: false) } : nil
            tracks = inside?.tracks ?? []
            isWhole = inside?.isWhole ?? false
        }
        for track in boxes.contents(["trak"], in: movie) where Self.isSound(track, in: boxes) {
            var codecs: [Codec] = []
            for description in boxes.contents(["mdia", "minf", "stbl", "stsd"], in: track) {
                // The version, the flags, and the number of entries come
                // first; the entries are laid out as boxes are.
                let entries = min(description.lowerBound + 8, description.upperBound)..<description.upperBound
                for entry in boxes.boxes(in: entries) {
                    if entry.content.count > Self.mostDescriptionBytes { isWhole = false }
                    let content = bytes.readUpTo(at: entry.content.lowerBound, count: min(entry.content.count, Self.mostDescriptionBytes))
                    if let codec = Self.codec(entry.type, content) { codecs.append(codec) } else { isWhole = false }
                }
            }
            if codecs.isEmpty { isWhole = false }
            tracks.append(codecs)
        }
        self.init(tracks: tracks, isWhole: isWhole && !boxes.missesBoxes)
    }

    /// The tracks themselves, once read.
    private init(tracks: [[Codec]], isWhole: Bool) {
        self.tracks = tracks
        self.isWhole = isWhole
    }

    /// Whether the `trak` whose content is `track` holds sound: a handler
    /// (`hdlr`) of its media says so, or it names none. The kind follows the
    /// version, the flags, and QuickTime's component type, four bytes each.
    private static func isSound(_ track: Range<Int>, in boxes: MPEG4Boxes) -> Bool {
        let handlers = boxes.contents(["mdia", "hdlr"], in: track)
        return handlers.isEmpty || handlers.contains { boxes.bytes.readUpTo(at: $0.lowerBound + 8, count: 4) == Array("soun".utf8) }
    }

    /// The header a `cmvd` box holds: its size once unpacked (four bytes),
    /// then a zlib stream, whose two bytes of header the Compression
    /// framework doesn't take. Nil when it is over `mostHeaderBytes`, is
    /// damaged, or is not of the size it states (one byte more is asked for,
    /// to see a longer one).
    private static func unpacked(_ range: Range<Int>, of bytes: OwnAudioBytes) -> [UInt8]? {
        guard (7...mostHeaderBytes).contains(range.count) else { return nil }
        let packed = bytes.readUpTo(at: range.lowerBound, count: range.count)
        guard packed.count == range.count else { return nil }
        let size = Int(BigEndianBytes.uint32(packed, at: 0))
        guard (1...mostHeaderBytes).contains(size) else { return nil }
        let stream = Array(packed.dropFirst(6))
        let header = [UInt8](unsafeUninitializedCapacity: size + 1) { header, count in
            guard let start = header.baseAddress else { return }
            count = compression_decode_buffer(start, size + 1, stream, stream.count, nil, COMPRESSION_ZLIB)
        }
        return header.count == size ? header : nil
    }

    // MARK: - Naming the Codec

    /// The codecs whose code is not the name `Codec.formatID` gives them:
    /// Vorbis as Apple and as Xiph's QuickTime components write it, and MP3
    /// and MP2 as QuickTime took them from Windows ("ms", then the number 0x55
    /// or 0x50).
    private static let namesOfCodes = [
        "vorb": "vorbis", "xivs": "vorbis", "xovs": "vorbis", "mp4a": "aac", "ms\0u": ".mp3", "ms\0p": ".mp2",
    ]

    /// The codecs of the MPEG-4 object types an `mp4a` description can name
    /// besides AAC: the registered ones (mp4ra.org), and Vorbis, 0xDD, which
    /// is not registered and which GPAC writes. MPEG audio's are MP3 here:
    /// the number doesn't tell the layers apart (`firstCodec(in:)` does).
    private static let namesOfObjectTypes: [UInt8: String] = [
        0x69: ".mp3", 0x6B: ".mp3", 0xA5: "ac-3", 0xA6: "ec-3", 0xAD: "opus", 0xDD: "vorbis",
    ]

    /// The codec of a sample description of the type `code`, whose content is
    /// `entry`. An encrypted one, and QuickTime's `wave`, name the codec in a
    /// `frma` box; an `mp4a` names it by an object type; and a `dOps` box is
    /// Opus's own configuration, whatever the code. Those are looked for as
    /// bytes, since what comes before them has a different length in each of
    /// QuickTime's versions of the description. Nil for an `mp4a` whose object
    /// type can't be read, which may be any of them.
    private static func codec(_ code: String, _ entry: [UInt8]) -> Codec? {
        /// The bytes of `entry` that follow the four of `type`; nil without it.
        func after(_ type: String) -> ArraySlice<UInt8>? {
            entry.firstRange(of: Array(type.utf8)).map { entry[$0.upperBound...] }
        }
        if after("dOps") != nil { return Codec(formatID: "opus", bitsPerSample: nil) }
        let original = after("frma").map { String(decoding: $0.prefix(4), as: UTF8.self) }
        let name = (original ?? code).lowercased()
        if name == "mp4a", let descriptors = after("esds") {
            // After the version and flags, the first byte of the decoder
            // configuration names the object, even in a partial description.
            guard let object = decoderConfiguration(in: descriptors.dropFirst(4), complete: false)?.body.first else { return nil }
            if let known = namesOfObjectTypes[object] { return Codec(formatID: known, bitsPerSample: nil) }
        }
        // Apple Lossless's own box, the last of that name (QuickTime's `frma`
        // may name it first): four bytes of version and flags, four of frames
        // in a packet, one of a compatible version, then the bits.
        let bits = name == "alac"
            ? entry.ranges(of: Array("alac".utf8)).last.flatMap { entry[$0.upperBound...].dropFirst(9).first }.map(Int.init)
            : nil
        return Codec(formatID: namesOfCodes[name] ?? name, bitsPerSample: bits)
    }

    /// A CAF cookie's AudioSpecificConfig and, only when needed, the
    /// prefix that puts its decoder descriptor where FFmpeg reads it.
    /// The first 13 bytes of the decoder are object and stream types,
    /// buffer size and two bit rates, followed by tag 5 and its data.
    static func audioSpecificConfig(in cookie: [UInt8]) -> (bytes: [UInt8], prefix: [UInt8]?)? {
        let descriptors = cookie.dropFirst(cookie.starts(with: [0, 0, 0, 0]) ? 4 : 0)
        guard let decoder = decoderConfiguration(in: descriptors, complete: true), decoder.body.first == 0x40,
              let config = descriptor(5, in: decoder.body.dropFirst(13), complete: true) else { return nil }
        // FFmpeg's esds reader skips four version and flag bytes. It also
        // reads afconvert's unprefixed cookie, where the decoder starts
        // at byte 8 after a four-byte length, a short ID and no options.
        if descriptors.startIndex == 4 && descriptors.first == 3
            || decoder.tag == 8 && cookie[4] != 3 && cookie[5] < 128 {
            return (Array(config), nil)
        }
        // A short length or optional stream fields put tag 4 elsewhere.
        // Give the copy afconvert's layout. Keep the decoder descriptor
        // byte for byte, and never write beyond the original cookie.
        let raw = cookie[decoder.tag..<decoder.body.endIndex]
        let length = 3 + raw.count
        guard length < 128, 8 + raw.count <= cookie.count else { return nil }
        let header: [UInt8] = [3, 0x80, 0x80, 0x80, UInt8(length), 0, 0, 0]
        return (Array(config), header + raw)
    }

    /// The elementary stream descriptor (tag 3) holds the decoder's
    /// configuration (tag 4). QuickTime may leave the outer descriptor out.
    private static func decoderConfiguration(
        in bytes: ArraySlice<UInt8>, complete: Bool
    ) -> (tag: Int, body: ArraySlice<UInt8>)? {
        var rest = bytes
        if rest.first == 3 {
            guard let stream = descriptor(3, in: rest, complete: complete) else { return nil }
            rest = stream
            // The stream's number (two bytes), then flags for what follows:
            // the stream it depends on, a web address, and a clock's number.
            guard let flags = rest.dropFirst(2).first else { return nil }
            rest = rest.dropFirst(flags & 0x80 != 0 ? 5 : 3)
            if flags & 0x40 != 0, let length = rest.first { rest = rest.dropFirst(1 + Int(length)) }
            if flags & 0x20 != 0 { rest = rest.dropFirst(2) }
        }
        return descriptor(4, in: rest, complete: complete).map { (rest.startIndex, $0) }
    }

    /// A descriptor has up to four groups of seven bits of length, high
    /// group first. A movie's sniff needs just the prefix it has always
    /// read. A CAF rewrite needs the complete body within its parent.
    private static func descriptor(_ tag: UInt8, in bytes: ArraySlice<UInt8>, complete: Bool) -> ArraySlice<UInt8>? {
        guard bytes.first == tag else { return nil }
        var rest = bytes.dropFirst()
        // Keep the movie reader's tolerance of long or inaccurate lengths.
        guard complete else { return rest.drop { $0 & 0x80 != 0 }.dropFirst() }
        var length = 0
        for _ in 0..<4 {
            guard let byte = rest.popFirst() else { return nil }
            length = length << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                return length <= rest.count ? rest.prefix(length) : nil
            }
        }
        return nil
    }
}

// MARK: - Telling MPEG Audio's Layers Apart

extension MPEG4SoundTracks {
    /// The most chunks of a track whose first frame is looked at, however many
    /// lists or fragments a file has: enough for one damaged frame not to
    /// matter.
    private static let mostChunksRead = 8

    /// The codec of the first sound track that names one, told to the layer
    /// where it is MPEG audio. An MPEG-4 header has one name for MP1, MP2, and
    /// MP3, which `tracks` calls MP3, so the sound itself is asked: ".mp1" or
    /// ".mp2" when each frame read is of that layer, and ".mp3", as the header
    /// says, when one is not or none can be read (B204).
    /// - Parameter file: The file these tracks were read from.
    package func firstCodec(in file: OwnAudioBytes) -> Codec? {
        guard let index = tracks.firstIndex(where: { !$0.isEmpty }), let codec = tracks[index].first else { return nil }
        guard codec.formatID == ".mp3", let layer = Self.layer(ofSoundTrack: index, in: file) else { return codec }
        return Codec(formatID: ".mp\(layer)", bitsPerSample: nil)
    }

    /// The layer, 1 to 3, of the MPEG audio frames in the sound track that
    /// `index` counts, when every frame read is of the same one; nil when they
    /// differ or none can be read.
    private static func layer(ofSoundTrack index: Int, in file: OwnAudioBytes) -> Int? {
        let layers = Set(chunkStarts(ofSoundTrack: index, in: file).prefix(mostChunksRead).compactMap {
            AudioContentSniffer.mpegLayer(startingAt: file.readUpTo(at: $0, count: 4))
        })
        return layers.count == 1 ? layers.first : nil
    }

    /// A sample description that names MPEG audio by MPEG-4's own number (an
    /// `mp4a` whose object type is 0x69 or 0x6B), under which Apple's readers
    /// find no sound (B233).
    package struct NumberedMPEGAudio: Equatable, Sendable {
        /// Where in the file the description's four-letter code, `mp4a`, lies.
        package let codeOffset: Int
        /// The QuickTime code for the same sound, under which Apple reads it:
        /// ".mp1", ".mp2", or ".mp3".
        package let code: String
    }

    /// The descriptions of `file`'s sound tracks that name MPEG audio by its
    /// number, each with the QuickTime code of the layer its frames are of
    /// (".mp3" when none can be read). Empty for a header this reader can't
    /// patch: a compressed one.
    package static func mpegAudioNamedByNumber(in file: OwnAudioBytes) -> [NumberedMPEGAudio] {
        let boxes = MPEG4Boxes(file)
        guard let movie = boxes.first(["moov"])?.content else { return [] }
        let tracks = boxes.contents(["trak"], in: movie).filter { isSound($0, in: boxes) }
        return tracks.enumerated().flatMap { index, track -> [NumberedMPEGAudio] in
            let codeOffsets = boxes.contents(["mdia", "minf", "stbl", "stsd"], in: track).flatMap { description in
                // The version, the flags, and the number of entries come first.
                let entries = min(description.lowerBound + 8, description.upperBound)..<description.upperBound
                return boxes.boxes(in: entries).compactMap { entry -> Int? in
                    // The code is the four bytes before the content, but for a
                    // description with a 64-bit size, which nobody writes.
                    let codeOffset = entry.content.lowerBound - 4
                    guard entry.content.count <= mostDescriptionBytes, file.readUpTo(at: codeOffset, count: 4) == Array("mp4a".utf8),
                          codec("mp4a", file.readUpTo(at: entry.content.lowerBound, count: entry.content.count))?.formatID == ".mp3"
                    else { return nil }
                    return codeOffset
                }
            }
            guard !codeOffsets.isEmpty else { return [] }
            let code = ".mp\(layer(ofSoundTrack: index, in: file) ?? 3)"
            return codeOffsets.map { NumberedMPEGAudio(codeOffset: $0, code: code) }
        }
    }

    /// Where the first chunks of a sound track of `file` start, `index`
    /// counting its sound tracks: a chunk starts with a sample, which of MPEG
    /// audio is a frame. They are read from the track's index, or from the
    /// file's fragments when the index is empty, as a fragmented file's is.
    /// None when the header is compressed, or doesn't say.
    ///
    /// The walk is a new one, so what it can't read never counts against
    /// `isWhole`.
    private static func chunkStarts(ofSoundTrack index: Int, in file: OwnAudioBytes) -> [Int] {
        let boxes = MPEG4Boxes(file)
        guard let movie = boxes.first(["moov"])?.content else { return [] }
        let tracks = boxes.contents(["trak"], in: movie).filter { isSound($0, in: boxes) }
        guard tracks.indices.contains(index) else { return [] }
        let indexed = indexedChunkStarts(of: tracks[index], in: boxes)
        return indexed.isEmpty ? fragmentStarts(of: tracks[index], in: boxes) : indexed
    }

    /// The first places the index of `track`, the content of a `trak`, lists:
    /// a version and flags, then a count, four bytes each, then the places, of
    /// four bytes (`stco`) or eight (`co64`).
    private static func indexedChunkStarts(of track: Range<Int>, in boxes: MPEG4Boxes) -> [Int] {
        [("stco", 4), ("co64", 8)].flatMap { type, width in
            boxes.contents(["mdia", "minf", "stbl", type], in: track).flatMap { table -> [Int] in
                let list = boxes.bytes.readUpTo(at: table.lowerBound, count: min(table.count, 8 + mostChunksRead * width))
                guard list.count >= 8 else { return [] }
                let count = min(Int(BigEndianBytes.uint32(list, at: 4)), (list.count - 8) / width)
                return (0..<count).compactMap { entry -> Int? in
                    let place = 8 + entry * width
                    return width == 4 ? Int(BigEndianBytes.uint32(list, at: place)) : Int(exactly: BigEndianBytes.uint64(list, at: place))
                }
            }
        }
    }

    /// Where the sound of `track`, the content of a `trak`, starts in each of
    /// the file's first fragments (`moof`) that hold some of it.
    private static func fragmentStarts(of track: Range<Int>, in boxes: MPEG4Boxes) -> [Int] {
        // The track's number follows two dates, whose size the version gives.
        guard let header = boxes.first(["tkhd"], in: track)?.content else { return [] }
        let fields = boxes.bytes.readUpTo(at: header.lowerBound, count: min(header.count, 24))
        let place = fields.first == 1 ? 20 : 12
        guard fields.count >= place + 4 else { return [] }
        let number = BigEndianBytes.uint32(fields, at: place)

        var starts: [Int] = []
        // Where the box looked at starts, header and all: a fragment's places count from there.
        var boxStart = 0
        for box in boxes.boxes() {
            if box.type == "moof" {
                for (index, part) in boxes.contents(["traf"], in: box.content).enumerated() {
                    if let start = soundStart(in: part, ofTrack: number, isFirst: index == 0, fragmentStart: boxStart, boxes) { starts.append(start) }
                }
                if starts.count >= mostChunksRead { break }
            }
            boxStart = box.content.upperBound
        }
        return starts
    }

    /// Where the first sound of `part` starts: the content of a `traf`, one
    /// track's part of the fragment that starts at `fragmentStart`, and
    /// `isFirst` when it is the fragment's first. Nil when it is another
    /// track's than `number`, or doesn't say where.
    private static func soundStart(
        in part: Range<Int>, ofTrack number: UInt32, isFirst: Bool, fragmentStart: Int, _ boxes: MPEG4Boxes
    ) -> Int? {
        guard let header = boxes.first(["tfhd"], in: part)?.content, let run = boxes.first(["trun"], in: part)?.content else { return nil }
        // Flags, the track's number, and, if flagged, the place its runs count from.
        let about = boxes.bytes.readUpTo(at: header.lowerBound, count: min(header.count, 16))
        // Flags, the number of samples, and, if flagged, how far from that place the run starts.
        let first = boxes.bytes.readUpTo(at: run.lowerBound, count: min(run.count, 12))
        guard about.count >= 8, BigEndianBytes.uint32(about, at: 4) == number, first.count >= 8 else { return nil }
        var base = fragmentStart
        if about[3] & 1 != 0 {
            guard about.count == 16, let stated = Int(exactly: BigEndianBytes.uint64(about, at: 8)) else { return nil }
            base = stated
        } else if !isFirst, about[1] & 2 == 0 {
            // It counts from the end of the sound before it, which only every sample's size tells.
            return nil
        }
        let distance = first[3] & 1 != 0 && first.count == 12 ? Int(Int32(bitPattern: BigEndianBytes.uint32(first, at: 8))) : 0
        // Any number may stand in the file; one past its end reads as nothing.
        return base &+ distance
    }
}
