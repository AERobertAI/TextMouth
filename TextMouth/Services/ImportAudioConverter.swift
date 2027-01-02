import AVFoundation
import Darwin
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// Converts the audio the import converts to an .m4a file beside it, so
/// TextMouth never hands such a source to a player or decoder. Ogg (Vorbis
/// or Opus, in .ogg, .oga, or .opus files) was the first format (B06);
/// `convertedExtensions` lists them all (FMT09).
///
/// A lossy source (Ogg, AC-3, AMR, MP2, and the like) becomes AAC-LC; a
/// lossless one (PCM, ALAC, FLAC) becomes Apple Lossless, which loses
/// nothing (`Plan`, `plan(for:info:)`). The source is read by `afinfo` and
/// converted by `afconvert`, both from the Mac itself (the app's oldest
/// macOS is 14.0): a format that Mac cannot read or convert is refused by
/// the file's name ("Converting its audio" stops the import, and nothing is
/// left behind). A file that is valid, but in a form of samples the
/// converter fails on, is refused by that form, named after the failure
/// (`Failure.unsupportedSamples`).
///
/// On October 14, 2026 Apple's Vorbis decoder, playing an Ogg track through
/// AVPlayer at 1.5x, locked up inside AudioToolbox and grew TextMouth to
/// 34 GB until the Mac ran out of memory. The same decoder then froze every
/// conversion that decoded Ogg inside TextMouth with AVAssetReader (B09), and
/// no in-process call can be stopped once it spins. So TextMouth never
/// decodes such audio itself: it runs Apple's own `/usr/bin/afconvert` as a
/// child process (`WatchedProcess`), which a watchdog kills when it runs too
/// long, holds too much memory, or stops writing (`ConversionLimits`). All
/// that TextMouth reads of an Ogg file is its first and last bytes, parsed
/// by hand (`OggHeaderReader`, through `inspect(_:)`), with no Apple audio
/// API.
///
/// AAC is written at the source's own average bit rate rounded up to the
/// next standard AAC rate (`bitRate(averaging:channels:accepted:)`), so a
/// track keeps about its size and loses as little as a second lossy encoding
/// can (it can lose a little, even at a higher rate: which is why a lossless
/// source becomes Apple Lossless instead). A file is written under a hidden
/// temporary name, checked by `AudioMediaProbe` (which decodes the .m4a,
/// never the source: it plays, and lasts as long as its source to within
/// `lengthTolerance`), and only then given its final name: the source's
/// stem with .m4a, made unique when taken.
enum ImportAudioConverter {
    // The extension sets and guards below belong to `AudioFormatExtensions`,
    // below the app in TextMouthParsers (FR76); these are their names for the
    // app's callers and tests.

    /// `AudioFormatExtensions.ogg`.
    static let oggExtensions = AudioFormatExtensions.ogg
    /// `AudioFormatExtensions.coreAudio`.
    static let coreAudioExtensions = AudioFormatExtensions.coreAudio
    /// `AudioFormatExtensions.ownReader`.
    static let ownReaderExtensions = AudioFormatExtensions.ownReader
    /// `AudioFormatExtensions.importOnly`.
    static let importOnlyExtensions = AudioFormatExtensions.importOnly
    /// `AudioFormatExtensions.converted`.
    static let convertedExtensions = AudioFormatExtensions.converted
    /// `AudioFormatExtensions.ownWorking`.
    static let ownWorkingExtensions = AudioFormatExtensions.ownWorking

    /// How many files convert at once. Each conversion decodes and encodes
    /// one buffer at a time, so its memory stays small whatever the file's
    /// length. Measured on October 14, 2026 on the user's Mac (four
    /// performance cores, 8 GB) with 20-minute stereo Vorbis tracks: one at
    /// a time ran at 306 times real time with a peak footprint of 16 MB,
    /// four at once at 586 times real time with a peak of 39 MB, so a
    /// 176-track book of about 117 hours converts in about 12 minutes.
    static let maximumConcurrentConversions = 4

    /// How far a converted file's length may differ from its source's and
    /// still be taken: a second, as the task asks. AAC's priming and
    /// padding come to a few dozen milliseconds at most.
    static let lengthTolerance: TimeInterval = 1

    /// How much shorter than its source a converted file may be and still
    /// hold all of its sound (B266). What a sound conversion lacks is a
    /// packet or two, whatever the file's length: measured on December 25,
    /// 2026, with recordings of 10 seconds to half an hour in 39 forms, 158
    /// milliseconds at most, of an MP3 at 8 kHz cut out of a longer Matroska
    /// file, and nothing of most, Ogg among them. An Ogg file of half an hour
    /// without 0.4 percent of its pages came out 7 seconds short, which
    /// `allowedLengthError(for:)` lets pass.
    static let soundLengthError: TimeInterval = 0.2

    /// What ends the hidden name a file has while it is written and
    /// checked (`temporaryURL(beside:)`): the reader never lists a hidden
    /// file (`AudioBookParser.audioFiles(in:)` skips them), and a file left
    /// behind by an interrupted conversion is found by it and removed
    /// (`removeLeftovers(in:)`).
    static let temporarySuffix = ".audio-conversion.m4a"

    /// The suffix before October 18, 2026 (when the converter took every
    /// format the import converts): still recognized, so a leftover from an
    /// earlier version is removed (`isTemporaryName(_:)`).
    static let legacyTemporarySuffix = ".ogg-conversion.m4a"

    /// What ends the hidden name of the stereo PCM file that step 1 of a
    /// downmix writes (`downmixURL(beside:)`), a suffix of its own so that
    /// `isTemporaryName(_:)` knows it: `removeLeftovers(in:)` and the
    /// orphaned-converter sweep find it as they find the .m4a.
    static let downmixSuffix = ".audio-downmix.caf"

    /// The hidden name of a copy FFmpeg reads on either platform ends
    /// with this suffix. The session is told the container, so even a
    /// film's copy can keep the original CAF suffix.
    static let readableCopySuffix = ".audio-readable.caf"

    /// The free space a downmix leaves on the volume beyond its stereo PCM
    /// file: 512 MB, for the .m4a written next and for the rest of the
    /// system (`downmixBytesNeeded(duration:target:)`).
    static let downmixReserveBytes: Int64 = 512 * 1_048_576

    /// The longest file name, in UTF-16 code units, that every supported
    /// file system accepts (exFAT and HFS+ count units; APFS counts
    /// characters, so it accepts at least as much).
    static let maximumNameLength = 255

    /// The standard AAC bit rates of stereo audio, in bits a second; mono's
    /// are half of each (`standardBitRates(channels:)`).
    static let stereoBitRates = [64_000, 80_000, 96_000, 112_000, 128_000, 160_000, 192_000]

    /// One file converted: where it came from and went, and what that took.
    struct Conversion: Equatable, Sendable {
        /// The source file, which a conversion never changes or removes.
        let source: URL
        /// The .m4a file: under its hidden temporary name until it is
        /// given its final one (`givingFinalName(_:)`).
        var converted: URL
        /// How long the source lasts, in seconds.
        let duration: TimeInterval
        /// How long the conversion took, in seconds.
        let secondsTaken: TimeInterval
        /// The source's size in bytes.
        let bytesBefore: Int64
        /// The converted file's size in bytes.
        let bytesAfter: Int64
        /// The AAC bit rate written, in bits a second, or nil when the
        /// encoder chose its own.
        let bitRate: Int?
        /// Whether the decoder refused sound, the .m4a came out short
        /// (B266), or Windows Media had a gap between frames (FU124).
        /// The import tells the listener
        /// (`FileImportService.partlyDecodedNotice(of:)`), and the source is
        /// the only copy of that sound (B165).
        var partlyDecoded = false
        /// Whether the .m4a keeps a refused packet or a timed gap in
        /// its place as silence (FU03, FU124). A frame that failed inside
        /// a packet the decoder took is left out instead.
        var keepsSilence = false
        /// How many of the source's chapters the .m4a has no mark for, past
        /// the most that the FFmpeg session gives (B480).
        var chaptersLeftOut = 0
        /// Whether the source is the only copy of something: of sound that
        /// was not decoded (B165), or of chapters left out.
        var isIncomplete: Bool { partlyDecoded || chaptersLeftOut > 0 }
        /// What a transcript knows the source and the converted file by, once
        /// the library has read both (`readyToCommit()`, B509). An import's
        /// book has no transcript yet, so its conversions have none.
        var fingerprints: Fingerprints?

        /// The fingerprints of a conversion's two files. The converted one
        /// keeps its own under every name it is given.
        struct Fingerprints: Equatable, Sendable {
            let source: FileFingerprint
            let converted: FileFingerprint
        }
        #if os(iOS)
        /// Preserve what the decoder learned before the staged source goes away.
        var missingCorrection = false
        #endif
    }

    /// Why a file could not be converted, in words a listener can be told.
    enum Failure: LocalizedError, LogDescribing, Equatable {
        /// The audio file could not be read as audio, or is only in the cloud.
        case unreadable(fileName: String)
        /// The converted file failed its check: it would not play, or its
        /// length was not its source's.
        case checkFailed(fileName: String, reason: String)
        /// The converted file could not be given its final name.
        case cannotName(fileName: String)
        /// The watchdog killed the converting process, or a limit of its own
        /// ended the conversion, for `reason`.
        case killed(fileName: String, reason: StopReason)
        /// The converting process ended in failure with exit `status`, or
        /// could not be started (status -1).
        case processFailed(fileName: String, status: Int32)
        /// The volume holds too little free space for the stereo PCM file of
        /// a downmix and the room to spare (`downmixBytesNeeded`); nothing
        /// was run. `bytesNeeded` is the free space it needs.
        case notEnoughSpace(fileName: String, bytesNeeded: Int64)
        /// The file has `channels` channels, more than any layout TextMouth
        /// takes for granted (`OwnAudioSamples.assumedLayouts`), and does not
        /// say which is which, so afconvert would keep the first two, often
        /// not the speech. Nothing was run.
        case unlabelledChannels(fileName: String, channels: Int)
        /// One of TextMouth's own readers (`OwnAudioFormat`) gave the file
        /// up, for `problem`: it is damaged, cut short, or of a form the
        /// reader refuses.
        case notRead(fileName: String, problem: OwnAudioError)
        /// The audio one of TextMouth's own readers decoded could not be
        /// written as an .m4a, for `reason` (an error's domain and code).
        case notWritten(fileName: String, reason: String)
        /// The file is valid, but its samples are of a form no decoder reads (`AudioSampleForm`, B15), and the
        /// converter failed on it, or nothing opened it: it is not damaged.
        case unsupportedSamples(fileName: String, form: AudioSampleForm)

