import AudioToolbox
import Foundation
import TextMouthBase

/// A format the audio editor exports edited audio in (FR04), as Export
/// lists them: those Core Audio writes, FLAC among them, with tags of
/// TextMouth's own (`FLACEncoder`), and MP3, which it can't, written
/// with the LAME encoder built into TextMouth, or, should that somehow be
/// unavailable, through an installed ffmpeg the setting allows
/// (`MP3Route`). The user's answer of October 4: MP3 is wanted, whatever the
/// encoder adds to the app.
enum AudioExportFormat: String, CaseIterable, Codable, Sendable {
    /// AAC in an .m4a file, with chapter markers.
    case m4a
    /// AAC in an .m4b audiobook file, with chapter markers.
    case m4b
    /// Apple Lossless in an .m4a file, with chapter markers.
    case appleLossless
    /// FLAC, with chapter markers in its Vorbis comment.
    case flac
    /// Linear PCM in a WAVE file.
    case wav
    /// Linear PCM in an AIFF file.
    case aiff
    /// Linear PCM in a CAF file.
    case caf
    /// MP3, with chapter markers as ID3 chapter frames.
    case mp3

    /// The format's name as Export lists it and VoiceOver reads it.
    var title: String {
        switch self {
        case .m4a:
            // Translators: Name of an audio file format in the audio editor's Export format list and in messages about a save: M4A files holding AAC audio.
            return InterfaceText.line("audioExportFormat.title.m4a", "M4A (AAC)")
        case .m4b:
            // Translators: Name of an audio file format in the audio editor's Export format list and in messages about a save: M4B audiobook files holding AAC audio.
            return InterfaceText.line("audioExportFormat.title.m4b", "M4B Audiobook (AAC)")
        case .appleLossless:
            // Translators: Name of an audio file format in the audio editor's Export format list and in messages about a save: M4A files holding Apple Lossless audio. Apple Lossless is Apple's name for the codec.
            return InterfaceText.line("audioExportFormat.title.appleLossless", "Apple Lossless (M4A)")
        case .flac: return "FLAC"
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .mp3: return "MP3"
        }
    }

    /// The format the renderer writes for it.
    var renderFormat: AudioRenderFormat {
        switch self {
        case .m4a: return .aacM4A
        case .m4b: return .aacM4B
        case .appleLossless: return .alacM4A
        case .flac: return .flac
        case .wav: return .pcmWAV
        case .aiff: return .pcmAIFF
        case .caf: return .pcmCAF
        case .mp3: return .mp3
        }
    }

    /// The extension of a file exported in it.
    var fileExtension: String {
        renderFormat.fileExtension
    }

    /// The most chapters a file of it holds: an MP3's one table of contents
    /// lists 255, and a FLAC file's three digits number 999. Nil for a format
    /// without such a limit.
    var mostChapters: Int? {
        switch self {
        case .mp3: return MP3Tag.maximumChapters
        case .flac: return FLACTag.maximumChapters
        case .m4a, .m4b, .appleLossless, .wav, .aiff, .caf: return nil
        }
    }

    /// Whether `audio` is a file of this format already, by its extension and
    /// the codec of its samples, so that an export copies it (FMT30).
    func isFormat(of audio: AudioEditBase) -> Bool {
        // The AAC an encoder of long low-rate audio writes is AAC too.
        let codecs = renderFormat.codec == kAudioFormatMPEG4AAC
            ? [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2]
            : [renderFormat.codec]
        return codecs.contains(audio.format.mFormatID)
            && renderFormat.acceptedExtensions.contains(audio.url.pathExtension.lowercased())
    }

    /// Whether it needs an installed ffmpeg: MP3, only should the LAME built
    /// into TextMouth be unavailable.
    var needsFFmpeg: Bool {
        self == .mp3 && !MP3Encoder.isAvailable
    }

    /// The formats Export offers when `ffmpeg` is the installed ffmpeg
    /// TextMouth may use, or nil: every one Core Audio writes, and MP3 when
    /// an encoder can write it (`MP3Route.preferred`), which the LAME built
    /// in always can, unless `builtInMP3` says it is unavailable.
    static func available(ffmpeg: FFmpeg?, builtInMP3: Bool = MP3Encoder.isAvailable) -> [AudioExportFormat] {
        let writesMP3 = MP3Route.preferred(ffmpeg: ffmpeg, builtInIsAvailable: builtInMP3) != nil
        return allCases.filter { $0 != .mp3 || writesMP3 }
    }
}
