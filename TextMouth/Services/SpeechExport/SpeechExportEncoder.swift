import AVFoundation
import TextMouthBase
import TextMouthExport

// MARK: - The Formats

/// A kept export's format has the same raw name as the audio editor's
/// format. Old notes therefore read back unchanged.
typealias SpeechExportFormat = AudioExportFormat

extension AudioExportFormat {
    /// Keep the original choices in their places, M4B first. A speech
    /// export uses only the writers included in the app.
    static var availableForSpeech: [Self] {
        let original: [Self] = [.m4b, .m4a, .mp3]
        let offered = available(ffmpeg: nil)
        return original.filter(offered.contains) + offered.filter { !original.contains($0) }
    }
}

// MARK: - The Chapter Files

/// One chapter of a speech export as the encoder joins it (FMT43): the file
/// its speech was rendered into, and the title of the chapter marker at its
/// start.
struct SpeechExportChapterFile: Equatable, Sendable {
    /// The file's plain name in the encoder's folder, with no folder of its
    /// own, so it names no file anywhere else.
    let name: String
    /// The title of its chapter marker, as the joined file lists it.
    let title: String
}

// MARK: - The Encoder

/// One writer follows the speaker, reading only closed chapters. The store
/// already queues the sound on disk. A single count is enough to wake the
/// reader even if many short chapters finish during one long encode.
struct SpeechExportEncoder: Sendable {
    /// Keep the identity taken at close through the final progress update.
    /// A later lookup alone cannot tell a replacement from the book.
    typealias Output = (markers: Bool, made: BookExportService.ItemIdentity)

    let chapters: [SpeechExportChapterFile]
    let folder: URL
    let format: SpeechExportFormat
    let metadata: AudioRenderMetadata
    let destination: URL

    /// Run the blocking speaker on the calling background thread, and the
    /// writer on its own task. Announce each new prefix of complete files
    /// except the last, which a successful return announces. With no speaker
    /// all files are ready. Stop reaches both, but a writer failure stops
    /// only this speaker and keeps its own error for the listener.
    @discardableResult
    static func encode(
        _ chapters: [SpeechExportChapterFile],
        in folder: URL,
        format: SpeechExportFormat,
        metadata: AudioRenderMetadata,
        to destination: URL,
        cancellation: BookExportCancellation,
        progress: @escaping @Sendable (Double) -> Void,
        speak: (_ stop: BookExportCancellation, _ ready: (Int) -> Void) throws -> Void = { _, _ in }
    ) throws -> Output {
        try cancellation.checkCancelled()
        guard !chapters.isEmpty else {
            throw AudioEditError.renderFailed("no chapters") // l10n: no (debug log)
        }
        guard chapters.allSatisfy({ BookOrigin.isPlainFileName($0.name) && !$0.name.utf8.contains(0) }) else {
            throw AudioEditError.fileOutsidePackage
        }
        // The caller supplies an unused scratch name. Never remove an
        // existing file on a Stop or an early refusal.
        try BookExportService.requireUnusedName(at: destination)
        let encoder = Self(chapters: chapters, folder: folder, format: format, metadata: metadata, destination: destination)
        let (stream, sender) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let voiceStop = BookExportCancellation()
        let writer = Task.detached(priority: AsyncBridge.waitPriority(for: Task.currentPriority)) {
            do {
                let markers = try await encoder.join(stream, progress: progress)
                guard let made = BookExportService.ItemIdentity(ofItemAt: destination), made.kind == S_IFREG else {
                    throw CocoaError(.fileNoSuchFile)
                }
                return (markers: markers, made: made)
            } catch {
                voiceStop.cancel()
                throw error
            }
        }
        return try cancellation.childProcesses.whileRunning({
            voiceStop.cancel()
            writer.cancel()
        }) {
            let speech = Result { try speak(voiceStop) { sender.yield($0) } }
            switch speech {
            case .success: sender.yield(chapters.count)
            case .failure: writer.cancel()
            }
            sender.finish()

            // Always join before releasing the store or the scratch folder.
            // A cancelled task may have finished its file just before Stop.
            let audio = try AsyncBridge.waitForResult { await writer.result }
            do {
                try cancellation.checkCancelled()
                if case .failure(let error) = speech, !(error is CancellationError) { throw error }
                let finished = try audio.get()
                try speech.get()
                // Report completion only after the tags, markers and
                // buffered packets have all reached the closed file.
                progress(1)
                try cancellation.checkCancelled()
                try BookExportService.verifyIdentity(at: destination, made: finished.made)
                return finished
            } catch {
                // Each writer cleans up its own incomplete file. Only a
                // completed writer can have left us a file to remove here.
                if case .success(let finished) = audio {
                    BookExportService.removeItem(at: destination, ifStill: finished.made)
                }
                throw error
            }
        }
    }

