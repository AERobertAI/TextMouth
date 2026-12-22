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
    /// as QuickTime took it from Windows ("ms", then the number 0x55).
    private static let namesOfCodes = [
        "vorb": "vorbis", "xivs": "vorbis", "xovs": "vorbis", "mp4a": "aac", "ms\0u": ".mp3",
    ]

    /// The codecs of the MPEG-4 object types an `mp4a` description can name
    /// besides AAC: the registered ones (mp4ra.org), and Vorbis, 0xDD, which
    /// is not registered and which GPAC writes. MPEG audio's are MP3 here:
    /// the number doesn't tell the layers apart.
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
            guard let object = objectType(descriptors) else { return nil }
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

    /// The MPEG-4 object type in the content of an `esds` box: after the
    /// version and the flags, an elementary stream descriptor (tag 3) holds
    /// the decoder's configuration (tag 4), whose first byte it is. QuickTime
    /// may leave the outer descriptor out. Nil when it isn't where they say.
    private static func objectType(_ content: ArraySlice<UInt8>) -> UInt8? {
        var rest = content.dropFirst(4)
        /// Steps into the descriptor `tag`, over its length, whose bytes go
        /// on while their top bit is set; false when it isn't next.
        func enter(_ tag: UInt8) -> Bool {
            guard rest.first == tag else { return false }
            rest = rest.dropFirst().drop { $0 & 0x80 != 0 }.dropFirst()
            return true
        }
        if enter(3) {
            // The stream's number (two bytes), then flags for what follows:
            // the stream it depends on, a web address, and a clock's number.
            guard let flags = rest.dropFirst(2).first else { return nil }
            rest = rest.dropFirst(flags & 0x80 != 0 ? 5 : 3)
            if flags & 0x40 != 0, let length = rest.first { rest = rest.dropFirst(1 + Int(length)) }
            if flags & 0x20 != 0 { rest = rest.dropFirst(2) }
        }
        return enter(4) ? rest.first : nil
    }
}
