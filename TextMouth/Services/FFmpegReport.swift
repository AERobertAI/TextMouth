import Foundation
import TextMouthBase
import TextMouthParsers
private import TextMouthFFmpegProtocol

/// What TextMouth's FFmpeg session says a file of a format only FFmpeg reads
/// holds (FMT31, FMT32, FMT50): the sound stream it chose, how long it lasts,
/// its tags, and its chapters, read from the session's INFO, TAG, STAG, and
/// CHAP records (`FFmpegHelperStream`). On the Mac the session runs in the
/// bundled helper, TextMouthFFmpeg, a watched child process, so a hostile file
/// can cost a child, never the app; this type only reads what it wrote, and
/// believes no number that is not plausible: a header can claim any length or
/// rate.
struct FFmpegReport: Equatable, Sendable {
    /// How the PCM records hold each sample (INFO's sample_format).
    enum SampleFormat: String, Equatable, Sendable {
        /// 16-bit signed whole numbers of up to 16 bits.
        case s16
        /// 32-bit signed whole numbers of `bits` bits.
        case s32
        /// 32-bit floating point, from -1 to 1.
        case f32
    }

    /// One chapter of the file.
    struct Chapter: Equatable, Sendable {
        /// Where it starts, in seconds.
        let start: TimeInterval
        /// Where it ends, in seconds, when the file says.
        let end: TimeInterval?
        /// Its title; empty when it has none.
        let title: String
    }

    /// FFmpeg's name of the demuxer that read the file ("asf",
    /// "matroska,webm", ...).
    let formatName: String
    /// FFmpeg's name of the chosen stream's codec: "wmav2", "opus", "flac",
    /// "aac", ...
    let codecName: String
    /// The chosen stream's index in the file.
    let streamIndex: Int
    /// How many streams the file holds, and how many of them are sound.
    let streamCount: Int
    let audioStreamCount: Int
    /// Whether the file holds a stream other than sound and a cover picture,
    /// such as a picture track or subtitles: its bit rate is then not its
    /// sound's.
    let holdsMoreThanSound: Bool
    /// Whether the file marks the chosen stream as the one to play.
    let isDefault: Bool
    /// Its sample rate in hertz; nil when implausible.
    let sampleRate: Double?
    /// Its channels; nil when implausible.
    private(set) var channels: Int?
    /// The channels the file's header states for it, before any of it is
    /// decoded; nil when it states none.
    let statedChannels: Int?
    /// Which loudspeaker each channel is, as a WAVE channel mask; nil when
    /// unknown.
    private(set) var channelMask: UInt32?
    /// How the PCM records hold its samples; nil when the session named a
    /// form this reader does not know.
    let sampleFormat: SampleFormat?
    /// The bits of each sample in the PCM records.
    let bits: Int
    /// Where the chosen sound begins on the file's clock, excluding any
    /// negative preroll. Zero when the stream supplies no timestamp.
    let streamStart: TimeInterval
    /// How long the stream lasts, in seconds: its own, else Matroska's
    /// `DURATION` tag; nil when unknown or implausible.
    let streamDuration: TimeInterval?
    /// How long the file lasts, in seconds; nil when unknown or implausible.
    let formatDuration: TimeInterval?
    /// Whether the file states no length, so that `duration` is only what
    /// FFmpeg makes of the file's size and its bit rates: a raw stream's, a
    /// recording's cut off before its end was written, a live stream's. It
    /// sets a conversion's limits, and nothing is held to it.
    let guessesItsLength: Bool
    /// The longest moving picture track's declared length, excluding covers.
    private let pictureDuration: TimeInterval?
    /// The stream's bit rate in bits a second: its own, else the `BPS` tag
    /// mkvmerge writes; nil when unknown or implausible.
    let streamBitRate: Int?
    /// The whole file's bit rate in bits a second; nil when unknown.
    let formatBitRate: Int?
    /// The file's own tags, each key in lowercase (`FFmpegReport.tags(from:)`).
    let tags: [String: String]
    /// The chosen stream's tags, each key in lowercase.
    let streamTags: [String: String]
    /// The file's chapters, in its order.
    let chapters: [Chapter]
    /// How many more the file has, past the most that the session writes
    /// (the protocol's TMFF_MAX_CHAPTERS, B480).
    let chaptersLeftOut: Int

    // MARK: - Plausibility

