import AVFoundation
import CryptoKit
import TextMouthExport

/// Writes one FLAC file (FMT39). Core Audio's own FLAC encoder makes the
/// frames except for a recording too short for one packet. Core Audio's
/// FLAC files have no tags, and adding them afterwards would mean copying
/// the whole file. Write "fLaC", STREAMINFO, the Vorbis comment block
/// and any PICTURE (`FLACTag`) before the frames. Only `finish()` knows enough to fill in
/// the length and checksum in STREAMINFO (RFC 9639).
///
/// The checksum is the MD5 of the samples, which any FLAC program can check a
/// file against.
///
/// One encoder writes one file, from one task at a time. A file it does not
/// finish, as when encoding fails or is cancelled, is removed when the encoder
/// goes, as `MP3Encoder`'s is.
final class FLACEncoder {
    /// The depths of samples Core Audio's encoder takes, in bits (measured on
    /// macOS 27: it refuses 32).
    static let bitDepths = [16, 24]
    /// The most channels a FLAC file has.
    static let maximumChannels = 8
    /// The size of the STREAMINFO block, without its header.
    private static let streamInfoSize = 34

    /// How samples are handed over: packed integers, interleaved.
    private let input: AVAudioFormat
    /// Core Audio's encoder.
    private let converter: AVAudioConverter
    /// Its output, reused for every call.
    private let output: AVAudioCompressedBuffer
    /// The file being written.
    private let file: FileHandle
    /// Where the file is, to remove it when it is not finished.
    private let url: URL
    /// Speech knows the chapter titles at open, but fills in the times at
    /// close. The comment and a padding block together keep their length.
    private let pendingComment: (tag: FLACTag, capacity: Int)?
    /// The checksum of the samples so far.
    private var checksum = Insecure.MD5()
    /// How many frames of sound were handed over.
    private(set) var framesEncoded: Int64 = 0
    /// Only until the first complete packet, when Core Audio can take over.
    private var firstBlock = Data()
    /// The sizes of the smallest and the largest FLAC frame so far, in bytes.
    private var frameSizes: ClosedRange<Int>?
    /// Whether `finish()` completed.
    private var isFinished = false
    /// How many frames of sound each FLAC frame holds but the last.
    private var framesInAFLACFrame: Int { Int(output.format.streamDescription.pointee.mFramesPerPacket) }

