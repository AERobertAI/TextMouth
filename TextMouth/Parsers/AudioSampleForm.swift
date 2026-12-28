import AudioToolbox
import Foundation
import TextMouthBase

/// How the samples of linear PCM audio are stored, and whether TextMouth can
/// decode that form (B15).
///
/// A file can be valid, with a header that says exactly what its samples are,
/// and still hold them in a form no decoder of the Mac or the iPhone reads: a
/// WAVE or CAF file of 64-bit integers, for one. Such a file is not damaged,
/// so the import must not say it is. The form comes from the file's own
/// description (`AudioStreamBasicDescription`, what `afinfo` prints of it, or
/// its own bytes, as `CAFMarkerReader`, `AIFFMarkerReader`, and `WaveHeader`
/// read them), but is named only after a decode has failed
/// (`AudioMediaProbe`, the converter): a Mac that decodes a form the table
/// below refuses is never refused by it, and a damaged file, whose decode
/// fails for any form, is told as damaged unless its description names a form
/// the table refuses.
///
/// The table was decided by test, with a file of each, on macOS 26: Core
/// Audio's `AVAssetReader` and `afconvert` both refuse (the converter fails
/// with `'fmt?'`) every integer form deeper than 32 bits (33, 40, 48, and 64
/// bits, in the WAVE, AIFF, and CAF files tried) and every floating-point form
/// but 32 and 64 bits (a 16-bit and a 24-bit float), and both read the others:
/// 8, 12, 16, 20, 24, and 32-bit integers (an odd depth is stored at the next
/// one up, `AudioRenderSettings.readableDepth(bits:isFloat:)`), and 32 and
/// 64-bit floats. Core Audio opens no CAF file of 8-bit or 128-bit floats at
/// all, nor a Wave64 or AIFF-C file of 128-bit samples, and the FFmpeg in the
/// iPhone's app decodes none of the forms the table refuses (FU58): of those
/// the file's own bytes name the form. Integers of fewer than 8 bits were not
/// tried, and are not in the table.
package struct AudioSampleForm: Equatable, Sendable, CustomDebugStringConvertible {
    /// The bits in one sample, as the file's description gives them.
    package let bits: Int
    /// Whether the samples are floating-point numbers, not integers.
    package let isFloat: Bool

    /// The form as a log line and a test's failure print it: the type's name and each field. Written beside the fields,
    /// so a field added here is added there (the libraries hold no reflection metadata, so Swift prints none itself).
    package var debugDescription: String {
        "\(String(reflecting: Self.self))(bits: \(bits), isFloat: \(isFloat))"  // l10n: no (log text)
    }

    /// The depths of integer samples the decoders read.
    package static let decodableIntegerBits = 8...32
    /// The depths of floating-point samples the decoders read.
    package static let decodableFloatBits: Set<Int> = [32, 64]
    /// The deepest sample any file's description is believed to give, that of
    /// a quadruple-precision float; a larger depth is a damaged description,
    /// not a form.
    package static let deepestBelievedBits = 128

    /// The form of `bits`-bit samples, floating-point or integer, as a test
    /// or a caller that has checked the depth already states it.
    package init(bits: Int, isFloat: Bool) {
        self.bits = bits
        self.isFloat = isFloat
    }

    /// The form a file's description gives, or nil when the description is
    /// not one to name a form from, so that the file is left to the damage
    /// checks: a depth that is not above zero or is above
    /// `deepestBelievedBits`, or a frame of `bytesPerFrame` bytes that cannot
    /// hold `channels` samples of `bits` bits (one channel's, when the
    /// channels are not `interleaved`). A nil `bytesPerFrame` is one the
    /// description does not give, which is believed.
    package init?(bits: Int, isFloat: Bool, bytesPerFrame: Int?, channels: Int, interleaved: Bool = true) {
        guard bits > 0, bits <= Self.deepestBelievedBits else { return nil }
        if let bytesPerFrame {
            let bytesPerSample = (bits + 7) / 8
            guard bytesPerFrame >= bytesPerSample * (interleaved ? max(channels, 1) : 1) else { return nil }
        }
        self.init(bits: bits, isFloat: isFloat)
    }

    /// The form a stream description gives; nil for anything but linear PCM
    /// (coded audio has no sample depth of its own) and for a description
    /// that names no form (`init(bits:isFloat:bytesPerFrame:channels:interleaved:)`).
    package init?(_ description: AudioStreamBasicDescription) {
        guard description.mFormatID == kAudioFormatLinearPCM else { return nil }
        self.init(
            bits: Int(description.mBitsPerChannel),
            isFloat: description.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            bytesPerFrame: Int(description.mBytesPerFrame),
            channels: Int(description.mChannelsPerFrame),
            interleaved: description.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        )
    }

    /// Whether the decoders read samples of this form.
    package var isDecodable: Bool {
        isFloat ? Self.decodableFloatBits.contains(bits) : Self.decodableIntegerBits.contains(bits)
    }

    /// The depth a copy of a file must state for FFmpeg to read its samples,
    /// whole numbers of `bits` bits that each take up `bytes` bytes; nil when
    /// they fill as many, so that FFmpeg reads the file itself.
    ///
    /// Core Audio goes by the bytes a sample takes up, and FFmpeg by those its
    /// bits fill: it takes 24 bits in 4 bytes for 3 bytes each, and gives
    /// noise a third longer than the recording. The bits are the top ones of
    /// the bytes, in WAVE and CAF files alike, so a number of all of the
    /// bytes' bits has the same value. Measured on December 27, 2026, with the
    /// iPhone's FFmpeg built for the Mac: a copy that says so sounds as
    /// afconvert's file does, for each depth and order of bytes tried (FU58).
    static func depthForFFmpeg(bits: Int, bytes: Int) -> Int? {
        (bits + 7) / 8 == bytes ? nil : bytes * 8
    }
}

