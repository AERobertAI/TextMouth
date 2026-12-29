import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - Naming a Talking Book's Chapters at Import (FMT63)

/// How the naming of a talking book's chapters from its audio ended: what
/// the import says once, in the words it ends with
/// (`ImportProgressWording.chapterNaming(_:)`).
struct ChapterNamingReport: Equatable, Sendable {
    /// How many of the chapters heard were given the name heard in their
    /// audio. Zero for a naming that was stopped, which names none.
    var named: Int
    /// How many chapters had a generic name and a clip to hear, so were
    /// heard.
    var heard: Int
    /// What stopped the naming before its end, so that the book kept the
    /// names its own book gave: the reader's Cancel, or the iPhone app
    /// leaving the screen; nil when the naming ran to its end.
    var stopped: ChapterNamingStop.Reason?

    /// Whether the reader cancelled the import while the chapters were being
    /// named: the rest of the import then runs as if Cancel had not been
    /// pressed (`FileImportService.finishingImport(afterNaming:_:)`).
    var wasCancelled: Bool { stopped == .cancelled }
}

/// What stops the naming of one talking book's chapters before its end, and
/// why (FMT63): the reader's Cancel, or, on the iPhone, the app leaving the
/// screen (D4). Apple says nothing about the recognizer in an app in the
/// background (`SystemChapterNameTranscriber`), and iOS may suspend the app
/// in the middle of a chapter, so the iPhone keeps the book's own names
/// rather than name the book in part or hold its import.
///
/// A stop cancels `cancellation`, which cuts short the wait for the chapter
/// being heard (`AsyncBridge.waitForResult(timeLimit:cancelledBy:of:)`), and
/// no further chapter is heard. The first reason given is the one kept.
final class ChapterNamingStop: Sendable {
    /// Why a naming stopped.
    enum Reason: Equatable, Sendable {
        /// The reader pressed Cancel during the naming.
        case cancelled
        /// The iPhone app left the screen: the phone was locked, or another
        /// app came to the front.
        case leftTheScreen
    }

    /// Cancelled by the first stop, for the wait on the recognizer.
    let cancellation = ImportCancellation()
    /// The first reason given, or nil while the naming may go on.
    private let firstReason = OSAllocatedUnfairLock<Reason?>(initialState: nil)

    /// Why the naming stopped, or nil while it may go on.
    var reason: Reason? {
        firstReason.withLock { $0 }
    }

    /// Stops the naming for `reason`, unless it was already stopped: the
    /// chapter being heard is given up, and no further chapter is heard.
    func stop(_ reason: Reason) {
        let isFirst = firstReason.withLock { given -> Bool in
            guard given == nil else { return false }
            given = reason
            return true
        }
        // Outside the lock: the cancellation runs its handlers in turn.
        if isFirst { cancellation.cancel() }
    }

    // MARK: The Reader's Cancel and the Screen

    /// Whether the app is off the screen, and the namings under way, by a
    /// key of their own, so that the app's leaving stops each of them.
    private struct Screen: Sendable {
        var isAway = false
        var namings: [UUID: ChapterNamingStop] = [:]
    }

    /// The process's one screen: the iPhone's life cycle tells it of each
    /// move (`PhoneChapterNamingLifeCycle`, in the phone's own folder, which
    /// this shared file never reaches), and the Mac never does, since a Mac
    /// app goes on working behind other windows.
    private static let screen = OSAllocatedUnfairLock(initialState: Screen())

    /// Runs `body`, a naming, with this stop told of the reader's Cancel,
    /// read from `importCancellation` (the import's own, when there is one),
    /// and of the app leaving the screen. A naming begun while the app is
    /// off the screen is stopped before it hears anything.
    func watching<Value>(_ importCancellation: ImportCancellation?, _ body: () throws -> Value) rethrows -> Value {
        let key = UUID()
        let isAway = Self.screen.withLock { screen -> Bool in
            screen.namings[key] = self
            return screen.isAway
        }
        defer { _ = Self.screen.withLock { $0.namings.removeValue(forKey: key) } }
        if isAway { stop(.leftTheScreen) }
        guard let importCancellation else { return try body() }
        return try importCancellation.whileRunning({ [self] in self.stop(.cancelled) }, then: body)
    }

    /// The app left the screen: every naming under way stops, and so does
    /// each one begun before it comes back.
    static func appLeftTheScreen() {
        let namings = screen.withLock { screen -> [ChapterNamingStop] in
            screen.isAway = true
            return Array(screen.namings.values)
        }
        for naming in namings { naming.stop(.leftTheScreen) }
    }

    /// The app came back to the screen: a naming begun from now on runs.
    static func appCameBackToTheScreen() {
        screen.withLock { $0.isAway = false }
    }
}

