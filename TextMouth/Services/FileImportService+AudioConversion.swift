import AVFoundation
import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Audio Converted at Import (B06, FMT09)

extension FileImportService {
    /// Converts the audio of `book`, staged in `staging`, that the import
    /// converts to AAC or Apple Lossless in .m4a files, before anything
    /// reads it as a book or plays it. The content decides, not the
    /// extension: a track is converted when its extension is one the import
    /// converts (`ImportAudioConverter.convertedExtensions`) or its bytes are
    /// of a format it converts, and what a file's first sound track holds
    /// decides an MPEG-4 or unrecognized one (`ImportAudioConverter.needsConversion(among:using:)`),
    /// so an Ogg file named .m4a, or an MP2 file a feed served as .mp3, is
    /// converted all the same. Every import of audio ends in
    /// `publishReadableBook`, which calls this first, so a ZIP of tracks, a
    /// folder of tracks, a single file, a feed's episode, and a DAISY book's
    /// audio are all converted here. It comes after an archive's extraction
    /// and its manifest's check, which names the archive's tracks as they
    /// are, and before Reading its audio.
    ///
    /// A folder of tracks has each such track converted beside it, under a
    /// hidden name; then the sources are removed; then each converted file
    /// takes its source's stem with .m4a (even the name of the source it
    /// replaces) and is renamed in the folder's manifest. A single such file
    /// is converted, removed, and the book's file becomes the .m4a. With
    /// `keepingOriginals`, each source is moved into the
    /// package's hidden kept originals folder instead of removed
    /// (`ImportAudioConverter.keepSources(of:from:inPackage:)`). It is asked
    /// only once something was converted, so an import that converts
    /// nothing never reads the setting from the main thread. Only the
    /// staged copy is ever changed: the archive, folder, or file imported
    /// from is never touched. A book without such audio, and every other
    /// format, is left as it is.
    ///
    /// A folder of tracks leaves out the files only ffmpeg reads that can't
    /// be converted here (`leavingOutWhatOnlyFFmpegReads(_:from:located:)`)
    /// when it has other tracks, and the notice returned names them. Sound
    /// the book lacks so, or because a decoder refused it, is noted in `run`
    /// (`ImportRun.lacksSound`, B165), unless the package keeps the file.
    /// - Returns: that notice, or nil when nothing was left out.
    /// - Throws: the conversion's errors (`ImportAudioConverter.Failure`), or
    ///   the manifest's or the file system's; the import then fails at
    ///   Converting its audio, with whatever was staged removed. When the
    ///   reader cancels the import, the running conversions are killed at
    ///   once and `ImportCancelled` is thrown, which is no failure.
    static func convertImportedAudio(
        of book: inout Book,
        in staging: ImportStaging,
        keepingOriginals: @autoclosure () -> Bool,
        run: inout ImportRun
    ) throws -> String? {
        guard book.format.isAudio else { return nil }
        let bookURL = URL(fileURLWithPath: book.filePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: bookURL.path, isDirectory: &isDirectory) else { return nil }
        // MPEG audio that an MPEG-4 file names by number is renamed first
        // (B233), so that the conversion below and the reader see it.
        try nameNumberedMPEGAudioAsApplesReadersDo(
            in: isDirectory.boolValue ? (try? AudioBookParser.audioFiles(in: bookURL, scan: .importing)) ?? [] : [bookURL]
        )
        if isDirectory.boolValue {
            let found = try conversionSources(at: bookURL, folder: true)
            guard !found.isEmpty else { return nil }
            let (sources, notice) = try leavingOutWhatOnlyFFmpegReads(found, from: bookURL) { FFmpegAudioConverter.tool.locate() }
            if sources.count < found.count { run.lacksSound = true }
            #if os(iOS)
            // The iPhone converts every such file in the app itself: what
            // only FFmpeg reads (FMT54) and what the Mac hands to Apple's
            // converter (FMT55) with the FFmpeg it links, and the rest with
            // TextMouth's own readers. Only a copy-protected file is refused
            // before any is converted. The conversion's step begins first:
            // that refusal is the Mac's own failure, told under the step
            // under way, as on the Mac (the FMT54 review, finding 3).
            if !sources.isEmpty { try run.begin(.convertingImportedAudio(done: 0, of: sources.count), in: staging.directory) }
            try PhoneImportRefusal.refuseConversion(of: sources)
            #endif
            guard !sources.isEmpty else { return notice }
            let unnamed = try convertTracks(sources, inPackage: staging.directory, run: &run)
            // The sources' paths are read now, while they exist to be resolved.
            let sourceNames = unnamed.map { AudioBookParser.relativeName(of: $0.source, in: bookURL) }
            try disposeOfSources(of: unnamed, from: bookURL, in: staging, keepingOriginals: keepingOriginals(), run: &run)
            let conversions = try givingFinalNames(to: unnamed)
            try ImportAudioConverter.renameTracks(of: conversions, inManifestOf: bookURL, bookID: nil, sourceNames: sourceNames)
            return joinedNotices(notice, conversionNotice(of: conversions))
        } else {
            let needed = try conversionSources(at: bookURL, folder: false)
            guard !needed.isEmpty else { return nil }
            #if os(iOS)
            // The iPhone converts the file in the app itself, as above; only
            // a copy-protected file is refused first, under the conversion's
            // step.
            try run.begin(.convertingImportedAudio(done: 0, of: needed.count), in: staging.directory)
            try PhoneImportRefusal.refuseConversion(of: needed)
            #endif
            let unnamed = try convertTracks([bookURL], inPackage: staging.directory, run: &run)
            try disposeOfSources(
                of: unnamed, from: bookURL.deletingLastPathComponent(), in: staging, keepingOriginals: keepingOriginals(), run: &run
            )
            let conversions = try givingFinalNames(to: unnamed)
            guard let converted = conversions.first?.converted else { return nil }
            book.filePath = converted.path
            return conversionNotice(of: conversions)
        }
    }