        var errorDescription: String? {
            switch self {
            case let .unreadable(fileName):
                // Translators: Audio import conversion error (unreadable or cloud-only). %@: file name.
                return InterfaceText.line("failure.unreadable.converting", "The audio file \(fileName) could not be read for converting.")
            case let .checkFailed(fileName, reason):
                // Translators: Audio conversion error. %1$@: source file name. %2$@: reason phrase, no full stop.
                return InterfaceText.line("failure.checkFailed", "The audio converted from \(fileName) failed its check: \(reason).")
            case let .cannotName(fileName):
                // Translators: Audio conversion error. %@: source file name.
                return InterfaceText.line("failure.cannotName", "The audio converted from \(fileName) could not be given its name.")
            case let .killed(fileName, reason):
                // Translators: Audio conversion stopped. %1$@: source file name. %2$@: clause after "because", such as "it ran longer than 62 seconds".
                return InterfaceText.line("failure.killed", "Converting \(fileName) was stopped because \(reason.clause).")
            case let .processFailed(fileName, status):
                // Translators: Audio conversion error. %1$@: source file name. %2$@: exit code, no digit grouping.
                return InterfaceText.line("failure.processFailed", "Converting \(fileName) failed (the converter ended with code \(String(status))).")
            case let .notEnoughSpace(fileName, bytesNeeded):
                // Translators: Audio conversion error. %1$@: source file name. %2$@: space needed with unit, such as "1.2 GB".
                return InterfaceText.line("failure.notEnoughSpace", "There is not enough free disk space to convert \(fileName): it needs \(ImportProgressWording.size(bytesNeeded)) free.")
            case let .unlabelledChannels(fileName, channels):
                // Translators: Audio conversion error. %1$@: file name. %2$lld: channel count, always over two.
                return InterfaceText.line("failure.unlabelledChannels", "The audio file \(fileName) has \(number: channels) channels but does not say which is which, so TextMouth cannot mix it to stereo.")
            case let .notRead(fileName, problem):
                return OwnAudioWording.sentence(for: problem, fileName: fileName)
            case let .notWritten(fileName, reason):
                // Translators: Audio .m4a save error. %1$@: source file name. %2$@: system error domain and code.
                return InterfaceText.line("failure.notWritten", "The audio converted from \(fileName) could not be written (\(reason)).")
            case let .unsupportedSamples(fileName, form):
                return AudioSampleFormWording.refusal(fileName: fileName, form: form)
            }
        }

        /// The failure in English for the debug log, which stays English
        /// whatever language the interface speaks (FR34).
        var logDescription: String {
            switch self {
            case let .unreadable(fileName):
                return "The audio file \(fileName) could not be read for converting." // l10n: no (debug log)
            case let .checkFailed(fileName, reason):
                return "The audio converted from \(fileName) failed its check: \(reason)." // l10n: no (debug log)
            case let .cannotName(fileName):
                return "The audio converted from \(fileName) could not be given its name." // l10n: no (debug log)
            case let .killed(fileName, reason):
                return "Converting \(fileName) was stopped because \(reason.words)." // l10n: no (debug log)
            case let .processFailed(fileName, status):
                return "Converting \(fileName) failed (the converter ended with code \(status))." // l10n: no (debug log)
            case let .notEnoughSpace(fileName, bytesNeeded):
                return "There is not enough free disk space to convert \(fileName): it needs \(bytesNeeded) bytes free." // l10n: no (debug log)
            case let .unlabelledChannels(fileName, channels):
                return "The audio file \(fileName) has \(channels) channels but does not say which is which." // l10n: no (debug log)
            case let .notRead(fileName, _):
                return "TextMouth's own reader could not read the audio file \(fileName)." // l10n: no (debug log)
            case let .notWritten(fileName, reason):
                return "The audio converted from \(fileName) could not be written (\(reason))." // l10n: no (debug log)
            case let .unsupportedSamples(fileName, _):
                return "The audio file \(fileName) is of a form no decoder reads." // l10n: no (debug log)
            }
        }
    }

    // MARK: - Which Files

    /// Whether the file at `url` is Ogg audio, by its extension in any case.
    static func isOgg(_ url: URL) -> Bool {
        oggExtensions.contains(url.pathExtension.lowercased())
    }

    /// `AudioFormatExtensions.isConvertedAtImport(_:)`.
    static func isConvertedAtImport(_ url: URL) -> Bool {
        AudioFormatExtensions.isConvertedAtImport(url)
    }

    /// `AudioFormatExtensions.isNeverDecodedInApp(_:)`, the guard every reader asks.
    static func isNeverDecodedInApp(_ url: URL) -> Bool {
        AudioFormatExtensions.isNeverDecodedInApp(url)
    }

    /// `AudioFormatExtensions.mustBeConverted(_:)`, which a conversion goes by.
    static func mustBeConverted(_ url: URL) -> Bool {
        AudioFormatExtensions.mustBeConverted(url)
    }

    /// The tracks of the folder `folder` that the import converts whatever
    /// their extension and wherever the bytes alone settle it
    /// (`verdict(for:)` is `.convert`), found by the reader's own rules. A
    /// track the bytes leave open (MPEG-4, unknown content) is not listed: it
    /// needs `afinfo`, which `needsConversion(among:using:)` asks.
    static func filesToConvert(in folder: URL) -> [URL] {
        tracks(in: folder, scan: .importing) { verdict(for: $0) == .convert }
    }

    // MARK: - Which Files, by Content

    /// What the import does about the file at `url`, going by its extension
    /// and its content: `.convert` when the extension is one the import
    /// converts, no reader may decode the file (`mustBeConverted(_:)`:
    /// Opus or Vorbis in any track of an MPEG-4 file, B88), or its first
    /// bytes are of a format it converts (`AudioContentSniffer`; a file is
    /// converted whatever it is named, and the guards refuse a converted
    /// extension all the same); `.leave` when the bytes are of a format
    /// TextMouth plays; `.askAfinfo` when they do not settle it (MPEG-4,
    /// QuickTime, unrecognized or unreadable content).
    static func verdict(for url: URL) -> AudioContentSniffer.Verdict {
        if isConvertedAtImport(url) || mustBeConverted(url) { return .convert }
        return AudioContentSniffer.verdict(for: AudioContentSniffer.kind(of: url))
    }