    /// The longest length believed: a year, as for every other format
    /// (`AudioFileInfo.maximumPlausibleDuration`).
    static let maximumDuration: TimeInterval = AudioFileInfo.maximumPlausibleDuration

    /// The highest sample rate believed, in hertz: 768 kHz, the highest any
    /// recording format writes (the protocol's TMFF_MAX_SAMPLE_RATE, which
    /// the session chooses no stream beyond).
    static let maximumSampleRate = Double(TMFF_MAX_SAMPLE_RATE)

    /// The most channels believed: 64 (the protocol's TMFF_MAX_CHANNELS).
    static let maximumChannels = Int(TMFF_MAX_CHANNELS)

    /// The highest bit rate believed, in bits a second: 100 Mbit/s.
    static let maximumBitRate = 100_000_000

    /// The most bytes of a tag's value or a chapter's title kept: 4 KB, as
    /// the session cuts them (the protocol's TMFF_MAX_TAG_VALUE_BYTES, the
    /// TODO's FU-FFMPEG item). A longer one, which no session of this
    /// protocol writes, is cut here too.
    static let maximumTagBytes = Int(TMFF_MAX_TAG_VALUE_BYTES)

    // MARK: - Reading the Records

    /// The report of the INFO record `info`'s lines and the tags and
    /// chapters that came with it. Numbers that are missing or implausible
    /// are nil (or 0); nil when INFO names no codec, or no sample rate or
    /// channels at all, which no session writes.
    init?(info: [String: String], fileTags: [(String, String)], streamTags: [(String, String)], chapters: [Chapter]) {
        guard let codec = info["codec"], !codec.isEmpty, info["sample_rate"] != nil, info["channels"] != nil else {
            return nil
        }
        let lowercasedStreamTags = Self.tags(from: streamTags)
        formatName = info["format"] ?? ""
        codecName = codec
        streamIndex = Self.whole(info["stream"]) ?? 0
        streamCount = Self.whole(info["streams"]) ?? 1
        audioStreamCount = Self.whole(info["audio_streams"]) ?? 1
        holdsMoreThanSound = info["more_than_sound"] == "1"
        isDefault = info["default"] == "1"
        sampleRate = Self.number(info["sample_rate"]).flatMap { $0 > 0 && $0 <= Self.maximumSampleRate ? $0 : nil }
        channels = Self.whole(info["channels"]).flatMap { $0 >= 1 && $0 <= Self.maximumChannels ? $0 : nil }
        statedChannels = Self.whole(info["stated_channels"]).flatMap { $0 >= 1 && $0 <= Self.maximumChannels ? $0 : nil }
        channelMask = Self.whole(info["channel_mask"]).flatMap { $0 > 0 && $0 <= Int(UInt32.max) ? UInt32($0) : nil }
        sampleFormat = info["sample_format"].flatMap(SampleFormat.init(rawValue:))
        bits = Self.whole(info["bits"]).flatMap { $0 >= 1 && $0 <= 32 ? $0 : nil } ?? 32
        streamStart = Self.plausibleDuration(Self.number(info["start_time"])) ?? 0
        // mkvmerge names its statistics "BPS" and "DURATION", or, in its
        // older versions, with "-eng" after them.
        let taggedDuration = Self.matroskaDuration(lowercasedStreamTags["duration"] ?? lowercasedStreamTags["duration-eng"])
        let taggedBitRate = Self.number(lowercasedStreamTags["bps"] ?? lowercasedStreamTags["bps-eng"])
        // A length that a tag states goes before one that FFmpeg guesses.
        let ownDuration = Self.plausibleDuration(Self.number(info["duration"]))
        let statedDuration = Self.plausibleDuration(taggedDuration)
        let isGuess = info["length_guessed"] == "1"
        guessesItsLength = isGuess && statedDuration == nil
        streamDuration = isGuess ? statedDuration ?? ownDuration : ownDuration ?? statedDuration
        formatDuration = Self.plausibleDuration(Self.number(info["format_duration"]))
        pictureDuration = Self.plausibleDuration(Self.number(info["picture_duration"]))
        streamBitRate = Self.plausibleBitRate(Self.number(info["bit_rate"])) ?? Self.plausibleBitRate(taggedBitRate)
        formatBitRate = Self.plausibleBitRate(Self.number(info["format_bit_rate"]))
        tags = Self.tags(from: fileTags)
        self.streamTags = lowercasedStreamTags
        self.chapters = chapters
        chaptersLeftOut = max(0, (info["chapters"].flatMap { UInt32($0) }.map(Int.init) ?? 0) - chapters.count)
    }