    // MARK: MPEG Audio Named by Number (B233)

    /// Rewrites each of `files`, staged tracks, whose MPEG-4 sound description
    /// names MP3 (or, on the Mac, MP2 or MP1) by MPEG-4's own number, under
    /// which Apple's readers find no sound, as a QuickTime file that names it
    /// by QuickTime's code, under its own name. The sound is copied by Apple's
    /// passthrough export, never decoded or encoded again; only the four
    /// bytes of the code are changed first. The source that was imported from
    /// is not touched. A file the export fails on, or gives back shorter, stays
    /// as it is, with a line in the debug log, and the reading refuses it as it
    /// did.
    /// - Throws: `ImportCancelled`, or `CocoaError.fileWriteOutOfSpace` when
    ///   the disk is full.
    private static func nameNumberedMPEGAudioAsApplesReadersDo(in files: [URL]) throws {
        for file in files {
            // Never open with Apple's readers a file that no reader may decode
            // (Ogg, and Opus or Vorbis in MPEG-4, B06, B88).
            guard !ImportAudioConverter.isNeverDecodedInApp(file), let bytes = OwnAudioBytes(path: file.path) else { continue }
            #if os(iOS)
            // The iPhone's FFmpeg converts MP1 and MP2 as they are (B204).
            let named = MPEG4SoundTracks.mpegAudioNamedByNumber(in: bytes).filter { $0.code == ".mp3" }
            #else
            let named = MPEG4SoundTracks.mpegAudioNamedByNumber(in: bytes)
            #endif
            guard !named.isEmpty else { continue }
            do {
                try AsyncBridge.waitForResult(cancelledBy: ImportCancellation.current) {
                    try await rewriteAsQuickTime(file, naming: named)
                }
            } catch is CancellationError where ImportCancellation.current?.isCancelled == true {
                throw ImportCancelled()
            } catch where ErrorLogDescription.isOutOfSpace(error) || (error as? AVError)?.code == .diskFull {
                throw CocoaError(.fileWriteOutOfSpace)
            } catch {
                let failure = error as NSError
                DiagnosticLog.event(
                    .import,
                    "MPEG_AUDIO_NOT_RENAMED: \(file.lastPathComponent): error \(failure.code) in \(failure.domain)"
                )
            }
        }
    }

