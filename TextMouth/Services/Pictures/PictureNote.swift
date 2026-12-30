import AVFoundation
import TextMouthBase
import TextMouthParsers

/// The short sound that tells a listener that a picture's description starts,
/// the author's or the computer's (FR64).
///
/// Speech preparation puts one mark before each description's words
/// (`PictureNoteMark`), and an utterance always ends at a mark
/// (`DirectSpeechChunk`), so a description begins an utterance of its own.
/// Direct speech plays the sound as it hands that utterance over, whose words
/// wait until it has been heard; rendered speech and a spoken export mix it in
/// where the utterance's audio begins (`PictureNoteMixer`). So the reader and
/// the export say it at the same places, and no word is ever cut or covered.

// MARK: - The Mark

/// The mark before a description's words in a chapter's prepared speech.
enum PictureNoteMark {
    /// A character that Unicode keeps for a program's own use, never for
    /// text: one UTF-16 unit. The guard before the synthesizer turns it into
    /// a space (`SpeechMarkupGuard`), so that no voice ever reads it.
    static let character = Unicode.Scalar(0xFDD0 as UInt32) ?? "\u{FFFD}"

    /// Whether `speech`, a prepared text, has a mark in it.
    static func isIn(_ speech: String) -> Bool {
        speech.unicodeScalars.contains(character)
    }

    /// Where the first mark in `words`, a stretch of a prepared text, ends, in
    /// UTF-16 units; nil without one.
    static func end(in words: String) -> Int? {
        words.unicodeScalars.firstIndex(of: character).map { words.utf16.distance(from: words.startIndex, to: $0) + 1 }
    }

    /// Where a mark goes for `pictures` in the chapter's `text`, as UTF-16
    /// offsets in order: before the words of each picture that `reading`
    /// speaks. None goes before words that say there is no description, nor
    /// where the words and the text beside them make one word, as a picture
    /// of a chapter's first letter does: a sound there would split it.
    static func places(of pictures: [PictureLine], in text: String, under reading: PictureReading) -> [Int] {
        let length = text.utf16Length
        return pictures.filter { picture in
            guard reading.speaks(picture.source), picture.source != .undescribed, picture.length > 0,
                  picture.characterOffset >= 0, picture.range.upperBound <= length else { return false }
            let start = text.index(atUTF16Offset: picture.range.lowerBound)
            let end = text.index(atUTF16Offset: picture.range.upperBound)
            // A mark alone would sound before the following paragraph and
            // make even an empty chapter look speakable.
            let words = String(text[start..<end]).joiningSoftHyphens.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !words.isEmpty && words != PictureWording.noDescription
                && !isInsideWord(start, of: text) && !isInsideWord(end, of: text)
        }
        .map(\.characterOffset)
        .sorted()
    }

    /// Whether the characters on both sides of `place` belong to one word:
    /// two letters or digits, neither of a script that puts no space between
    /// words. Look through discretionary breaks that speech removes.
    private static func isInsideWord(_ place: String.Index, of text: String) -> Bool {
        guard let before = text[..<place].unicodeScalars.last(where: { $0 != "\u{AD}" }),
              let after = text[place...].unicodeScalars.first(where: { $0 != "\u{AD}" }) else { return false }
        return [before, after].allSatisfy { scalar in
            (scalar.properties.isAlphabetic || scalar.properties.numericType != nil) && WordScript.script(ofLetter: scalar) == nil
        }
    }

    /// `speech` with a mark put in at each of `offsets`, UTF-16 offsets of
    /// its text, as one more stage of its map. A place where a mark
    /// went in maps to the mark, so that speech started at a description
    /// starts with its sound.
    ///
    /// The offsets may come in any order, and more than one at a place, once
    /// they have followed the text through a substitution that rewrote what
    /// stood around two pictures: each place has one mark.
    static func marking(_ speech: TextTransformation, at offsets: [Int]) -> TextTransformation {
        guard !offsets.isEmpty else { return speech }
        let offsets = Set(offsets).sorted()
        let text = speech.modifiedText
        var marked = ""
        var copied = text.startIndex
        var points: [(targetPos: Int, cumulativeDelta: Int)] = []
        for (number, offset) in offsets.enumerated() {
            let place = text.index(atUTF16Offset: offset)
            marked += text[copied..<place]
            marked.unicodeScalars.append(character)
            copied = place
            points.append((targetPos: text.utf16Offset(of: place) + number + 1, cumulativeDelta: -(number + 1)))
        }
        marked += text[copied...]
        return TextTransformation(
            modifiedText: marked,
            offsetMaps: speech.offsetMap.stages + [OffsetMap(points: points, mapsBeforeInsertions: true)]
        )
    }
}

// MARK: - The Sound

