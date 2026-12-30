import Foundation
import TextMouthExport

/// What the Kept Copies lists of both apps show and do (B126, FU104). Each app draws the list in its own way, and says
/// the outcome and shows the failure as its screens do.
@MainActor
final class KeptCopiesModel: ObservableObject {
    typealias Words = KeptCopyWording
    typealias Copy = PhoneKeptCopy

    /// What the listener is asked before a copy goes, or takes the place of the book's text or of a track's edits. It owns the
    /// exact snapshot chosen, even across a refresh.
    struct Question {
        let copy: Copy
        let isDeleting: Bool
        /// Whether a deletion reaches the listener's other devices too.
        var isSynced = false
        /// The question, which names the copy.
        var title: String { isDeleting ? Words.deleteQuestion(copy) : copy.label }
        /// What follows from the answer.
        var message: String {
            if isDeleting { return Words.deletion(copy, isSynced: isSynced) }
            return copy.audio == nil ? Words.replace : Words.putEditsBack
        }
        /// The button that does it.
        var answer: String { isDeleting ? CommonWording.delete : Words.putBack }
    }

    /// The book whose copies these are.
    let book: Book
    /// The library that holds it.
    let library: LibraryViewModel
    /// The copies, the newest first, as the last look found them.
    @Published private(set) var copies: [Copy] = []
    /// Whether a copy is being deleted, put back or handed out. The list takes no other command meanwhile.
    @Published private(set) var isWorking = false
    /// The question on show, if any. A copy that plays stops for it.
    @Published var question: Question? { didSet { if question != nil { stop() } } }
    /// Why the last command did nothing; nil once another begins.
    @Published var problem: String?
    /// Whether the book has text of its own or a transcript's, and whether the editor can take it.
    private var hasTranscript = false, hasCache = false
    /// Whether another device's version of a book is still to come in (`SyncCenter.awaitsVersion(of:)`); a test's answer.
    var awaitsVersion: @MainActor (UUID) async -> Bool = { await SyncCenter.shared.awaitsVersion(of: $0) }

    /// The copy that is heard now, or is being made ready for it, by its row; nil for none.
    @Published private(set) var playing: URL?
    /// Whether it is still being made ready.
    @Published private(set) var isLoading = false
    /// Makes what a copy is heard through. A test's makes no sound.
    var makePlayer: @MainActor () -> any AudioEditorPlayback = { KeptCopiesModel.appPlayer() }
    /// Knows and pauses the books that play.
    var readers = NowPlayingService.shared
    /// What `playing` is heard by.
    private var hearing: Hearing?
    /// An action can still be queued when its sheet disappears.
    private var pendingPlay: Task<Void, Never>?
    /// The model a copy is heard from now, in whichever list, for the iPhone's two-finger double tap.
    private static weak var heard: KeptCopiesModel?

    init(book: Book, library: LibraryViewModel) {
        self.book = book
        self.library = library
    }

    /// How many copies `book` has and their size, for the row that opens the list; nil for none.
    static func summary(of book: Book) async -> String? {
        await Words.summary(Copy.list(of: book))
    }

    /// Lists the copies afresh.
    func reload() async {
        let found = await Copy.list(of: book, isAwaitingVersion: awaitsVersion(book.id)), package = book.tmbDirectory
        let hasTranscript = await BookTextEditSessions.hasText(book)
        let hasCache = await OffMainWork.run { Copy.hasEditableCache(in: package) }
        guard !Task.isCancelled else { return }
        if let playing, !found.contains(where: { $0.id == playing }) { stop() }
        self.hasTranscript = hasTranscript
        self.hasCache = hasCache
        copies = found
    }

    /// Where VoiceOver goes once the copies, which were `before`, have changed: to the row of the copy `id`, or the one that
    /// takes its place (`PhoneKeptCopy.returnRow`); nil if none is left.
    func returnRow(for id: URL, before: [Copy]) -> URL? {
        Copy.returnRow(for: id, before: before, after: copies)
    }

    /// Consult the in-memory library after a wait or on a playback
    /// tick. A replacement can keep the book's ID.
    private func stillHere(_ opened: Book) -> Bool {
        guard let now = library.bookByID(opened.id) else { return false }
        return now.folderPath == opened.folderPath && now.tmbDirectoryName == opened.tmbDirectoryName
            && now.filePath == opened.filePath && now.format == opened.format && now.md5Hash == opened.md5Hash
    }

    /// Whether `copy` can be the book's text again, or the edits of its track.
    func canPutBack(_ copy: Copy) -> Bool {
        copy.audio.map { book.format.isAudio && $0.edits != nil && $0.canBeHeard }
            ?? (hasCache && copy.canPutBack(in: book, hasTranscript: hasTranscript))
    }

    /// Asks before `copy` is deleted, or put back.
    func ask(about copy: Copy, isDeleting: Bool) {
        let isSynced = isDeleting && copy.travels && SyncCenter.shared.maySendRemovals(from: library)
        question = Question(copy: copy, isDeleting: isDeleting, isSynced: isSynced)
    }

