import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// What Book Settings does for the chapter names of a talking book that is in
/// the library (FMT63, D3): names its placeholder chapters from the speech,
/// with Cancel, or puts the book's own names back (`ChapterRenaming`).
///
/// Nothing is downloaded: without the speech model of the book's language
/// the naming says how to get it. The progress and the ending are said in the
/// words an import uses.
@MainActor
final class ChapterNamesModel: ObservableObject {
    /// What can be done; nil for a book that offers neither, and until the
    /// book has been looked at.
    @Published private(set) var offer: ChapterRenaming.Offer?
    /// Whether the chapters are being named now, so Cancel is offered.
    @Published private(set) var isNaming = false
    /// Whether a command runs, which keeps the sheet open.
    @Published private(set) var isWorking = false
    /// The line shown while the naming runs.
    @Published private(set) var progress: String?
    /// What the last command came to, or why it did nothing; nil before one.
    @Published private(set) var message: String?

    /// The book, as the sheet opened with it.
    private let book: Book
    private let library: LibraryViewModel
    /// The languages a book without one is heard in, the first whose model is
    /// installed, as Transcribe Audio takes them.
    private let languagesToTry: @MainActor () -> [String]
    private let sessions: BookManifestEditSessions
    private let announce: @MainActor (String) -> Void
    /// Stops the naming under way.
    private var stop: ChapterNamingStop?
    private var quarters = QuarterTracker()

    init(
        book: Book, library: LibraryViewModel, sessions: BookManifestEditSessions = .shared,
        languagesToTry: @escaping @MainActor () -> [String] = {
            TranscriptionLanguage.languagesToTry(in: TextMouthRuntime.current.preferences)
        },
        announce: @escaping @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    ) {
        self.book = book
        self.library = library
        self.sessions = sessions
        self.languagesToTry = languagesToTry
        self.announce = announce
    }

    /// Looks at the book's manifest, off the main actor, for what can be done.
    func load() async {
        let found = await looked()?.offer
        // Rows once shown stay, so VoiceOver keeps the button it pressed.
        offer = found ?? offer.map { _ in ChapterRenaming.Offer(canName: false, canRestore: false) }
    }

    /// The manifest and what it allows, as it is now.
    private func looked() async -> (read: ChapterRenaming.Read, offer: ChapterRenaming.Offer)? {
        let current = library.bookByID(book.id) ?? book
        let preferred = languagesToTry().first ?? TranscriptionLanguage.defaultIdentifier
        return await OffMainWork.run {
            guard let read = ChapterRenaming.read(current),
                  let offer = ChapterRenaming.offer(for: read, language: read.language ?? preferred) else { return nil }
            return (read, offer)
        }
    }

    /// Names the placeholder chapters from the speech, and saves the names.
    func name() async {
        guard !isWorking else { return }
        // Busy from the press, so a second one does not start another naming
        // and Cancel is there at once.
        let stop = ChapterNamingStop()
        self.stop = stop
        isWorking = true
        isNaming = true
        message = nil
        // The iPhone's lock would stop the naming.
        let endHold = library.beginHold("Naming chapters") // l10n: no (a background task's name, in the system's diagnostics only)
        defer {
            endHold()
            self.stop = nil
            progress = nil
            isNaming = false
            isWorking = false
        }
        guard let looked = await looked(), looked.offer.canName else { return }
        let read = looked.read
        let transcriber = library.chapterNames
        guard let language = await heardLanguage(of: read, by: transcriber) else { return }

        quarters = QuarterTracker()
        let title = book.title
        let startedAt = Date()
        let report: (@Sendable (Int, Int) -> Void) = { [weak self] done, total in
            Task { @MainActor in self?.reached(done, total, title: title, since: startedAt) }
        }
        let outcome: Result<(ChapterNamingReport?, [AudioSegment]), Error> = await OffMainWork.run {
            Result {
                var manifest = AudioManifest(segments: read.sections)
                let naming = try stop.watching(nil) {
                    try ChapterNaming.name(
                        &manifest, language: language, audioDirectory: read.audioDirectory, by: transcriber,
                        stoppedBy: stop, fromSectionStarts: true, progress: report
                    )
                }
                return (naming, manifest.segments ?? read.sections)
            }
        }
        var ending: String?
        if case let .success((naming?, sections)) = outcome {
            if naming.stopped == nil, naming.named > 0 {
                ending = await save(sections, over: read, naming: naming)
            } else {
                ending = ImportProgressWording.chapterNaming(naming)
            }
        }
        await load()
        if let ending { say(ending) }
    }

