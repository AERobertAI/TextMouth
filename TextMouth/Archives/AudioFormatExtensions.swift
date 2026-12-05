import Foundation
import TextMouthBase

/// The extensions of the audio formats TextMouth knows, in lowercase, and the
/// guards that read them: which formats the import converts, and so which no
/// reader may hand to Apple's decoders (FMT09, FMT31, FMT50). They name nothing
/// above the archives (FR76): an archive's budget asks whether an entry is
/// audio (`ArchiveEntryLimits`, `ArchiveInspection`), so the lists live here,
/// and `BookFormat`, `OwnAudioFormat`, the readers, and the feeds read them
/// from above; `ImportAudioConverter` and `FFmpegAudioConverter` keep their old
/// names for the app's callers. The Ogg content check that completes
/// `isNeverDecodedInApp` is the parsers' (AudioFormatExtensions+Sniffing.swift).
package enum AudioFormatExtensions {
    /// The extensions of Ogg audio, in lowercase: Vorbis's, the Ogg audio
    /// container's, and Opus's.
    package static let ogg: Set<String> = ["ogg", "oga", "opus"]

    /// The extensions, in lowercase, of the formats macOS decodes that the
    /// import converts (FMT09): the coded ones (AC-3 and Enhanced AC-3, MP1
    /// and MP2, AMR, 3GPP audio, and CAF's, AIFC's, and AU's compressed
    /// forms), so that Apple's rarer decoders stay out of the player; and the
    /// containers that hold PCM as often as coded audio (AIFC, CAF, AU, Wave64,
    /// whose extension says nothing of what is inside), so that the reader
    /// guards can decide by extension alone. The extensions TextMouth already
    /// plays (mp3, m4a, wav, aiff, flac, and the rest of `BookFormat.audio`)
    /// are not here.
    package static let coreAudio: Set<String> = [
        "aifc", "caf", "au", "snd", "w64", "ac3", "ec3", "eac3", "mp1", "mp2", "mpa", "amr", "awb", "3gp", "3g2", "3ga",
    ]

    /// True Audio's extension, which `OwnAudioFormat.trueAudio` reads here.
    package static let trueAudio = "tta"
    /// WavPack's extension, which `OwnAudioFormat.wavPack` reads here.
    package static let wavPack = "wv"
    /// Monkey's Audio's extension, which `OwnAudioFormat.monkeysAudio` reads here.
    package static let monkeysAudio = "ape"

    /// The extensions, in lowercase, of the formats neither macOS nor iOS
    /// decodes that TextMouth reads with readers of its own (`OwnAudioFormat`,
    /// whose `allFileExtensions` are these three). Such a file is decoded in
    /// the app by its reader and written as Apple Lossless
    /// (`OwnAudioConverter`); no `afinfo` or `afconvert` could read it.
    package static let ownReader: Set<String> = [trueAudio, wavPack, monkeysAudio]

    /// The extensions, in lowercase, that only an import takes and the app
    /// itself converts: the formats whose files a book's package never holds
    /// afterwards (`coreAudio` and `ownReader`). Open
    /// Book accepts them, and a package's track scan does not
    /// (`BookFormat.packageTrackExtensions`). The formats TextMouth's FFmpeg
    /// converts are import-only too, and are listed beside these wherever
    /// they are used (`ffmpeg`).
    package static let importOnly: Set<String> = coreAudio.union(ownReader)

    /// The extensions, in lowercase, of every audio format the import
    /// converts (FMT09): Ogg's, `importOnly`, and those TextMouth's
    /// FFmpeg converts (`ffmpeg`, FMT31, FMT50), so
    /// the reader guards keep all of them from Apple's decoders.
    package static let converted: Set<String> = ogg
        .union(importOnly)
        .union(ffmpeg)

    /// The extensions, in lowercase, of files TextMouth writes itself from
    /// its own samples with Apple's encoder and reads back in the app: a
    /// recording's take (`PackageFileNames.originalTakeFileName`) and the audio
    /// editor's takes and passes (`AudioEditPackage`,
    /// `AudioFilterProcessor`) are CAF. An imported CAF is converted at
    /// import like every other format in `converted`, so no CAF
    /// from outside ever reaches a reader.
    package static let ownWorking: Set<String> = ["caf"]

    /// The extensions, in lowercase, of the files FFmpeg converts at import:
    /// Windows Media (wma, asf, wmv), Speex (spx), Musepack (mpc, mp+),
    /// Matroska and WebM (mka, mkv, webm, weba), and the video files macOS
    /// cannot open whose sound is the book (avi, flv, and RealMedia's ra, rm,
    /// and rmvb). Musepack's rare .mpp is not here: it is Microsoft Project's
    /// extension too (the TODO's FU-FFMPEG item), and a Musepack file named
    /// so is still told by its bytes (`FFmpegAudioConverter.converts(_:)`).
    package static let ffmpeg: Set<String> = [
        "wma", "asf", "wmv", "spx", "mpc", "mp+", "mka", "mkv", "webm", "weba", "avi", "flv", "ra", "rm", "rmvb",
    ]

    /// The extensions, in lowercase, of every file TextMouth takes as an
    /// audio book (`BookFormat.audio`'s, which it reads here): first those it
    /// plays as they are, then `importOnly` and `ffmpeg`, each sorted, which
    /// the import converts. An archive's entry named with one of them is
    /// audio, which gives its archive the larger budget (`ArchiveEntryLimits`).
    package static let bookAudio: [String] =
        ["mp3", "m4a", "m4b", "wav", "aiff", "aif", "flac", "alac", "aac", "ogg", "oga", "opus", "mp4", "m4v", "mov"]
        + importOnly.sortedStably()
        + ffmpeg.sortedStably()

    /// Whether the extension of the file at `url`, in any case, is one of
    /// `converted`. This is the extension's answer alone: at import
    /// the content decides as well (`ImportAudioConverter.verdict(for:)`, `needsConversion(among:using:)`),
    /// since a file's extension may say .mp3 or .m4a of an MP2 or Ogg file.
    /// It still answers where the name settles a file at no cost
    /// (`AudioPlaybackService.metadataAsset(for:)`, which asks it before it reads a file's first bytes
    /// for the Ogg signature) and what `ImportAudioConverter.verdict(for:)` counts first.
    package static func isConvertedAtImport(_ url: URL) -> Bool {
        converted.contains(url.pathExtension.lowercased())
    }
}