    /// Does what the listener has answered `request` with, and lists the copies afresh.
    /// - Returns: What to say; nil where nothing was done, for the reason in `problem`, or where nothing is to be said.
    func carryOut(_ request: Question) async -> String? {
        stop()
        // The book and its writers are looked at now, not as the question was asked.
        guard !isWorking, let current = library.bookByID(book.id), !library.keptCopyBusy(book) else {
            problem = Words.unavailable
            return nil
        }
        // In use, the book is left alone by the sync until the change of its audio edits is whole.
        let lease = request.copy.audio.map { _ in library.audioEditActivity.lease(book.id) }
        defer { lease?.end() }
        return await working {
            let copy = request.copy
            let isAwaitingVersion = copy.audio == nil ? false : await awaitsVersion(book.id)
            // While waiting, the row can have moved, the book can have
            // changed, or sync can have begun sending deletions.
            guard stillHere(current) else { throw CocoaError(.fileNoSuchFile) }
            var said: String?
            if request.isDeleting {
                if copy.audio != nil, !request.isSynced, copy.travels, SyncCenter.shared.maySendRemovals(from: library) {
                    throw Refusal(message: Words.unavailable)
                }
                try await OffMainWork.runThrowing {
                    try StorageBoundary.shared.perform(copy.audio == nil ? .contentAnalysis : .audioEditing) { _ in
                        try copy.delete(in: current.tmbDirectory, preserving: current.bookFileURL, isAwaitingVersion: isAwaitingVersion, lease: lease)
                    }
                }
                said = LibraryViewsSettingsWording.deleted(name: copy.label)
            } else if let audio = copy.audio {
                guard canPutBack(copy), let edits = audio.edits else { throw Refusal(message: Words.editsDoNotFit) }
                guard !isAwaitingVersion else { throw Refusal(message: Words.unavailable) }
                said = try await Words.putBack(AudioEditSession.putBack(
                    edits, in: current, makeProcessor: library.audioEditProcessorFactory(),
                    requiring: {
                        try lease?.requireOnlyUse()
                        try copy.check(in: current.tmbDirectory)
                        if AudioEditSetAside.isArriving(current.tmbDirectory) { throw CocoaError(.fileReadUnknown) }
                    }
                ))
            } else {
                // The Mac's Edit Text can have the text open in another app. What was saved there is taken first, and
                // that app's next save is an edit of the text put back.
                let editor = BookTextEditor.shared, wasEditing = await editor.pauseEditing(of: current)
                let outcome = await PhoneBookTextEditing.shared.putBack(copy, for: current, in: library)
                if wasEditing { await editor.resumeEditing(of: library.bookByID(book.id) ?? current) }
                switch outcome {
                case .saved(let announcement, _): said = announcement
                case .refused(let refusal): throw Refusal(message: refusal)
                }
            }
            await reload()
            return said
        }
    }

    // MARK: Hearing What Was Set Aside

    /// A copy that is heard, or is being made ready for it.
    private struct Hearing {
        /// Keeps the book in use, so that no file goes that it is heard from.
        let lease: AudioEditActivity.Lease
        let player: any AudioEditorPlayback
        /// Only this preview can write or remove these files.
        let scratch: URL
        /// Reads the files, and computes the filters of edits, which can take a while for a long book.
        let loading: Task<Void, any Error>
    }

    /// The app's player. The iPhone's asks first whether its audio may start, as the audio editor's does.
    private static func appPlayer() -> any AudioEditorPlayback {
        #if os(iOS)
        PhoneAudioEditorPlayer(wrapping: AVAudioEditorPlayer()) { PhoneAudioSession.shared.audioMayStart() }
        #else
        AVAudioEditorPlayer()
        #endif
    }