    /// The number `text` holds ("44100", "3.000000"); nil for anything
    /// else, and for one that is not finite.
    static func number(_ text: String?) -> Double? {
        guard let text, let parsed = Double(text.trimmingCharacters(in: .whitespaces)), parsed.isFinite else { return nil }
        return parsed
    }

    /// The whole number `text` holds; nil for anything else, or one past
    /// what an `Int` holds.
    private static func whole(_ text: String?) -> Int? {
        text.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// A length in seconds that is believed: above zero and at most
    /// `maximumDuration`.
    private static func plausibleDuration(_ seconds: Double?) -> TimeInterval? {
        seconds.flatMap { $0 > 0 && $0 <= maximumDuration ? $0 : nil }
    }

    /// A bit rate that is believed: above zero and at most `maximumBitRate`.
    private static func plausibleBitRate(_ bits: Double?) -> Int? {
        bits.flatMap { $0 > 0 && $0 <= Double(maximumBitRate) ? Int($0) : nil }
    }

    /// The seconds of a Matroska `DURATION` tag, "HH:MM:SS.fraction" (as
    /// "00:00:03.008000000"); nil when `text` is not of that form.
    static func matroskaDuration(_ text: String?) -> Double? {
        guard let parts = text?.split(separator: ":"), parts.count == 3,
              let hours = Double(parts[0]), let minutes = Double(parts[1]), let seconds = Double(parts[2]),
              hours >= 0, minutes >= 0, seconds >= 0 else { return nil }
        return hours * 3_600 + minutes * 60 + seconds
    }

    /// The tags `pairs` (key, value) as the report keeps them: each key in
    /// lowercase (Matroska writes "ARTIST", ASF "artist"); of two keys that
    /// differ only in case, the first in key order kept; a value cut to
    /// `maximumTagBytes` (`cut(_:toBytes:)`); and a value that is empty, or
    /// holds the replacement character U+FFFD, left out as missing (the
    /// TODO's FU-FFMPEG item): it is text that was not UTF-8, and a book
    /// named by it would read as noise.
    static func tags(from pairs: [(String, String)]) -> [String: String] {
        var tags: [String: String] = [:]
        for (key, value) in pairs.sortedStably(by: { $0.0 < $1.0 }) {
            let lowered = key.lowercased()
            guard tags[lowered] == nil, !value.isEmpty, !value.unicodeScalars.contains("\u{FFFD}") else { continue }
            tags[lowered] = cut(value, toBytes: maximumTagBytes)
        }
        return tags
    }

    /// `text` cut to at most `limit` bytes of UTF-8, at a character's
    /// boundary: the cut a file's name gets (`fileNamePrefix(within:)`),
    /// here with no limit but the bytes.
    static func cut(_ text: String, toBytes limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        return text.fileNamePrefix(within: FileNameLength(bytes: limit, units: .max))
    }

    // MARK: - The Sound

    /// Whether the chosen stream is sound TextMouth can convert: a plausible
    /// sample rate and number of channels, and samples in a form it reads.
    var isUsableSound: Bool {
        sampleRate != nil && channels != nil && sampleFormat != nil
    }

    /// Whether the two channels decoded may be one, given twice: the file's
    /// header states one. FFmpeg decodes every HE-AAC stream of one channel to
    /// two, since the stream may hold parametric stereo, HE-AAC's version 2,
    /// and no header says for certain whether it does (FU58). Only the samples
    /// tell: a mono recording's are the same in both
    /// (`OwnAudioSamples.sharedChannel(of:)`).
    var mayGiveOneChannelTwice: Bool { statedChannels == 1 && channels == 2 }

    /// This report for the one channel its two are, when they hold the same.
    var takenAsMono: FFmpegReport {
        var mono = self
        mono.channels = 1
        mono.channelMask = nil
        return mono
    }

    /// The Matroska segment clock can start before the first sound packet.
    /// Conversion writes the sound from its first sample, with no delay.
    private var matroskaDelay: TimeInterval {
        formatName.split(separator: ",").contains("matroska") ? streamStart : 0
    }

    /// A segment's length and the DURATION tag written by Lavf give end
    /// times on that clock. A separate stream length (including mkvmerge's
    /// statistics) already measures just the sound.
    var duration: TimeInterval? {
        guard let length = streamDuration ?? formatDuration else { return nil }
        let delay = matroskaDelay
        guard delay > 0, delay < length else { return length }
        let taggedEnd = Self.matroskaDuration(streamTags["duration"]) == length && tags["encoder"]?.hasPrefix("Lavf") == true
            && streamTags["_statistics_writing_app"] == nil
        return length == formatDuration || taggedEnd ? length - delay : length
    }

    /// Some films state only the length of the whole film. Use the span
    /// of the sound packets when the picture alone reaches that end.
    /// A cut file, a cover, or a subtitle track cannot establish this.
    /// The converted file must still account for the entire sound span.
    func lengthToCheck(_ stated: TimeInterval?, in container: FFmpegContainer,
                       soundEnd: TimeInterval, pictureEnd: TimeInterval) -> TimeInterval? {
        let tolerance = ImportAudioConverter.soundLengthError
        guard let stated, holdsMoreThanSound,
              container == .asf || container == .flv || (container == .matroska && streamDuration == nil),
              soundEnd > streamStart, pictureEnd > soundEnd,
              abs(pictureEnd - (formatDuration ?? stated)) <= tolerance else { return stated }
        // Only identical header values can be the same film length.
        // Allow timing error when comparing packets, never between headers.
        if let streamDuration, streamDuration != (pictureDuration ?? formatDuration)
            || abs(pictureEnd - streamDuration) > tolerance { return stated }
        return min(stated, soundEnd - streamStart)
    }

    /// The bit rate of the sound: its own, else, for a file of sound alone,
    /// the file's shared among its sound streams; nil when neither is known.
    var bitRate: Int? {
        if let own = streamBitRate { return own }
        guard !holdsMoreThanSound, let whole = formatBitRate else { return nil }
        return whole / max(audioStreamCount, 1)
    }

    /// The bits of each sample its codec keeps, for a whole-number form; nil
    /// for floating point, which keeps no depth of whole bits.
    var bitsPerSample: Int? {
        sampleFormat == .f32 ? nil : bits
    }

    // MARK: - Tags

    /// Whether the tags of a stream in `container` stand for the file's own
    /// where its format leaves a key out: only in Ogg, which keeps its
    /// comments on the stream (a Speex file's title is there). Matroska and
    /// AVI keep a track's name there ("Stereo", "Soundtrack"), which is no
    /// book's title (review9 finding 3).
    static func streamTagsAreTheFiles(in container: FFmpegContainer) -> Bool {
        container == .ogg || container == .oggSpeex
    }

    /// The tags a book of this file, of `container`, takes: the file's own,
    /// then, in Ogg alone (`streamTagsAreTheFiles(in:)`), the stream's for
    /// any key the file leaves out. The keys are lowercase.
    func tags(in container: FFmpegContainer) -> [String: String] {
        guard Self.streamTagsAreTheFiles(in: container) else { return tags }
        return tags.merging(streamTags) { own, _ in own }
    }

    /// The title, artist, album, genre, date, series, and narrator of a book
    /// of this file, of `container`, from `tags(in:)`: ASF's Author and Matroska's ARTIST both
    /// come through as the artist, and RealMedia's author keeps its name
    /// (review9 finding 5), so the artist is the first of artist, author, and
    /// album_artist; the date is date, else year. An .m4a converted from it
    /// carries these (`OwnAudioConverter.metadataItems(for:)`), and the import
    /// names a book of one file by them (`AudioPlaybackService.extractFullMetadata`).
    func bookTags(in container: FFmpegContainer) -> OwnAudioTags {
        OwnAudioTags(fields: tags(in: container))
    }

    /// The chapters as a conversion keeps them (`ImportAudioConverter.keepChapters`):
    /// each audible chapter in time order, titled by its own title.
    var chapterMarks: [NeroChapterReader.Chapter] {
        let delay = matroskaDelay
        let ordered = chapters
            .filter { $0.start.isFinite && $0.start >= 0 && (delay == 0 || ($0.end ?? .infinity) > delay) }
            .sortedStably { $0.start < $1.start }
        // Several marks can precede the first sample, even without end
        // times. Only the chapter in progress there should move to zero.
        let firstSoundChapter = ordered.last { $0.start <= delay }?.start ?? 0
        return ordered.drop(while: { $0.start < firstSoundChapter })
            .map { NeroChapterReader.Chapter(title: $0.title, start: max(0, $0.start - delay)) }
    }
}
