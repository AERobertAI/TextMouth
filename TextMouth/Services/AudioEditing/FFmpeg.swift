import Foundation
import os
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// An ffmpeg executable installed on this Mac (FR04), which the audio editor
/// runs, when the user's setting allows ("Use ffmpeg for filters"), for every
/// filter ffmpeg has, and to write MP3 should the LAME encoder built into
/// TextMouth be unavailable (`MP3Route`). It only looks for one, in
/// Homebrew's and MacPorts' folders and along PATH. The import does not use
/// it: it converts with the FFmpeg libraries TextMouth carries, in its own
/// helper program (`FFmpegAudioConverter`, FMT50), which has no filters.
///
/// It runs as a separate process, never on the main thread, with its
/// standard input closed and its errors read back: a refusal becomes
/// `AudioFilterError.ffmpegFailed` with ffmpeg's own first words, which name
/// the filter or option at fault. Cancelling the task that runs it stops
/// the process.
struct FFmpeg: Equatable, Sendable {
    /// The executable.
    let executable: URL

    /// Where Homebrew (on Apple silicon, then on Intel) and MacPorts install
    /// ffmpeg, looked in before PATH: an app opened from the Finder runs
    /// with a PATH that holds none of them.
    static let standardLocations = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg"]

    /// The ffmpeg found first in `locations`, then in each folder of the
    /// PATH in `environment`: an executable file named ffmpeg. Nil when there
    /// is none. Reads only file metadata. On iOS always nil: an app there may
    /// start no child process, even in the Simulator, which sees the Mac's
    /// own files.
    static func locate(
        in locations: [String] = standardLocations,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FFmpeg? {
        locateProgram(named: "ffmpeg", in: locations, environment: environment).map(FFmpeg.init(executable:))
    }

    /// The first executable file (not a folder) named `name` at one of
    /// `locations`, then in each folder of the PATH in `environment`; nil
    /// when there is none. On iOS always nil: an app there may start no
    /// child process, even in the Simulator, which sees the Mac's own files.
    private static func locateProgram(named name: String, in locations: [String], environment: [String: String]) -> URL? {
        #if os(macOS)
        let path = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/\(name)" }
        for candidate in locations + path where FileManager.default.isExecutableFile(atPath: candidate) {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            return URL(fileURLWithPath: candidate)
        }
        return nil
        #else
        return nil
        #endif
    }

    // MARK: Commands

    /// The options every run starts with: no banner, no questions, only
    /// errors on standard error, and any output file replaced.
    static let quietOptions = ["-hide_banner", "-nostdin", "-loglevel", "error", "-y"]

    /// Runs `chain`, in ffmpeg's own syntax and with every filter it has, on
    /// `input`, writing 32-bit float PCM in a CAF file at `output` at
    /// `sampleRate` in `channels` channels, whatever the filters did to them.
    func filter(_ input: URL, chain: String, to output: URL, sampleRate: Double, channels: Int) async throws {
        try await run(Self.quietOptions + [
            "-i", input.path,
            "-af", chain,
            "-ar", String(Int(sampleRate.rounded())),
            "-ac", String(channels),
            "-c:a", "pcm_f32le",
            "-f", "caf",
            output.path,
        ])
    }

    /// The constant bit rates, in kilobits a second, an MP3 can have; LAME
    /// writes one of them.
    static let mp3BitRates = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]

    /// How much longer than its sound an MP3 that LAME wrote measures, at
    /// most, in seconds at `sampleRate`, as AVFoundation reads it: LAME's
    /// delay of 1,105 samples and the padding of its last frame, up to
    /// 1,151, which Apple's decoders keep as silence, since they don't trim
    /// what the LAME header says to. As measured with ffmpeg 7.1.1, 1.5 s of
    /// sound at 8 kHz measures 1.656 s, the sound starting 576 samples in.
    static func mp3Excess(sampleRate: Double) -> TimeInterval {
        Double(1_105 + 1_151) / sampleRate
    }