/// Bytes of an audio file's header that a copy of the file has otherwise, so
/// that FFmpeg reads from the copy the sound Core Audio reads from the file
/// (`FFmpegAudioConverter.readableCopy(of:as:)`).
package struct AudioHeaderChange: Equatable, Sendable {
    /// Where the bytes start, counted from the file's start.
    package let offset: UInt64
    /// The copy's bytes, as many as they stand in place of.
    package let bytes: [UInt8]
}

/// The words said of a file whose samples are in a form TextMouth cannot
/// decode (B15). They live here, with the form that is named, so the tests can
/// name them; the import's sentences for a book's files, a single file, and a
/// file it converts all come from `refusal(fileName:form:)`.
package enum AudioSampleFormWording {
    /// What a listener can do about it: the sentence that ends every refusal.
    package static var advice: String {
        // Translators: Ends every refusal of an audio file whose samples TextMouth can't decode: what the listener can do about it.
        InterfaceText.line("audioSampleForm.advice", "Convert it to 16-bit or 24-bit integer samples, then import it again.")
    }

    /// The form in words a listener knows, as an adjective of "samples":
    /// "64-bit integer", "16-bit floating-point".
    package static func phrase(for form: AudioSampleForm) -> String {
        // The bit depth names a form, as an identifier does, so it is
        // written without digit grouping.
        let bits = String(form.bits)
        return form.isFloat
            // Translators: An audio file's sample form, an adjective of "samples" in a refusal such as "uses 16-bit floating-point samples". %@ is the number of bits, an identifier written without digit grouping.
            ? InterfaceText.line("audioSampleForm.phrase.floating", "\(bits)-bit floating-point")
            // Translators: An audio file's sample form, an adjective of "samples" in a refusal such as "uses 64-bit integer samples". %@ is the number of bits, an identifier written without digit grouping.
            : InterfaceText.line("audioSampleForm.phrase.integer", "\(bits)-bit integer")
    }

    /// What is wrong with a form no decoder reads, as a clause for a log or a
    /// message that names the problem (`AudioMediaProblem.reason`): never said
    /// to a listener, who hears `refusal(fileName:form:)`.
    package static func clause(for form: AudioSampleForm) -> String {
        // English like a parser's damage reason: the clause goes into the
        // import's log and a bug report, so it never takes the interface's
        // language from `phrase(for:)`.
        let english = "\(form.bits)-bit \(form.isFloat ? "floating-point" : "integer")" // l10n: no (the log's English twin of phrase(for:))
        return "its samples are \(english) numbers, which TextMouth cannot decode" // l10n: no (a damage reason, English like a parser's; log only)
    }

    /// The sentence that refuses the file `fileName`, which is not damaged:
    /// "“Talk.wav” uses 64-bit integer samples, which TextMouth can't play.
    /// Convert it to 16-bit or 24-bit integer samples, then import it again."
    package static func refusal(fileName: String, form: AudioSampleForm) -> String {
        // Translators: Refuses an audio file whose samples TextMouth can't decode, which is not damaged. %1$@ is the file's name and %2$@ its sample form, such as "64-bit integer".
        let problem = InterfaceText.line("audioSampleForm.refusal", "“\(fileName)” uses \(phrase(for: form)) samples, which TextMouth can't play.")
        return SentenceWording.joined([problem, advice])
    }
}