    /// Open the first available files before starting the writer. This also
    /// validates a completely kept book before reporting any encoding work.
    /// No asset, reader or sample buffer is kept for a later chapter.
    private func join(_ stream: AsyncStream<Int>, progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        var counts = stream.makeAsyncIterator()
        guard let ready = await counts.next(), (1...chapters.count).contains(ready) else { throw CancellationError() }
        guard let head = chapters.first else { throw AudioEditError.unreadableAudio }
        let first = try ChapterAudio(reading: folder.appendingPathComponent(head.name))

        /// Once the common format is checked, keep only the length and
        /// file number. The writer may reach a kept chapter much later.
        func measure(_ index: Int) throws -> (frames: Int64, identity: FileIdentity) {
            try Task.checkCancellation()
            let file = try index == 0 ? first : ChapterAudio(reading: folder.appendingPathComponent(chapters[index].name))
            try file.checkFormat(against: first)
            return (file.frames, file.identity)
        }

        /// Check the item itself just before opening it, so a link to
        /// another file cannot use the measured chapter's plain name.
        func checkedURL(_ index: Int, identity: FileIdentity) throws -> URL {
            let url = folder.appendingPathComponent(chapters[index].name)
            guard FileIdentity(itemAt: url) == identity else { throw AudioEditError.unreadableAudio }
            return url
        }

        let known = try (0..<ready).map(measure)
        guard let start = known.firstIndex(where: { $0.frames > 0 }) else {
            throw AudioEditError.renderFailed("the chapters hold no sound") // l10n: no (debug log)
        }
        let url = try checkedURL(start, identity: known[start].identity)
        let base = try await AudioEditBase.load(url, name: chapters[start].name, readingChapters: false)
        let sources = AudioEditComposition.Sources(base: base, package: folder, scratch: folder)
        let settings = AudioRenderSettings.make(format.renderFormat, for: base)

        /// Only the two formats with tags ahead of the samples reserve
        /// space. A zero-length file in a prepared set has no title.
        func titles() -> [AudioRenderChapter] {
            let names = chapters.enumerated().lazy.compactMap { index, chapter -> AudioRenderChapter? in
                if index < known.count, known[index].frames == 0 { return nil }
                return AudioRenderChapter(start: 0, duration: 0, title: chapter.title)
            }
            return Array(names.prefix(format.mostChapters ?? chapters.count))
        }

        /// Measure and read in order. The last position is an integer count
        /// in the voice's rate, including each chapter's trailing silence.
        func feed(_ consume: (CMSampleBuffer) async throws -> Void) async throws -> [AudioRenderChapter]? {
            var available = ready
            var position: Int64 = 0
            var markers: [AudioRenderChapter] = []
            // MP3Tag needs the end of the book to extend its last listed
            // chapter. Keep just the latest marker beyond its limit.
            var lastUnlisted: AudioRenderChapter?
            // Room for a PCM header and each cue and label. Use actual
            // frames as they arrive, since a voice can be slower or use
            // a higher rate than the estimate in the dialog.
            var overhead: Int64 = 4_096
            for (index, chapter) in chapters.enumerated() {
                try Task.checkCancellation()
                if index >= available {
                    guard let count = await counts.next(), count > index else { throw CancellationError() }
                    available = count
                }
                let file = try index < known.count ? known[index] : measure(index)
                guard file.frames > 0 else {
                    if index < known.count { continue }
                    throw AudioEditError.unreadableAudio
                }
                let end = position.clampedPlus(file.frames)
                if settings.format.largestFile != nil {
                    overhead = overhead.clampedPlus(64).clampedPlus(Int64(chapter.title.utf8.count))
                    try SpeechExportSpace.checkPCM(frames: end, settings: settings, overhead: overhead, format: format)
                }
                let marker = AudioRenderChapter(
                    start: Double(position) / first.sampleRate, duration: Double(file.frames) / first.sampleRate, title: chapter.title
                )
                if markers.count < (format.mostChapters ?? chapters.count) {
                    markers.append(marker)
                } else if format == .mp3 {
                    lastUnlisted = marker
                }
                // Only the final notification follows the speaker's last
                // progress report. Never say "Encoding" over a chapter.
                let canReport = available == chapters.count
                let segment = AudioEditTimeline.Segment(source: .processed(chapter.name), sourceStart: 0, length: file.frames)
                var sound = AudioEditStretchSound(sampleRate: first.sampleRate, sources: sources)
                _ = try checkedURL(index, identity: file.identity)
                let pieces = try await sound.pieces(of: segment)
                try await AudioEditRenderer.readStretches(
                    .opened(pieces), timelineRate: first.sampleRate, settings: settings, startingAt: position,
                    progress: { part in
                        if canReport, index + 1 < chapters.count || part < 1 {
                            progress((Double(index) + part) / Double(chapters.count))
                        }
                    },
                    consume: consume
                )
                position = end
            }
            if let lastUnlisted { markers.append(lastUnlisted) }
            return markers
        }

        // Speaking the first chapter may have taken minutes. Check the
        // private scratch name again before handing it to a writer.
        try Task.checkCancellation()
        try BookExportService.requireUnusedName(at: destination)
        switch format {
        case .mp3:
            try await AudioEditRenderer.writeMP3(
                to: destination, settings: settings, metadata: metadata, chapters: titles(), feed: feed
            )
            return true
        case .flac:
            try await AudioEditRenderer.writeFLAC(
                to: destination, settings: settings, metadata: metadata, chapters: titles(), measuringChapters: true, feed: feed
            )
            return true
        case .m4a, .m4b, .appleLossless, .wav, .aiff, .caf:
            return try await AudioEditRenderer.writeGrowingAudio(
                to: destination, settings: settings, base: base.url, metadata: metadata, feed: feed
            )
        }
    }

