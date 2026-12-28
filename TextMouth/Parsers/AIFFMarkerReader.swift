import Foundation

/// Reads an AIFF or AIFF-C file's markers and sample rate from its own bytes
/// (FMT55), following Apple's Audio Interchange File Format specifications
/// (AIFF 1.3, and the AIFF-C draft of August 1991): the `MARK` chunk's
/// markers, each with its name, and the sample rate from the `COMM` chunk.
///
/// The iPhone's import reads them so: it converts an AIFF-C file in the app
/// (`ImportAudioConverter.convertedMetadata(of:as:)`), where the Mac has
/// the same markers from afinfo, a separate program
/// (`AudioFileInfo.markers`), and keeps them as the converted file's
/// chapters. An AIFF file TextMouth plays as it is has its markers read by
/// Core Audio instead (`AudioMarkerList`), on both. It also finds the packets
/// of an AIFF-C file of iLBC (`Contents.ilbcSound`), which that import copies
/// into a CAF file, since FFmpeg reads iLBC from no AIFF-C, and names the
/// form of samples that no decoder reads (`Contents.sampleForm`, FU58).
///
/// No Apple audio API is used, as in `CAFMarkerReader`: the chunks are
/// walked by their headers on a `FileHandle`, never reading the audio, so a
/// file the import converts, which no decoder of the app may open
/// (`AudioFormatExtensions.isNeverDecodedInApp`), is read safely. Every
/// chunk is bounded by the file's own length before it is read; the chunks
/// walked and the markers read are capped (`maxChunks`,
/// `AudioMarkerList.maximumMarkers`); and a damaged file, or one whose `MARK`
/// chunk is damaged, is read as nothing at all: nothing here may trap, or
/// take time or memory without a bound.
package enum AIFFMarkerReader {
    /// What an AIFF file's own chunks say of its markers.
    package struct Contents: Equatable, Sendable {
        /// The audio's sample rate, from the `COMM` chunk.
        package let sampleRate: Double
        /// The markers, in the chunk's order, each with its name (empty
        /// without one); none without a `MARK` chunk.
        package let markers: [AudioMarkerList.Marker]
        /// AIFF's name and author, with the rest from its optional ID3 tag.
        package var tags = OwnAudioTags()
        /// The packets of an AIFF-C file whose sound is iLBC; nil for any
        /// other codec, and for packets the chunks don't describe rightly.
        package var ilbcSound: ILBCSound?
        /// The form of samples that are whole numbers of the depth the
        /// `COMM` chunk states; nil for any other sound, whose codec's name
        /// alone says how it is stored.
        package var sampleForm: AudioSampleForm?
    }

    /// The iLBC sound of an AIFF-C file: whole packets of one size, one after
    /// the other, of one channel.
    package struct ILBCSound: Equatable, Sendable {
        /// Where the packets start, counted from the file's start.
        package let offset: UInt64
        /// The bytes of all packets.
        package let length: UInt64
        /// The bytes of one packet, and the sample frames it decodes to.
        package let bytesPerPacket: UInt32
        package let framesPerPacket: UInt32
    }

    // MARK: - Limits

    /// The most chunks walked in one file.
    package static let maxChunks = 10_000
    /// The bytes of a chunk's header: its four letters and its size.
    private static let chunkHeaderLength: UInt64 = 8
    /// The bytes of the file's own header: "FORM", its size, and its type.
    private static let formHeaderLength = 12
    /// The bytes of the `COMM` chunk read: the channels (2), the sample
    /// frames (4), the sample size (2), and the sample rate (10).
    private static let commonLength = 18
    /// The bytes of the codec's four letters, which AIFF-C's `COMM` chunk
    /// has after those (`commonLength`).
    private static let codecLength = 4
    /// Where the sample size and the sample rate start in the `COMM` chunk.
    private static let sampleSizeOffset = 6
    private static let sampleRateOffset = 8
    /// The bytes of the `SSND` chunk before the sound: how many further bytes
    /// to pass over (4), and a block size (4).
    private static let soundHeaderLength = 8
    /// iLBC's two packets (RFC 3951): 20 milliseconds of sound in 38 bytes,
    /// or 30 in 50, at its one sample rate of 8,000 Hz.
    private static let ilbcPackets: [(bytes: UInt32, frames: UInt32)] = [(38, 160), (50, 240)]
    /// The bytes of one marker before its name: its ID (2) and its position
    /// in sample frames (4).
    private static let markerHeaderLength = 6
    /// The most bytes one marker takes: its header, its name's length byte,
    /// and the 255 bytes a Pascal string holds at most.
    private static let maxMarkerLength = markerHeaderLength + 1 + 255
    /// The most bytes of a `MARK` chunk read: its count (2) and the most
    /// markers read from one file, each at its longest. Of a longer chunk
    /// the first markers are read, as `CAFMarkerReader` reads a CAF file's.
    package static let maxMarkChunkLength = 2 + AudioMarkerList.maximumMarkers * maxMarkerLength

    // MARK: - Reading a file

    /// The contents of the AIFF or AIFF-C file at `url`; nil when it is
    /// neither, its chunks cannot be walked (one runs past the file's end),
    /// it has no usable `COMM` chunk, or its `MARK` chunk is damaged.
    package static func read(at url: URL) -> Contents? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileEnd = try? handle.seekToEnd(),
              let header = handle.exactBytes(at: 0, count: formHeaderLength),
              header.holds("FORM"),
              header.holds("AIFF", at: 8) || header.holds("AIFC", at: 8) else { return nil }

        var sampleRate: Double?
        // The COMM chunk's first bytes, and where the SSND chunk's sound lies.
        var common: [UInt8] = []
        var sound: (offset: UInt64, length: UInt64)?
        // The MARK chunk's first bytes (`maxMarkChunkLength` at most) and
        // its whole length, which says how many markers it may hold.
        var markChunk: (bytes: [UInt8], length: UInt64)?
        var tags = OwnAudioTags(), id3: OwnAudioTags?
        var position = UInt64(formHeaderLength)
        for _ in 0..<maxChunks {
            // A header that doesn't fit in what remains ends the walk.
            guard fileEnd - position >= chunkHeaderLength,
                  let chunkHeader = handle.exactBytes(at: position, count: Int(chunkHeaderLength)) else { break }
            let length = UInt64(BigEndianBytes.uint32(chunkHeader, at: 4))
            let body = position + chunkHeaderLength
            guard length <= fileEnd - body else { return nil }

            let type = String(decoding: chunkHeader.prefix(4), as: UTF8.self)
            switch type {
            case "COMM":
                guard length >= UInt64(commonLength),
                      let chunk = handle.exactBytes(at: body, count: Int(min(length, UInt64(commonLength + codecLength)))),
                      let rate = extended(chunk, at: sampleRateOffset), rate.isFinite, rate > 0 else { return nil }
                sampleRate = rate
                common = chunk
            case "SSND":
                if length >= UInt64(soundHeaderLength), let chunk = handle.exactBytes(at: body, count: soundHeaderLength) {
                    let passedOver = UInt64(soundHeaderLength) + UInt64(BigEndianBytes.uint32(chunk, at: 0))
                    if passedOver <= length { sound = (body + passedOver, length - passedOver) }
                }
            case "MARK":
                guard let chunk = handle.exactBytes(at: body, count: Int(min(length, UInt64(maxMarkChunkLength)))) else { return nil }
                markChunk = (chunk, length)
            case "NAME", "AUTH":
                let text = handle.exactBytes(at: body, count: min(Int(length), OwnAudioTagReader.maximumFieldBytes)).map(name) ?? ""
                if type == "NAME" { tags.title = text } else { tags.artist = text }
            case "ID3 " where id3 == nil:
                // A large cover or padding need not hide complete frames before it.
                let count = min(Int(length), OwnAudioTagReader.maximumTagBytes)
                if let tag = handle.exactBytes(at: body, count: count) { id3 = OwnAudioTagReader.id3v2Tags(of: OwnAudioBytes(tag)) }
            default:
                break
            }
            // A chunk of an odd length is followed by one byte of padding.
            position = body + length + length % 2
            guard position <= fileEnd else { break }
        }
        guard let sampleRate else { return nil }
        if let id3 { tags = id3.filling(from: tags) }
        let isAIFFC = header.holds("AIFC", at: 8)
        let ilbc = isAIFFC ? sound.flatMap { ilbcSound(at: $0.offset, length: $0.length, common: common) } : nil
        var markers: [AudioMarkerList.Marker] = []
        if let markChunk {
            guard let read = self.markers(inMarkChunk: markChunk.bytes, length: markChunk.length) else { return nil }
            markers = read
        }
        return Contents(sampleRate: sampleRate, markers: markers, tags: tags, ilbcSound: ilbc,
                        sampleForm: sampleForm(inCommon: common, isAIFFC: isAIFFC))
    }

    // MARK: - Reading the chunks

    /// The form of the whole numbers that `common`, a `COMM` chunk, gives the
    /// depth of: those of plain AIFF, and in AIFF-C those of its types "NONE"
    /// and "twos". Core Audio and FFmpeg both read "sowt" as 16 bits whatever
    /// the depth says, and every other type names its own form (FU58).
    private static func sampleForm(inCommon common: [UInt8], isAIFFC: Bool) -> AudioSampleForm? {
        guard !isAIFFC || ["NONE", "twos"].contains(where: { common.holds($0, at: commonLength) }) else { return nil }
        return AudioSampleForm(
            bits: Int(BigEndianBytes.uint16(common, at: sampleSizeOffset)), isFloat: false, bytesPerFrame: nil, channels: 1)
    }

    /// The iLBC packets that the `length` bytes of sound at `offset` are, when
    /// `common`, an AIFF-C file's `COMM` chunk, names that codec for one
    /// channel. What the chunk counts as sample frames are packets, as
    /// afconvert writes them and afinfo counts them, and their size is the
    /// one of iLBC's two that takes up the sound's bytes exactly; nil when
    /// neither does, and for a count of none.
    private static func ilbcSound(at offset: UInt64, length: UInt64, common: [UInt8]) -> ILBCSound? {
        guard common.holds("ilbc", at: commonLength), BigEndianBytes.uint16(common, at: 0) == 1 else { return nil }
        let count = UInt64(BigEndianBytes.uint32(common, at: 2))
        guard count > 0, let packet = ilbcPackets.first(where: { count * UInt64($0.bytes) == length }) else { return nil }
        return ILBCSound(offset: offset, length: length, bytesPerPacket: packet.bytes, framesPerPacket: packet.frames)
    }

    /// The markers of a `MARK` chunk, in their order; nil when the chunk is
    /// damaged: shorter than its count, a marker cut short, or more markers
    /// counted than its `length` could hold at their shortest. `chunk` is
    /// the chunk's first bytes, no more than `maxMarkChunkLength`, and no
    /// more than `AudioMarkerList.maximumMarkers` markers are read; a
    /// marker that the bytes read end inside of ends the list when the
    /// chunk itself is longer (it was cut by the cap, not by damage).
    static func markers(inMarkChunk chunk: [UInt8], length: UInt64) -> [AudioMarkerList.Marker]? {
        // `length` is the whole chunk's, so never less than the bytes read of it; a caller that says less is refused.
        guard chunk.count >= 2, length >= UInt64(chunk.count) else { return nil }
        let count = Int(BigEndianBytes.uint16(chunk, at: 0))
        // Each marker takes at least its header, a length byte, and a pad byte.
        guard UInt64(count) <= (length - 2) / UInt64(markerHeaderLength + 2) else { return nil }
        let wasCut = UInt64(chunk.count) < length
        var markers: [AudioMarkerList.Marker] = []
        var offset = 2
        for _ in 0..<min(count, AudioMarkerList.maximumMarkers) {
            guard offset + markerHeaderLength + 1 <= chunk.count else { return wasCut ? markers : nil }
            let frame = Double(BigEndianBytes.uint32(chunk, at: offset + 2))
            let nameLength = Int(chunk[offset + markerHeaderLength])
            let nameStart = offset + markerHeaderLength + 1
            guard nameStart + nameLength <= chunk.count else { return wasCut ? markers : nil }
            markers.append(AudioMarkerList.Marker(name: name(Array(chunk[nameStart..<(nameStart + nameLength)])), frame: frame))
            // A Pascal string's length byte and text are padded to an even count of bytes.
            offset = nameStart + nameLength + (nameLength + 1) % 2
        }
        return markers
    }

    /// A marker's name from the bytes of its Pascal string: UTF-8 when they
    /// are valid UTF-8, as today's writers store it, else Mac OS Roman, the
    /// encoding of the Macs the format was made for. (The specification
    /// says only "text"; this order is TextMouth's choice.)
    private static func name(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .macOSRoman) ?? ""
    }

    // MARK: - Bytes

    /// The number an 80-bit IEEE 754 extended value holds, as the `COMM`
    /// chunk stores its sample rate, whose ten bytes start at `offset` of
    /// `bytes`: a sign bit and 15 bits of exponent (biased by 16,383), then
    /// 64 bits of mantissa with its whole-number bit written out. Nil when
    /// the bytes run past the end; infinity and not-a-number come back as
    /// they are, for the caller to refuse.
    static func extended(_ bytes: [UInt8], at offset: Int) -> Double? {
        guard offset >= 0, offset + 10 <= bytes.count else { return nil }
        let signAndExponent = BigEndianBytes.uint16(bytes, at: offset)
        let mantissa = BigEndianBytes.uint64(bytes, at: offset + 2)
        let exponent = Int(signAndExponent & 0x7FFF)
        // An exponent of all ones is infinity or not-a-number.
        guard exponent != 0x7FFF else { return mantissa << 1 == 0 ? Double.infinity : Double.nan }
        // The mantissa counts from its top bit, 63 places above its last.
        let magnitude = Double(sign: .plus, exponent: exponent - 16_383 - 63, significand: Double(mantissa))
        return signAndExponent & 0x8000 == 0 ? magnitude : -magnitude
    }
}