    /// Stops the naming under way: the book keeps its names.
    func cancel() {
        stop?.stop(.cancelled)
    }

    /// Puts the book's own names back.
    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        guard let looked = await looked(), looked.offer.canRestore else { return }
        let restored = ChapterRenaming.restoringBookNames(looked.read.sections)
        let failure = await save(restored, over: looked.read)
        await load()
        say(failure ?? BookSettingsWording.namesRestored)
    }

    /// The language the book's chapters are heard in, once its model is found
    /// on this device; nil, having said what to do, when none is.
    private func heardLanguage(of read: ChapterRenaming.Read, by transcriber: any ChapterNameTranscriber) async -> String? {
        let languages = read.language.map { [$0] } ?? languagesToTry()
        for language in languages {
            guard let locale = ChapterNameRules.locale(forLanguage: language) else { continue }
            if await transcriber.installedLocale(forLanguage: locale) != nil { return language }
        }
        let wanted = languages.first ?? TranscriptionLanguage.defaultIdentifier
        say(BookSettingsWording.noSpeechModel(languageName: TranscriptionWording.modelLanguageName(
            of: ChapterNameRules.locale(forLanguage: wanted)?.identifier(.bcp47) ?? wanted
        )))
        return nil
    }

    /// Writes `sections` into the manifest and shows the new names in the
    /// library and its open readers. Returns the naming report or the
    /// reason a save failed, and nil for a complete restoration.
    private func save(
        _ sections: [AudioSegment], over read: ChapterRenaming.Read, naming: ChapterNamingReport? = nil
    ) async -> String? {
        let current = library.bookByID(book.id) ?? book
        let sessions = sessions
        let result = await OffMainWork.run(on: sessions.queue) {
            Result { try ChapterRenaming.write(sections, over: read, of: current, sessions: sessions) }
        }
        switch result {
        case .success(let saved):
            if let saved {
                library.publishConvertedTracks(saved.edit)
                library.workKept(book.id)
            }
            // A newer name wins. Count only the names actually written,
            // and say the original names are back only if all were restored.
            if var naming {
                naming.named = saved?.count ?? 0
                return ImportProgressWording.chapterNaming(naming)
            }
            let requested = zip(read.sections, sections).count { $0.title != $1.title }
            guard saved?.count == requested else { return AudioExportWording.changed(current.title) }
            return nil
        case .failure(let error):
            DiagnosticLog.event(.storage, "CHAPTER_NAMING: not saved: \(error.localizedDescription)") // l10n: no (debug log)
            return BookSettingsWording.namesNotSaved(SentenceWording.endingSentence(error.localizedDescription))
        }
    }

    /// Takes the naming's progress: `done` of `total` chapters heard. A naming
    /// that runs long is announced at each quarter, and on the iPhone never over
    /// a book that is playing, as an import is.
    private func reached(_ done: Int, _ total: Int, title: String, since startedAt: Date) {
        guard isWorking, total > 0 else { return }
        let line = ImportProgressWording.book(title, step: .namingChapters(done: done, of: total))
        progress = line
        guard quarters.reach(done, of: total) != nil, Date().timeIntervalSince(startedAt) >= ImportProgress.announcedAfter
        else { return }
        #if os(iOS)
        guard !library.importProgress.isBookPlaying() else { return }
        #endif
        VoiceOverAnnouncer.announceProgress(line)
    }

    /// Shows `words` in the sheet and says them.
    private func say(_ words: String) {
        message = words
        announce(words)
    }
}