    /// Replaces `file` with a QuickTime copy of it in which each description
    /// of `named` has its QuickTime code. The copy is patched and then
    /// exported, each step under a hidden name beside `file`, which a
    /// leftover sweep knows; a Nero chapter list, which the export drops, is
    /// carried over.
    private static func rewriteAsQuickTime(_ file: URL, naming named: [MPEG4SoundTracks.NumberedMPEGAudio]) async throws {
        let patched = ImportAudioConverter.temporaryURL(beside: file)
        let exported = ImportAudioConverter.temporaryURL(beside: file)
        defer {
            try? FileManager.default.removeItem(at: patched)
            try? FileManager.default.removeItem(at: exported)
        }
        try FileManager.default.copyItem(at: file, to: patched)
        SavedFile.prepareCopy(at: patched)
        let handle = try FileHandle(forWritingTo: patched)
        defer { try? handle.close() }
        for entry in named {
            try handle.seek(toOffset: UInt64(entry.codeOffset))
            try handle.write(contentsOf: Data(entry.code.utf8))
        }
        try handle.close()

        try await exportPassthrough(from: patched, toQuickTime: exported)
        try await requireAllSound(of: patched, in: exported)
        try copyNeroChapters(of: file, into: exported)
        try SavedFile.renameReplacing(exported, file)
    }