    /// Whether a file that `afinfo` describes by `formatID` (its first
    /// track's codec) and `fileType` (its container) plays as it is: AAC
    /// (`aac `, `aach`, `aacp`) in MPEG-4, QuickTime, or ADTS; Apple Lossless
    /// (`alac`) in MPEG-4 or QuickTime, unless it holds a 20-bit source
    /// (`unreadableAppleLosslessBits`, with `bitsPerSample`); MP3 (`.mp3`) in
    /// MPEG audio, MPEG-4, or QuickTime. Every other codec or container is
    /// converted. A nil `fileType` (the container is not known) asks about the
    /// codec alone.
    static func playsAsIs(formatID: String, fileType: String?, bitsPerSample: Int? = nil) -> Bool {
        let mpeg4Containers: Set<String> = ["m4af", "m4bf", "mp4f", "qt", "moov"]
        let containers: Set<String>
        switch formatID.trimmingCharacters(in: .whitespaces) {
        case "aac", "aach", "aacp": containers = mpeg4Containers.union(["adts"])
        case "alac":
            // AVAssetReader cannot read Apple Lossless of a 20-bit source (the probe would call the file
            // damaged), so it is converted, written at 24 bits (`appleLosslessBitDepth(forBitsPerSample:)`).
            if bitsPerSample == unreadableAppleLosslessBits { return false }
            containers = mpeg4Containers
        case ".mp3": containers = mpeg4Containers.union(["mpg3"])
        default: return false
        }
        guard let fileType else { return true }
        return containers.contains(fileType.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// The bit depth of the source an Apple Lossless file may hold that
    /// AVAssetReader cannot read, so that the file is converted rather than
    /// played as it is (`playsAsIs`): 20, the depth `afconvert` and
    /// AVFoundation's writer used to write (B15).
    static let unreadableAppleLosslessBits = 20

    /// The files among `files` that the import converts, in their order: by
    /// their extension and content (`verdict(for:)`), and, for those that
    /// leaves open, by their first sound track (`isConvertedByWhatItHolds`),
    /// at most `maximumConcurrentConversions` asked at once. A file `afinfo`
    /// cannot read is left as it is: `afconvert` could not convert it either,
    /// and the probe refuses it as before.
    /// - Throws: `CancellationError` only.
    static func needsConversion(among files: [URL], using tool: AudioFileInfo.Tool = .afinfo) async throws -> [URL] {
        let verdicts = files.map(verdict(for:))
        var converts = verdicts.map { $0 == .convert }
        let undecided = verdicts.indices.filter { verdicts[$0] == .askAfinfo }
        // Limit concurrent checks even for a folder with thousands of files.
        for start in stride(from: 0, to: undecided.count, by: maximumConcurrentConversions) {
            let group = undecided[start..<min(start + maximumConcurrentConversions, undecided.count)]
            let answers = try await withThrowingTaskGroup(of: (Int, Bool).self, returning: [(Int, Bool)].self) { tasks in
                for index in group {
                    let file = files[index]
                    tasks.addTask { (index, try await isConvertedByWhatItHolds(file, using: tool)) }
                }
                var results: [(Int, Bool)] = []
                for try await answer in tasks { results.append(answer) }
                return results
            }
            for (index, answer) in answers { converts[index] = answer }
        }
        return zip(files, converts).filter(\.1).map(\.0)
    }

    /// Whether the import converts the file at `url` for the codec of its
    /// first sound track: the one afinfo names, or on the iPhone, which has no
    /// afinfo, the one an MPEG-4 file's header does (`isConvertedByItsHeader`).
    private static func isConvertedByWhatItHolds(_ url: URL, using tool: AudioFileInfo.Tool) async throws -> Bool {
        #if os(iOS)
        return isConvertedByItsHeader(url)
        #else
        guard let facts = try await AudioFileInfo.read(url, using: tool) else { return false }
        return !playsAsIs(formatID: facts.formatID, fileType: facts.fileType, bitsPerSample: facts.bitsPerSample)
        #endif
    }

    /// Whether the iPhone converts the MPEG-4 or QuickTime file at `url`, by
    /// the codec of its first sound track (`MPEG4SoundTracks.firstCodec(in:)`):
    /// it converts what the Mac does (`playsAsIs`), as far as its FFmpeg
    /// decodes it (FU69). Any other codec stays as it is, for the player to
    /// try. False for any other file, and for one only in the cloud, which is
    /// never downloaded for the question.
    /// - Parameter isDataless: Whether a file is only in the cloud.
    static func isConvertedByItsHeader(_ url: URL, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Bool {
        guard !isDataless(url), let file = OwnAudioBytes(path: url.path),
              let codec = MPEG4SoundTracks(file)?.firstCodec(in: file) else { return false }
        return codecsConvertedFromMPEG4.contains(codec.formatID)
            && !playsAsIs(formatID: codec.formatID, fileType: nil, bitsPerSample: codec.bitsPerSample)
    }

    /// The codecs, as `MPEG4SoundTracks` names them, that the iPhone's FFmpeg
    /// decodes out of an MPEG-4 or QuickTime file, besides Opus and Vorbis,
    /// AAC, and MP3: MP1 and MP2, AC-3 and Enhanced AC-3, DTS, TrueHD, AMR,
    /// FLAC and Apple Lossless, QuickTime's ADPCM, and linear, A-law, and
    /// mu-law PCM.
    private static let codecsConvertedFromMPEG4: Set<String> = [
        ".mp1", ".mp2", "ac-3", "ec-3", "dtsc", "dtsh", "dtsl", "dtse", "mlpa", "samr", "sawb", "flac", "alac", "ima4",
        "lpcm", "ipcm", "fpcm", "sowt", "twos", "raw ", "in24", "in32", "fl32", "fl64", "alaw", "ulaw",
    ]

    /// The tracks of the folder `folder` that the import converts, by
    /// extension and content, `needsConversion(among:using:)` deciding the
    /// ones the bytes leave open.
    /// - Throws: `CancellationError` only.
    static func tracksNeedingConversion(in folder: URL, using tool: AudioFileInfo.Tool = .afinfo) async throws -> [URL] {
        try await needsConversion(among: tracks(in: folder, scan: .importing) { _ in true }, using: tool)
    }

    /// The tracks of `folder` that `accepts` takes, in Finder's order, found
    /// by the reader's own walk (`AudioBookParser.audioFiles(in:scan:)`:
    /// wrapper folders count; hidden files, AppleDouble sidecars, and
    /// symbolic links do not); none when the folder can't be read.
    /// - Parameter scan: `.importing` for a folder being imported, and
    ///   `.package` for that of a book in the library, where a stray .ac3 is
    ///   no track and must not become one by its conversion.
    static func tracks(in folder: URL, scan: AudioBookParser.TrackScan, where accepts: (URL) -> Bool) -> [URL] {
        ((try? AudioBookParser.audioFiles(in: folder, scan: scan)) ?? []).filter(accepts)
    }

    // MARK: - The Settings

    /// The standard AAC bit rates for `channels` channels, in bits a
    /// second: stereo's for two or more, half of each for mono.
    static func standardBitRates(channels: Int) -> [Int] {
        channels >= 2 ? stereoBitRates : stereoBitRates.map { $0 / 2 }
    }

    /// The bit rate a source of `average` bits a second in `channels`
    /// channels is encoded at: the next standard AAC rate at or above its
    /// average (the highest standard rate for anything above it), so a
    /// track keeps about its size and loses as little as it can. Where the encoder
    /// doesn't take that rate at the sample rate written, `accepted` (the
    /// rates it does take) gives the nearest one above, or its highest;
    /// nil when it names none, so the encoder chooses.
    static func bitRate(averaging average: Double, channels: Int, accepted: [Int]) -> Int? {
        let standard = standardBitRates(channels: channels)
        let chosen = standard.first { Double($0) >= average } ?? standard.last ?? 64_000
        guard !accepted.isEmpty else { return nil }
        if accepted.contains(chosen) { return chosen }
        return accepted.filter { $0 >= chosen }.min() ?? accepted.max()
    }

    /// The sample rate a source at `rate` is encoded at: its own when the
    /// AAC encoder takes it (`RecordingEncoder.aacSampleRates`), otherwise
    /// 44.1 kHz for a rate of that family (a multiple of 11,025 Hz) and
    /// 48 kHz for any other.
    static func sampleRate(for rate: Double) -> Double {
        if RecordingEncoder.aacSampleRates.contains(rate) { return rate }
        let isOfCDFamily = rate > 0 && rate.truncatingRemainder(dividingBy: 11_025) == 0
        return isOfCDFamily ? 44_100 : 48_000
    }

    /// What the converter knows of a source before it converts it: read from
    /// an Ogg file's own bytes (`OggHeaderReader`) or from `afinfo` in a
    /// watched child process (`AudioFileInfo`), never by decoding a sample in
    /// the app (`inspect(_:)`).
    struct SourceInfo: Equatable, Sendable {
        /// The sample rate, in hertz.
        let sampleRate: Double
        /// The number of channels.
        let channels: Int
        /// How long it lasts, in seconds, as the container says.
        let duration: TimeInterval
        /// The codec: "vorbis" or "opus" for Ogg, otherwise afinfo's format
        /// ("lpcm", "alac", "flac", "ac-3", "samr", ".mp2", "ima4", ...).
        let formatID: String
        /// The bits in a sample of PCM, or of the source a lossless codec
        /// kept; nil for floating-point PCM and for lossy codecs.
        let bitsPerSample: Int?
        /// Whether the codec keeps every bit of its source (PCM, ALAC, FLAC),
        /// so the import writes Apple Lossless rather than AAC.
        let isLossless: Bool
        /// Whether the file says which channel is which. Always true for an
        /// Ogg file, whose channel order its specification fixes, and for
        /// mono and stereo; false only for a file of more than two channels
        /// that gives no layout (`AudioFileInfo.hasChannelLayout`), which is
        /// mixed to stereo as the usual one for that many channels
        /// (`OwnAudioSamples.assumedLayouts`).
        var hasChannelLayout = true
        /// The source's chapters, which no conversion carries (FMT17): an Ogg
        /// file's CHAPTERnnn comments (`OggHeaderReader.Tags.chapters`), the
        /// markers afinfo lists of any other (`AudioFileInfo.markers`), or an
        /// MPEG-4 file's own (`NeroChapterReader.chaptersToKeep(of:)`), which
        /// afinfo doesn't read.
        /// A conversion that keeps chapters writes them into the .m4a's
        /// chapter track (`ChapterTrackWriter`).
        var chapters: [NeroChapterReader.Chapter] = []
        /// The book tags afconvert leaves out. The other converters write their own.
        var tags = OwnAudioTags()
        /// How the samples of linear PCM are stored (`AudioFileInfo.sampleForm`), or nil for other audio: when
        /// the converter fails on a form no decoder reads, the failure names it (`Failure.unsupportedSamples`, B15).
        var sampleForm: AudioSampleForm? = nil
        /// The format, when the file is one that TextMouth's own readers
        /// decode: it is then converted in the app (`OwnAudioConverter`), by
        /// no child process. Nil for every other source.
        var ownReader: OwnAudioFormat? = nil
    }

    /// What the import does with one audio file.
    enum Plan: Equatable, Sendable {
        /// The file is of a format TextMouth plays as it is.
        case leaveAsItIs
        /// A lossy source is encoded as AAC-LC in an .m4a file.
        case convertToAAC
        /// A lossless source is written as Apple Lossless in an .m4a file.
        case convertToAppleLossless
    }

    /// What the import does with `source`, described by `info`: nothing for
    /// a file it plays as it is, Apple Lossless for a lossless source
    /// (nothing is lost), AAC for any other. The file is converted when its
    /// extension is one the import converts, when its bytes are of a format
    /// it converts, or when its bytes leave it open (MPEG-4, QuickTime, or
    /// unrecognized content) and `info`'s codec is not one it plays
    /// (`playsAsIs(formatID:fileType:)`), as `needsConversion(among:using:)`
    /// decides. A file whose bytes cannot be read is judged by its extension
    /// alone.
    static func plan(for source: URL, info: SourceInfo) -> Plan {
        let converts: Bool
        switch verdict(for: source) {
        case .convert: converts = true
        case .leave: converts = false
        case .askAfinfo:
            // Like needsConversion(among:), the codec decides MPEG-4 and unrecognized
            // content; a file that cannot be read at all keeps its extension's answer.
            let isReadable = AudioContentSniffer.firstBytes(of: source, upTo: 1) != nil
            converts = isReadable
                && !playsAsIs(formatID: info.formatID, fileType: nil, bitsPerSample: info.bitsPerSample)
        }
        guard converts else { return .leaveAsItIs }
        return info.isLossless ? .convertToAppleLossless : .convertToAAC
    }

    /// The sample rate, channels, length, and codec of the file at `url`. An
    /// Ogg file's come from its own bytes by `OggHeaderReader` (REV17a); any
    /// other file's from `afinfo` in a child process (`AudioFileInfo`). No
    /// Apple audio API opens the file in this process, so neither AudioFile's
    /// demuxer nor Apple's Vorbis decoder ever runs in TextMouth. Nil when
    /// the file isn't there, is only in the cloud, or can't be read as audio.
    /// - Parameter afinfo: what runs afinfo: Apple's tool in a watched
    ///   child, unless a test of a lying header stands in for it.
    /// - Throws: `CancellationError` only.
    static func inspect(_ url: URL, using afinfo: AudioFileInfo.Tool = .afinfo) async throws -> SourceInfo? {
        guard FileManager.default.fileExists(atPath: url.path), !DatalessFiles.isDataless(url) else { return nil }
        // A format of TextMouth's own readers is told by its bytes and read
        // by its reader; a file the reader refuses reads as no audio here
        // (`convert` asks the reader itself, to say why).
        if OwnAudioConverter.format(of: url) != nil { return try? OwnAudioConverter.sourceInfo(of: url) }
        if isOgg(url) { // lint-ok: Ogg alone is read from its own bytes; every other format by afinfo
            guard let header = OggHeaderReader.read(at: url) else { return nil }
            return SourceInfo(
                sampleRate: header.sampleRate, channels: header.channels, duration: header.duration,
                formatID: formatID(of: header.codec), bitsPerSample: header.bitsPerSample,
                // FLAC keeps every bit of its source, so it becomes Apple Lossless; Vorbis and Opus are lossy.
                isLossless: header.codec == .flac,
                chapters: header.tags.chapters, tags: header.tags.book
            )
        }
        guard let facts = try await AudioFileInfo.read(url, using: afinfo) else { return nil }
        let markers = facts.markerChapters
        let metadata = convertedMetadata(of: url, as: FFmpegContainer.ofAppleConverted(fileAt: url))
        return SourceInfo(
            sampleRate: facts.sampleRate, channels: facts.channels, duration: facts.duration,
            formatID: facts.formatID, bitsPerSample: facts.bitsPerSample, isLossless: facts.isLossless,
            hasChannelLayout: facts.hasChannelLayout,
            chapters: markers.isEmpty ? metadata.chapters : markers, tags: metadata.tags, sampleForm: facts.sampleForm
        )
    }

    /// The format an Ogg stream's codec is known by in `SourceInfo`, as
    /// afinfo would name it; a switch, so that a codec the header reader
    /// learns must be named here too.
    private static func formatID(of codec: OggHeaderReader.Codec) -> String {
        switch codec {
        case .vorbis: return "vorbis"
        case .opus: return "opus"
        case .flac: return "flac"
        }
    }

    /// The most channels TextMouth writes, AAC or Apple Lossless: two. A
    /// source of more is mixed down to stereo (`needsDownmix(_:)`).
    static let maximumChannels = 2

    /// Whether the source described by `info` has more channels than
    /// TextMouth writes, so it is converted in two steps (`downmixArguments`,
    /// then `afconvertArguments`).
    static func needsDownmix(_ info: SourceInfo) -> Bool {
        info.channels > maximumChannels
    }

    /// The Apple Lossless bit depth that holds a source of `bits` bits a
    /// sample: 16, 24, or 32, the smallest that fits; 24 when the depth is
    /// unknown or the samples are floating-point numbers (nil). A source of
    /// 17 to 20 bits is written at 24, which holds every sample exactly:
    /// AVAssetReader cannot read the 20-bit Apple Lossless file that
    /// afconvert and AVFoundation's writer make, so the import's own check
    /// refused it as undecodable (train 1117-0431, B15).
    static func appleLosslessBitDepth(forBitsPerSample bits: Int?) -> Int {
        guard let bits else { return 24 }
        switch bits {
        case ...16: return 16
        case ...24: return 24
        default: return 32
        }
    }

    /// The flag afconvert takes after `alac/` for an Apple Lossless bit
    /// depth (`appleLosslessBitDepth(forBitsPerSample:)`): 1, 3, or 4 for 16,
    /// 24, or 32 bits (2 is 20 bits, never asked for). Without it afconvert
    /// writes 32-bit samples, five times the size of a 16-bit source's.
    static func appleLosslessFlag(forBitDepth depth: Int) -> Int {
        switch depth {
        case 16: return 1
        case 24: return 3
        default: return 4
        }
    }

    /// How a source described by `info`, a file of `bytes` bytes, is written.
    /// TextMouth writes at most two channels: an audiobook is one listening
    /// stream, and a film's or a radio drama's dialogue lives in the centre
    /// channel, which a stereo mix puts in both ears on every path (the
    /// player, the editor, transcription, MP3 export). A source of more than
    /// two channels, lossy or lossless, is mixed down to stereo
    /// (`downmixArguments`); mono and stereo are written as they are. A lossy
    /// source becomes AAC-LC at its channels (two at most), its own sample
    /// rate where AAC takes it (`sampleRate(for:)`), and its average bit
    /// rate, bytes × 8 ÷ duration, rounded up to the next standard rate of
    /// stereo (or mono). A lossless source (`appleLosslessBitDepth` set)
    /// becomes Apple Lossless at its own rate and channels (two at most),
    /// with no bit rate.
    struct Target: Equatable, Sendable {
        /// The channels written: one or two, for AAC and Apple Lossless
        /// alike.
        let channels: Int
        /// The sample rate written, in hertz.
        let sampleRate: Double
        /// The bit rate written, in bits a second; nil when the encoder
        /// chooses, and always nil for Apple Lossless.
        let bitRate: Int?
        /// The bit depth of Apple Lossless samples; nil means AAC.
        var appleLosslessBitDepth: Int? = nil
    }

    /// The `Target` for `info` and `bytes`; see `Target`.
    static func target(for info: SourceInfo, bytes: Int64) -> Target {
        target(for: info, averageBitRate: Double(bytes) * 8 / info.duration)
    }

    /// The `Target` for `info` whose lossy codec averages `average` bits a
    /// second (ignored for a lossless one); see `Target`. The ffmpeg import
    /// gives its sound stream's own rate (FMT31), since a video file's size
    /// counts its pictures too.
    static func target(for info: SourceInfo, averageBitRate average: Double) -> Target {
        if info.isLossless {
            return Target(
                channels: min(max(info.channels, 1), maximumChannels),
                sampleRate: info.sampleRate,
                bitRate: nil,
                appleLosslessBitDepth: appleLosslessBitDepth(forBitsPerSample: info.bitsPerSample)
            )
        }
        let channels = min(max(info.channels, 1), maximumChannels)
        let rate = sampleRate(for: info.sampleRate)
        return Target(
            channels: channels,
            sampleRate: rate,
            bitRate: bitRate(
                averaging: average,
                channels: channels,
                accepted: AudioRenderSettings.acceptedAACBitRates(sampleRate: rate, channels: channels)
            )
        )
    }

    /// The arguments of afconvert for writing `input` to `output` as `target`
    /// from a source described by `info`: an .m4a file of AAC at the bit
    /// rate, with the sample rate (`-d aac@rate`) only where it differs from
    /// the source's, or of Apple Lossless (`-d alac/<flag>`,
    /// `appleLosslessFlag`) at the source's rate. The channel count is never
    /// passed (`-c`): afconvert refuses it for AAC above stereo and for
    /// Apple Lossless above eight channels ("ExtAudioFileSetProperty
    /// ('cclo') failed"), so a source of more than two channels is first
    /// mixed down to a stereo PCM file (`downmixArguments`), and this is
    /// called with that file as `input`.
    static func afconvertArguments(from input: URL, to output: URL, info: SourceInfo, target: Target) -> [String] {
        if let depth = target.appleLosslessBitDepth {
            return ["-f", "m4af", "-d", "alac/\(appleLosslessFlag(forBitDepth: depth))", input.path, output.path]
        }
        var format = "aac"
        if target.sampleRate != info.sampleRate { format += "@\(Int(target.sampleRate))" }
        var arguments = ["-f", "m4af", "-d", format]
        if let bitRate = target.bitRate { arguments += ["-b", String(bitRate)] }
        return arguments + [input.path, output.path]
    }

    /// The bit depth of the stereo PCM file that step 1 of a downmix writes
    /// for `target`: 16 bits for AAC, which keeps no more; for Apple
    /// Lossless the depth of its samples (`appleLosslessBitDepth`, which is
    /// never 20, a depth PCM has no form of).
    static func downmixBitDepth(for target: Target) -> Int {
        target.appleLosslessBitDepth ?? 16
    }

    /// The free space a downmix of a track lasting `duration` seconds,
    /// written as `target`, needs on the volume: the stereo PCM file of
    /// step 1 (duration × sample rate × two channels × bytes a sample,
    /// uncompressed, so a long track's file is large) and the reserve
    /// (`downmixReserveBytes`). The length and the rate are capped as an
    /// output cap's are (`cappedSeconds(_:)`, `cappedSampleRate(_:)`), so
    /// no header can overflow the count.
    static func downmixBytesNeeded(duration: TimeInterval, target: Target) -> Int64 {
        let frames = Int64((cappedSeconds(duration) * cappedSampleRate(target.sampleRate)).rounded())
        return frames * Int64(maximumChannels) * Int64(downmixBitDepth(for: target) / 8) + downmixReserveBytes
    }

    /// The two processes a conversion can run, for the cap on what each may
    /// write.
    enum Step: Equatable, Sendable {
        /// Step 1 of a downmix: stereo linear PCM in a CAF.
        case downmix
        /// The encoder: AAC or Apple Lossless in an .m4a.
        case encode
    }

    /// The bit rate the cap assumes where the AAC encoder chooses its own
    /// (`Target.bitRate` is nil): 320,000 bits a second, the most it writes.
    static let encoderChosenBitRate = 320_000

    /// A cap, or the free space a downmix needs, never counts a track
    /// longer than this many seconds or a sample rate above
    /// `maximumCappedSampleRate`, so a lying header cannot overflow the
    /// arithmetic (`AudioFileInfo` already refuses lengths over a year, and
    /// `convert` refuses a rate above `maximumCappedSampleRate`).
    private static let maximumCappedSeconds: Double = 366 * 24 * 3_600
    private static let maximumCappedSampleRate: Double = 10_000_000

    /// `duration` as the size arithmetic (an output cap, a downmix's free
    /// space) counts it: from 0 to `maximumCappedSeconds`, and 0 when it is
    /// not a finite number.
    private static func cappedSeconds(_ duration: TimeInterval) -> Double {
        duration.isFinite ? min(max(duration, 0), maximumCappedSeconds) : 0
    }

    /// `sampleRate` as the size arithmetic (an output cap, a downmix's free
    /// space) counts it: from 0 to `maximumCappedSampleRate`, and 0 when it
    /// is not a finite number.
    private static func cappedSampleRate(_ sampleRate: Double) -> Double {
        sampleRate.isFinite ? min(max(sampleRate, 0), maximumCappedSampleRate) : 0
    }

    /// How many bytes `step` is expected to write for a track lasting
    /// `duration` seconds, converted as `target`: AAC, duration × bit rate ÷
    /// 8 (`encoderChosenBitRate` where the encoder chooses); Apple Lossless
    /// and the downmix's PCM, duration × rate × channels × bytes a sample
    /// (`downmixBitDepth(for:)`; two channels for the PCM). Uncompressed
    /// size is the most Apple Lossless can take.
    static func expectedOutputBytes(of step: Step, duration: TimeInterval, target: Target) -> Int64 {
        let seconds = cappedSeconds(duration)
        let rate = cappedSampleRate(target.sampleRate)
        let bytesPerSample = Double(downmixBitDepth(for: target) / 8)
        switch step {
        case .downmix:
            return Int64(seconds * rate * Double(maximumChannels) * bytesPerSample)
        case .encode where target.appleLosslessBitDepth != nil:
            return Int64(seconds * rate * Double(target.channels) * bytesPerSample)
        case .encode:
            return Int64(seconds * Double(target.bitRate ?? encoderChosenBitRate) / 8)
        }
    }

    /// The most a step may write before the watchdog and the kernel stop it:
    /// four times what it is expected to write, and 16 MB more
    /// (`outputCapReserveBytes`), so a header that lies about a file's length
    /// cannot fill the disk.
    static func outputCap(of step: Step, duration: TimeInterval, target: Target) -> Int64 {
        expectedOutputBytes(of: step, duration: duration, target: target) * 4 + outputCapReserveBytes
    }

    /// The bytes added to four times a step's expected output to make its cap.
    static let outputCapReserveBytes: Int64 = 16 * 1_048_576

    /// The bytes free on the volume that holds `folder` for TextMouth's use
    /// (`volumeAvailableCapacityForImportantUsageKey`, which counts space the
    /// system can purge); nil when the volume can't say.
    static func availableBytes(on folder: URL) -> Int64? {
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// The arguments of afconvert for step 1 of a downmix: writing `input`,
    /// a source of more than two channels in any layout, to `output`, a
    /// CAF of stereo linear PCM (`-f caff -d LEI<bits>@<rate> -c 2`) at the
    /// bit depth (`downmixBitDepth(for:)`) and the sample rate `target`
    /// writes, so step 2 changes neither. Measured on macOS 26.3.1:
    /// afconvert mixes 3.0 and 5.1 AC-3, 5.1 E-AC-3, and a 10-channel
    /// Wave64 down to stereo PCM in this one step, where it refuses `-c 2`
    /// with the AAC and Apple Lossless encoders themselves.
    ///
    /// `--mix` is essential: without it `-c` "adds or removes channels
    /// without regard to order", and a 5.1 PCM source whose dialogue is in
    /// the centre channel came out silent in both channels (-93 dBFS
    /// against the centre's -21 dBFS); with it both channels carry the
    /// centre, 10.7 dB down (the normalized ITU downmix). AC-3 and E-AC-3
    /// are mixed by their own decoder either way. Of a source that does not
    /// say which channel is which, afconvert keeps the first two, so it is
    /// told what `info`'s channels are taken for
    /// (`OwnAudioSamples.assumedLayouts`): with two layouts, the first is the
    /// source's and the second the output's.
    /// These arguments are in this one function so that the mix
    /// can be changed in one place.
    static func downmixArguments(from input: URL, to output: URL, info: SourceInfo, target: Target) -> [String] {
        let assumed = info.hasChannelLayout ? nil : OwnAudioSamples.assumedLayouts[info.channels]
        return [
            "-f", "caff", "-d", "LEI\(downmixBitDepth(for: target))@\(Int(target.sampleRate))", // l10n: no (afconvert's arguments)
            "-c", String(maximumChannels), "--mix",
        ] + (assumed.map { ["-l", $0.coreAudioName, "-l", "Stereo"] } ?? []) + [input.path, output.path] // l10n: no (afconvert's arguments)
    }

    // MARK: - The Converting Process

    /// What runs a conversion, and what watches it: afconvert under the
    /// watchdog's rules in the app, replaced in tests by a stand-in child
    /// (a `sleep`, or a script that writes slowly) and tight limits.
    struct Tool: Sendable {
        /// The executable and arguments that write `output` from `input`.
        var command: @Sendable (_ input: URL, _ output: URL, _ info: SourceInfo, _ target: Target)
            -> (executable: URL, arguments: [String])
        /// The executable and arguments that write `output`, a CAF of stereo
        /// PCM, from `input`, a source of more than two channels: step 1 of
        /// a downmix. Afconvert's by default; a test's stand-in replaces it
        /// together with `command`, so it drives each step.
        var downmixCommand: @Sendable (_ input: URL, _ output: URL, _ info: SourceInfo, _ target: Target)
            -> (executable: URL, arguments: [String]) = { input, output, info, target in
                (URL(fileURLWithPath: "/usr/bin/afconvert"), downmixArguments(from: input, to: output, info: info, target: target))
            }
        /// The bytes free on the volume that holds the given folder, or nil
        /// when unknown (the conversion then goes on). The real reading by
        /// default; a test replaces it.
        var availableBytes: @Sendable (_ folder: URL) -> Int64? = { ImportAudioConverter.availableBytes(on: $0) }
        /// What reads the facts of a source that is not Ogg before it is
        /// converted (`inspect(_:using:)`): afinfo in a watched child by
        /// default. It is here for tests of lying headers, whose stand-in
        /// prints the facts such a header states.
        var info: AudioFileInfo.Tool = .afinfo
        /// What the watchdog allows a conversion of a track lasting the
        /// given seconds.
        var limits: @Sendable (_ duration: TimeInterval) -> WatchedProcess.Limits
        /// How the watchdog reads the child's resident memory.
        var residentMemory: @Sendable (pid_t) -> Int64?
        /// What converts the files only ffmpeg reads (FMT31,
        /// `FFmpegAudioConverter.converts(_:)`), which `convert` hands to it.
        /// Nil means `FFmpegAudioConverter.tool`, which a test may bind; an
        /// import reads that on its own thread and sets it here
        /// (`FileImportService.convertTracks`), since the conversions' tasks
        /// do not inherit it.
        var ffmpeg: FFmpegAudioConverter.Tool? = nil

        /// This tool with `ffmpeg` settled: its own, else
        /// `FFmpegAudioConverter.tool` as the calling thread sees it.
        func resolvingFFmpeg() -> Tool {
            var resolved = self
            resolved.ffmpeg = ffmpeg ?? FFmpegAudioConverter.tool
            return resolved
        }

        /// Apple's own converter, which reads Ogg through AudioFile and
        /// ExtAudioFile; it converted a 34-minute Vorbis track whole in
        /// 9.5 seconds on October 13, 2026.
        static let afconvert = Tool(
            command: { input, output, info, target in
                (URL(fileURLWithPath: "/usr/bin/afconvert"), afconvertArguments(from: input, to: output, info: info, target: target))
            },
            limits: { duration in
                WatchedProcess.Limits(
                    maximumSeconds: 60 + duration / 10,
                    maximumResidentBytes: 1_073_741_824,
                    maximumStalledSeconds: 20
                )
            },
            residentMemory: { WatchedProcess.residentMemory(of: $0) }
        )
    }

    // MARK: - Converting

    /// The hidden name a conversion of `source` has until it is named:
    /// ".<UUID>.audio-conversion.m4a", beside `source`. It is built from the
    /// UUID alone, 58 characters whatever the source's name, so a source
    /// with a long stem (up to the file system's limit) can still be
    /// converted; the UUID makes it unique, and `removeLeftovers(in:)` finds
    /// it by `temporarySuffix`.
    static func temporaryURL(beside source: URL) -> URL {
        hiddenURL(beside: source, endingWith: temporarySuffix)
    }

    /// The hidden name of the stereo PCM file that step 1 of a downmix
    /// writes: ".<UUID>.audio-downmix.caf", beside `source` for the same
    /// reason as `temporaryURL(beside:)`.
    static func downmixURL(beside source: URL) -> URL {
        hiddenURL(beside: source, endingWith: downmixSuffix)
    }

    /// The hidden name of the copy of `source` that FFmpeg reads in its
    /// place: ".<UUID>.audio-readable.caf", beside `source`, on its volume,
    /// where the copy is a clone.
    static func readableCopyURL(beside source: URL) -> URL {
        hiddenURL(beside: source, endingWith: readableCopySuffix)
    }

    /// ".<UUID><suffix>" beside `source`: the form of each hidden name above,
    /// whose suffix `isTemporaryName(_:)` knows.
    private static func hiddenURL(beside source: URL, endingWith suffix: String) -> URL {
        source.deletingLastPathComponent().appendingPathComponent(".\(ImportScratchSpace.freshUUID())\(suffix)")
    }

    /// Converts `source`, a file the import converts, to AAC or Apple
    /// Lossless (`target(for:bytes:)`) in an .m4a file beside it,
    /// under a hidden temporary name, and checks the result: it must play,
    /// and last as long as the source to within `allowedLengthError(for:)`.
    /// With `naming`, it then gets its final name (`givingFinalName(_:)`);
    /// without, it keeps the temporary one, for a caller that names a whole
    /// book's files in one step. A source of more than two channels is
    /// converted in two steps through a hidden stereo PCM file
    /// (`write(_:to:info:target:using:)`). The source is never changed, and
    /// nothing is left behind by a failure. Nothing is downloaded: a file only in
    /// the cloud is refused. A source whose header cannot be read, or states
    /// a sample rate that is no finite number or is above
    /// `maximumCappedSampleRate`, is refused as unreadable before anything
    /// runs. The conversion runs in a child process the
    /// watchdog of `tool` kills when it hangs (`AUDIO_CONVERSION_KILLED` in the
    /// debug log).
    ///
    /// With `keepingChapters`, which an import passes (FMT17), the source's
    /// chapters (`SourceInfo.chapters`) are then written into the checked
    /// .m4a's chapter track (`keepChapters`, `ChapterTrackWriter`), its
    /// samples copied as they are, and the file with them checked again;
    /// when either fails, the file keeps no chapters, as before, and
    /// `AUDIO_CHAPTERS_NOT_KEPT` says why in the debug log. The library's
    /// conversion of an older book's files keeps none for a file it renames,
    /// whose book is read again, so that book's chapters, and the places in
    /// it, stay as they were; a file that keeps its name keeps its chapters
    /// (B88), as its book does.
    ///
    /// A file only FFmpeg reads (`FFmpegAudioConverter.converts(_:)`, FMT31)
    /// is converted by TextMouth's own FFmpeg helper instead, with
    /// `tool.ffmpeg` (`FFmpegAudioConverter.convert`, FMT50), into the same
    /// kind of file, its chapters kept as every conversion keeps them when
    /// `keepingChapters` asks. On the iPhone, which starts no afinfo and no
    /// afconvert, every other file but those of TextMouth's own readers is
    /// converted by that FFmpeg too, in the app, by afconvert's rules
    /// (FMT55).
    /// - Throws: `Failure`, or `CancellationError` when the task is
    ///   cancelled; for a file only FFmpeg reads, also
    ///   `FFmpegAudioConverter.Failure`.
    static func convert(
        _ source: URL,
        naming: Bool = true,
        using tool: Tool = .afconvert,
        keepingChapters: Bool = false
    ) async throws -> Conversion {
        if FFmpegAudioConverter.converts(source) {
            return try await FFmpegAudioConverter.convert(
                source, naming: naming, keepingChapters: keepingChapters, using: tool.ffmpeg ?? FFmpegAudioConverter.tool
            )
        }
        let started = Date()
        let name = source.lastPathComponent
        // A file of TextMouth's own readers is described by its reader, whose
        // refusal (a damaged file, a form it does not read) is thrown as it is.
        let ownReadersInfo = try OwnAudioConverter.sourceInfo(of: source)
        #if os(iOS)
        // The iPhone starts no program, so it has no afinfo and no afconvert:
        // every file that is not one of TextMouth's own readers', one the Mac
        // hands to those two, is converted by the FFmpeg in the app instead,
        // by afconvert's rules (`FFmpegAudioConverter.Recipe.afconvert`,
        // FMT55), so that the book is the one the Mac makes. Ogg, Vorbis, and
        // Opus among them never reach one of Apple's decoders so. A file
        // whose bytes are of no audio it knows is unreadable there, as it is
        // where afinfo can't read it.
        guard let info = ownReadersInfo else {
            return try await FFmpegAudioConverter.convert(
                source, naming: naming, keepingChapters: keepingChapters,
                using: tool.ffmpeg ?? FFmpegAudioConverter.tool, following: .afconvert
            )
        }
        #else
        let described: SourceInfo?
        if let ownReadersInfo {
            described = ownReadersInfo
        } else {
            described = try await inspect(source, using: tool.info)
        }
        guard let info = described else { throw unsupportedSamples(of: source) ?? Failure.unreadable(fileName: name) }
        #endif
        // A header can state any sample rate. One that is no number, or past
        // the most a cap counts, is a damaged header, refused as an
        // unreadable one is before the target is worked out from it: a
        // lossless target keeps the source's rate, and the downmix's
        // arguments turn it into whole hertz (`Int(_:)`), which traps there.
        guard info.sampleRate.isFinite, info.sampleRate <= maximumCappedSampleRate else {
            throw Failure.unreadable(fileName: name)
        }
        // Told of no layout, afconvert keeps the first two channels, and the speech is often the third. The mix for
        // TextMouth's own readers keeps every one.
        if needsDownmix(info), !info.hasChannelLayout, info.ownReader == nil,
           OwnAudioSamples.assumedLayouts[info.channels] == nil {
            throw Failure.unlabelledChannels(fileName: name, channels: info.channels)
        }
        let bytesBefore = fileSize(of: source)
        let target = target(for: info, bytes: bytesBefore)
        let staged = temporaryURL(beside: source)
        let isShort: Bool
        var lasts = info.duration
        do {
            try await write(source, to: staged, info: info, target: target, using: tool)
            do {
                isShort = try await check(staged, against: lasts, from: name)
            } catch {
                // afinfo counts an ID3 tag before raw AC-3 as sound (FU120),
                // so such a file is held to the length of its frames alone.
                guard let frames = lengthPastTag(info.duration, of: source) else { throw error }
                _ = try await check(staged, against: frames, from: name)
                (isShort, lasts) = (false, frames)
            }
            keepTags(info.tags, in: staged)
            if keepingChapters, !info.chapters.isEmpty {
                try await keepChapters(info.chapters, in: staged, lasting: lasts, from: name)
            }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw namingTheForm(in: error, of: info, fileName: name)
        }
        // The length of a raw stream is worked out from its size, so with a few
        // kilobytes of something else behind it, a whole one passes for short.
        // `of(fileAt:)` answers with none of the raw streams.
        let lacksSound = isShort && FFmpegContainer.ofAppleConverted(fileAt: source)?.statesItsLength != false
        var conversion = Conversion(
            source: source,
            converted: staged,
            duration: lasts,
            secondsTaken: Date().timeIntervalSince(started),
            bytesBefore: bytesBefore,
            bytesAfter: fileSize(of: staged),
            bitRate: target.bitRate,
            partlyDecoded: lacksSound
        )
        #if os(iOS)
        conversion.missingCorrection = info.ownReader == .wavPack && !info.isLossless
        #endif
        if naming {
            do {
                conversion = try givingFinalName(conversion)
            } catch {
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
        }
        return conversion
    }

    /// `error`, a failure of the conversion of the file `fileName`, or, in its place, `Failure.unsupportedSamples`
    /// when the converter itself ended in failure (an exit status above zero, not a kill or a start that failed) on
    /// a source whose own description names a form the decoders do not read (`AudioSampleForm.isDecodable`): the
    /// file is valid, and the converter's exit code would name no cause (B15). The form is looked at only after the
    /// converter has failed, so a Mac whose converter reads it never refuses it.
    private static func namingTheForm(in error: any Error, of info: SourceInfo, fileName: String) -> any Error {
        guard case .processFailed(_, let status)? = error as? Failure, status > 0,
              let form = info.sampleForm, !form.isDecodable else { return error }
        return Failure.unsupportedSamples(fileName: fileName, form: form)
    }

    /// `Failure.unsupportedSamples` for `source`, a file that nothing opened or no decoder reads, when its own bytes
    /// name a form the decoders do not read (`AudioSampleForm.isDecodable`); nil for any other file. Core Audio opens
    /// some such files not at all (a CAF file of 8-bit floating-point numbers, a Wave64 file of 128-bit ones), so
    /// afinfo describes none, and the iPhone has no afinfo (FU58).
    static func unsupportedSamples(of source: URL) -> Failure? {
        let form: AudioSampleForm?
        // The look at the file's first bytes also passes over one that is only in the cloud, or is no regular file.
        switch FFmpegContainer.ofAppleConverted(fileAt: source) {
        case .caf: form = CAFMarkerReader.read(at: source)?.sampleForm
        case .aiff: form = AIFFMarkerReader.read(at: source)?.sampleForm
        case .wave, .wave64: form = WaveHeader.read(at: source)?.sampleForm
        default: form = nil
        }
        guard let form, !form.isDecodable else { return nil }
        return .unsupportedSamples(fileName: source.lastPathComponent, form: form)
    }

    /// Writes `staged` from `source`, described by `info`, as `target`. A
    /// source of mono or stereo is written in one step. A source of more
    /// channels is mixed down first, to a hidden stereo PCM file
    /// (`downmixArguments`, written by `tool.downmixCommand`) that the second
    /// step reads (`afconvertArguments`, by `tool.command`, with the PCM
    /// file's facts); the PCM file is removed as soon as the second step
    /// ends, however it ends. Each step is a watched child. Before the first
    /// step, the volume's free space must hold the PCM file
    /// (`downmixBytesNeeded(duration:target:)`), or nothing runs.
    /// - Throws: `Failure`, or `CancellationError`.
    private static func write(
        _ source: URL,
        to staged: URL,
        info: SourceInfo,
        target: Target,
        using tool: Tool
    ) async throws {
        let name = source.lastPathComponent
        // One of TextMouth's own readers decodes the source in the app, mixing
        // more than two channels to stereo itself: no child process runs.
        if let format = info.ownReader {
            try await OwnAudioConverter.write(source, of: format, to: staged, target: target)
            return
        }
        guard needsDownmix(info) else {
            try await run(
                tool.command(source, staged, info, target), named: name, duration: info.duration, tool: tool,
                watching: staged, cap: outputCap(of: .encode, duration: info.duration, target: target)
            )
            return
        }
        let stereo = downmixURL(beside: source)
        // Refuse before any child runs when the stereo PCM file would not fit.
        let needed = downmixBytesNeeded(duration: info.duration, target: target)
        if let available = tool.availableBytes(stereo.deletingLastPathComponent()), available < needed {
            throw Failure.notEnoughSpace(fileName: name, bytesNeeded: needed)
        }
        defer { try? FileManager.default.removeItem(at: stereo) }
        try await run(
            tool.downmixCommand(source, stereo, info, target), named: name, duration: info.duration, tool: tool,
            watching: stereo, cap: outputCap(of: .downmix, duration: info.duration, target: target)
        )
        // What step 1 wrote: linear PCM in stereo, at the rate and depth step 2 keeps.
        let stereoInfo = SourceInfo(
            sampleRate: target.sampleRate, channels: maximumChannels, duration: info.duration, formatID: "lpcm",
            bitsPerSample: downmixBitDepth(for: target), isLossless: true
        )
        try await run(
            tool.command(stereo, staged, stereoInfo, target), named: name, duration: info.duration, tool: tool,
            watching: staged, cap: outputCap(of: .encode, duration: info.duration, target: target)
        )
    }

    /// Runs one converting process, `command`, of a conversion of the file
    /// named `name` lasting `duration` seconds, under the watchdog's limits
    /// of `tool` and watching `output` grow, and turns how it ended into
    /// success or a `Failure`; a kill is logged. The output may grow to
    /// `cap` bytes (`outputCap(of:duration:target:)`), unless the tool's
    /// own limits set a cap, as a test's stand-in may.
    private static func run(
        _ command: (executable: URL, arguments: [String]),
        named name: String,
        duration: TimeInterval,
        tool: Tool,
        watching output: URL,
        cap: Int64
    ) async throws {
        var limits = tool.limits(duration)
        limits.maximumOutputBytes = limits.maximumOutputBytes ?? cap
        try await runConverting(command, named: name, limits: limits, residentMemory: tool.residentMemory, watching: output)
    }

    /// Runs one converting process, `command`, of a conversion of the file
    /// named `name`, under `limits` (its output cap included), reading its
    /// memory with `residentMemory` and watching `output` grow, and turns how
    /// it ended into success or a `Failure`; a kill is logged
    /// (`AUDIO_CONVERSION_KILLED`). afconvert's steps run through it; the
    /// FFmpeg helper, whose output is a pipe, has its own
    /// (`FFmpegAudioConverter.failure(of:read:fileName:kind:limits:logTag:)`).
    static func runConverting(
        _ command: (executable: URL, arguments: [String]),
        named name: String,
        limits: WatchedProcess.Limits,
        residentMemory: @escaping @Sendable (pid_t) -> Int64?,
        watching output: URL
    ) async throws {
        let outcome = try await WatchedProcess.run(
            command.executable,
            arguments: command.arguments,
            watching: output,
            limits: limits,
            residentMemory: residentMemory
        )
        switch outcome {
        case .exited(status: 0):
            return
        case let .exited(status):
            throw Failure.processFailed(fileName: name, status: status)
        case .couldNotStart:
            throw Failure.processFailed(fileName: name, status: -1)
        case let .killed(reason):
            DiagnosticLog.event(.storage, "AUDIO_CONVERSION_KILLED: \(name): \(reason.words)")
            throw Failure.killed(fileName: name, reason: reason)
        }
    }

    /// How far the length of a converted file may differ from its source's
    /// `duration` for it to be taken at all: `lengthTolerance`, and a half of
    /// a percent more, for a file damaged in places, which is worth hearing.
    /// One that is short by more than `soundLengthError` is told of as
    /// lacking sound, and its source kept.
    static func allowedLengthError(for duration: TimeInterval) -> TimeInterval {
        lengthTolerance + duration * 0.005
    }

    /// The tag of the debug-log line saying a converted file's chapters
    /// could not be kept (FMT17).
    static let chaptersNotKeptLogTag = "AUDIO_CHAPTERS_NOT_KEPT"

    /// Gives the .m4a at `url`, converted from the file named `sourceName`
    /// and already checked, the source's `chapters`: written with them to a
    /// hidden file beside it (`ChapterTrackWriter`), which is checked as the
    /// conversion was (`check(_:against:from:)`) and only then takes the
    /// file's place, so the chapters can never cost the import its audio. A
    /// failure leaves the file as it was, with no chapters, and is recorded
    /// as one line, `AUDIO_CHAPTERS_NOT_KEPT: <file>: <reason>`, the reason
    /// naming only an error's domain and code, which never quote a path.
    /// Internal so a test can cancel it.
    /// - Throws: `CancellationError` only, when the task is cancelled: a
    ///   cancelled import stops here as its conversion would, the file as it
    ///   was and the hidden one gone.
    static func keepChapters(
        _ chapters: [NeroChapterReader.Chapter],
        in url: URL,
        lasting duration: TimeInterval,
        from sourceName: String
    ) async throws {
        let withChapters = temporaryURL(beside: url)
        do {
            // A list that makes no chapter (every start past the end), or
            // only one, writes nothing, and the file stays as it is. The
            // sound before the first place is titled as the book will be: by
            // the file's title tag, or the source's name, which the
            // converted file takes.
            let title = (sourceName as NSString).deletingPathExtension
            guard try await ChapterTrackWriter.write(chapters, from: url, to: withChapters, lasting: duration, titled: title) else { return }
            // As whole as the file whose place it takes, which may itself be short of its source.
            if try await check(withChapters, against: duration, from: sourceName),
               try await !check(url, against: duration, from: sourceName) {
                throw CocoaError(.fileWriteUnknown)
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: withChapters)
        } catch {
            try? FileManager.default.removeItem(at: withChapters)
            // Whatever AVFoundation throws once the task is cancelled, the
            // import was cancelled: that, not a lost chapter list, is what
            // the caller hears.
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            DiagnosticLog.event(.storage, "\(chaptersNotKeptLogTag): \(sourceName): \(error.logSummary)")
        }
    }

    /// What `stated`, a length worked out from the whole size of the file at
    /// `source`, comes to without the ID3v2 tag before its raw AC-3 or
    /// Enhanced AC-3 frames; nil for every other file.
    static func lengthPastTag(_ stated: TimeInterval, of source: URL) -> TimeInterval? {
        let tag = ID3v2Header.leadingLength(in: AudioContentSniffer.firstBytes(of: source, upTo: 10) ?? [])
        let size = fileSize(of: source)
        // Both formats' frames begin with the sync word 0x0B77.
        guard tag > 0, size > tag, AudioContentSniffer.firstBytes(of: source, upTo: 2, from: tag) == [0x0B, 0x77] else {
            return nil
        }
        return stated * Double(size - Int64(tag)) / Double(size)
    }

    /// Checks the converted file at `url`, made from the file named
    /// `sourceName` lasting `duration` seconds: it must open and decode as
    /// audio (`AudioMediaProbe`), and last as long to within
    /// `allowedLengthError(for:)`. The FFmpeg import checks its files with it
    /// too (`FFmpegAudioConverter`, FMT31).
    /// - Returns: Whether the file is shorter by more than
    ///   `soundLengthError`, and so lacks some of the sound of a source that
    ///   states its length (B266). The debug log then gives both lengths
    ///   (`AUDIO_CONVERTED_SHORT`).
    /// - Throws: `Failure.checkFailed`.
    static func check(_ url: URL, against duration: TimeInterval, from sourceName: String) async throws -> Bool {
        switch await AudioMediaProbe.duration(of: url) {
        case let .failure(problem):
            throw Failure.checkFailed(fileName: sourceName, reason: problem.reason)
        case let .success(seconds):
            guard abs(seconds - duration) <= allowedLengthError(for: duration) else {
                throw Failure.checkFailed(
                    fileName: sourceName,
                    reason: FFmpegImportWording.convertedFileLasts(seconds, not: duration)
                )
            }
            guard duration - seconds > soundLengthError else { return false }
            DiagnosticLog.event(.storage, "AUDIO_CONVERTED_SHORT: \(sourceName): \(seconds) of \(duration) seconds")
            return true
        }
    }

    /// The name of the `number`th candidate for a final name: `stem` with
    /// .m4a, or another `pathExtension`, for the first, "<stem> 2.m4a" and so
    /// on after. Should the name pass `maximumNameLength` UTF-16 units, whole
    /// characters (never half a grapheme cluster) are dropped from the end of
    /// the stem until it fits; the stem itself is not changed, so each
    /// candidate is fitted on its own.
    static func candidateName(stem: String, number: Int, pathExtension: String = "m4a") -> String {
        let ending = (number == 1 ? "." : " \(number).") + pathExtension
        var characters = Substring(stem)
        // Drop the stem's last character until the whole name fits.
        while characters.utf16.count + ending.utf16.count > maximumNameLength, !characters.isEmpty {
            characters.removeLast()
        }
        return String(characters) + ending
    }

    /// `conversion` with its file given its final name: its source's stem
    /// with .m4a, or, when a file has that name already, the first of
    /// "<stem> 2.m4a", "<stem> 3.m4a", … that is free (`candidateName`).
    /// Each name is taken with one rename that refuses an existing file
    /// (`RENAME_EXCL`), so two conversions finishing at once never take the
    /// same name, and no file is ever replaced. A file system that does not
    /// support that rename (exFAT answers ENOTSUP) is served by reserving the
    /// name with an exclusive create, which is as safe, and then renaming
    /// over the empty reservation.
    /// - Parameter exclusiveRename: How the exclusive rename is made: 0, or
    ///   -1 with `errno` set. A test passes one that fails as it chooses.
    /// - Throws: `Failure.cannotName` when the rename fails otherwise.
    static func givingFinalName(
        _ conversion: Conversion,
        exclusiveRename: (_ from: String, _ to: String) -> Int32 = SavedFile.renameWithoutReplacing
    ) throws -> Conversion {
        let folder = conversion.source.deletingLastPathComponent()
        let stem = conversion.source.deletingPathExtension().lastPathComponent
        let failure = Failure.cannotName(fileName: conversion.source.lastPathComponent)
        var number = 1
        while true {
            let target = folder.appendingPathComponent(candidateName(stem: stem, number: number))
            var taken = exclusiveRename(conversion.converted.path, target.path) == 0
            // Read errno at once: nothing may run between the failure and it.
            let reason = taken ? 0 : errno
            if !taken, reason == ENOTSUP || reason == EOPNOTSUPP {
                taken = try renamingOverReservation(of: conversion.converted, to: target, failure: failure)
            } else if !taken, reason != EEXIST {
                throw failure
            }
            if taken {
                var named = conversion
                named.converted = target
                return named
            }
            number += 1
        }
    }

    /// The fallback for a file system without `RENAME_EXCL`: reserves
    /// `target` by creating it exclusively (it fails when anything has the
    /// name), closes it, and renames `file` over it. No file that was there
    /// before is replaced, and of two conversions only one creates the name.
    /// - Returns: true when `file` now has the name `target`; false when
    ///   the name is taken, so the caller tries the next.
    /// - Throws: `failure` when the name cannot be reserved or the rename
    ///   fails (the reservation is then removed).
    private static func renamingOverReservation(of file: URL, to target: URL, failure: Failure) throws -> Bool {
        let descriptor = open(target.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard descriptor >= 0 else {
            if errno == EEXIST { return false }
            throw failure
        }
        close(descriptor)
        guard rename(file.path, target.path) == 0 else {
            // Only the empty reservation made above is removed.
            unlink(target.path)
            throw failure
        }
        return true
    }

    /// Converts each of `sources` as `convert(_:naming:using:keepingChapters:)`
    /// does, at most `maximumConcurrentConversions` at once, telling
    /// `progress` how many are done as each ends. The conversions are
    /// returned in the order of `sources`. Should one fail, the others are
    /// stopped, every file already converted is removed, and its error is
    /// thrown.
    static func convertEach(
        _ sources: [URL],
        naming: Bool = true,
        using tool: Tool = .afconvert,
        keepingChapters: Bool = false,
        progress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> [Conversion] {
        var results = [Conversion?](repeating: nil, count: sources.count)
        do {
            try await withThrowingTaskGroup(of: (Int, Conversion).self) { group in
                var next = 0
                // The first few start at once; each one that ends starts
                // the next, so at most the maximum run together.
                while next < min(maximumConcurrentConversions, sources.count) {
                    let index = next
                    group.addTask { (index, try await convert(sources[index], naming: naming, using: tool, keepingChapters: keepingChapters)) }
                    next += 1
                }
                var done = 0
                do {
                    while let (index, conversion) = try await group.next() {
                        if results.indices.contains(index) { results[index] = conversion }
                        done += 1
                        progress?(done)
                        if next < sources.count {
                            let index = next
                            group.addTask { (index, try await convert(sources[index], naming: naming, using: tool, keepingChapters: keepingChapters)) }
                            next += 1
                        }
                    }
                } catch {
                    // The conversions still running stop; any that finished
                    // meanwhile are kept to be removed below.
                    group.cancelAll()
                    while !group.isEmpty {
                        if let (index, conversion) = try? await group.next(), results.indices.contains(index) {
                            results[index] = conversion
                        }
                    }
                    throw error
                }
            }
        } catch {
            discard(results.compactMap { $0 })
            throw error
        }
        return results.compactMap { $0 }
    }

    /// Removes the converted files of `conversions`, leaving their sources.
    static func discard(_ conversions: [Conversion]) {
        for conversion in conversions {
            try? FileManager.default.removeItem(at: conversion.converted)
        }
    }

    /// Whether `name` is a hidden temporary name of a conversion: it starts
    /// with ".", ends with one of the suffixes (`temporarySuffix`,
    /// `legacyTemporarySuffix`, `downmixSuffix`, `readableCopySuffix`), and
    /// has something before the suffix. A readable copy has always had
    /// just a UUID between the dot and its suffix.
    static func isTemporaryName(_ name: String) -> Bool {
        guard name.hasPrefix(".") else { return false }
        if name.hasSuffix(readableCopySuffix) {
            let id = name.dropFirst().dropLast(readableCopySuffix.count)
            return UUID(uuidString: String(id)) != nil
        }
        // Each suffix starts with ".", so a name equal to one would pass the
        // first two tests with nothing in front.
        return [temporarySuffix, legacyTemporarySuffix, downmixSuffix].contains { suffix in
            name.hasSuffix(suffix) && name.count > suffix.count
        }
    }

    /// Removes the files an interrupted conversion left under their hidden
    /// temporary names anywhere in `folder`, so a book converted again
    /// starts clean. A file that another Mac sharing the library may be
    /// writing stays (`ImportScratchSpace.isAbandoned(_:now:)`, B253), and so
    /// does a folder with such a name, which no conversion makes.
    static func removeLeftovers(in folder: URL, now: Date = Date()) {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for case let file as URL in enumerator where isTemporaryName(file.lastPathComponent) {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  ImportScratchSpace.isAbandoned(file, now: now) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// About how many bytes `sources` take once converted: each lossy one's
    /// length at the bit rate it would be written at (`target(for:bytes:)`),
    /// with a hundredth more and 64 KB for the file's own tables; each
    /// lossless one's own size and 64 KB; or a file's own size when it can't
    /// be read. Reads only each file's header; never decodes. `afinfo` is
    /// what describes a file (a stand-in in tests).
    static func estimatedSize(of sources: [URL], using afinfo: AudioFileInfo.Tool = .afinfo) async -> Int64 {
        var total: Int64 = 0
        for source in sources {
            let bytes = fileSize(of: source)
            // A cancellation counts as an unreadable file: only a size is wanted.
            guard let info = try? await inspect(source, using: afinfo) else {
                total += bytes
                continue
            }
            // Apple Lossless takes about the source's own size.
            if info.isLossless {
                total += bytes + 65_536
                continue
            }
            let channels = min(max(info.channels, 1), 2)
            let bitRate = Double(target(for: info, bytes: bytes).bitRate ?? AudioRenderSettings.bitRatePerChannel * channels)
            total += Int64((info.duration * bitRate / 8 * 1.01).rounded(.up)) + 65_536
        }
        return total
    }

    // MARK: - A Book's Tracks

    /// Renames each converted track of the book whose folder of tracks is
    /// `folder` in the folder's manifest, wherever the reader finds it,
    /// inside the folder's one folder too (`AudioManifestLocation`), each
    /// spelled as the manifest spells it: its tracks, order, chapter titles,
    /// and sections' clips (`BookManifestFile.renameTrack`). All of them
    /// are renamed in one write, through the one write of a manifest
    /// (`BookManifestFile.change`), which tells an Edit Manifest session of
    /// the book `bookID`, as the audio editor renames a track it renders to
    /// .m4a. A folder without a manifest is left as it is.
    /// - Parameter sourceNames: Each source's path from `folder`
    ///   (`AudioBookParser.relativeName(of:in:)`), in the order of
    ///   `conversions`, read while the sources still existed; the import
    ///   removes its sources before its converted files take their final
    ///   names, and a removed file's path cannot be resolved. When nil, each
    ///   is read from the source, which must then still be there.
    /// - Returns: False when the manifest can't be read as one, as midway
    ///   through an edit, and so was left as it is.
    @discardableResult
    static func renameTracks(
        of conversions: [Conversion],
        inManifestOf folder: URL,
        bookID: UUID?,
        sourceNames: [String]? = nil
    ) throws -> Bool {
        guard !conversions.isEmpty, let location = AudioManifestLocation.find(in: folder) else { return true }
        var isRead = false
        try BookManifestFile.change(manifestAt: location, of: bookID) { object in
            isRead = true
            for (index, conversion) in conversions.enumerated() {
                let sourceName = sourceNames.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                    ?? AudioBookParser.relativeName(of: conversion.source, in: folder)
                BookManifestFile.renameTrack(
                    location.name(ofTrackAt: sourceName),
                    to: location.name(ofTrackAt: AudioBookParser.relativeName(of: conversion.converted, in: folder)),
                    in: &object
                )
            }
        }
        return isRead
    }

    /// Removes the files `conversions` were made from, once their converted
    /// files have taken their places, each with its companion when it has
    /// one (a WavPack correction file, `OwnAudioConverter.companion(of:)`),
    /// which is of no use without it.
    static func removeSources(of conversions: [Conversion]) throws {
        for (conversion, companion) in pairedSources(conversions) {
            if let companion {
                try FileManager.default.removeItem(at: companion)
            }
            try FileManager.default.removeItem(at: conversion.source)
        }
    }

    /// Find every correction before the first source moves or goes.
    /// Otherwise two possible owners can shrink to one, making an
    /// unused correction seem to belong to whichever file goes last.
    private static func pairedSources(_ conversions: [Conversion]) -> [(Conversion, URL?)] {
        conversions.map { ($0, OwnAudioConverter.companion(of: $0.source)) }
    }

    /// The hidden folder at the top of a book's package that holds the
    /// originals an import kept of the audio it converted (the "Keep
    /// originals of converted audio" setting), each under its path from the
    /// book's folder of tracks, or under its own name for a single file.
    /// Hidden so that every track scan, manifest, playlist, and player passes
    /// it by: `AudioBookParser.audioFiles(in:)` and the others skip hidden
    /// files, and `FileImportService.isPackageContentName` refuses names
    /// that start with ".". A kept Ogg file is never opened by anything in
    /// TextMouth (the October 14 rule); only Export copies it out.
    static let keptOriginalsFolderName = ".convertedOriginals"

    /// Moves the files `conversions` were made from into the package's kept
    /// originals folder, in place of removing them
    /// (`removeSources(of:)`): each goes to
    /// `package/.convertedOriginals/<its path from base>`, the folders
    /// made as needed. `base` is the book's folder of tracks for a book of
    /// several tracks, or the single file's own folder. Only the staged copy
    /// is ever moved: what the import came from is never touched.
    /// - Throws: the file system's error; the import then fails at
    ///   Converting its audio, with everything staged removed.
    static func keepSources(of conversions: [Conversion], from base: URL, inPackage package: URL) throws {
        for (conversion, companion) in pairedSources(conversions) {
            let destination = try keptPlace(of: conversion.source, from: base, inPackage: package)
            // A companion (a WavPack correction file) is kept beside its file, under its own name.
            if let companion {
                try FileManager.default.moveItem(
                    at: companion,
                    to: destination.deletingLastPathComponent().appendingPathComponent(companion.lastPathComponent)
                )
            }
            try FileManager.default.moveItem(at: conversion.source, to: destination)
        }
    }

    /// Where the kept originals folder of `package` keeps `source`, a file
    /// still in `base`, by its path from there; its folder is made.
    private static func keptPlace(of source: URL, from base: URL, inPackage package: URL) throws -> URL {
        let place = package.appendingPathComponent(keptOriginalsFolderName, isDirectory: true)
            .appendingPathComponent(AudioBookParser.relativeName(of: source, in: base))
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        return place
    }

    /// Copies `source`, a file of the folder `base`, to its place among the
    /// kept originals of `package`, where `keepSources(of:from:inPackage:)`
    /// would move it. The copy takes its name once it is whole and on the
    /// disk, as the source is replaced next (B174): a kill leaves
    /// a hidden file beside the source at most, which the next conversion
    /// removes. A file kept there before is never touched: it is this very
    /// one, which an attempt that failed later left, or this one's name gains
    /// a number.
    private static func keepCopy(of source: URL, from base: URL, inPackage package: URL) throws {
        let place = try keptPlace(of: source, from: base, inPackage: package)
        let stem = place.deletingPathExtension().lastPathComponent
        var kept = place
        var number = 1
        while FileManager.default.fileExists(atPath: kept.path) {
            if FileManager.default.contentsEqual(atPath: source.path, andPath: kept.path) { return }
            number += 1
            kept = place.deletingLastPathComponent()
                .appendingPathComponent(candidateName(stem: stem, number: number, pathExtension: place.pathExtension))
        }
        let copy = temporaryURL(beside: source)
        do {
            try FileManager.default.copyItem(at: source, to: copy)
            try SavedFile.flushAllToDisk(at: copy)
            try FileManager.default.moveItem(at: copy, to: kept)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// Puts the converted file of each of `conversions` in its source's
    /// place, under the source's own name, as the library converts a book it
    /// already has whose .m4a, .m4b, .mp4, .m4v, or .mov file no reader may
    /// open (B88): AVFoundation opens the AAC in it under any of those names,
    /// so the book's record, manifest, and places stay as they are. Each is
    /// put there in one step, so the book has a whole file at every moment.
    /// A copy of every source that `keepsOriginal` accepts is kept before the
    /// first is replaced, so a full disk leaves the book as it was.
    /// - Throws: the file system's error; the sources from that one on stay
    ///   as they were.
    static func replaceSources(
        of conversions: [Conversion],
        from base: URL,
        inPackage package: URL,
        keepsOriginal: (Conversion) -> Bool
    ) throws {
        for conversion in conversions where keepsOriginal(conversion) {
            try keepCopy(of: conversion.source, from: base, inPackage: package)
        }
        for conversion in conversions {
            _ = try FileManager.default.replaceItemAt(conversion.source, withItemAt: conversion.converted)
        }
    }

    /// The original files an import kept in `package`, in Finder's order by
    /// their paths in the kept originals folder; none when it has no such
    /// folder. Export offers them as the Original file.
    static func keptOriginals(inPackage package: URL) -> [URL] {
        let keptFolder = package.appendingPathComponent(keptOriginalsFolderName, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: keptFolder,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var files: [URL] = []
        for case let file as URL in enumerator
        where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            files.append(file)
        }
        return files.sortedStably {
            AudioBookParser.relativeName(of: $0, in: keptFolder).localizedStandardCompare(
                AudioBookParser.relativeName(of: $1, in: keptFolder)
            ) == .orderedAscending
        }
    }

    /// The size of the file at `url` in bytes, or 0 when it can't be read.
    static func fileSize(of url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}
