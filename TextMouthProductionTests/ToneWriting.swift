import Foundation

/// Writing a test signal of tones and silences into a WAVE file by hand, as
/// 32-bit float linear PCM, and the WAVE file's bytes themselves, which
/// AudioTestFixtures' damaged files are built from too. It names no audio
/// framework, so the iPhone's unit tests share this file with the Mac's
/// (AudioTestFixtures imports AVFoundation, which no iPhone unit test may
/// name); `AudioTestFixtures.writeTones` writes the same tones through
/// `AVAudioFile`, in any encoding it takes.
enum ToneWriting {
    /// A WAVE signature followed by zeros, for format checks that need no samples.
    static let waveSignature = joinedBytes(Array("RIFF".utf8), [36, 0, 0, 0], Array("WAVEfmt ".utf8), [UInt8](repeating: 0, count: 64))

    /// One stretch of a test signal: `seconds` long, a sine of `frequency`
    /// hertz at peak `amplitude`, or, at frequency 0, a steady level of
    /// `amplitude` (0 for silence).
    struct Tone {
        let seconds: Double
        let frequency: Double
        let amplitude: Float

        /// Silence lasting `seconds`.
        static func silence(_ seconds: Double) -> Tone {
            Tone(seconds: seconds, frequency: 0, amplitude: 0)
        }

        /// The tone's samples at `sampleRate`: its seconds' worth of frames,
        /// rounded, a sine starting at 0 on the first of them.
        func samples(at sampleRate: Double) -> [Float] {
            let frames = Int((seconds * sampleRate).rounded())
            guard frequency != 0 else { return [Float](repeating: amplitude, count: frames) }
            return (0..<frames).map { index in
                amplitude * Float(sin(2 * Double.pi * frequency * Double(index) / sampleRate))
            }
        }
    }

    /// Writes `tones` to `url` as the WAVE file
    /// `wave(_:sampleRate:channels:)` makes, creating missing folders on the
    /// way.
    static func writeWAVE(_ tones: [Tone], to url: URL, sampleRate: Double, channels: Int = 1) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try wave(tones, sampleRate: sampleRate, channels: channels).write(to: url)
    }

    /// The bytes of a WAVE file of 32-bit float linear PCM that holds
    /// `tones`, one after another, at `sampleRate`, the same in each of
    /// `channels` channels.
    static func wave(_ tones: [Tone], sampleRate: Double, channels: Int = 1) -> Data {
        let signal = tones.flatMap { $0.samples(at: sampleRate) }
        let frameBytes = channels * MemoryLayout<Float>.size
        // The samples, interleaved: each frame holds the sample once for
        // each channel, little-endian, as a WAVE file stores them.
        var samples = Data(capacity: signal.count * frameBytes)
        for sample in signal {
            for _ in 0..<channels {
                appendLittleEndian(sample.bitPattern, to: &samples)
            }
        }
        return floatWave(samples, channels: channels, sampleRate: sampleRate)
    }

    /// Two simultaneous tones, one in each ear. A channel lost, swapped
    /// or copied into the other can then be heard in a sample measurement.
    static func wave(left: Tone, right: Tone, sampleRate: Double) -> Data {
        var samples = Data()
        for (first, second) in zip(left.samples(at: sampleRate), right.samples(at: sampleRate)) {
            appendLittleEndian(first.bitPattern, to: &samples)
            appendLittleEndian(second.bitPattern, to: &samples)
        }
        return floatWave(samples, channels: 2, sampleRate: sampleRate)
    }

    /// Wrap interleaved, little-endian floats in their WAVE header.
    private static func floatWave(_ samples: Data, channels: Int, sampleRate: Double) -> Data {
        return waveFile(
            format: floatFormatChunk(channels: channels, sampleRate: sampleRate),
            declaredSampleBytes: samples.count,
            samples: samples
        )
    }

    /// The bytes of a WAVE file: a RIFF header, a "fmt " chunk holding
    /// `format`, and a "data" chunk whose header declares
    /// `declaredSampleBytes` bytes of samples and which holds `samples`
    /// (fewer than declared, for a file that was cut off).
    static func waveFile(format: Data, declaredSampleBytes: Int, samples: Data) -> Data {
        var file = Data("RIFF".utf8)
        // The RIFF size counts every byte after it that the header declares:
        // "WAVE", both chunk headers, and both chunks' declared contents.
        appendLittleEndian(UInt32(4 + 8 + format.count + 8 + declaredSampleBytes), to: &file)
        file.append(Data("WAVE".utf8))
        file.append(Data("fmt ".utf8))
        appendLittleEndian(UInt32(format.count), to: &file)
        file.append(format)
        file.append(Data("data".utf8))
        appendLittleEndian(UInt32(declaredSampleBytes), to: &file)
        file.append(samples)
        return file
    }

    /// Append `value` to `data` in little-endian byte order, as WAVE headers
    /// store integers on every host.
    static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    /// A "fmt " chunk describing interleaved 32-bit float linear PCM (the
    /// IEEE float format, 3) in `channels` channels at `sampleRate`.
    private static func floatFormatChunk(channels: Int, sampleRate: Double) -> Data {
        let frameBytes = channels * MemoryLayout<Float>.size
        var chunk = Data()
        appendLittleEndian(UInt16(3), to: &chunk)                                  // format: IEEE float
        appendLittleEndian(UInt16(channels), to: &chunk)                           // channels
        appendLittleEndian(UInt32(sampleRate), to: &chunk)                         // frames per second
        appendLittleEndian(UInt32(sampleRate) * UInt32(frameBytes), to: &chunk)    // bytes per second
        appendLittleEndian(UInt16(frameBytes), to: &chunk)                         // bytes per frame
        appendLittleEndian(UInt16(32), to: &chunk)                                 // bits per sample
        return chunk
    }
}
