import Foundation

// The count-in before a punch-in on the iPhone (FR53, phase E3), in plain
// values: the tone, made in the app, and the rule for when it may sound. The
// Mac plays a system sound (`AudioEditorRecorder.beep()`); an iPhone app has
// none to play, and bundling one would add a file for a tenth of a second.

// MARK: - The Tone

/// The count-in's tone as a WAVE file's bytes: a short sine, faded in and
/// out so it neither clicks nor startles, quiet enough to sit under speech.
enum PhoneCountInTone {
    /// The tone's pitch, in hertz: the A above the treble staff's middle.
    static let frequency = 880.0
    /// How long the tone lasts, in seconds.
    static let duration = 0.15
    /// Frames a second: plenty for one pitch.
    static let sampleRate = 22_050
    /// The tone's peak, of full scale.
    static let peak = 0.3
    /// How long each fade lasts, in seconds.
    static let fade = 0.01

    /// The tone's samples: 16-bit, mono, starting and ending at silence.
    static var samples: [Int16] {
        let count = Int(duration * Double(sampleRate))
        let fadeFrames = max(1, Int(fade * Double(sampleRate)))
        return (0..<count).map { frame in
            // The gain climbs over the first frames and falls over the last.
            let fromEnd = count - 1 - frame
            let gain = min(1, Double(min(frame, fromEnd)) / Double(fadeFrames))
            let phase = 2 * Double.pi * frequency * Double(frame) / Double(sampleRate)
            return Int16((sin(phase) * peak * gain * Double(Int16.max)).rounded())
        }
    }

    /// The tone as the bytes of a WAVE file: the 44-byte header of 16-bit
    /// mono linear PCM, then the samples, little-endian.
    static var waveFile: Data {
        let samples = samples
        let dataSize = samples.count * 2
        var file = Data()
        /// Appends `value` as `bytes` little-endian bytes.
        func append(_ value: Int, bytes: Int) {
            for index in 0..<bytes {
                file.append(UInt8((value >> (8 * index)) & 0xFF))
            }
        }
        file.append(contentsOf: Array("RIFF".utf8))
        append(36 + dataSize, bytes: 4)
        file.append(contentsOf: Array("WAVEfmt ".utf8)) // l10n: no (a WAVE file's chunk names)
        append(16, bytes: 4)            // The format chunk's size.
        append(1, bytes: 2)             // Linear PCM.
        append(1, bytes: 2)             // One channel.
        append(sampleRate, bytes: 4)
        append(sampleRate * 2, bytes: 4) // Bytes a second.
        append(2, bytes: 2)             // Bytes a frame.
        append(16, bytes: 2)            // Bits a sample.
        file.append(contentsOf: Array("data".utf8))
        append(dataSize, bytes: 4)
        for sample in samples {
            append(Int(UInt16(bitPattern: sample)), bytes: 2)
        }
        return file
    }
}

// MARK: - Waiting for VoiceOver

/// Whether VoiceOver has finished the sentence said before a punch-in's
/// count-in ("Recording over 2 seconds…, after the beep."), so the tone and
/// the take begin only once it is quiet and its voice is not in the take.
///
/// iOS tells an app when an announcement it posted has finished, or was cut
/// off, by the announcement's own words; it tells nothing else of what
/// VoiceOver is saying. So the editor's sentences are noted as they are
/// said, and each report of one finishing is matched with the last. A plain
/// value with no clock: the wait's limit is the caller's.
struct PhoneSpokenSentenceWatch: Equatable, Sendable {
    /// The sentence said last and not yet reported finished, if any.
    private(set) var waitingFor: String?

    /// Notes that `sentence` was handed to VoiceOver.
    mutating func said(_ sentence: String) {
        waitingFor = sentence
    }

    /// VoiceOver reports an announcement finished, or cut off: the one whose
    /// words were `sentence`, or, given nil, one iOS did not name. The wait
    /// ends when it is the sentence said last, or unnamed; an older
    /// sentence's report changes nothing.
    mutating func finished(_ sentence: String?) {
        guard let waitingFor else { return }
        if sentence == nil || sentence == waitingFor {
            self.waitingFor = nil
        }
    }

    /// Whether nothing said is still being spoken, as far as iOS has told.
    var isSpoken: Bool {
        waitingFor == nil
    }
}
