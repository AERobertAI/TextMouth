import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Naming a Talking Book's Chapters at Import (FMT63)

/// How the naming of a talking book's chapters from its audio ended: what
/// the import says once, in the words it ends with (`ChapterNamingWording`).
struct ChapterNamingReport: Equatable, Sendable {
    /// How many of the chapters heard were given the name heard in their
    /// audio. Zero for a naming that was cancelled, which names none.
    var named: Int
    /// How many chapters had a generic name and a clip to hear, so were
    /// heard.
    var heard: Int
    /// Whether the reader cancelled the import while the chapters were being
    /// named, so that the book kept the names its own book gave.
    var wasCancelled: Bool
}

/// Names the chapters of a talking book from their audio while the book is
/// imported (FMT63, D2): each section whose name is generic (`ChapterNameRules`)
/// and has a clip speaking its name is heard for the first seconds of that
/// clip, and takes the words heard for its name, while the book's own name is
/// kept beside it in `AudioSegment.bookTitle`.
///
/// It names only when this Mac already holds the speech model for the book's
/// language: an import downloads nothing. Nothing is played aloud, and no
/// microphone is opened: the recognizer is handed the stretch decoded in
/// memory (`ChapterNameTranscriber`).
enum ChapterNaming {

    /// Names the generic sections of `manifest` from the audio `transcriber`
    /// hears in `audioDirectory`, where the sections' files lie.
    ///
    /// The naming is all or nothing: if `isCancelled` says to stop before
    /// every chapter is heard, the manifest is left as the book gave it and
    /// the report says so. A chapter that cannot be heard, or whose audio
    /// says no more than its number, keeps the book's name.
    /// - Parameters:
    ///   - manifest: the talking book's manifest, whose sections are renamed.
    ///   - language: the book's `dc:language`.
    ///   - isCancelled: asked before each chapter.
    ///   - progress: told before each chapter is heard how many have been
    ///     heard, and of how many, and once more when all are: it begins the
    ///     import's step for them, and may throw, which stops the naming.
    /// - Returns: how the naming ended, or nil when there was nothing to do:
    ///   no generic name that a clip speaks in audio the app decodes, no
    ///   language, or no installed model for it.
    static func name(
        _ manifest: inout AudioManifest,
        language: String,
        audioDirectory: URL,
        by transcriber: any ChapterNameTranscriber,
        isCancelled: () -> Bool,
        progress: (_ done: Int, _ total: Int) throws -> Void
    ) throws -> ChapterNamingReport? {
        guard var segments = manifest.segments else { return nil }
        // The sections to hear: a generic name, judged among the book's
        // names, and a clip that speaks it, in a file the app may decode.
        // The import converts the others (MP2, Ogg, AC-3) only after the
        // naming, and asking the recognizer to hear one would set it up
        // only to fail.
        let generic = ChapterNameRules.genericNames(in: segments.map(\.title), language: language)
        let candidates = segments.indices.filter { index in
            guard generic[index], let clip = segments[index].nameClip else { return false }
            return !ImportAudioConverter.isNeverDecodedInApp(audioDirectory.appendingPathComponent(clip.file))
        }
        guard !candidates.isEmpty else { return nil }
        guard let locale = installedLocale(forLanguage: language, by: transcriber) else { return nil }

        var heardNames: [Int: String] = [:]
        hearing: for (done, index) in candidates.enumerated() {
            try progress(done, candidates.count)
            if isCancelled() { return cancelled(heard: candidates.count) }
            guard let clip = segments[index].nameClip else { continue }
            let window = ChapterNameRules.window(for: clip)
            let sentences: [TranscriptSentence]
            do {
                sentences = try AsyncBridge.waitForResult(timeLimit: transcriber.timeLimit, cancelledBy: ImportCancellation.current) {
                    try await transcriber.sentences(
                        inFileAt: audioDirectory.appendingPathComponent(clip.file),
                        from: window.start,
                        lasting: window.duration,
                        locale: locale
                    )
                }
            } catch is CancellationError {
                return cancelled(heard: candidates.count)
            } catch is AsyncBridge.TimeLimitExceeded {
                // The recognizer is stuck, and each chapter left would wait
                // as long: none is heard, and the names heard are kept.
                break hearing
            } catch {
                // This chapter cannot be heard: it keeps the book's name.
                continue
            }
            if let name = ChapterNameRules.heardName(from: sentences, language: language) {
                heardNames[index] = name
            }
        }
        try progress(candidates.count, candidates.count)
        // A cancel that came during the last chapter, or while it was
        // reported, still stops the naming before any name is kept.
        if isCancelled() { return cancelled(heard: candidates.count) }

        for (index, name) in heardNames {
            segments[index].bookTitle = segments[index].title
            segments[index].title = name
        }
        manifest.segments = segments
        return ChapterNamingReport(named: heardNames.count, heard: candidates.count, wasCancelled: false)
    }

    /// The report of a naming the reader cancelled: the book keeps its names.
    private static func cancelled(heard total: Int) -> ChapterNamingReport {
        ChapterNamingReport(named: 0, heard: total, wasCancelled: true)
    }

    /// The locale `transcriber` hears the book's `language` in, or nil, with
    /// the reason logged, when the book gives no language, or this Mac holds
    /// no speech model for it.
    private static func installedLocale(forLanguage language: String, by transcriber: any ChapterNameTranscriber) -> Locale? {
        guard let wanted = ChapterNameRules.locale(forLanguage: language) else {
            DiagnosticLog.event(.import, "CHAPTER_NAMING: skipped, the book gives no language") // l10n: no (debug log)
            return nil
        }
        guard let locale = try? AsyncBridge.waitForResult(timeLimit: transcriber.timeLimit, of: {
            await transcriber.installedLocale(forLanguage: wanted)
        }) else {
            DiagnosticLog.event(.import, "CHAPTER_NAMING: skipped, no speech model is installed for \(wanted.identifier)") // l10n: no (debug log)
            return nil
        }
        return locale
    }
}