    /// An encoder writing a new FLAC file at `url`, replacing any there, of
    /// sound at `sampleRate` in `channels` channels, each sample an integer of
    /// `bitsPerSample` bits, with the tags `tag`.
    /// - Throws: `AudioEditError.renderFailed`; nothing is left at `url` then.
    init(
        writingTo url: URL, sampleRate: Double, channels: Int, bitsPerSample: Int,
        tag: FLACTag, measuringChapters: Bool = false
    ) throws {
        // Validate the values before narrowing them for Core Audio and the
        // 20-bit sample rate in STREAMINFO.
        guard Self.bitDepths.contains(bitsPerSample), (1...Self.maximumChannels).contains(channels),
              (1...1_048_575).contains(sampleRate.rounded()) else {
            throw AudioEditError.renderFailed("invalid FLAC input format") // l10n: no (debug log)
        }
        var pcm = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * bitsPerSample / 8),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * bitsPerSample / 8),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: UInt32(bitsPerSample),
            mReserved: 0
        )
        var flac = AudioStreamBasicDescription()
        flac.mSampleRate = sampleRate
        flac.mFormatID = kAudioFormatFLAC
        flac.mFormatFlags = bitsPerSample == 24 ? kAppleLosslessFormatFlag_24BitSourceData : kAppleLosslessFormatFlag_16BitSourceData
        flac.mChannelsPerFrame = UInt32(channels)
        // More than two channels need a layout: each on its own, in order.
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels))
        // Core Audio fills in how many frames of sound a FLAC frame holds.
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &flac) == noErr,
              let input = channels > 2 ? AVAudioFormat(streamDescription: &pcm, channelLayout: layout) : AVAudioFormat(streamDescription: &pcm),
              let encoded = channels > 2 ? AVAudioFormat(streamDescription: &flac, channelLayout: layout) : AVAudioFormat(streamDescription: &flac),
              let converter = AVAudioConverter(from: input, to: encoded), converter.maximumOutputPacketSize > 0,
              (16...65_535).contains(encoded.streamDescription.pointee.mFramesPerPacket) else {
            throw AudioEditError.renderFailed("no FLAC encoder for \(sampleRate) Hz, \(channels) channels, \(bitsPerSample) bits") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        let comment = tag.encoded()
        guard comment.count < 1 << 24 else {
            throw AudioEditError.renderFailed("the FLAC tags are too long") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        // The first block's length and checksum stay zero, unknown, until the end.
        var start = Data("fLaC".utf8) + Self.blockHeader(0, size: Self.streamInfoSize) + Data(count: Self.streamInfoSize)
        if measuringChapters {
            // The hour field can grow past two digits. Even at 1 Hz the
            // 36-bit sample count fits in eight hour digits. Reserve both
            // four-byte headers and use any spare bytes as FLAC padding.
            let capacity = comment.count + 6 * min(tag.chapters.count, FLACTag.maximumChapters)
            pendingComment = (tag, capacity)
            start += Data(count: capacity + 8)
        } else {
            pendingComment = nil
            start += Self.blockHeader(4, size: comment.count, isLast: tag.cover == nil) + comment
        }
        if let cover = tag.cover {
            start += Self.pictureHeader(for: cover)
            start += cover.bytes
        }
        guard FileManager.default.createFile(atPath: url.path, contents: start) else {
            throw AudioEditError.renderFailed("the FLAC file could not be created") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        do {
            file = try FileHandle(forWritingTo: url)
            _ = try file.seekToEnd()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw AudioEditRenderer.failure(error)
        }
        // Each channel goes to its own: without this, Core Audio writes silence for more than two (measured on macOS 27).
        converter.channelMap = (0..<channels).map { NSNumber(value: $0) }
        self.url = url
        self.input = input
        self.converter = converter
        output = AVAudioCompressedBuffer(format: encoded, packetCapacity: 16, maximumPacketSize: converter.maximumOutputPacketSize)
    }

    deinit {
        // An encoder that did not finish leaves nothing behind.
        guard !isFinished else { return }
        try? file.close()
        try? FileManager.default.removeItem(at: url)
    }

    /// Encodes `samples`, whole frames of interleaved integers as the encoder
    /// was made for, and writes the FLAC frames that are ready.
    /// - Throws: `AudioEditError.renderFailed`.
    func encode(interleaved samples: UnsafeRawBufferPointer) throws {
        let stride = Int(input.streamDescription.pointee.mBytesPerFrame)
        guard !samples.isEmpty else { return }
        // A block must end on a frame boundary, and the total length must
        // fit the 36 bits in STREAMINFO.
        let count = samples.count / stride
        guard samples.count.isMultiple(of: stride), count <= UInt32.max,
              Int64(count) < (1 << 36) - framesEncoded else {
            throw AudioEditError.renderFailed("invalid FLAC input length") // l10n: no (debug log)
        }
        checksum.update(bufferPointer: samples)
        framesEncoded += Int64(count)
        // Core Audio returns no packets for less than one block. Wait for
        // enough sound instead of adding as much as 0.576 s at 8 kHz.
        if framesEncoded < framesInAFLACFrame {
            firstBlock.append(contentsOf: samples)
            return
        }
        if !firstBlock.isEmpty {
            try firstBlock.withUnsafeBytes { try submit($0) }
            firstBlock = Data()
        }
        try submit(samples)
    }

    /// Feeds a complete number of interleaved sample frames to Core Audio.
    private func submit(_ samples: UnsafeRawBufferPointer) throws {
        let frames = samples.count / Int(input.streamDescription.pointee.mBytesPerFrame)
        guard let start = samples.baseAddress,
              let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(frames)),
              let destination = buffer.mutableAudioBufferList.pointee.mBuffers.mData else {
            throw AudioEditError.renderFailed("no memory for \(frames) frames") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        destination.copyMemory(from: start, byteCount: samples.count)
        try convert(buffer)
    }

    /// Encodes what Core Audio still holds, writes the first block again with
    /// the length and the checksum, and closes the file, which is complete.
    /// A recording that fits in less than a block has one verbatim frame.
    /// - Throws: `AudioEditError.renderFailed`; the file is removed when the
    ///   encoder goes.
    func finish(chapters: [AudioRenderChapter]? = nil) throws {
        if firstBlock.isEmpty {
            if framesEncoded > 0 { try convert(nil) }
            guard frameSizes != nil else {
                throw AudioEditError.renderFailed("no FLAC frames written") // l10n: no (debug log)
            }
        } else {
            let stream = input.streamDescription.pointee
            let frame = Self.verbatimFrame(
                firstBlock, channels: Int(stream.mChannelsPerFrame), width: Int(stream.mBitsPerChannel) / 8, sampleRate: Int(stream.mSampleRate.rounded())
            )
            try frame.withUnsafeBytes { try writeFrame($0) }
        }
        // STREAMINFO ends exactly where the reserved comment starts. A
        // PADDING block (RFC 9639 §8.3) keeps any picture and every packet
        // at its original offset, so the book never needs a second pass.
        var replacement = Data()
        if var pending = pendingComment {
            guard let chapters else { throw AudioEditError.unreadableAudio }
            pending.tag.chapters = chapters
            let comment = pending.tag.encoded()
            let padding = pending.capacity - comment.count
            guard comment.count < 1 << 24, (0..<(1 << 24)).contains(padding) else {
                throw AudioEditError.renderFailed("the FLAC tags are too long") // l10n: no (debug log)
            }
            replacement = Self.blockHeader(4, size: comment.count) + comment
                + Self.blockHeader(1, size: padding, isLast: pending.tag.cover == nil) + Data(count: padding)
        }
        do {
            try file.seek(toOffset: UInt64("fLaC".utf8.count + 4))
            try file.write(contentsOf: streamInfo())
            if !replacement.isEmpty { try file.write(contentsOf: replacement) }
            try file.close()
        } catch {
            throw AudioEditRenderer.failure(error)
        }
        isFinished = true
    }

    /// Hands `buffer` to Core Audio, or, with nil, the end of the sound, and
    /// writes every FLAC frame it gives.
    private func convert(_ buffer: AVAudioPCMBuffer?) throws {
        // The buffer is given once; after it Core Audio is told that there is no more for now, or at all.
        var waiting = buffer
        let isEnd = buffer == nil
        while true {
            var failure: NSError?
            let status = converter.convert(to: output, error: &failure) { _, status in
                defer { waiting = nil }
                status.pointee = waiting != nil ? .haveData : isEnd ? .endOfStream : .noDataNow
                return waiting
            }
            guard status != .error else { throw AudioEditRenderer.failure(failure) }
            try writeFrames()
            guard status == .haveData else { return }
        }
    }

    /// Writes the FLAC frames in `output`, noting their sizes.
    private func writeFrames() throws {
        guard output.packetCount > 0 else { return }
        guard let packets = output.packetDescriptions else {
            throw AudioEditError.renderFailed("missing FLAC packet descriptions") // l10n: no (debug log)
        }
        for packet in UnsafeBufferPointer(start: packets, count: Int(output.packetCount)) {
            try writeFrame(UnsafeRawBufferPointer(start: output.data + Int(packet.mStartOffset), count: Int(packet.mDataByteSize)))
        }
    }

    /// Both kinds of frame count toward the size range in STREAMINFO.
    private func writeFrame(_ frame: UnsafeRawBufferPointer) throws {
        let size = frame.count
        frameSizes = frameSizes.map { min($0.lowerBound, size)...max($0.upperBound, size) } ?? size...size
        do {
            try file.write(contentsOf: frame)
        } catch {
            throw AudioEditRenderer.failure(error)
        }
    }

    /// The codes by which a frame's header names its sample rate (RFC 9639 §9.1.2).
    private static let rateCodes: [Int: UInt8] = [
        88_200: 1, 176_400: 2, 192_000: 3, 8_000: 4, 16_000: 5, 22_050: 6, 24_000: 7, 32_000: 8, 44_100: 9, 48_000: 10, 96_000: 11,
    ]

    /// A single short final block (RFC 9639 §9), with independent channels,
    /// fixed blocking, frame number zero and a 16-bit block length minus one.
    /// Only the final block may be smaller than 16 samples.
    ///
    /// The header names the rate and the depth itself, as Core Audio's own
    /// frames do. The format also lets it leave them to STREAMINFO, but then
    /// Core Audio finds no sound in a file with no other frame (measured on
    /// macOS 27.2.1). Rates without a code are given in Hz up to 65,535, and
    /// only those above are left to STREAMINFO.
    static func verbatimFrame(_ samples: Data, channels: Int, width: Int, sampleRate: Int) -> Data {
        let frameBytes = channels * width
        let inHertz = rateCodes[sampleRate] == nil && sampleRate <= UInt16.max
        let rate = rateCodes[sampleRate] ?? (inHertz ? 13 : 0)
        // 16 bits have the code 4 and 24 bits the code 6, before a zero bit.
        var frame = Data([0xff, 0xf8, 0x70 | rate, UInt8(channels - 1) << 4 | (width == 3 ? 0x0c : 0x08), 0])
        frame += bigEndian(UInt64(samples.count / frameBytes - 1), bytes: 2)
        if inHertz { frame += bigEndian(UInt64(sampleRate), bytes: 2) }
        frame.append(crc(frame, polynomial: UInt8(0x07)))
        // One subframe per channel. The input is little-endian and
        // interleaved, the stored integers are big-endian and consecutive.
        for channel in 0..<channels {
            frame.append(0x02) // Verbatim, no wasted bits.
            for offset in stride(from: channel * width, to: samples.count, by: frameBytes) {
                frame.append(contentsOf: samples[offset..<(offset + width)].reversed())
            }
        }
        let footer = crc(frame, polynomial: UInt16(0x8005))
        frame += bigEndian(UInt64(footer), bytes: 2)
        return frame
    }

    /// The header's CRC-8 and the whole frame's CRC-16, both starting
    /// at zero and reading each byte most significant bit first.
    private static func crc<Word: FixedWidthInteger & UnsignedInteger>(_ data: Data, polynomial: Word) -> Word {
        let highBit = Word(1) << (Word.bitWidth - 1)
        var value: Word = 0
        for byte in data {
            value ^= Word(byte) << (Word.bitWidth - 8)
            for _ in 0..<8 {
                value = (value << 1) ^ (value & highBit == 0 ? 0 : polynomial)
            }
        }
        return value
    }

    // MARK: The Blocks

    /// The four bytes before a metadata block: whether it is the last one, its
    /// type, and its size in 24 bits.
    static func blockHeader(_ type: UInt8, size: Int, isLast: Bool = false) -> Data {
        Data([type | (isLast ? 0x80 : 0)]) + bigEndian(UInt64(size), bytes: 3)
    }

    /// The final block, PICTURE (RFC 9639 section 8.8), up to the picture
    /// itself. Front cover (3), MIME type, empty description, dimensions,
    /// depth, palette size and byte count. All eight numbers are 32-bit.
    private static func pictureHeader(for cover: AudioExportCover) -> Data {
        let type = Data(cover.kind.mediaType.utf8)
        let size = 32 + type.count + cover.bytes.count
        var header = blockHeader(6, size: size, isLast: true)
        header += bigEndian(3, bytes: 4) + bigEndian(UInt64(type.count), bytes: 4) + type
        // ImageIO gives the index depth, which only bounds the palette size.
        // RFC 9639 uses zero for an unknown count and for non-indexed pictures.
        for value in [0, cover.width, cover.height, cover.depth, 0, cover.bytes.count] {
            header += bigEndian(UInt64(value), bytes: 4)
        }
        return header
    }

    /// The STREAMINFO block: the frames of sound in a FLAC frame, twice, as all
    /// but the last hold as many; the smallest and the largest FLAC frame in
    /// bytes; the sample rate in 20 bits, the channels less one in 3, the bits
    /// a sample less one in 5, and the length in frames in 36; the checksum.
    static func streamInfo(
        blockSize: Int,
        frameSizes: ClosedRange<Int>?,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        frames: Int64,
        checksum: Data
    ) -> Data {
        let block = UInt64(blockSize)
        let sound = UInt64(sampleRate) << 44 | UInt64(channels - 1) << 41
            | UInt64(bitsPerSample - 1) << 36 | UInt64(frames)
        return bigEndian(block, bytes: 2) + bigEndian(block, bytes: 2)
            + bigEndian(UInt64(frameSizes?.lowerBound ?? 0), bytes: 3) + bigEndian(UInt64(frameSizes?.upperBound ?? 0), bytes: 3)
            + bigEndian(sound, bytes: 8) + checksum
    }

    /// This encoder's STREAMINFO block, once all frames are written.
    private func streamInfo() -> Data {
        let stream = input.streamDescription.pointee
        return Self.streamInfo(
            blockSize: framesInAFLACFrame,
            frameSizes: frameSizes,
            sampleRate: Int(stream.mSampleRate.rounded()),
            channels: Int(stream.mChannelsPerFrame),
            bitsPerSample: Int(stream.mBitsPerChannel),
            frames: framesEncoded,
            checksum: Data(checksum.finalize())
        )
    }

    /// The last `bytes` bytes of `value`, the greatest first.
    private static func bigEndian(_ value: UInt64, bytes: Int) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0.suffix(bytes)) }
    }
}