    /// Encodes `input` as MP3 at `output` with LAME, ffmpeg's MP3 encoder,
    /// at the constant bit rate nearest `bitRate` bits a second, at
    /// `sampleRate` in `channels` channels, tagged with `metadata`'s title
    /// and author as ID3 tags and its cover as APIC. `chapters`, when there are any, are written as
    /// ID3 chapter frames, read by ffmpeg from a metadata file in `scratch`.
    func encodeMP3(
        _ input: URL,
        to output: URL,
        bitRate: Int,
        sampleRate: Double,
        channels: Int,
        metadata: AudioRenderMetadata,
        chapters: [AudioRenderChapter],
        scratch: URL
    ) async throws {
        var arguments = Self.quietOptions + ["-i", input.path]
        var metadataFile: URL?
        var coverFile: URL?
        defer { metadataFile.map { try? FileManager.default.removeItem(at: $0) } }
        defer { coverFile.map { try? FileManager.default.removeItem(at: $0) } }
        if !chapters.isEmpty {
            let file = scratch.appendingPathComponent(".\(UUID().uuidString).ffmetadata.txt")
            try Self.ffmetadata(chapters: chapters).write(to: file, atomically: true, encoding: .utf8)
            metadataFile = file
            arguments += ["-f", "ffmetadata", "-i", file.path]
        }
        if let cover = metadata.cover {
            // image2 reads this one file literally, even in a directory
            // with a percent sign in its name. Copy it without re-encoding.
            let file = scratch.appendingPathComponent(".\(UUID().uuidString).\(cover.kind.fileExtension)")
            try cover.bytes.write(to: file, options: .atomic)
            coverFile = file
            arguments += ["-f", "image2", "-pattern_type", "none", "-i", file.path]
        }
        arguments += ["-map", "0:a"]
        if metadataFile != nil { arguments += ["-map_chapters", "1"] }
        if coverFile != nil {
            let picture = metadataFile == nil ? "1:v:0" : "2:v:0"
            arguments += ["-map", picture, "-c:v", "copy", "-disposition:v:0", "attached_pic"]
            arguments += ["-metadata:s:v:0", "comment=Cover (front)"] // l10n: no (FFmpeg's ID3 front cover type)
        }
        let kilobits = Self.mp3BitRates.min { abs($0 * 1_000 - bitRate) < abs($1 * 1_000 - bitRate) } ?? 64
        arguments += [
            "-c:a", "libmp3lame",
            "-b:a", "\(kilobits)k",
            "-ar", String(Int(sampleRate.rounded())),
            "-ac", String(channels),
            "-id3v2_version", "3",
            "-metadata", "title=\(metadata.title)",
        ]
        if let author = metadata.author {
            arguments += ["-metadata", "artist=\(author)"]
        }
        // Names that ID3 has no frame for become its TXXX frames.
        arguments += AudiobookTags.customTags(for: metadata.details).flatMap { ["-metadata", "\($0.name)=\($0.value)"] }
        arguments += ["-f", "mp3", output.path]
        try await run(arguments)
    }

    /// `chapters` as ffmpeg's metadata file holds them: a header, then one
    /// section for each chapter, its times in milliseconds, each rounded to
    /// the nearest, and its title escaped (`escapeMetadata(_:)`).
    static func ffmetadata(chapters: [AudioRenderChapter]) -> String {
        var lines = [";FFMETADATA1"]
        for chapter in chapters {
            let start = Int((chapter.start * 1_000).rounded())
            let end = Int(((chapter.start + chapter.duration) * 1_000).rounded())
            lines += ["", "[CHAPTER]", "TIMEBASE=1/1000", "START=\(start)", "END=\(end)", "title=\(escapeMetadata(chapter.title))"]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `value` as an ffmetadata value: "=", ";", "#", and the backslash each
    /// escaped with a backslash, and every line break, whether a line feed,
    /// a carriage return, or the pair of them Windows writes, as one escaped
    /// line feed (a backslash, then a line feed), which ffmpeg's reader
    /// takes as a line break within the value. Its reader ends a line at an
    /// unescaped carriage return as at a line feed, and an escaped return
    /// would still leave the line feed after it to end the line.
    ///
    /// The value is walked by Unicode scalar, as ffmpeg reads it byte by
    /// byte: a Swift Character can hide what must be escaped, as CR LF is
    /// one Character, and so is a backslash with a combining accent after it.
    static func escapeMetadata(_ value: String) -> String {
        var escaped = String.UnicodeScalarView()
        // Whether the scalar before was a carriage return, whose line feed,
        // when one follows, belongs to the same line break.
        var afterReturn = false
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\n" where afterReturn:
                // The line feed of a CR LF: its return wrote the line break.
                break
            case "\n", "\r":
                escaped.append(contentsOf: "\\\n".unicodeScalars)
            case "=", ";", "#", "\\":
                escaped.append("\\")
                escaped.append(scalar)
            default:
                escaped.append(scalar)
            }
            afterReturn = scalar == "\r"
        }
        return String(escaped)
    }