    /// Writes `source`'s tracks, chapters, and tags to `destination` as a
    /// QuickTime movie, the samples copied as they are.
    private static func exportPassthrough(from source: URL, toQuickTime destination: URL) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough) else { // lint-ok: a copy of a file isNeverDecodedInApp let through
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        #if os(macOS)
        if #unavailable(macOS 15) {
            session.outputURL = destination
            session.outputFileType = .mov
            await session.export()
            if let error = session.error { throw error }
            return
        }
        #endif
        try await session.export(to: destination, as: .mov)
    }

    /// Throws unless the movie written at `copy` has as many sound tracks as
    /// `source` and lasts as long, but for a second of padding: nothing cut
    /// short may take a book's place.
    static func requireAllSound(of source: URL, in copy: URL) async throws {
        /// How many sound tracks `file` has, and its length in seconds.
        func sound(_ file: URL) async throws -> (tracks: Int, seconds: Double) {
            let asset = AVURLAsset(url: file) // lint-ok: copies of a file isNeverDecodedInApp let through
            return (try await asset.loadTracks(withMediaType: .audio).count, try await asset.load(.duration).seconds)
        }
        let (asked, written) = (try await sound(source), try await sound(copy))
        guard written.tracks == asked.tracks, written.seconds >= asked.seconds - 1 else { throw CocoaError(.fileReadCorruptFile) }
    }

    /// Adds `source`'s Nero chapter list (`moov/udta/chpl`), when it has one,
    /// to the movie just written at `destination`, whose `moov` is its last
    /// box: the export keeps a QuickTime chapter track but drops this list.
    private static func copyNeroChapters(of source: URL, into destination: URL) throws {
        guard let original = OwnAudioBytes(path: source.path),
              let list = MPEG4Boxes(original).first(["moov", "udta", "chpl"]), !list.isCut,
              list.content.count <= NeroChapterReader.maxPayloadLength,
              let written = OwnAudioBytes(path: destination.path) else { return }
        let boxes = MPEG4Boxes(written)
        guard let movie = boxes.first(["moov"]) else { throw CocoaError(.fileReadCorruptFile) }
        // Boxes with an eight-byte header, as Apple's writer makes them.
        let movieStart = movie.content.lowerBound - 8
        var header = written.readUpTo(at: movieStart, count: written.count - movieStart)
        // Read whole, and with nothing after it.
        guard header.count > 8, Int(BigEndianBytes.uint32(header, at: 0)) == header.count else { throw CocoaError(.fileReadCorruptFile) }
        /// The four bytes that give a box of `count` bytes its size.
        func size(_ count: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(truncatingIfNeeded: count).bigEndian, Array.init) }
        /// A box of `type` that holds `content`.
        func box(_ type: String, _ content: [UInt8]) -> [UInt8] { size(content.count + 8) + Array(type.utf8) + content }

        let chapters = box("chpl", original.readUpTo(at: list.content.lowerBound, count: list.content.count))
        if let userData = boxes.first(["udta"], in: movie.content)?.content {
            // First in the list, which QuickTime may end with four zero bytes.
            let start = userData.lowerBound - movieStart
            header.insert(contentsOf: chapters, at: start)
            header.replaceSubrange((start - 8)..<(start - 4), with: size(userData.count + 8 + chapters.count))
        } else {
            header += box("udta", chapters)
        }
        header.replaceSubrange(0..<4, with: size(header.count))
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(movieStart))
        try handle.write(contentsOf: Data(header))
    }

    /// The files the import converts of the staged file or folder at
    /// `bookURL`, found before any player sees it. The wait's task does not
    /// inherit the import's cancellation, so it is passed on.
    private static func conversionSources(at bookURL: URL, folder: Bool) throws -> [URL] {
        do {
            return try AsyncBridge.waitForResult(cancelledBy: ImportCancellation.current) {
                if folder { return try await ImportAudioConverter.tracksNeedingConversion(in: bookURL) }
                return try await ImportAudioConverter.needsConversion(among: [bookURL])
            }
        } catch is CancellationError where ImportCancellation.current?.isCancelled == true {
            throw ImportCancelled()
        }
    }

    /// Explain a lossy WavPack conversion once per book, naming the
    /// first affected file. Preserve any warning from the other decoders.
    private static func conversionNotice(of conversions: [ImportAudioConverter.Conversion]) -> String? {
        let notice = partlyDecodedNotice(of: conversions)
        #if os(iOS)
        if let first = conversions.first(where: \.missingCorrection) {
            return joinedNotices(notice, PhoneImportWording.missingCorrection(first.source.lastPathComponent))
        }
        #endif
        return notice
    }

    /// What the import tells of the converted tracks whose sound the decoder
    /// refused in part (`FFmpegImportWording.partlyDecodedNotice`), named by
    /// their sources, those that keep silence in its place first, and of the
    /// chapters they left out (B480); nil when nothing is missing.
    static func partlyDecodedNotice(of conversions: [ImportAudioConverter.Conversion]) -> String? {
        /// The sentence about the tracks that keep silence in the refused
        /// sound's place, or about those that do not.
        func sentence(keptAsSilence: Bool) -> String? {
            let tracks = conversions.filter { $0.partlyDecoded && $0.keepsSilence == keptAsSilence }
            return FFmpegImportWording.partlyDecodedNotice(tracks.map { $0.source.lastPathComponent }, keptAsSilence: keptAsSilence)
        }
        let chapters = conversions.reduce(0) { $0 + $1.chaptersLeftOut }
        return joinedNotices(
            sentence(keptAsSilence: true), sentence(keptAsSilence: false),
            chapters > 0 ? AudioEditorWording.chaptersLeftOut(chapters) : nil
        )
    }

    /// Leaves out of the book whose staged folder of tracks is `folder` the
    /// files among `sources`, its tracks the import converts, that only
    /// FFmpeg reads and that can't be converted here
    /// (`FFmpegAudioConverter.tracksToLeaveOut(of:located:)`, review9
    /// finding 2): a stray video in a folder, ZIP, or playlist of MP3s, or a
    /// file merely named like one. Their staged copies are removed, so no
    /// reader or player meets them; what was imported from is never touched.
    /// `located` says where the FFmpeg session runs: the Mac app's helper,
    /// or none when the app is damaged, and on the iPhone the session in the
    /// app (FMT54), which converts every such file a Mac would. It is asked
    /// only when some source is a file only FFmpeg reads. A book that would
    /// have no track left leaves nothing out, so it is refused as a single
    /// such file is, with what to do.
    /// - Returns: the sources still to convert, and the notice that names
    ///   what was left out (nil when nothing was).
    /// - Throws: the file system's error when a staged copy can't be removed.
    private static func leavingOutWhatOnlyFFmpegReads(
        _ sources: [URL],
        from folder: URL,
        located: () -> FFmpegAudioConverter.Located
    ) throws -> (sources: [URL], notice: String?) {
        let leftOut = FFmpegAudioConverter.tracksToLeaveOut(of: sources, located: located)
        // Paths as the scan spells them, which both lists come from: a
        // standardized URL drops "/private" only while its file exists, so it
        // can't be compared once a file is removed.
        let leaving = Set(leftOut.all.map(\.path))
        guard !leaving.isEmpty else { return (sources, nil) }
        let tracks = (try? AudioBookParser.audioFiles(in: folder, scan: .importing)) ?? []
        guard tracks.contains(where: { !leaving.contains($0.path) }) else { return (sources, nil) }
        // What is kept, and the names, are read while the files exist.
        let kept = sources.filter { !leaving.contains($0.path) }
        let named = { (files: [URL]) in files.map { AudioBookParser.relativeName(of: $0, in: folder) } }
        let needingNames = named(leftOut.needingConverter)
        let needing = leftOut.located.flatMap { FFmpegImportWording.leftOutNeedingConverter(needingNames, located: $0) }
        let notice = FFmpegImportWording.tracksLeftOutNotice(needingConverter: needing, holdingNoSound: named(leftOut.holdingNoSound))
        for file in leftOut.all {
            try FileManager.default.removeItem(at: file)
        }
        return (kept, notice)
    }

    /// Gives each of `conversions`, written under a hidden temporary name
    /// beside its source, its final name (`ImportAudioConverter.givingFinalName(_:)`):
    /// its source's stem with .m4a. It is called once the sources have been
    /// removed or kept, so a file named x.m4a that held AC-3 is replaced by
    /// the x.m4a converted from it, not by "x 2.m4a". Names are taken one
    /// after another, in the order of `conversions`.
    /// - Throws: `ImportAudioConverter.Failure.cannotName`, every converted
    ///   file (named or not) being removed first.
    private static func givingFinalNames(
        to conversions: [ImportAudioConverter.Conversion]
    ) throws -> [ImportAudioConverter.Conversion] {
        var named: [ImportAudioConverter.Conversion] = []
        do {
            for conversion in conversions {
                named.append(try ImportAudioConverter.givingFinalName(conversion))
            }
        } catch {
            // The ones named so far, and the ones still under temporary names.
            ImportAudioConverter.discard(named + conversions.dropFirst(named.count))
            throw error
        }
        return named
    }

    /// Whether an import keeps the originals of the audio it converts: only
    /// when the setting is on, and never for a feed episode (`feedLink`
    /// non-nil), which can be downloaded again. The setting belongs to the
    /// main actor and an import runs on its own thread, so it is read there:
    /// directly when this is the main thread, through it otherwise.
    static func keepsOriginalsOfConvertedAudio(feedLink: FeedBookLink?) -> Bool {
        guard feedLink == nil else { return false }
        return Thread.isMainThread ? settingOnMainThread() : DispatchQueue.main.sync { settingOnMainThread() }
    }

    /// The "Keep originals of converted audio" setting, read by code that
    /// is already on the main thread.
    private static func settingOnMainThread() -> Bool {
        MainActor.assumeIsolated { ConfigService.shared.config.keepsOriginalOfConvertedAudio }
    }

    /// Takes the sources of `conversions` out of the way in an import's
    /// staged package, as the function below does, and notes in `run` when
    /// that leaves the file imported from as the only copy of some sound or
    /// chapters: an incomplete conversion's source that the package does not
    /// keep (B165, B480).
    private static func disposeOfSources(
        of conversions: [ImportAudioConverter.Conversion],
        from base: URL,
        in staging: ImportStaging,
        keepingOriginals: Bool,
        run: inout ImportRun
    ) throws {
        try disposeOfSources(of: conversions, from: base, inPackage: staging.directory, keepingOriginals: keepingOriginals)
        if !keepingOriginals, conversions.contains(where: \.isIncomplete) { run.lacksSound = true }
    }

    /// Takes the sources of `conversions`, files in `package` (an import's
    /// staged one, or a book's own) whose converted files have taken their
    /// places, out of the way: moved into the package's kept originals folder
    /// when `keepingOriginals`, else removed. `base` is the folder their
    /// paths are kept relative to.
    static func disposeOfSources(
        of conversions: [ImportAudioConverter.Conversion],
        from base: URL,
        inPackage package: URL,
        keepingOriginals: Bool
    ) throws {
        if keepingOriginals {
            try ImportAudioConverter.keepSources(of: conversions, from: base, inPackage: package)
        } else {
            try ImportAudioConverter.removeSources(of: conversions)
        }
    }

    /// Takes the source of `conversion`, a file of the library book in
    /// `package`, out of the way as `disposeOfSources` does, and notes for
    /// sync that it went, so that it goes from the listener's other devices
    /// too. So does its companion, a WavPack correction file.
    static func retireSource(
        of conversion: ImportAudioConverter.Conversion, from base: URL, inPackage package: URL, keepingOriginal: Bool
    ) throws {
        let sources = [conversion.source, OwnAudioConverter.companion(of: conversion.source)].compactMap { file in
            file.flatMap { AudioEditPackage.path(of: $0, in: package) }
        }
        // Also when only one of the two could go: a file that is still there isn't noted.
        defer {
            StoreFetch.noteDeleted(
                sources, replacedBy: AudioEditPackage.path(of: conversion.converted, in: package) ?? "", in: package
            )
        }
        try disposeOfSources(of: [conversion], from: base, inPackage: package, keepingOriginals: keepingOriginal)
    }

    /// Converts `sources`, files inside `staging` that the import converts,
    /// each left under its hidden temporary name (`givingFinalNames(to:)`
    /// names them once their sources are out of the way), from the import's
    /// own thread, which waits for each group of up to
    /// `ImportAudioConverter.maximumConcurrentConversions` converted at once,
    /// telling the run, and so the overlay, how many are done after each:
    /// "converting its audio: 12 of 176 tracks". `directory` is the staged
    /// package the run reports its steps in; `tool` is what converts (a
    /// stand-in in tests). Each source's chapters, an Ogg file's CHAPTER
    /// comments or another format's markers, are kept in the .m4a's chapter
    /// track (FMT17, `ImportAudioConverter.convert(_:naming:using:keepingChapters:)`).
    ///
    /// An import's Cancel (`ImportCancellation.current`, read here on the
    /// import's own thread, since the task the wait runs in does not inherit
    /// task-locals) kills the running conversions at once. The tool that
    /// converts the files only ffmpeg reads (`FFmpegAudioConverter.tool`,
    /// FMT31) is read here for the same reason, unless `tool` names its own.
    /// - Throws: the first conversion's error, every file already converted
    ///   being removed first; `ImportCancelled` when the reader cancelled.
    static func convertTracks(
        _ sources: [URL],
        inPackage directory: URL,
        using tool: ImportAudioConverter.Tool = .afconvert,
        run: inout ImportRun
    ) throws -> [ImportAudioConverter.Conversion] {
        try run.begin(.convertingImportedAudio(done: 0, of: sources.count), in: directory)
        let cancellation = ImportCancellation.current
        let tool = tool.resolvingFFmpeg()
        var conversions: [ImportAudioConverter.Conversion] = []
        do {
            let size = ImportAudioConverter.maximumConcurrentConversions
            for start in stride(from: 0, to: sources.count, by: size) {
                let group = Array(sources[start..<min(start + size, sources.count)])
                conversions += try AsyncBridge.waitForResult(cancelledBy: cancellation) {
                    try await ImportAudioConverter.convertEach(group, naming: false, using: tool, keepingChapters: true)
                }
                try run.begin(.convertingImportedAudio(done: conversions.count, of: sources.count), in: directory)
            }
        } catch {
            ImportAudioConverter.discard(conversions)
            // The reader cancelled the import: the conversions are killed
            // (and what they had made removed), and the import ends as a
            // cancelled one does rather than as a failed one.
            if error is CancellationError, cancellation?.isCancelled == true { throw ImportCancelled() }
            throw error
        }
        return conversions
    }
}