    /// Register the command synchronously so closing the sheet or an
    /// interruption can cancel it before its first turn on the main actor.
    @discardableResult
    func requestPlayOrStop(_ copy: Copy) -> Task<Void, Never> {
        pendingPlay?.cancel()
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.pendingPlay = nil
            await self.playOrStop(copy)
        }
        pendingPlay = task
        return task
    }

    /// Plays `copy` from its start: a sound by itself, or edits over the book's audio as it is now. If it plays already, it
    /// stops. Returns once it plays, or can't, for the reason in `problem`.
    ///
    /// As in the iPhone's audio editor, a book that plays is paused, and stays so. One that begins to play stops the copy.
    func playOrStop(_ copy: Copy) async {
        let plays = playing == copy.id
        stop()
        guard !plays else { return }
        Self.heard?.stop()
        guard !isWorking, let audio = copy.audio, let current = library.bookByID(book.id), !library.keptCopyBusy(book) else {
            return problem = Words.unavailable
        }
        guard audio.canBeHeard else { return problem = Words.editsDoNotFit }
        problem = nil
        let player = makePlayer(), makeProcessor = library.audioEditProcessorFactory()
        let scratch = AudioEditCaches.newClipFolder(home: current.home)
        let reader = readers.playingOwnerID, lease = library.audioEditActivity.lease(book.id)
        let loading = Task {
            try await OffMainWork.runThrowing { try copy.check(in: current.tmbDirectory) }
            let preview: AudioEditComposition
            if let edits = audio.edits {
                preview = try await AudioEditSession.preview(ofSetAside: edits, in: current, scratch: scratch, makeProcessor: makeProcessor)
            } else {
                preview = try await AudioEditSession.preview(
                    of: AudioEditList(audioFile: copy.path), in: current, scratch: scratch, makeProcessor: makeProcessor
                )
            }
            try await OffMainWork.runThrowing { try copy.check(in: current.tmbDirectory) }
            try Task.checkCancellation()
            try lease.requireOnlyUse()
            player.load(preview, at: 0)
        }
        hearing = Hearing(lease: lease, player: player, scratch: scratch, loading: loading)
        playing = copy.id
        isLoading = true
        Self.heard = self
        let outcome = await loading.result
        // Stopped meanwhile, and another copy may be heard by now.
        guard hearing?.player === player else {
            // Stopped while still computing. Only now has the last
            // writer let go of this preview's temporary files.
            AudioEditCaches.endClipFolder(scratch)
            return
        }
        isLoading = false
        if case .failure(let error) = outcome {
            stop()
            return problem = Self.reason(for: error)
        }
        guard stillHere(current) else { return stop() }
        // A reader started during a long preview is the newer request.
        if let now = readers.playingOwnerID, now != reader { return stop() }
        readers.pauseEveryPlayingReader()
        player.onStop = { [weak self, weak player] in
            if let player, self?.hearing?.player === player { self?.stop() }
        }
        player.onTime = { [weak self, weak player] _ in
            guard let self, let player, self.hearing?.player === player else { return }
            if self.readers.playingOwnerID != nil || !self.stillHere(current) { self.stop() }
        }
        player.play(from: 0, until: nil)
        // During a call the phone's player starts nothing, and has said so.
        if !player.isPlaying { stop() }
    }

    /// Stops the copy that is heard, if one is, and lets go of its files and of the phone's audio.
    func stop() {
        pendingPlay?.cancel()
        pendingPlay = nil
        guard let hearing else { return }
        self.hearing = nil
        if Self.heard === self { Self.heard = nil }
        playing = nil
        let wasLoading = isLoading
        isLoading = false
        hearing.loading.cancel()
        hearing.player.close()
        hearing.lease.end()
        if !wasLoading { AudioEditCaches.endClipFolder(hearing.scratch) }
        #if os(iOS)
        PhoneAudioSession.shared.deactivateIfIdle()
        #endif
    }

    /// Stops the copy that is heard from any list, for the iPhone's two-finger double tap, which stops what plays.
    /// - Returns: Whether one was heard.
    static func stopWhatIsHeard() -> Bool {
        guard let heard, heard.playing != nil else { return false }
        heard.stop()
        return true
    }

    // MARK: Handing Out

    /// Makes files of `copy` for the system's share sheet, in a folder of their own; nil where that failed.
    func share(_ copy: Copy) async -> [URL]? {
        stop()
        let package = book.tmbDirectory, name = name(of: copy)
        return await working { try await OffMainWork.runThrowing { try copy.share(in: package, named: name) } }
    }

    /// Copies the files of `copy` into `folder`, which the listener chose, and gives what to say; nil where any failed.
    func export(_ copy: Copy, to folder: URL) async -> String? {
        guard !BookExportModel.isInsideDataDirectory(folder) else {
            problem = BookExportWording.destinationInLibrary
            return nil
        }
        let package = book.tmbDirectory, name = name(of: copy)
        return await working {
            let outcome = await OffMainWork.run { copy.export(to: folder, from: package, named: name) }
            let said = BookExportWording.finished(outcome, folderName: BookExportWording.folderName(of: folder))
            if !outcome.failures.isEmpty { throw Refusal(message: said) }
            return said
        }
    }

    /// What a file handed out is called where its old name isn't known.
    private func name(of copy: Copy) -> String { copy.audio == nil ? copy.label + " - " + book.title : copy.label }

    /// Why a command wasn't done, where more is known than that the copy is unavailable.
    private struct Refusal: Error { let message: String }

    /// What the listener is told of `error`. An audio edit's own sentence can name a file inside the package, so for those
    /// there are others.
    private static func reason(for error: any Error) -> String {
        switch error {
        case let refusal as Refusal: refusal.message
        case let hold as AudioEditSetAside.Hold: Words.reason(hold)
        case AudioEditError.editDoesNotFit, AudioEditError.invalidEdit: Words.editsDoNotFit
        case AudioEditError.missingAudio: Words.soundIsMissing
        case let error as AudioEditError: error.localizedDescription
        default: Words.unavailable
        }
    }

    /// Runs `command` unless another still runs, and notes why it failed.
    private func working<Outcome>(_ command: () async throws -> Outcome?) async -> Outcome? {
        guard !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do { return try await command() } catch {
            problem = Self.reason(for: error)
            return nil
        }
    }
}
