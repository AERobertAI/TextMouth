import AVFoundation
import CryptoKit

/// Writes one FLAC file (FMT39). Core Audio's own FLAC encoder makes the
/// frames, and this writes what stands before them: Core Audio's FLAC files
/// have no tags, and a tag put in afterwards would mean copying the whole
/// file. So the file is, by the FLAC format (RFC 9639): the four letters
/// "fLaC"; the STREAMINFO block, which `finish()` writes again with the length
/// and the checksum only the end knows; the Vorbis comment block (`FLACTag`);
/// and the frames.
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
    /// The checksum of the samples so far.
    private var checksum = Insecure.MD5()
    /// How many frames of sound were handed over.
    private(set) var framesEncoded: Int64 = 0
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
    init(writingTo url: URL, sampleRate: Double, channels: Int, bitsPerSample: Int, tag: FLACTag) throws {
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
        guard Self.bitDepths.contains(bitsPerSample), (1...Self.maximumChannels).contains(channels),
              AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &flac) == noErr,
              let input = channels > 2 ? AVAudioFormat(streamDescription: &pcm, channelLayout: layout) : AVAudioFormat(streamDescription: &pcm),
              let encoded = channels > 2 ? AVAudioFormat(streamDescription: &flac, channelLayout: layout) : AVAudioFormat(streamDescription: &flac),
              let converter = AVAudioConverter(from: input, to: encoded), converter.maximumOutputPacketSize > 0 else {
            throw AudioEditError.renderFailed("no FLAC encoder for \(sampleRate) Hz, \(channels) channels, \(bitsPerSample) bits") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        let comment = tag.encoded()
        guard comment.count < 1 << 24 else {
            throw AudioEditError.renderFailed("the FLAC tags are too long") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        // The first block's length and checksum stay zero, unknown, until the end.
        let start = Data("fLaC".utf8) + Self.blockHeader(0, size: Self.streamInfoSize) + Data(count: Self.streamInfoSize)
            + Self.blockHeader(4, size: comment.count, isLast: true) + comment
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
        let frames = samples.count / Int(input.streamDescription.pointee.mBytesPerFrame)
        guard frames > 0, let start = samples.baseAddress else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(frames)) else {
            throw AudioEditError.renderFailed("no memory for \(frames) frames") // l10n: no (a technical reason for the debug log (AudioEditError.renderFailed); the listener hears its fixed sentence)
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        buffer.mutableAudioBufferList.pointee.mBuffers.mData?.copyMemory(from: start, byteCount: samples.count)
        checksum.update(bufferPointer: samples)
        framesEncoded += Int64(frames)
        try convert(buffer)
    }

    /// Encodes what Core Audio still holds, writes the first block again with
    /// the length and the checksum, and closes the file, which is complete.
    /// Core Audio gives nothing at all for a sound shorter than one FLAC frame,
    /// 4,608 samples (measured on macOS 27), so silence fills that frame: a
    /// tenth of a second at 44,100 Hz.
    /// - Throws: `AudioEditError.renderFailed`; the file is removed when the
    ///   encoder goes.
    func finish() throws {
        let missing = framesInAFLACFrame - Int(framesEncoded)
        if missing > 0 {
            let silence = [UInt8](repeating: 0, count: missing * Int(input.streamDescription.pointee.mBytesPerFrame))
            try silence.withUnsafeBytes { try encode(interleaved: $0) }
        }
        try convert(nil)
        do {
            try file.seek(toOffset: UInt64("fLaC".utf8.count + 4))
            try file.write(contentsOf: streamInfo())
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
        guard output.packetCount > 0, let packets = output.packetDescriptions else { return }
        for packet in UnsafeBufferPointer(start: packets, count: Int(output.packetCount)) {
            let size = Int(packet.mDataByteSize)
            frameSizes = frameSizes.map { min($0.lowerBound, size)...max($0.upperBound, size) } ?? size...size
            do {
                try file.write(contentsOf: UnsafeRawBufferPointer(start: output.data + Int(packet.mStartOffset), count: size))
            } catch {
                throw AudioEditRenderer.failure(error)
            }
        }
    }

    // MARK: The Blocks

    /// The four bytes before a metadata block: whether it is the last one, its
    /// type, and its size in 24 bits.
    private static func blockHeader(_ type: UInt8, size: Int, isLast: Bool = false) -> Data {
        Data([type | (isLast ? 0x80 : 0)]) + bigEndian(UInt64(size), bytes: 3)
    }

    /// The STREAMINFO block: the frames of sound in a FLAC frame, twice, as all
    /// but the last hold as many; the smallest and the largest FLAC frame in
    /// bytes; the sample rate in 20 bits, the channels less one in 3, the bits
    /// a sample less one in 5, and the length in frames in 36; the checksum.
    private func streamInfo() -> Data {
        let stream = input.streamDescription.pointee
        let block = UInt64(framesInAFLACFrame)
        let sound = UInt64(stream.mSampleRate.rounded()) << 44 | UInt64(stream.mChannelsPerFrame - 1) << 41
            | UInt64(stream.mBitsPerChannel - 1) << 36 | UInt64(framesEncoded) & (1 << 36 - 1)
        return Self.bigEndian(block, bytes: 2) + Self.bigEndian(block, bytes: 2)
            + Self.bigEndian(UInt64(frameSizes?.lowerBound ?? 0), bytes: 3) + Self.bigEndian(UInt64(frameSizes?.upperBound ?? 0), bytes: 3)
            + Self.bigEndian(sound, bytes: 8) + Data(checksum.finalize())
    }

    /// The last `bytes` bytes of `value`, the greatest first.
    private static func bigEndian(_ value: UInt64, bytes: Int) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0.suffix(bytes)) }
    }
}