/// The sound before a description, as the settings have it, for speech that
/// is written into audio.
struct PictureNoteSound: Hashable, Sendable {
    /// The sound's stored name (`SoundEffectService.soundFile(named:)`).
    let name: String
    /// How loud it is, from 0 to 1: the sound effects' volume.
    let volume: Float
    /// The longest time a sound is heard alone before a description's words,
    /// in seconds: all of the default sound. A voice begins its words at
    /// once, and a listener would lose the first one under the sound.
    static let longestLead = 0.15

    /// The sound in one channel at `sampleRate` frames a second, at its
    /// volume; empty when its file can't be read, and then none is heard.
    func samples(atRate sampleRate: Double) -> [Float] {
        guard let url = SoundEffectService.soundFile(named: name),
              let file = try? AVAudioFile(forReading: url), // lint-ok: only the app's own .wav sounds and the system's .aiff sounds have a file here
              let sound = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: sound)) != nil,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: sound.format, to: format),
              // A second more than its length, for what the conversion holds back.
              let converted = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: AVAudioFrameCount((Double(sound.frameLength) / sound.format.sampleRate + 1) * sampleRate)
              ) else { return [] }
        converter.downmix = true
        // The one buffer is handed over once, and then the sound ends.
        var isHandedOver = false
        converter.convert(to: converted, error: nil) { _, status in
            status.pointee = isHandedOver ? .endOfStream : .haveData
            defer { isHandedOver = true }
            return isHandedOver ? nil : sound
        }
        guard let channel = converted.floatChannelData?[0] else { return [] }
        return UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)).map { $0 * volume }
    }
}

// MARK: - Mixing It In

/// Writes the sound before a description into speech as a voice writes it,
/// piece by piece, for the engine's rendered audio and a spoken export: its
/// beginning before the words, and what is left of a longer sound under them.
///
/// Used on one thread at a time, as what the pieces are written into is.
final class PictureNoteMixer {
    /// The sound mixed in.
    private let sound: PictureNoteSound
    /// The sound's samples, once a piece has shown the audio's rate.
    private var samples: (values: [Float], sampleRate: Double)?
    /// The sample that goes into the next frame; nil while none is due.
    private var nextSample: Int?
    /// How many frames the sound was heard alone for, before the words of the
    /// description written last (`lead(before:)`).
    private(set) var leadFrameCount = 0

    /// A mixer of `sound`.
    init(_ sound: PictureNoteSound) {
        self.sound = sound
    }

    /// Starts the sound before the next piece.
    func begin() {
        nextSample = 0
        leadFrameCount = 0
    }

    /// The beginning of the sound, to be written before `piece`, in its
    /// format; nil unless `piece` is the first of a description.
    func lead(before piece: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard nextSample == 0 else { return nil }
        let sampleRate = piece.format.sampleRate
        let count = min(values(atRate: sampleRate).count, Int(PictureNoteSound.longestLead * sampleRate))
        guard count > 0, let lead = AVAudioPCMBuffer(pcmFormat: piece.format, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        lead.frameLength = AVAudioFrameCount(count)
        // A new buffer's memory is not silent by itself.
        for channel in UnsafeMutableAudioBufferListPointer(lead.mutableAudioBufferList) {
            channel.mData?.initializeMemory(as: UInt8.self, repeating: 0, count: Int(channel.mDataByteSize))
        }
        mix(into: lead)
        leadFrameCount = count
        return lead
    }

    /// The sound's samples at `sampleRate`, read once for each rate.
    private func values(atRate sampleRate: Double) -> [Float] {
        if let samples, samples.sampleRate == sampleRate { return samples.values }
        let values = sound.samples(atRate: sampleRate)
        samples = (values, sampleRate)
        return values
    }

    /// Adds what is due of the sound to `piece`, in place, in each channel.
    /// Words that begin before the sound has ended are heard with it.
    func mix(into piece: AVAudioPCMBuffer) {
        guard let first = nextSample else { return }
        let values = values(atRate: piece.format.sampleRate)
        guard first < values.count else {
            nextSample = nil
            return
        }
        let count = min(values.count - first, Int(piece.frameLength))
        nextSample = first + count
        for channel in 0..<Int(piece.format.channelCount) {
            // Interleaved channels lie side by side behind each pointer.
            if let speech = piece.floatChannelData?[channel] {
                for frame in 0..<count {
                    let index = frame * piece.stride
                    speech[index] = min(max(speech[index] + values[first + frame], -1), 1)
                }
            } else if let speech = piece.int16ChannelData?[channel] {
                for frame in 0..<count {
                    let index = frame * piece.stride
                    let sum = Float(speech[index]) + values[first + frame] * SpeechSampleCodec.fullScale
                    speech[index] = Int16(min(max(sum, -SpeechSampleCodec.fullScale), SpeechSampleCodec.fullScale))
                }
            }
        }
    }
}