/// Names the chapters of a talking book from their audio while the book is
/// imported (FMT63, D2, and D4 on the iPhone): each section whose name is
/// generic (`ChapterNameRules`) and has a clip speaking its name is heard for
/// the first seconds of that clip, and takes the words heard for its name,
/// while the book's own name is kept beside it in `AudioSegment.bookTitle`.
///
/// It names only when the Mac or the iPhone already holds the speech model
/// for the book's language: an import downloads nothing. Nothing is played
/// aloud, and no microphone is opened: the recognizer is handed the stretch
/// decoded in memory (`ChapterNameTranscriber`).
enum ChapterNaming {

    /// Names the generic sections of `manifest` from the audio `transcriber`
    /// hears in `audioDirectory`, where the sections' files lie.
    ///
    /// The naming is all or nothing: if `stop` is stopped before every
    /// chapter is heard, the manifest is left as the book gave it and the
    /// report says why. A chapter that cannot be heard, or whose audio says
    /// no more than its number, keeps the book's name.
    /// - Parameters:
    ///   - manifest: the talking book's manifest, whose sections are renamed.
    ///   - language: the book's `dc:language`.
    ///   - stop: read before each chapter, and cutting short the wait for the
    ///     chapter being heard.
    ///   - fromSectionStarts: hears a section without a name clip at its
    ///     own start, as a book imported before name clips were kept needs.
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
        stoppedBy stop: ChapterNamingStop,
        fromSectionStarts: Bool = false,
        progress: (_ done: Int, _ total: Int) throws -> Void
    ) throws -> ChapterNamingReport? {
        guard var segments = manifest.segments else { return nil }
        let candidates = candidates(in: segments, language: language, audioDirectory: audioDirectory, fromSectionStarts: fromSectionStarts)
        guard !candidates.isEmpty else { return nil }
        guard let locale = installedLocale(forLanguage: language, by: transcriber) else { return nil }

        var heardNames: [Int: String] = [:]
        hearing: for (done, index) in candidates.enumerated() {
            try progress(done, candidates.count)
            if let reason = stop.reason { return stopped(reason, heard: candidates.count) }
            guard let clip = heardClip(of: segments[index], fromSectionStarts: fromSectionStarts) else { continue }
            let window = ChapterNameRules.window(for: clip)
            let sentences: [TranscriptSentence]
            do {
                sentences = try AsyncBridge.waitForResult(timeLimit: transcriber.timeLimit, cancelledBy: stop.cancellation) {
                    try await transcriber.sentences(
                        inFileAt: audioDirectory.appendingPathComponent(clip.file),
                        from: window.start,
                        lasting: window.duration,
                        locale: locale
                    )
                }
            } catch is CancellationError {
                // A recognizer that follows its task's cancellation ends so
                // when the naming is stopped; one that ends so by itself is
                // taken as a Cancel, as before the iPhone named (D2).
                return stopped(stop.reason ?? .cancelled, heard: candidates.count)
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
        // A stop that came during the last chapter, or while it was
        // reported, still stops the naming before any name is kept.
        if let reason = stop.reason { return stopped(reason, heard: candidates.count) }

        for (index, name) in heardNames {
            segments[index].bookTitle = segments[index].title
            segments[index].title = name
            segments[index].heardTitle = name
        }
        manifest.segments = segments
        return ChapterNamingReport(named: heardNames.count, heard: candidates.count, stopped: nil)
    }

    /// The sections to hear, by their places in `segments`: a generic name,
    /// judged among the book's names, that no naming has replaced, and a
    /// clip that speaks it, in a file the app may decode. The import converts
    /// the others (MP2, Ogg, AC-3) before it names, so only a file the
    /// conversion left out stays unheard: asking the recognizer to hear one
    /// would set it up only to fail.
    static func candidates(
        in segments: [AudioSegment], language: String, audioDirectory: URL, fromSectionStarts: Bool
    ) -> [Int] {
        let generic = ChapterNameRules.genericNames(in: segments.map(\.title), language: language)
        return segments.indices.filter { index in
            guard generic[index], segments[index].bookTitle == nil,
                  let clip = heardClip(of: segments[index], fromSectionStarts: fromSectionStarts) else { return false }
            return !ImportAudioConverter.isNeverDecodedInApp(audioDirectory.appendingPathComponent(clip.file))
        }
    }

    /// The clip heard for `segment`'s name: the one that speaks it, or, with
    /// `fromSectionStarts`, else the section's own first, whose start the
    /// narrator reads the heading at.
    private static func heardClip(of segment: AudioSegment, fromSectionStarts: Bool) -> AudioClip? {
        let clip = segment.nameClip ?? (fromSectionStarts ? segment.clips.first : nil)
        // Once a name has been cut, the following words belong to the text.
        return clip?.empty == true ? nil : clip
    }

    /// The report of a naming stopped for `reason`: the book keeps its names.
    private static func stopped(_ reason: ChapterNamingStop.Reason, heard total: Int) -> ChapterNamingReport {
        ChapterNamingReport(named: 0, heard: total, stopped: reason)
    }

    /// The locale `transcriber` hears the book's `language` in, or nil, with
    /// the reason logged, when the book gives no language, or the device
    /// holds no speech model for it.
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
