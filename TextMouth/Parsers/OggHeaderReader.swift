import Foundation

/// Reads an Ogg Vorbis, Ogg Opus, or Ogg FLAC file's stream facts (codec,
/// channels, sample rate, bits per sample for FLAC, duration) and tags from
/// the file's own bytes, with no Apple
/// audio API: since October 14, 2026 Ogg audio never reaches AVFoundation
/// or AudioToolbox in the app's process, so a hand-written reader is the only
/// way to learn an Ogg file's length and tags at import.
///
/// Everything is pure Swift over two bounded windows of the file (its start
/// and its end). Nothing here may trap or loop without a bound, whatever the
/// bytes are: every length is checked against what remains of the buffer, and
/// a page is accepted only if it lies wholly inside the buffer and its CRC
/// verifies (RFC 3533), so a stray "OggS" in audio data costs nothing.
package enum OggHeaderReader {
    /// The codecs this reader recognises.
    package enum Codec: Equatable, Sendable { case vorbis, opus, flac }

    /// The tags of the stream's comment packet; a field the file does not
    /// carry is empty.
    package struct Tags: Equatable, Sendable {
        package var title = "", artist = "", album = "", genre = "", date = ""
        /// The series, the book's number there, and the narrator (FR110,
        /// FR114), by `AudiobookTags`' rule.
        package var details = NamedDetails()
        /// The chapters its CHAPTERnnn comments list (FMT17), in their
        /// numbers' order, each with its CHAPTERnnnNAME (empty when it has
        /// none); see `chapters(in:)`.
        package var chapters: [NeroChapterReader.Chapter] = []
    }

    /// What the reader learns of a file.
    package struct Header: Equatable, Sendable {
        /// The stream's codec.
        package let codec: Codec
        /// The channel count, above 0.
        package let channels: Int
        /// The sample rate in hertz; for Opus always 48,000 (the decoder's rate).
        package let sampleRate: Double
        /// The bits in a sample of the source FLAC kept; nil for Vorbis and
        /// Opus, which keep no sample depth.
        package let bitsPerSample: Int?
        /// The stream's length in seconds: above 0 and at most `maximumDuration`.
        package let duration: TimeInterval
        /// The tags, empty when the comment packet is missing or too large.
        package let tags: Tags
    }

    /// How many bytes are read from the start of a file: its identification
    /// and comment packets.
    package static let headLength = 256 * 1024
    /// How many bytes are read from the end of a file: an Ogg page is at
    /// most 65,307 bytes, so this holds at least one whole last page.
    package static let tailLength = 70_000

    // MARK: - Limits

    /// The largest comment packet read; a larger one (cover art) gives empty tags.
    private static let maxPacketLength = 256 * 1024
    /// The most comments read from a comment packet.
    private static let maxComments = 1_000
    /// The most candidate pages, found by their "OggS", that may fail their
    /// checks while the tail is searched, which bounds the search's work.
    private static let maxRejectedCandidates = 256
    /// The most pages that complete audio packets without a granule position
    /// (contradicting the format) that are read to find a stream's first audio page.
    private static let maxAudioPagesWithoutGranule = 16
    /// The most samples (120 ms at 48,000 Hz) an Opus packet may hold (RFC 6716 3.2).
    private static let maxOpusPacketSamples = 5_760
    /// The Opus decoder's sample rate, whatever the file was recorded at.
    private static let opusSampleRate = 48_000.0
    /// How far (in seconds) a FLAC stream's last granule position and the
    /// total samples of its STREAMINFO may differ before the file is refused.
    private static let flacLengthTolerance = 1.0
    /// The length of a FLAC stream's first packet: the 13 bytes of mapping
    /// header and "fLaC", the 4-byte block header, and the 34-byte STREAMINFO.
    private static let flacIdentificationLength = 51
    /// The longest stream believed: a year. A granule position that claims more is
    /// corrupt, not audio, and refusing it keeps every later conversion of the
    /// length to whole seconds (`Int(seconds)`) from overflowing and trapping.
    package static let maximumDuration: TimeInterval = 365 * 24 * 3_600

    // MARK: - CRC

    /// The CRC-32 lookup table (polynomial 0x04C11DB7, most significant bit
    /// first), built once.
    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index) << 24
        for _ in 0..<8 {
            value = (value & 0x8000_0000) != 0 ? (value << 1) ^ 0x04C1_1DB7 : value << 1
        }
        return value
    }

    /// The CRC of an Ogg page, as the page header stores it: CRC-32 with
    /// polynomial 0x04C11DB7, initial value 0, no bit reflection and no final
    /// xor, over the whole page with the CRC field (bytes 22 to 25) read as
    /// zero, whatever those bytes hold.
    package static func crc<Bytes: Sequence>(of page: Bytes) -> UInt32 where Bytes.Element == UInt8 {
        var value: UInt32 = 0
        for (offset, byte) in page.enumerated() {
            let effective: UInt8 = (22..<26).contains(offset) ? 0 : byte
            value = (value << 8) ^ crcTable[Int((value >> 24) ^ UInt32(effective))]
        }
        return value
    }

    // MARK: - Reading a file

    /// The header of the Ogg Vorbis, Opus, or FLAC file at `url`, read from
    /// its first `headLength` and last `tailLength` bytes only; nil when it
    /// is not a regular, readable Ogg file of one of those codecs.
    package static func read(at url: URL) -> Header? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let headData = try? handle.read(upToCount: headLength) else { return nil }
        // The tail starts `tailLength` bytes before the end (or at the start
        // of a shorter file, which is then read whole).
        let tailStart = UInt64(max(0, size - tailLength))
        guard (try? handle.seek(toOffset: tailStart)) != nil,
              let tailData = try? handle.read(upToCount: tailLength) else { return nil }
        // Copy into zero-based arrays: a Data slice's indices need not start at 0.
        return parse(head: [UInt8](headData), tail: [UInt8](tailData))
    }

    /// The header of an Ogg file from `head`, its first bytes, and `tail`, its
    /// last bytes (the two may overlap, and for a short file are both the
    /// whole file); nil when they are not a whole Ogg Vorbis, Opus, or FLAC
    /// stream's start and end. Pure: it reads nothing but the two arrays.
    package static func parse(head: [UInt8], tail: [UInt8]) -> Header? {
        guard let start = streamStart(in: head),
              let granule = lastGranule(in: tail, serial: start.serial) else { return nil }

        // The stream's length from the last page that ends a packet, less the
        // granule the stream starts at (see `StreamStart.startOffset`). An
        // offset past the last granule contradicts the file, so it is ignored.
        let offset = start.startOffset <= granule ? start.startOffset : 0
        let seconds: Double
        switch start.codec {
        case .vorbis:
            seconds = Double(granule - offset) / start.sampleRate
        case .opus:
            // The first `preSkip` samples are the decoder's warm-up.
            seconds = Double(max(0, granule - offset - Int64(start.preSkip))) / opusSampleRate
        case .flac:
            seconds = Double(granule) / start.sampleRate
        }
        guard seconds.isFinite, seconds > 0, seconds <= maximumDuration else { return nil }

        // FLAC's STREAMINFO also states the stream's length (0 when unknown):
        // a file whose two statements differ by more than a second contradicts
        // itself, so it is refused rather than believed either way.
        if start.codec == .flac, start.totalSamples > 0,
           abs(Double(start.totalSamples) / start.sampleRate - seconds) > flacLengthTolerance { return nil }

        return Header(codec: start.codec, channels: start.channels, sampleRate: start.sampleRate,
                      bitsPerSample: start.bitsPerSample, duration: seconds, tags: start.tags)
    }

    // MARK: - Pages

    /// One Ogg page that passed every check.
    private struct Page {
        /// The header-type flags: 0x01 continued packet, 0x02 first page.
        let type: UInt8
        /// The granule position; -1 means no packet ends on the page.
        let granule: Int64
        /// The serial number of the page's logical stream.
        let serial: UInt32
        /// The lacing values, one per segment.
        let lacing: [UInt8]
        /// Where the page's payload starts in the buffer.
        let payloadStart: Int
        /// The index just past the page in the buffer.
        let end: Int
    }

    /// A little-endian unsigned integer of type `T` at `index` in `bytes`;
    /// nil when it does not wholly lie inside the buffer.
    private static func littleEndian<T: FixedWidthInteger & UnsignedInteger>(
        _ bytes: [UInt8], at index: Int, as type: T.Type = T.self
    ) -> T? {
        let size = MemoryLayout<T>.size
        guard index >= 0, index <= bytes.count, bytes.count - index >= size else { return nil }
        var value: T = 0
        // Most significant byte first, so each earlier byte is shifted up.
        for offset in (0..<size).reversed() {
            value = (value << 8) | T(bytes[index + offset])
        }
        return value
    }

    /// Whether "OggS" starts at `index` in `bytes`.
    private static func hasMagic(_ bytes: [UInt8], at index: Int) -> Bool {
        index >= 0 && index <= bytes.count && bytes.count - index >= 4
            && Array(bytes[index..<(index + 4)]) == [0x4F, 0x67, 0x67, 0x53]
    }

    /// The page starting at `index` in `bytes`, or nil when there is no
    /// valid one: no "OggS", a version other than 0, no segments, a header or
    /// payload that runs past the buffer, or a CRC that does not verify.
    private static func page(in bytes: [UInt8], at index: Int) -> Page? {
        guard hasMagic(bytes, at: index), bytes.count - index >= 27,
              bytes[index + 4] == 0,                                // version
              let granuleBits = littleEndian(bytes, at: index + 6, as: UInt64.self),
              let serial = littleEndian(bytes, at: index + 14, as: UInt32.self),
              let storedCRC = littleEndian(bytes, at: index + 22, as: UInt32.self) else { return nil }

        let segmentCount = Int(bytes[index + 26])
        let headerLength = 27 + segmentCount
        guard segmentCount > 0, bytes.count - index >= headerLength else { return nil }
        let lacing = Array(bytes[(index + 27)..<(index + headerLength)])
        // At most 255 segments of at most 255 bytes: no overflow.
        let payloadLength = lacing.reduce(0) { $0 + Int($1) }
        guard bytes.count - index - headerLength >= payloadLength else { return nil }

        let end = index + headerLength + payloadLength
        guard crc(of: bytes[index..<end]) == storedCRC else { return nil }
        return Page(type: bytes[index + 5], granule: Int64(bitPattern: granuleBits), serial: serial,
                    lacing: lacing, payloadStart: index + headerLength, end: end)
    }

    /// The granule position of the last page of stream `serial` in `tail`
    /// that ends a packet (a granule of 0 or more); nil when there is none.
    /// `tail` may begin in the middle of a page, so it is searched for
    /// "OggS" and each candidate is checked, with a bound on the failures.
    private static func lastGranule(in tail: [UInt8], serial: UInt32) -> Int64? {
        var found: Int64?
        var index = 0
        var rejected = 0
        while index < tail.count {
            // The next candidate: a byte that starts "OggS". Bytes that only
            // look like it are passed over without counting as failures.
            guard let candidate = tail[index...].firstIndex(of: 0x4F) else { break }
            guard hasMagic(tail, at: candidate) else {
                index = candidate + 1
                continue
            }
            if let page = page(in: tail, at: candidate) {
                if page.serial == serial, page.granule >= 0 { found = page.granule }
                index = page.end
            } else {
                rejected += 1
                if rejected > maxRejectedCandidates { break }
                index = candidate + 1
            }
        }
        return found
    }

    // MARK: - Packets

    /// Joins the segments of one logical stream's pages into packets. A
    /// packet ends at the first lacing value below 255; 255 continues into
    /// the next segment, and into the next page, whose type then has 0x01.
    private struct PacketAssembler {
        /// The bytes of the packet in progress.
        private var current: [UInt8] = []
        /// Whether a packet is in progress, ended by no lacing value yet.
        private var inProgress = false

        /// Takes `page`, of `bytes`, and returns the packets it completes;
        /// nil when the page contradicts the packets so far (a continuation
        /// of nothing, or a packet left unfinished) or a packet outgrows
        /// `maxPacketLength`.
        mutating func feed(_ page: Page, of bytes: [UInt8]) -> [[UInt8]]? {
            let continues = page.type & 0x01 != 0
            guard continues == inProgress else { return nil }

            var completed: [[UInt8]] = []
            var position = page.payloadStart
            for value in page.lacing {
                let length = Int(value)
                current.append(contentsOf: bytes[position..<(position + length)])
                position += length
                guard current.count <= OggHeaderReader.maxPacketLength else { return nil }
                if value < 255 {
                    completed.append(current)
                    current = []
                    inProgress = false
                } else {
                    inProgress = true
                }
            }
            return completed
        }
    }

    // MARK: - The stream's start

    /// What the first packets of a stream tell.
    private struct StreamStart {
        let serial: UInt32
        let codec: Codec
        let channels: Int
        let sampleRate: Double
        /// The Opus pre-skip, in 48,000 Hz samples; 0 for Vorbis and FLAC.
        let preSkip: Int
        /// FLAC's bits per sample; nil for the other codecs.
        let bitsPerSample: Int?
        /// FLAC's total samples as its STREAMINFO states them; 0 when the
        /// stream's length is unknown, and for the other codecs.
        let totalSamples: Int64
        let tags: Tags
        /// The granule position the stream starts at: 0 for a stream that
        /// begins at the start of its recording, more for one cut from a
        /// longer stream (a live broadcast joined an hour in). 0 too when it
        /// cannot be read, which is the length from the last granule alone.
        let startOffset: Int64
    }

    /// A stream's packets from its first page to its first audio page.
    private struct StreamLead {
        /// Every packet completed on those pages, in order: the header
        /// packets, then the audio packets.
        var packets: [[UInt8]] = []
        /// The granule position of the first page that completes an audio
        /// packet; nil when no such page lies inside the buffer.
        var firstAudioGranule: Int64?
    }

    /// The first packet that ends on `page`, a first ("start of stream")
    /// page, taken from `bytes`: the payload up to the first lacing value
    /// below 255. Nil when no packet ends on the page (every lacing value is
    /// 255, so the packet runs on) or the page continues an earlier packet.
    private static func firstPacket(on page: Page, of bytes: [UInt8]) -> [UInt8]? {
        guard page.type & 0x01 == 0 else { return nil }
        var length = 0
        for value in page.lacing {
            length += Int(value)
            // The page was checked to hold its whole payload, so this range is inside `bytes`.
            if value < 255 { return Array(bytes[page.payloadStart..<(page.payloadStart + length)]) }
        }
        return nil
    }

    /// The serial of the Vorbis, Opus, or FLAC stream among the leading
    /// start-of-stream pages of `head`, with the format its identification
    /// packet declares. A multiplexed file begins with one such page per
    /// stream (RFC 3533 section 4), and an Ogg Skeleton stream's "fishead"
    /// may come first, so the first page's stream is not necessarily the
    /// audio: the walk goes on while pages have the start flag (a page that
    /// fails its checks ends it, keeping what was found), tries each new
    /// serial's first packet, and takes the first that `identify` accepts.
    /// Nil when the first page lacks the start flag or no leading stream is
    /// Vorbis, Opus, or FLAC (Speex, Theora, an unknown codec).
    private static func audioStream(in head: [UInt8]) -> (serial: UInt32, format: Identification)? {
        var seen = Set<UInt32>()
        var index = 0
        while let current = page(in: head, at: index), current.type & 0x02 != 0 {
            // Two start pages of one serial count once.
            if seen.insert(current.serial).inserted,
               let packet = firstPacket(on: current, of: head),
               let format = identify(packet) {
                return (current.serial, format)
            }
            index = current.end
        }
        return nil
    }

    /// The packets of stream `serial` in `head`, from the first page through
    /// its first audio page: the page, after the `headerCount` header packets,
    /// that completes an audio packet with a granule position of 0 or more
    /// (a page that completes one without a granule contradicts the format;
    /// its packets are kept, up to `maxAudioPagesWithoutGranule` such pages).
    /// The pages of other streams are passed over. Reading stops at the first
    /// page that fails its checks or contradicts the packets so far, keeping
    /// the packets completed until then.
    private static func lead(of serial: UInt32, headerCount: Int, in head: [UInt8]) -> StreamLead {
        var lead = StreamLead()
        var assembler = PacketAssembler()
        var pagesWithoutGranule = 0
        var index = 0
        while let current = page(in: head, at: index) {
            index = current.end
            guard current.serial == serial else { continue }
            guard let completed = assembler.feed(current, of: head) else { break }
            lead.packets += completed

            // A page completes an audio packet when it completes any packet
            // and the packets so far outnumber the headers.
            guard !completed.isEmpty, lead.packets.count > headerCount else { continue }
            if current.granule >= 0 {
                lead.firstAudioGranule = current.granule
                break
            }
            pagesWithoutGranule += 1
            if pagesWithoutGranule >= maxAudioPagesWithoutGranule { break }
        }
        return lead
    }

    /// The Vorbis, Opus, or FLAC stream among the leading pages of `head`: its
    /// codec and format from its first packet, its tags from its second (for
    /// FLAC, from whichever header packet is the comment block), and where it
    /// starts from its first audio page; nil when no leading stream is one of
    /// those (see `audioStream(in:)`). The tags are empty when the
    /// comment packet is missing, spans past `head`, or is larger than
    /// `maxPacketLength`; the start offset is 0 when it cannot be read.
    private static func streamStart(in head: [UInt8]) -> StreamStart? {
        guard let (serial, format) = audioStream(in: head) else { return nil }

        // A FLAC stream that does not count its headers is read to the end of
        // `head` (bounded), and its header packets are found by their last flag.
        let lead = lead(of: serial, headerCount: format.headerPackets ?? Int.max, in: head)
        let tags: Tags
        if format.codec == .flac {
            tags = flacTags(in: lead.packets, headerPackets: format.headerPackets)
        } else {
            tags = lead.packets.count >= 2 ? parseTags(lead.packets[1], codec: format.codec) : Tags()
        }
        return StreamStart(serial: serial, codec: format.codec, channels: format.channels,
                           sampleRate: format.sampleRate, preSkip: format.preSkip,
                           bitsPerSample: format.bitsPerSample, totalSamples: format.totalSamples, tags: tags,
                           startOffset: startOffset(of: lead, codec: format.codec))
    }

    /// The granule position at which the stream whose packets are `lead`
    /// starts: that of its first audio page less the samples the page's
    /// packets produce (the stream's own samples before it), never below 0.
    /// This is how libvorbisfile (`_initial_pcmoffset`) and opusfile
    /// (`op_find_initial_pcm_offset`) read a stream cut from a longer one.
    /// 0 when anything cannot be read, which is a normal stream's offset.
    private static func startOffset(of lead: StreamLead, codec: Codec) -> Int64 {
        guard let granule = lead.firstAudioGranule else { return 0 }
        let samples: Int64?
        switch codec {
        case .opus: samples = opusSamples(ofAudio: lead.packets.dropFirst(2))
        case .vorbis: samples = vorbisSamples(of: lead.packets)
        // A FLAC stream's granule counts samples from its start; its length
        // is the last granule, with no offset (the STREAMINFO cross-checks it).
        case .flac: return 0
        }
        guard let samples else { return 0 }
        // Both are 0 or more, so the subtraction cannot overflow.
        return max(0, granule - samples)
    }

    /// The offset `startOffset(of:codec:)` finds for the stream at the start
    /// of `head` (0 when it has no stream or the offset cannot be read).
    /// Internal so that tests can assert it.
    package static func streamStartOffset(inHead head: [UInt8]) -> Int64 {
        streamStart(in: head)?.startOffset ?? 0
    }

    // MARK: - Samples in packets

    /// The samples (at 48,000 Hz) in `packets`, Opus audio packets; nil when
    /// any is invalid (RFC 6716 3.4).
    private static func opusSamples(ofAudio packets: ArraySlice<[UInt8]>) -> Int64? {
        var total: Int64 = 0
        for packet in packets {
            guard let samples = opusSamples(in: packet) else { return nil }
            total += Int64(samples)
        }
        return total
    }

    /// The samples (at 48,000 Hz) one Opus packet holds: its frame size from
    /// the TOC byte (RFC 6716 3.1) times its frame count (3.2). Nil for an
    /// empty packet, a code 3 packet of no frames, or one over 120 ms.
    private static func opusSamples(in packet: [UInt8]) -> Int? {
        guard let toc = packet.first else { return nil }
        // The frame size: 2.5, 5, 10, 20, 40, 60 ms are 120, 240, 480, 960, 1920, 2880 samples.
        let config = Int(toc >> 3)
        let frameSamples: Int
        switch config {
        case 0..<12: frameSamples = [480, 960, 1_920, 2_880][config & 3]    // SILK: 10, 20, 40, 60 ms
        case 12..<16: frameSamples = [480, 960][config & 1]                 // hybrid: 10, 20 ms
        default: frameSamples = [120, 240, 480, 960][config & 3]            // CELT: 2.5, 5, 10, 20 ms
        }
        // The frame count: 1, 2, 2, or (code 3) the low six bits of the next byte.
        let frames: Int
        switch toc & 0x03 {
        case 0: frames = 1
        case 1, 2: frames = 2
        default:
            guard packet.count > 1 else { return nil }
            frames = Int(packet[1] & 0x3F)
        }
        let samples = frames * frameSamples
        return frames > 0 && samples <= maxOpusPacketSamples ? samples : nil
    }

    /// The samples (at the stream's rate) the audio packets of a Vorbis
    /// stream produce, given all its packets (three headers, then audio); nil
    /// when a block size, the modes or a packet cannot be read. Each audio
    /// packet gives a quarter of its own block size plus a quarter of the
    /// previous packet's (Vorbis I 4.3.8), and the first gives none: it only
    /// primes the decoder (1.3.2).
    private static func vorbisSamples(of packets: [[UInt8]]) -> Int64? {
        guard packets.count > 3,
              let sizes = vorbisBlockSizes(in: packets[0]),
              let modeIsLong = vorbisModes(in: packets[2]) else { return nil }
        // The mode number is `ilog(mode_count - 1)` bits (4.3.1).
        let modeBits = (modeIsLong.count - 1).bitWidth - (modeIsLong.count - 1).leadingZeroBitCount

        var total: Int64 = 0
        var previous: Int?
        for packet in packets.dropFirst(3) {
            // Bit 0 is the packet type, 0 for audio; the mode number follows.
            guard let first = packet.first, first & 1 == 0,
                  let mode = bits(packet, at: 1, count: modeBits), Int(mode) < modeIsLong.count else { return nil }
            let size = modeIsLong[Int(mode)] ? sizes.long : sizes.short
            if let previous { total += Int64(previous + size) / 4 }
            previous = size
        }
        return total
    }

    /// The two block sizes, in samples, of a Vorbis identification packet:
    /// byte 28 holds `blocksize_0` in its low nibble and `blocksize_1` in its
    /// high nibble, each a power of two exponent (Vorbis I 4.2.2). Nil unless
    /// both exponents are in 6 to 13 and the first is not above the second.
    private static func vorbisBlockSizes(in identification: [UInt8]) -> (short: Int, long: Int)? {
        guard identification.count > 28 else { return nil }
        let short = Int(identification[28] & 0x0F), long = Int(identification[28] >> 4)
        guard (6...13).contains(short), (6...13).contains(long), short <= long else { return nil }
        return (1 << short, 1 << long)
    }

    /// Whether each mode of a Vorbis setup packet uses the long block size, in
    /// mode order; nil when the modes cannot be found. The modes end the
    /// setup header (4.2.4): `mode_count - 1` in 6 bits, then per mode a
    /// block flag bit, 16 bits of window type and 16 of transform type (both
    /// 0), and 8 bits of mapping, then the framing bit, the last bit set in
    /// the packet. What precedes them is of unknown length, so they are found
    /// backwards from the framing bit as ffmpeg's Vorbis parser does: the
    /// largest count whose count field and mode records all read back
    /// consistently (a smaller count can fit by chance, a larger rarely).
    private static func vorbisModes(in setup: [UInt8]) -> [Bool]? {
        let signature: [UInt8] = [0x05] + Array("vorbis".utf8)
        guard hasPrefix(setup, signature: signature),
              let lastByte = setup.lastIndex(where: { $0 != 0 }) else { return nil }
        // The framing bit: the highest set bit of the last nonzero byte.
        let framing = lastByte * 8 + (UInt8.bitWidth - 1 - setup[lastByte].leadingZeroBitCount)

        for count in stride(from: 64, through: 1, by: -1) {
            // Each mode record is 1 + 16 + 16 + 8 = 41 bits, and the count field is 6 bits.
            let firstMode = framing - 41 * count
            guard firstMode - 6 >= signature.count * 8,
                  bits(setup, at: firstMode - 6, count: 6) == UInt32(count - 1) else { continue }
            var modeIsLong: [Bool] = []
            for mode in 0..<count {
                let record = firstMode + 41 * mode
                guard let flag = bits(setup, at: record, count: 1),
                      bits(setup, at: record + 1, count: 16) == 0,
                      bits(setup, at: record + 17, count: 16) == 0 else { break }
                modeIsLong.append(flag == 1)
            }
            if modeIsLong.count == count { return modeIsLong }
        }
        return nil
    }

    /// `count` bits (at most 32) of `bytes` from bit `position`, as Vorbis
    /// packs them: bit 0 is the least significant bit of byte 0, and the
    /// first bit read is the least significant of the value. Nil when they
    /// do not wholly lie inside `bytes`.
    private static func bits(_ bytes: [UInt8], at position: Int, count: Int) -> UInt32? {
        guard position >= 0, count >= 0, count <= 32, position <= bytes.count * 8 - count else { return nil }
        var value: UInt32 = 0
        for offset in 0..<count {
            let bit = position + offset
            value |= UInt32((bytes[bit / 8] >> UInt8(bit % 8)) & 1) << UInt32(offset)
        }
        return value
    }

    /// What a stream's identification packet declares.
    private struct Identification {
        let codec: Codec
        let channels: Int
        let sampleRate: Double
        /// The Opus pre-skip, in 48,000 Hz samples; 0 for Vorbis and FLAC.
        var preSkip = 0
        /// FLAC's bits per sample; nil for the other codecs.
        var bitsPerSample: Int?
        /// FLAC's total samples; 0 when unknown, and for the other codecs.
        var totalSamples: Int64 = 0
        /// How many packets are headers, the identification packet included;
        /// nil when the stream does not say (a FLAC header count of 0).
        var headerPackets: Int?
    }

    /// The codec, channel count, sample rate, and the rest an identification
    /// packet declares; nil for any other kind of packet (Speex, Theora, and
    /// so on) or a nonsensical value.
    private static func identify(_ packet: [UInt8]) -> Identification? {
        if hasPrefix(packet, signature: [0x01] + Array("vorbis".utf8)) {
            // 0x01 "vorbis", version (UInt32, 0), channels (byte), sample rate (UInt32).
            guard littleEndian(packet, at: 7, as: UInt32.self) == 0,
                  packet.count > 11, packet[11] > 0,
                  let rate = littleEndian(packet, at: 12, as: UInt32.self), rate > 0 else { return nil }
            // Vorbis has three header packets (identification, comment, setup).
            return Identification(codec: .vorbis, channels: Int(packet[11]), sampleRate: Double(rate),
                                  headerPackets: 3)
        }
        if hasPrefix(packet, signature: Array("OpusHead".utf8)) {
            // "OpusHead", version (byte, high nibble 0), channels (byte), pre-skip (UInt16).
            guard packet.count > 9, packet[8] & 0xF0 == 0, packet[9] > 0,
                  let preSkip = littleEndian(packet, at: 10, as: UInt16.self) else { return nil }
            // Opus has two (head, tags).
            return Identification(codec: .opus, channels: Int(packet[9]), sampleRate: opusSampleRate,
                                  preSkip: Int(preSkip), headerPackets: 2)
        }
        return identifyFLAC(packet)
    }

    /// The facts of an Ogg FLAC stream's first packet (xiph.org/flac/ogg_mapping.html):
    /// 0x7F "FLAC", the mapping's major and minor version (bytes), a 16-bit
    /// big-endian count of the header packets after this one (0: unknown),
    /// "fLaC", then the STREAMINFO metadata block, a 4-byte block header (type
    /// 0, length 34) and the block itself. Bit by bit, from STREAMINFO's byte
    /// 10 (the packet's byte 27): the sample rate (20 bits), the channel count
    /// less one (3), the bits per sample less one (5), and the total samples
    /// (36). Nil for any other packet, a major version other than 1, a block
    /// that is not STREAMINFO, or a sample rate of 0.
    private static func identifyFLAC(_ packet: [UInt8]) -> Identification? {
        guard hasPrefix(packet, signature: [0x7F] + Array("FLAC".utf8)),
              packet.count >= flacIdentificationLength,
              packet[5] == 1,                                          // the mapping's major version
              Array(packet[9..<13]) == Array("fLaC".utf8),
              packet[13] & 0x7F == 0,                                  // STREAMINFO (the last flag is ignored)
              packet[14] == 0, packet[15] == 0, packet[16] == 34 else { return nil }

        let rate = (Int(packet[27]) << 12) | (Int(packet[28]) << 4) | Int(packet[29] >> 4)
        // The channel count is 1 or more, as it is stored less one.
        let channels = Int((packet[29] >> 1) & 0x07) + 1
        let bits = ((Int(packet[29] & 0x01) << 4) | Int(packet[30] >> 4)) + 1
        // 36 bits: the low nibble of byte 30, then bytes 31 to 34.
        let total = (Int64(packet[30] & 0x0F) << 32) | (Int64(packet[31]) << 24)
            | (Int64(packet[32]) << 16) | (Int64(packet[33]) << 8) | Int64(packet[34])
        guard rate > 0 else { return nil }

        // The count of header packets after this one, or nil when it is 0.
        let declared = (Int(packet[7]) << 8) | Int(packet[8])
        return Identification(codec: .flac, channels: channels, sampleRate: Double(rate),
                              bitsPerSample: bits, totalSamples: total,
                              headerPackets: declared > 0 ? declared + 1 : nil)
    }

    /// Whether `bytes` begin with `signature`.
    private static func hasPrefix(_ bytes: [UInt8], signature: [UInt8]) -> Bool {
        bytes.count >= signature.count && Array(bytes[0..<signature.count]) == signature
    }

    // MARK: - Tags

    /// The tags of an Ogg FLAC stream, from its `packets` (the identification
    /// packet first): the VORBIS_COMMENT block among the header packets after
    /// it. Those are `headerPackets` less the identification packet when the
    /// stream counts them, otherwise as many as precede the one whose block
    /// header is marked last (high bit of its first byte); an audio frame's
    /// sync code has that bit too, so the search ends there at the latest.
    /// Empty tags when there is no comment block.
    private static func flacTags(in packets: [[UInt8]], headerPackets: Int?) -> Tags {
        let limit = headerPackets.map { $0 - 1 } ?? Int.max
        for packet in packets.dropFirst().prefix(limit) {
            guard let first = packet.first else { break }
            if first & 0x7F == 4 { return parseTags(packet, codec: .flac) }
            if first & 0x80 != 0 { break }
        }
        return Tags()
    }

    /// The tags of a stream's comment packet: its signature (Vorbis `0x03
    /// "vorbis"`, Opus `"OpusTags"`; for FLAC the metadata block's 4-byte
    /// header, type 4 and a 24-bit length, which also bounds the comments),
    /// the vendor string, then the comments, each a length and a UTF-8
    /// `NAME=value`. Names match case-insensitively and the
    /// first of a name wins; at most `maxComments` are read, and reading
    /// stops at the first inconsistent length, keeping what was read.
    private static func parseTags(_ whole: [UInt8], codec: Codec) -> Tags {
        // The comments' bytes after the signature, and how long the signature is.
        let packet: [UInt8]
        let signatureLength: Int
        switch codec {
        case .vorbis, .opus:
            let signature = codec == .vorbis ? [0x03] + Array("vorbis".utf8) : Array("OpusTags".utf8)
            guard hasPrefix(whole, signature: signature) else { return Tags() }
            packet = whole
            signatureLength = signature.count
        case .flac:
            // A VORBIS_COMMENT block (type 4) whose declared length lies inside the packet.
            guard whole.count >= 4, whole[0] & 0x7F == 4 else { return Tags() }
            let length = (Int(whole[1]) << 16) | (Int(whole[2]) << 8) | Int(whole[3])
            guard length <= whole.count - 4 else { return Tags() }
            packet = Array(whole[4..<(4 + length)])
            signatureLength = 0
        }

        /// The length-prefixed block at `index` and the index after it.
        func block(at index: Int) -> (bytes: ArraySlice<UInt8>, next: Int)? {
            guard let length = littleEndian(packet, at: index, as: UInt32.self) else { return nil }
            let start = index + 4
            guard Int(length) <= packet.count - start else { return nil }
            return (packet[start..<(start + Int(length))], start + Int(length))
        }

        // The vendor string, then the comment count.
        guard let vendor = block(at: signatureLength),
              let count = littleEndian(packet, at: vendor.next, as: UInt32.self) else { return Tags() }
        var index = vendor.next + 4

        var values: [String: String] = [:]
        // Every comment, for the details: a name given again is another narrator's.
        var texts: [AudiobookTags.Tag] = []
        for _ in 0..<min(Int(count), maxComments) {
            guard let comment = block(at: index) else { break }
            index = comment.next
            // NAME=value: a comment with no "=" is skipped.
            guard let equals = comment.bytes.firstIndex(of: 0x3D) else { continue }
            let name = String(decoding: comment.bytes[comment.bytes.startIndex..<equals], as: UTF8.self)
                .uppercased()
            let value = String(decoding: comment.bytes[(equals + 1)...], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if values[name] == nil { values[name] = value }
            texts.append((name, value))
        }

        // The artist is ARTIST, else PERFORMER.
        let artist = values["ARTIST"].flatMap { $0.isEmpty ? nil : $0 } ?? values["PERFORMER"] ?? ""
        return Tags(title: values["TITLE"] ?? "", artist: artist, album: values["ALBUM"] ?? "",
                    genre: values["GENRE"] ?? "", date: values["DATE"] ?? "",
                    details: AudiobookTags.details(of: texts, author: artist), chapters: chapters(in: values))
    }

    // MARK: - Chapters (FMT17)

    /// The chapters that `values`, a comment packet's comments by their
    /// names in capitals, list by the Vorbis comment chapter extension
    /// (xiph.org's Chapter Extension, as its 2012 revision on vorbis-dev
    /// settled it): `CHAPTER001=00:00:00.000` gives a chapter's start and
    /// `CHAPTER001NAME=Prologue` its title, with no end. A number of any
    /// count of digits is read, a start and a name being paired by the
    /// number's value; a start that is no time leaves its chapter out, and
    /// a name without a start names nothing. In the numbers' order; empty
    /// for a stream with no chapter comments.
    package static func chapters(in values: [String: String]) -> [NeroChapterReader.Chapter] {
        var starts: [Int: TimeInterval] = [:]
        var names: [Int: String] = [:]
        let prefix = "CHAPTER"
        for (name, value) in values where name.hasPrefix(prefix) {
            var rest = name.dropFirst(prefix.count)
            let isName = rest.hasSuffix("NAME")
            if isName { rest = rest.dropLast(4) }
            // Digits alone, and few enough to be a number.
            guard !rest.isEmpty, rest.count <= 9, rest.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(rest) else { continue }
            if isName {
                names[number] = value
            } else if let start = chapterStart(value) {
                starts[number] = start
            }
        }
        return starts.keys.sorted().compactMap { number in
            starts[number].map { NeroChapterReader.Chapter(title: names[number] ?? "", start: $0) }
        }
    }

    /// The seconds a chapter comment's time gives: `HH:MM:SS.mmm`, the hours
    /// in any count of digits, or `MM:SS.mmm`, the fraction of any length or
    /// none; minutes and seconds below 60. Nil for anything else.
    package static func chapterStart(_ text: String) -> TimeInterval? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let last = parts.last else { return nil }
        /// A whole number of ASCII digits, at most `width` of them.
        func whole(_ part: Substring, width: Int) -> Int? {
            guard !part.isEmpty, part.count <= width, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        let secondsParts = last.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let seconds = whole(secondsParts[0], width: 2), seconds < 60 else { return nil }
        var fraction: TimeInterval = 0
        if secondsParts.count == 2 {
            // Every digit is checked; the first nine are enough for a time.
            let digits = secondsParts[1]
            guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            let kept = digits.prefix(9)
            fraction = Double(Int(kept) ?? 0) / pow(10, Double(kept.count))
        }
        guard let minutes = whole(parts[parts.count - 2], width: 2), minutes < 60 else { return nil }
        let hours = parts.count == 3 ? whole(parts[0], width: 6) : 0
        guard let hours else { return nil }
        return Double(hours * 3_600 + minutes * 60 + seconds) + fraction
    }
}