    /// What the encoder reads of one chapter's file before joining it.
    struct ChapterAudio {
        /// The regular file whose sound and length we measured.
        let identity: FileIdentity
        /// How many frames the file holds.
        let frames: Int64
        /// Its frames a second.
        let sampleRate: Double
        /// How many channels it has.
        let channelCount: AVAudioChannelCount

        /// A voice must keep its rate and channel count across chapters.
        func checkFormat(against first: ChapterAudio) throws {
            guard sampleRate == first.sampleRate, channelCount == first.channelCount else {
                throw AudioEditError.renderFailed("the chapters' audio differs") // l10n: no (debug log)
            }
        }

        /// Reads the length and format of the file at `url` with Core Audio.
        /// A format the import converts, Ogg first, is never decoded in the
        /// app (B09, FMT09), so it is refused before Core Audio sees it.
        /// - Throws: `AudioEditError.unreadableAudio` for a file that is not
        ///   there, is not audio, or is of a format never decoded in the app.
        init(reading url: URL) throws {
            // A plain chapter name can still be a link to another file.
            guard BookExportService.ItemIdentity(ofItemAt: url.deletingLastPathComponent())?.kind == S_IFDIR,
                  let item = BookExportService.ItemIdentity(ofItemAt: url), item.kind == S_IFREG,
                  !ImportAudioConverter.isNeverDecodedInApp(url),
                  let file = try? AVAudioFile(forReading: url) else { // lint-ok: isNeverDecodedInApp refuses every format the import converts first
                throw AudioEditError.unreadableAudio
            }
            // A file's header is read as it is written, so a damaged one can
            // claim any rate, channel count, or length; one out of bounds is
            // no chapter of speech, and its frames, added to the others',
            // could overflow the timeline's count.
            let format = file.fileFormat
            guard Self.sampleRates.contains(format.sampleRate),
                  Self.channelCounts.contains(format.channelCount),
                  file.length >= 0,
                  Double(file.length) <= format.sampleRate * Self.longestSeconds else {
                throw AudioEditError.unreadableAudio
            }
            identity = item.file
            frames = file.length
            sampleRate = format.sampleRate
            channelCount = format.channelCount
        }

        /// The sample rates a chapter's file may have: any a voice speaks
        /// in, 8 kHz to 384 kHz.
        static let sampleRates: ClosedRange<Double> = 8_000...384_000

        /// The channel counts a chapter's file may have.
        static let channelCounts: ClosedRange<AVAudioChannelCount> = 1...8

        /// The longest a chapter's file may last: two days. A chapter spoken
        /// from a book lasts minutes or hours, so a file claiming more is
        /// damaged; at most 10,000 such files at 384 kHz stay far inside the
        /// frames a timeline can count.
        static let longestSeconds: Double = 48 * 60 * 60
    }
}