// MARK: - The WAVE and Wave64 Header

/// How a WAVE or a Sony Wave64 file says its samples are stored: its `fmt `
/// chunk, read from the file's own bytes as Microsoft's `WAVEFORMATEX` and
/// `WAVEFORMATEXTENSIBLE` lay it out (FU58).
///
/// It is asked of a file the Mac hands to afconvert, and the iPhone to
/// FFmpeg, neither of which names the form it refuses. No Apple audio API is
/// used, since no decoder of the app may open such a file
/// (`AudioFormatExtensions.isNeverDecodedInApp`). Every chunk is bounded by
/// the file's own length before it is read, and the chunks walked are capped
/// (`maxChunks`): nothing here may trap, or take time or memory without a
/// bound.
package enum WaveHeader {
    /// What the `fmt ` chunk says of linear PCM.
    package struct Contents: Equatable, Sendable {
        /// The form of the samples, by the whole bytes each takes up, as Core
        /// Audio counts them: a file can say that fewer of the bits are valid.
        package let sampleForm: AudioSampleForm
        /// What a copy of the file says otherwise for FFmpeg: that all bits
        /// of whole numbers are valid, where fewer are and they don't fill the
        /// bytes (`AudioSampleForm.depthForFFmpeg(bits:bytes:)`). None for
        /// any other file.
        package let headerChanges: [AudioHeaderChange]
    }

    /// The most chunks walked in search of the `fmt ` chunk, which every
    /// writer puts among the first.
    private static let maxChunks = 1_000
    /// The bytes of the `fmt ` chunk read: all that `WAVEFORMATEXTENSIBLE` has.
    static let formatLength: UInt64 = 40
    /// Where an extensible `fmt ` chunk says how many bits of a sample are valid.
    private static let validBitsOffset = 18

    /// The complete KSDATAFORMAT_SUBTYPE_PCM GUID, in WAVE byte order.
    private static let pcmGUID: [UInt8] = [1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71]

    /// A WAVEFORMATEXTENSIBLE inside a film. Require a complete integer
    /// PCM header and agreement between the frame size and the stored
    /// depth before rewriting it. Other codecs use the same word for the
    /// number of samples in a block, or reserve it (B362).
    static func embeddedDepthChange(_ format: [UInt8], at offset: Int) -> AudioHeaderChange? {
        guard format.count >= Int(formatLength), format.littleEndian(UInt16.self, at: 0) == 0xFFFE,
              let extra = format.littleEndian(UInt16.self, at: 16), extra >= 22,
              format.dropFirst(24).starts(with: pcmGUID),
              let channels = format.littleEndian(UInt16.self, at: 2), channels > 0,
              let frame = format.littleEndian(UInt16.self, at: 12),
              let valid = format.littleEndian(UInt16.self, at: validBitsOffset),
              let form = contents(ofFormat: format, at: UInt64(offset)), form.sampleForm.isDecodable,
              Int(valid) < form.sampleForm.bits, Int(frame) * 8 == Int(channels) * form.sampleForm.bits else { return nil }
        return form.headerChanges.first
    }

    /// What the file at `url` says; nil when it is neither a WAVE nor a
    /// Wave64 file, has no `fmt ` chunk before its bytes end, or holds coded
    /// audio.
    package static func read(at url: URL) -> Contents? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileEnd = try? handle.seekToEnd(), let start = handle.exactBytes(at: 0, count: 12) else { return nil }
        // Wave64 names a chunk by a GUID that begins with the four letters WAVE has, gives its size in 64 bits with
        // the chunk's header counted, and starts each at a multiple of 8 bytes; WAVE, whose size leaves the header
        // out, of 2. The first follows the file's own header.
        let isWave64 = start.holds("riff")
        guard isWave64 || start.holds("WAVE", at: 8) else { return nil }
        let headerLength: UInt64 = isWave64 ? 24 : 8
        let step: UInt64 = isWave64 ? 8 : 2
        var position: UInt64 = isWave64 ? 40 : 12
        for _ in 0..<maxChunks {
            guard position < fileEnd, let header = handle.exactBytes(at: position, count: Int(headerLength)),
                  let length = isWave64
                    ? header.littleEndian(UInt64.self, at: 16)
                    : header.littleEndian(UInt32.self, at: 4).map({ UInt64($0) + headerLength }),
                  length >= headerLength, length <= fileEnd - position else { return nil }
            if header.holds("fmt ") {
                let body = position + headerLength
                return handle.exactBytes(at: body, count: Int(min(length - headerLength, formatLength)))
                    .flatMap { contents(ofFormat: $0, at: body) }
            }
            position += (length + step - 1) / step * step
        }
        return nil
    }

    /// What `format`, a `fmt ` chunk's first bytes, which start at `offset` in
    /// the file, says of linear PCM; nil for coded audio, and for a chunk
    /// that ends too soon.
    private static func contents(ofFormat format: [UInt8], at offset: UInt64) -> Contents? {
        guard var tag = format.littleEndian(UInt16.self, at: 0), let bits = format.littleEndian(UInt16.self, at: 14) else { return nil }
        // An extensible header leaves its format to a GUID that begins with the tag meant, and says how many bits of
        // each sample are valid; 0 says nothing.
        var validBits = 0
        if tag == 0xFFFE {
            guard let valid = format.littleEndian(UInt16.self, at: validBitsOffset),
                  let meant = format.littleEndian(UInt16.self, at: 24) else { return nil }
            tag = meant
            validBits = Int(valid)
        }
        // 1 is whole numbers, and 3 floating-point ones. The size it gives a frame is not looked at, as Core Audio doesn't.
        guard tag == 1 || tag == 3,
              let form = AudioSampleForm(bits: Int(bits), isFloat: tag == 3, bytesPerFrame: nil, channels: 1) else { return nil }
        var changes: [AudioHeaderChange] = []
        if !form.isFloat, form.bits % 8 == 0, validBits > 0,
           let depth = AudioSampleForm.depthForFFmpeg(bits: validBits, bytes: form.bits / 8) {
            changes = [AudioHeaderChange(
                offset: offset + UInt64(validBitsOffset), bytes: withUnsafeBytes(of: UInt16(depth).littleEndian, Array.init))]
        }
        return Contents(sampleForm: form, headerChanges: changes)
    }
}