    // MARK: Running

    /// Runs ffmpeg with `arguments` and waits for it to end, off the main
    /// thread.
    /// - Throws: `AudioFilterError.ffmpegMissing` when it can't be started,
    ///   `.ffmpegFailed` with its own words when it ends in failure, or
    ///   `CancellationError` when the task is cancelled, which stops it.
    func run(_ arguments: [String]) async throws {
        #if os(macOS)
        let executable = self.executable
        let running = OSAllocatedUnfairLock<Int32?>(initialState: nil)
        let outcome: (status: Int32, errors: Data) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = executable
                    process.arguments = arguments
                    let errors = Pipe()
                    process.standardError = errors
                    process.standardOutput = FileHandle.nullDevice
                    process.standardInput = FileHandle.nullDevice
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: AudioFilterError.ffmpegMissing)
                        return
                    }
                    running.withLock { $0 = process.processIdentifier }
                    // Read until ffmpeg closes standard error as it exits, so
                    // a full pipe never stalls it.
                    let data = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    running.withLock { $0 = nil }
                    continuation.resume(returning: (process.terminationStatus, data))
                }
            }
        } onCancel: {
            if let pid = running.withLock({ $0 }) {
                kill(pid, SIGTERM)
            }
        }
        try Task.checkCancellation()
        guard outcome.status == 0 else {
            throw AudioFilterError.ffmpegFailed(Self.describe(String(decoding: outcome.errors, as: UTF8.self), status: outcome.status))
        }
        #else
        // iOS cannot start a child process, and `FFmpeg.locate` returns nil
        // there, so callers take their "no ffmpeg" path; this branch reports
        // the same thing if one reaches it.
        throw AudioFilterError.ffmpegMissing
        #endif
    }

    /// What went wrong, in ffmpeg's own words from its standard error: its
    /// first lines that say anything, without the "[Parsed_volume_0 @
    /// 0x6000…]" prefixes naming its internals, ending in a full stop; or
    /// the exit code when it said nothing.
    static func describe(_ errors: String, status: Int32) -> String {
        let lines = errors
            .split(whereSeparator: \.isNewline)
            .map { line -> String in
                var text = String(line).trimmingCharacters(in: .whitespaces)
                while text.hasPrefix("["), let close = text.firstIndex(of: "]") {
                    text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                }
                return text
            }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "it ended with code \(status)." } // l10n: no (a failure detail written beside ffmpeg's own English words in the message)
        let words = lines.prefix(2).joined(separator: " ")
        return words.hasSuffix(".") ? words : words + "."
    }
}

// MARK: - Which Engine Runs Filters

/// What runs a filter chain (FR04): TextMouth's own filters, or the
/// installed ffmpeg, with every filter it has. One chain, in ffmpeg's
/// syntax, serves both.
enum AudioFilterEngine: Equatable, Sendable {
    /// TextMouth's own filters (`AudioBuiltInFilter`).
    case builtIn
    /// The installed ffmpeg.
    case ffmpeg(FFmpeg)

    /// Whether TextMouth uses an installed ffmpeg, when it finds one:
    /// the setting `useInstalledFFmpeg`, on until the user turns it off, so
    /// a Mac with ffmpeg uses it from the start. Mirrored in config.json.
    static let usePreference = StoredPreference.flag("useInstalledFFmpeg", default: true)

    /// The engine filters run on now: the installed ffmpeg when the setting
    /// in `store` allows it and `locate` finds one; TextMouth's own otherwise.
    /// Looks at file metadata only.
    static func current(
        in store: UserDefaults = TextMouthRuntime.current.preferences,
        locate: () -> FFmpeg? = { FFmpeg.locate() }
    ) -> AudioFilterEngine {
        guard usePreference.read(from: store), let ffmpeg = locate() else { return .builtIn }
        return .ffmpeg(ffmpeg)
    }

    /// The installed ffmpeg this engine runs, or nil for TextMouth's own.
    var ffmpeg: FFmpeg? {
        if case .ffmpeg(let ffmpeg) = self { return ffmpeg }
        return nil
    }
}
