import AVFoundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// One audio file of a book open for editing (FR04): the model the editor
/// window works through, and everything here works without it.
///
/// A session holds the file's edit list as edits.json keeps it and the
/// edited audio as the applied edits leave it (`timeline`: its length and
/// chapter markers), and changes both only through the history store, off
/// the main thread, so what it shows is always what the package records.
/// Every change is validated against the audio first: an edit that doesn't
/// fit throws an error (`AudioEditTimeline.apply(_:processor:)`) and
/// changes nothing. A preview is a composition of the timeline for an
/// `AVPlayer`, sample-exact; saving renders the edits into the book's file
/// through the library (`LibraryViewModel.saveAudioEdits`).
///
/// While a session is open it holds a use of the book, so the original
/// policy never deletes the original it previews from; the use ends with
/// `close()`, or when the session is released.
@MainActor
final class AudioEditSession: ObservableObject {
    /// The book.
    let bookID: UUID
    /// The file edited, by its path inside the package: another name once a
    /// save writes it in a format of another extension.
    @Published private(set) var audioFile: String
    /// The file's edit list, as edits.json holds it.
    @Published private(set) var list: AudioEditList
    /// The edited audio as the applied edits leave it.
    @Published private(set) var timeline: AudioEditTimeline {
        didSet { refreshSectionMarks() }
    }
    /// Recompute at an edit or undo, never on every player update.
    private(set) var sectionMarks: [AudioEditMarker] = []
    /// The book's own original policy; nil follows the global setting.
    @Published private(set) var policyOverride: AudioOriginalPolicy?
    /// The setting the book's audio was last edited under, which the book
    /// follows on every device while it has no policy of its own (FU29,
    /// `AudioEditHistory.policyAtLastEdit`); nil follows this device's setting.
    @Published private(set) var policyAtLastEdit: AudioOriginalPolicy?

    /// The library the book is in.
    private weak var library: LibraryViewModel?
    /// Where the book's package is.
    private let place: AudioBookPlace
    /// Scratch clips belong beside this session's book even after the reader closes.
    var home: LibraryHome { place.location.home }
    /// The audio the edits start from.
    private var base: AudioEditBase
    /// The checksum of the book's file when the edits start from it, no
    /// original being kept; the first edit notes it in the list, so that a
    /// save, here or on another device, makes the edits in this file and no
    /// other (B260).
    private var baseChecksum: String?
    /// This Mac's scratch folder for the book.
    private let scratch: URL
    /// Makes what renders filters and gain changes.
    private let makeProcessor: AudioEditProcessorFactory
    /// What renders filters and gain changes for edits over `base`; nil
    /// refuses them.
    private var processor: (any AudioEditProcessing)?
    /// The session's use of the book.
    private let lease: AudioEditActivity.Lease
    /// A bounded set of starting points for Undo and Redo (FU163).
    private var timelines = Checkpoints()
    /// The way from the book's file, as last saved, to the edited audio as
    /// it is now: what a save moves the book's bookmarks and its saved
    /// reading position along (`LibraryViewModel.saveAudioEdits`). Every
    /// edit, undo, and redo extends it, and a save starts it afresh. Nil
    /// when it isn't known, as when the file holds edits the history no
    /// longer has (`AudioEditList.renderedCursor`): a save then leaves the
    /// bookmarks and the position where they are.
    private(set) var savedFileRoute: AudioEditorTimeMap.Route?
    /// One duration per applied edit. A complete revert can unwind the
    /// bookmark route without rendering every intermediate filter again.
    private var lengthsBefore: [TimeInterval] = []
    /// The editor's markers as last asked to be kept, waiting to be
    /// written; nil once every request is written or being written.
    private var markersToKeep: [AudioEditMarker]?
    /// The markers in the history, as this session last read or wrote them:
    /// older than the editor's own after a write that failed.
    private var storedMarkers: [AudioEditMarker]
    /// The write of markers under way, if any.
    private var markersWrite: Task<Void, Never>?
    /// Whether a save is under way: markers asked to be kept meanwhile wait
    /// for it, as it may rename the file their list is kept under.
    private var isSaving = false
    /// The rebuild of processed stretches the caches lost, under way for the
    /// list state keyed (`key(of:)`), which other callers share.
    private var purgedRebuild: (key: String, task: Task<AudioEditTimeline, Error>)?

    private init(
        bookID: UUID,
        audioFile: String,
        list: AudioEditList,
        timeline: AudioEditTimeline,
        savedFileRoute: AudioEditorTimeMap.Route?,
        policyOverride: AudioOriginalPolicy?,
        policyAtLastEdit: AudioOriginalPolicy?,
        library: LibraryViewModel,
        place: AudioBookPlace,
        base: AudioEditBase,
        baseChecksum: String?,
        scratch: URL,
        makeProcessor: @escaping AudioEditProcessorFactory,
        lease: AudioEditActivity.Lease
    ) {
        self.bookID = bookID
        self.audioFile = audioFile
        self.list = list
        storedMarkers = list.markers
        self.timeline = timeline
        self.savedFileRoute = savedFileRoute
        self.policyOverride = policyOverride
        self.policyAtLastEdit = policyAtLastEdit
        self.library = library
        self.place = place
        self.base = base
        self.baseChecksum = baseChecksum
        self.scratch = scratch
        self.makeProcessor = makeProcessor
        processor = makeProcessor(AudioEditComposition.Sources(base: base, package: place.package, scratch: scratch))
        self.lease = lease
        refreshSectionMarks()
    }

    // MARK: Opening

    /// Opens `audioFile` (by its path inside the package; the book's own
    /// file when nil) of the book `bookID` in `library` for editing.
    /// With `startingOver`, a history that cannot be read, already preserved
    /// beside itself, is replaced by an empty one; and edits of the file that
    /// no longer fit its audio are set aside (B208), leaving the audio as it
    /// is now. A save that a stop of TextMouth kept from being finished is
    /// finished first (B260).
    /// - Throws: `AudioEditError.bookNotInLibrary`, `.audioInCloud` while any
    ///   track is still to be downloaded, `AudioConversionNeeded`
    ///   for a book with audio no reader may open, whose conversion this asks
    ///   for (B88), `.editDoesNotFit` without `startingOver` for saved edits
    ///   the audio no longer holds or that were made in another file than the
    ///   one in the book now, the history store's errors (`.historyUnusable` without
    ///   `startingOver`), or the base audio's (`.missingAudio`,
    ///   `.audioInCloud`, `.unreadableAudio`).
    static func open(
        bookID: UUID,
        audioFile: String? = nil,
        in library: LibraryViewModel,
        startingOver: Bool = false
    ) async throws -> AudioEditSession {
        // A removal of the book's download whose last look has said yes ends first (FR46), so the session never reads
        // audio that is going; it then opens the book as it is.
        await library.booksBeingFreed.waitUntilFreed([bookID])
        guard let book = library.bookByID(bookID), book.format.isAudio, !book.tmbDirectoryName.isEmpty else {
            throw AudioEditError.bookNotInLibrary
        }
        try await OffMainWork.runThrowing { try LibraryViewModel.requireWholeAudio(of: book) }
        try await library.requireConvertedAudio(ofBook: bookID)
        let place = AudioBookPlace(book: book)
        let file = audioFile ?? place.bookFile
        // The use begins before the history is read, so the original policy
        // never deletes the original this session starts from.
        let lease = library.audioEditActivity.lease(bookID)
        do {
            let (list, policy, policyAtLastEdit) = try await Self.changeHistory(place: place, startingOver: startingOver) { history in
                (history.listOrNew(for: file), history.policyOverride, history.policyAtLastEdit)
            }
            let base = try await Self.loadEditorBase(of: list, place: place)
            let baseChecksum = try await Self.checksumOfBase(of: list, place: place)
            let scratch = try AudioEditScratch.folder(for: bookID, home: book.home)
            let makeProcessor = library.audioEditProcessorFactory()
            let processor = makeProcessor(AudioEditComposition.Sources(base: base, package: place.package, scratch: scratch))
            var lengths: [TimeInterval] = []
            let checkpoints = Checkpoints()
            let (timeline, route) = try await Self.timelineAndRoute(
                of: list, over: base, processor: processor, lengths: &lengths, checkpoints: checkpoints
            )
            let session = AudioEditSession(
                bookID: bookID,
                audioFile: file,
                list: list,
                timeline: timeline,
                savedFileRoute: route,
                policyOverride: policy,
                policyAtLastEdit: policyAtLastEdit,
                library: library,
                place: place,
                base: base,
                baseChecksum: baseChecksum,
                scratch: scratch,
                makeProcessor: makeProcessor,
                lease: lease
            )
            session.timelines = checkpoints
            session.lengthsBefore = lengths
            // The file holds the edits, but the book's record may not know its
            // length, chapters, and places. Should this fail, the edits show
            // as unsaved, and Save tries again.
            if list.needsOnlyItsRecord {
                do {
                    try await session.save()
                } catch {
                    DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(book.title): the save left unfinished couldn't be finished (\(AudioEditorLauncher.describe(error)))")
                }
            }
            return session
        } catch AudioEditError.editDoesNotFit where startingOver {
            // The book stays in use until the session opened next uses it.
            defer { lease.end() }
            try await Self.setAsideEdits(of: file, place: place)
            return try await open(bookID: bookID, audioFile: audioFile, in: library, startingOver: false)
        } catch {
            lease.end()
            throw error
        }
    }

    // MARK: State

    /// How long the edited audio lasts, in seconds.
    var duration: TimeInterval {
        timeline.duration
    }

    /// The chapter markers, as times in seconds with their titles.
    var chapters: [(start: TimeInterval, title: String)] {
        timeline.chapterTimes
    }

    /// The heading at each use of this file, including overlapping starts.
    /// Their identities stay stable while the listener edits or undoes.
    private func refreshSectionMarks() {
        guard let clock = timeline.sectionClock, let marks = base.sectionMarks else {
            sectionMarks = []
            return
        }
        sectionMarks = marks.map { AudioEditMarker(id: $0.id, time: clock.time($0.time), name: $0.name) }
    }

    /// Whether an edit can be undone (`AudioEditList.canUndo`).
    var canUndo: Bool {
        list.canUndo
    }

    /// Whether an undone edit can be redone.
    var canRedo: Bool {
        list.canRedo
    }

    /// Why undo can go no further, as a sentence, or nil when it can.
    var undoLimitExplanation: String? {
        AudioEditWording.undoLimit(list.undoLimit)
    }

    /// Whether edits wait to be saved into the book's file.
    var hasUnsavedEdits: Bool {
        !list.isRendered
    }

    // MARK: Editing

    /// Makes `edit` and returns its entry, once it is in the history.
    /// - Throws: as `AudioEditTimeline.apply(_:processor:)` does for an edit
    ///   that doesn't fit, a filter's errors, or the history store's.
    @discardableResult
    func perform(_ edit: AudioEdit) async throws -> AudioEditEntry {
        // A filter over a processed stretch reads its sound.
        try await restorePurgedStretches()
        var next = timeline
        let rendered = try await next.apply(edit, processor: processor)
        let file = audioFile
        let before = list
        let length = duration
        let baseChecksum = baseChecksum
        let (list, entry) = try await Self.changeHistory(place: place) { history in
            var list = history.listOrNew(for: file)
            let entry = list.record(edit, at: Date(), madeOn: baseChecksum)
            history.setList(list)
            return (list, entry)
        }
        try await follow(list, expecting: next, after: before, rendered: rendered)
        noteMade(entry, from: length)
        return entry
    }

    /// Replaces `range` of the audio with a take recorded for it, the audio
    /// file at `url` (a punch-in), of which `takeRange` is used, all of it
    /// when nil. The take is kept in the book's package (compressed where
    /// that loses nothing) under the same lock that records the edit.
    /// - Throws: as `perform(_:)` does, or the take's own read error.
    @discardableResult
    func punchIn(replacing range: AudioTimeRange, withTakeAt url: URL, using takeRange: AudioTimeRange? = nil) async throws -> AudioEditEntry {
        try await record(takeAt: url, using: takeRange) { .replace(range, with: $0) }
    }

    /// Inserts the audio file at `url`, of which `takeRange` is used, all of
    /// it when nil, at `time` seconds, moving what follows on: the editor's
    /// Paste of audio copied or cut, and a recording made where nothing is
    /// selected. The file is kept in the book's package as a take, as a
    /// punch-in's is.
    /// - Throws: as `perform(_:)` does, or the file's own read error.
    @discardableResult
    func insert(takeAt url: URL, at time: TimeInterval, using takeRange: AudioTimeRange? = nil) async throws -> AudioEditEntry {
        try await record(takeAt: url, using: takeRange) { .insert(at: time, with: $0) }
    }

    /// Records the edit `makeEdit` makes of the take at `url`, of which
    /// `takeRange` is used, all of it when nil: the take is kept in the
    /// book's package under the same lock that records the edit.
    private func record(
        takeAt url: URL,
        using takeRange: AudioTimeRange?,
        _ makeEdit: @escaping @Sendable (AudioEditTake) -> AudioEdit
    ) async throws -> AudioEditEntry {
        let takeLength = try await Self.length(of: url)
        let used = takeRange ?? AudioTimeRange(start: 0, end: takeLength)
        guard used.isWellFormed, used.end <= takeLength + 0.001 else {
            // Translators: Punch-in recording error: requested stretch is outside the take.
            throw AudioEditError.invalidEdit(InterfaceText.line("audioEditSession.stretchTakeUse", "The stretch of the take to use isn't inside the take."))
        }
        // Checked with a stand-in for the take's place, which the history
        // gives it only as the edit is recorded.
        var check = timeline
        try check.applyRearranging(makeEdit(AudioEditTake(file: "take", range: used)))
        let file = audioFile
        let package = place.package
        let before = list
        let length = duration
        let baseChecksum = baseChecksum
        let (list, entry) = try await Self.changeHistory(place: place) { history in
            let take = AudioEditTake(file: try AudioEditPackage.keepTake(from: url, inPackage: package), range: used)
            var list = history.listOrNew(for: file)
            let entry = list.record(makeEdit(take), at: Date(), madeOn: baseChecksum)
            history.setList(list)
            return (list, entry)
        }
        var next = timeline
        try await next.apply(entry.edit, processor: processor)
        try await follow(list, expecting: next, after: before)
        noteMade(entry, from: length)
        return entry
    }

    /// Undoes the newest applied edit and returns it; nil, with nothing
    /// changed, when none can be undone (`canUndo`, `undoLimitExplanation`).
    @discardableResult
    func undo() async throws -> AudioEditEntry? {
        guard list.canUndo else { return nil }
        let file = audioFile
        let edited = duration
        let (list, entry) = try await Self.changeHistory(place: place) { history in
            var list = history.listOrNew(for: file)
            let entry = list.undo(at: Date())
            history.setList(list)
            return (list, entry)
        }
        try await follow(list)
        if let entry {
            noteUndone(entry, from: edited)
        }
        return entry
    }

    /// Prepare the original before changing anything. Undo and deletion of
    /// the editor's markers then take one replacement of edits.json (B463).
    /// The book's recording stays as it was until the listener chooses Save.
    func revertToOriginal(deleting markers: [AudioEditMarker]) async throws -> AudioEditComposition {
        guard canUndo, list.baseCursor == 0 else { throw AudioEditError.originalNeeded }
        let before = list, original = base.timeline
        let preview = try await AudioEditComposition.make(original, sources: sources)
        await markersKept()
        try Task.checkCancellation()
        let known = [markers, storedMarkers]
        let reverted: AudioEditList
        do {
            reverted = try await Self.changeHistory(place: place) { history in
                // A second editor may have changed the track or left new
                // markers since this listener agreed to remove theirs.
                guard var current = history.list(for: before.audioFile), current.matchesPreview(before),
                      known.contains(current.markers) else { throw AudioEditError.fileChanged }
                let now = Date()
                while current.canUndo { current.undo(at: now) }
                current.setMarkers([])
                history.setList(current)
                return current
            }
        } catch {
            // Cleaning a recording's old origin record can fail *after*
            // edits.json took its place. Only that committed state counts.
            guard let stored = try? await Self.changeHistory(place: place, { $0.list(for: before.audioFile) }),
                  stored.cursor == 0, stored.markers.isEmpty, stored.original?.file == before.original?.file,
                  stored.file == before.file,
                  stored.entries.elementsEqual(before.entries, by: { $0.id == $1.id && $0.edit == $1.edit })
            else { throw error }
            reverted = stored
        }
        // As with individual undos, a new edit cancelled here must not
        // move a bookmark twice when the original is saved. The way back
        // isn't known without the length before each edit, as after an edit
        // that another Mac made.
        var after = duration, route = lengthsBefore.count == before.cursor ? savedFileRoute : nil
        for (entry, length) in zip(before.appliedEntries.reversed(), lengthsBefore.reversed()) {
            if route?.undo(.init(entry, before: length, after: after)) == false { route = nil }
            after = length
        }
        savedFileRoute = route
        lengthsBefore = []
        storedMarkers = []
        list = reverted
        timeline = original
        return preview
    }

    /// Redoes the oldest undone edit and returns it; nil when none was undone.
    @discardableResult
    func redo() async throws -> AudioEditEntry? {
        guard list.canRedo else { return nil }
        let file = audioFile
        let length = duration
        let (list, entry) = try await Self.changeHistory(place: place) { history in
            var list = history.listOrNew(for: file)
            let entry = list.redo(at: Date())
            history.setList(list)
            return (list, entry)
        }
        try await follow(list)
        if let entry {
            noteMade(entry, from: length)
        }
        return entry
    }

    /// Gives the book an original policy of its own, or, for nil, has it
    /// follow the global setting again; the library applies it at once.
    func setPolicyOverride(_ policy: AudioOriginalPolicy?) async throws {
        guard let library else { throw AudioEditError.bookNotInLibrary }
        try await library.setAudioOriginalPolicy(policy, forBook: bookID)
        policyOverride = policy
    }

    // MARK: Markers

    /// Keeps `markers`, the editor's markers at their times on the edited
    /// audio as it is now, in the file's edit list (`AudioEditList.markers`),
    /// so a window opened later shows them again. They are written off the
    /// main thread, one write at a time, in the order asked: a request made
    /// while another is written waits, and a newer one takes its place, so
    /// the last markers asked for are the ones kept. The list read when the
    /// session opened (`list`) is not changed: the editor's own markers are
    /// the ones that count while it is open.
    func keepMarkers(_ markers: [AudioEditMarker]) {
        markersToKeep = markers
        writeMarkersIfIdle()
    }

    /// Waits until every marker asked to be kept so far is written, or has
    /// failed to be, which the debug log records. While no save is under way
    /// each write's end starts the markers waiting behind it, so the wait
    /// covers those too; during a save they wait for its end (`save`).
    func markersKept() async {
        while let write = markersWrite {
            await write.value
        }
    }

    /// Whether markers asked to be kept are still to be written.
    var isKeepingMarkers: Bool {
        markersWrite != nil || markersToKeep != nil
    }

    /// Starts writing the markers waiting, unless a write or a save is
    /// under way, each of which starts the next write as it ends.
    private func writeMarkersIfIdle() {
        guard markersWrite == nil, !isSaving, let markers = markersToKeep else { return }
        markersToKeep = nil
        let place = place
        let file = audioFile
        markersWrite = Task {
            do {
                try await Self.changeHistory(place: place) { history in
                    var list = history.listOrNew(for: file)
                    list.setMarkers(markers)
                    history.setList(list)
                }
                storedMarkers = markers
            } catch {
                // Described by kind, as the editor's other lines are, never
                // by the markers' names.
                let title = library?.bookByID(bookID)?.title ?? bookID.uuidString
                DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(title): the markers couldn't be kept (\(AudioEditorLauncher.describe(error)))")
            }
            markersWrite = nil
            writeMarkersIfIdle()
        }
    }

    // MARK: Previewing and Saving

    /// A composition of the edited audio, for an `AVPlayer` to play
    /// sample-exact: the window's preview. Each call makes a new one, which
    /// the caller owns and may hand to any actor.
    func makePreview() async throws -> sending AudioEditComposition {
        try await restorePurgedStretches()
        return try await AudioEditComposition.make(timeline, sources: sources)
    }

    /// A composition of the edited audio as it would be with `edit` made,
    /// without making it: what the editor's Apply Filter plays for Preview.
    /// A filter's processed stretch is kept in the scratch folder, so
    /// applying the same edit afterwards reuses it.
    /// - Throws: as `perform(_:)` does when the edit doesn't fit, or the
    ///   composition's errors.
    func makePreview(applying edit: AudioEdit) async throws -> sending AudioEditComposition {
        try await restorePurgedStretches()
        var next = timeline
        try await next.apply(edit, processor: processor)
        return try await AudioEditComposition.make(next, sources: sources)
    }

    /// Renders `range` of the edited audio as it stands into a new file at
    /// `url`: 32-bit float linear PCM in a CAF file at the audio's own rate
    /// and channels, which loses nothing of it, as the editor keeps audio
    /// copied or cut for a Paste (`insert(takeAt:at:using:)`).
    /// - Throws: `AudioEditError.editDoesNotFit` for a range outside the
    ///   audio, or the render's errors.
    func renderStretch(_ range: AudioTimeRange, to url: URL) async throws {
        try await restorePurgedStretches()
        let frames = try timeline.frameRange(range)
        _ = try await AudioEditRenderer.render(
            timeline.excerpt(frames),
            sources: sources,
            to: url,
            format: .pcmCAF,
            settings: AudioRenderSettings.floatCAF(for: base),
            metadata: AudioRenderMetadata(title: "", author: nil)
        )
    }

    /// Where the stretches of the edited audio come from.
    private var sources: AudioEditComposition.Sources {
        AudioEditComposition.Sources(base: base, package: place.package, scratch: scratch)
    }

    /// Saves the edits into the book's file (`LibraryViewModel.saveAudioEdits`),
    /// telling `progress` how far it is, the book's bookmarks and reading
    /// position following the sound along `savedFileRoute`, then reads the
    /// history and the audio the edits start from again: without an
    /// original, that is the file just saved.
    @discardableResult
    func save(
        cancellation: ImportCancellation = ImportCancellation(), progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioEditSaveOutcome {
        guard let library else { throw AudioEditError.bookNotInLibrary }
        // Markers asked to be kept before the save are written under the
        // file's name now, those waiting behind a write under way too; those
        // asked for during it wait for its name after. The wait comes before
        // the save is marked under way (Q58): marked first, it stopped the
        // markers waiting behind the write from being written until the save
        // had ended, so the edit list could lack a marker dropped just before
        // Save when the save returned. Nothing runs between the wait's end
        // and the mark, so every marker asked for meanwhile is written.
        await markersKept()
        try Task.checkCancellation()
        if cancellation.isCancelled { throw CancellationError() }
        isSaving = true
        defer {
            isSaving = false
            writeMarkersIfIdle()
        }
        let outcome = try await withTaskCancellationHandler {
            try await library.saveAudioEdits(
                ofBook: bookID, audioFile: audioFile, timeRoute: savedFileRoute, cancellation: cancellation,
                sectionClock: timeline.sectionClock, sectionManifest: base.sectionManifest, previewedEdits: list,
                progress: progress
            )
        } onCancel: {
            cancellation.cancel()
        }
        // The file holds the audio as edited now, so the route starts here,
        // whatever reading the history back does.
        savedFileRoute = AudioEditorTimeMap.Route()
        audioFile = outcome.audioFile
        let file = audioFile
        let (list, policy, atLastEdit) = try await Self.changeHistory(place: place) { history in
            (history.listOrNew(for: file), history.policyOverride, history.policyAtLastEdit)
        }
        policyOverride = policy
        policyAtLastEdit = atLastEdit
        base = try await Self.loadEditorBase(of: list, place: place)
        baseChecksum = list.original == nil ? list.file.checksum : nil
        processor = makeProcessor(AudioEditComposition.Sources(base: base, package: place.package, scratch: scratch))
        timelines = Checkpoints()
        try await adopt(list)
        return outcome
    }

    /// The format a save writes the book's file in, by the rule a save
    /// follows (`AudioRenderFormat.inPlace`): the file's own wherever
    /// TextMouth can write it. Reads the file's stored format.
    /// - Throws: `AudioEditError.bookNotInLibrary`, or the file's read
    ///   errors (`AudioEditBase.load`).
    func saveFormat() async throws -> AudioRenderFormat {
        guard let library else { throw AudioEditError.bookNotInLibrary }
        guard let url = AudioEditPackage.url(of: audioFile, in: place.package) else { throw AudioEditError.fileOutsidePackage }
        let current = try await AudioEditBase.load(url, name: audioFile)
        return AudioRenderFormat.inPlace(forFileNamed: url.lastPathComponent, stored: current.format, ffmpeg: library.audioFilterEngine().ffmpeg)
    }

    /// The formats Export offers for the edited audio: every one, MP3
    /// among them, which the LAME built into TextMouth writes, or, should
    /// that be unavailable, an installed ffmpeg the setting allows
    /// (`AudioExportFormat.available`).
    var exportFormats: [AudioExportFormat] {
        AudioExportFormat.available(ffmpeg: library?.audioFilterEngine().ffmpeg)
    }

    /// Exports the edited audio as it stands, saved or not, to a new file at
    /// `url` in `format`, with its chapter markers where the format holds
    /// them, tagged with the book's title and author, telling `progress` how
    /// far it is. The book's own file is left as it is. MP3 is encoded by the
    /// LAME built into TextMouth, or, should that be unavailable, by the
    /// installed ffmpeg (`MP3Route`).
    ///
    /// Render under a private name, even for a new file. Only a Mac save
    /// panel can authorize replacement. Nothing found later at the chosen
    /// name grants permission (B253, B469).
    /// - Returns: what the render wrote, including any chapter markers it
    ///   had to leave out.
    /// - Throws: `AudioEditError.mp3NeedsFFmpeg` for MP3 with neither
    ///   encoder, or the render's errors.
    @discardableResult
    func export(
        to url: URL,
        as format: AudioExportFormat,
        replacing approved: BookExportService.ItemIdentity? = nil,
        delivery: BookExportDelivery = .standard,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioEditRenderer.Outcome {
        guard let library, let book = library.bookByID(bookID) else { throw AudioEditError.bookNotInLibrary }
        let ffmpeg = library.audioFilterEngine().ffmpeg
        guard !format.needsFFmpeg || ffmpeg != nil else { throw AudioEditError.mp3NeedsFFmpeg }
        try await restorePurgedStretches()
        let (folder, owner) = try await OffMainWork.runThrowing {
            if approved == nil { try BookExportService.requireUnusedName(at: url) }
            let folder = try delivery.makeScratchFolder(url)
            guard let owner = BookExportService.ItemIdentity(ofItemAt: folder) else { throw POSIXError(.EIO) }
            return (folder, owner)
        }
        defer { BookExportService.removeItem(at: folder, ifStill: owner) }
        let written = folder.appendingPathComponent(url.lastPathComponent)
        let cover = await AudioExportCover.read(AudioExportCover.files(in: book.tmbDirectory), in: base, for: format)
        try Task.checkCancellation()
        try BookExportService.verifyIdentity(at: folder, made: owner)
        try BookExportService.requireUnusedName(at: written)
        let outcome = try await AudioEditRenderer.render(
            timeline,
            sources: sources,
            to: written,
            format: format.renderFormat,
            metadata: AudioRenderMetadata(title: book.title, author: book.author, cover: cover),
            ffmpeg: ffmpeg,
            progress: progress
        )
        // The iPhone's file provider can block a coordinated copy. Keep
        // the main actor free, and forward cancellation through the wait.
        let cancellation = BookExportCancellation()
        try await withTaskCancellationHandler {
            try await OffMainWork.runThrowing {
                try BookExportService.verifyIdentity(at: folder, made: owner)
                try SavedFile.flushToDisk(written)
                try cancellation.checkCancelled()
                // The file to replace may have been moved away since.
                if let approved, BookExportService.ItemIdentity(ofItemAt: url) != nil {
                    try Self.replace(approved, at: url, with: written)
                } else {
                    try delivery.deliver(written, url, cancellation)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
        return outcome
    }

    /// Puts `written` in the place of the file at `target`, if that is still
    /// `approved`, the one the listener agreed to lose (B469). The two change
    /// places in one step, so no moment leaves the name empty, and the file
    /// that comes back is deleted with the scratch folder only if it is that
    /// one. The system itself refuses a protected file, and replaces one on
    /// a volume that can't exchange files (exFAT), in one step too.
    nonisolated static func replace(
        _ approved: BookExportService.ItemIdentity, at target: URL, with written: URL,
        swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws {
        typealias Item = BookExportService.ItemIdentity
        /// Leaves out the status-change time, which the exchange changes, and
        /// a cloud service that has just uploaded the file.
        func isApproved(_ item: Item?) -> Bool { item?.file == approved.file && item?.stamp == approved.stamp }
        let ours = Item(ofItemAt: written)
        if isApproved(Item(ofItemAt: target)) {
            guard FileManager.default.isWritableFile(atPath: target.path), swap(written, target) == nil else {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: written, options: .usingNewMetadataOnly)
                return
            }
            if isApproved(Item(ofItemAt: written)) { return }
            // A file that arrived since the look gets its name back. One that
            // can't, or came even later, stays beside it under its own name.
            _ = swap(written, target)
            if Item(ofItemAt: written)?.file != ours?.file {
                let free = AudioEditorExportDestination.file(named: target.lastPathComponent, in: target.deletingLastPathComponent())
                try BookExportService.moveExclusively(written, to: free)
            }
        }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
    }

    /// Ends the session: its use of the book ends, and its scratch folder is
    /// removed.
    func close() {
        lease.end()
        AudioEditScratch.remove(for: bookID, home: home)
    }

    // MARK: Keeping the Timeline

    /// Keeping every timeline also kept every earlier copy of the marker
    /// list. Space out at most 16 snapshots as the history grows. A filter
    /// needs only its resulting stretch, never a copy of the marker list.
    final class Checkpoints {
        /// A point belongs to one edit, even after a branch reuses its cursor.
        struct Point {
            let id: UUID
            let next: Int
            let timeline: AudioEditTimeline
        }

        /// Reuse a filter's file and the exact silence ranges the section
        /// clock consumed. The normal splice still moves all the markers.
        private struct Rendered: AudioEditProcessing {
            let id: UUID
            let segment: AudioEditTimeline.Segment

            /// The same edit over the same base has already made this stretch.
            func process(_ stretch: AudioEditTimeline, chain: String) async throws -> AudioEditTimeline.Segment {
                segment
            }
        }

        private(set) var spaced: [Int: Point] = [:]
        private var filtered: [Int: Rendered] = [:]
        private var interval = 1

        /// A cursor counts applied entries, so it is one past the index
        /// of this edit, also when the base already holds some edits.
        func keep(
            _ timeline: AudioEditTimeline, after entry: AudioEditEntry, cursor: Int, rendered: AudioEditTimeline.Segment? = nil
        ) {
            if cursor.isMultiple(of: interval) {
                spaced[cursor] = Point(id: entry.id, next: cursor, timeline: timeline)
                while spaced.count > 16 {
                    interval *= 2
                    spaced = spaced.filter { $0.key.isMultiple(of: interval) }
                }
            }
            if let rendered {
                filtered[cursor] = Rendered(id: entry.id, segment: rendered)
            }
        }

        /// A new branch may reuse a cursor, never an edit's identity.
        func processor(for entry: AudioEditEntry, cursor: Int) -> (any AudioEditProcessing)? {
            guard let stored = filtered[cursor], stored.id == entry.id else { return nil }
            return stored
        }

        /// An edit after Undo drops the redo branch. Start spacing the
        /// new points closely again when the surviving history is short.
        func discard(after cursor: Int) {
            spaced = spaced.filter { $0.key <= cursor }
            filtered = filtered.filter { $0.key <= cursor }
            interval = 1
        }

        /// The closest starting point in the current branch. Inspect at
        /// most 16 points, however long the history.
        func latest(in entries: ArraySlice<AudioEditEntry>) -> Point? {
            var best: Point?
            for point in spaced.values {
                guard point.next > (best?.next ?? entries.startIndex), point.next <= entries.endIndex,
                      entries[point.next - 1].id == point.id else { continue }
                best = point
            }
            return best
        }
    }

    /// Takes `newList`, the list as the history now holds it, with the
    /// timeline it leaves the audio as: `expected`, worked out from `before`,
    /// when the list is `before` with one edit more; otherwise from the cache
    /// or by applying the list again.
    private func adopt(
        _ newList: AudioEditList, expecting expected: AudioEditTimeline? = nil, after before: AudioEditList? = nil,
        rendered: AudioEditTimeline.Segment? = nil
    ) async throws {
        let next: AudioEditTimeline
        let entries = newList.entriesOverBase
        // The history rounds dates on disk. A matching edit and identity
        // still describe the audio we just rendered.
        if let expected, let before, let last = entries.last,
           entries.dropLast().elementsEqual(before.entriesOverBase, by: { $0.id == $1.id && $0.edit == $1.edit }) {
            next = expected
            if before.canRedo { timelines.discard(after: before.cursor) }
            timelines.keep(next, after: last, cursor: newList.cursor, rendered: rendered)
        } else {
            next = try await Self.timeline(of: newList, over: base, processor: processor, checkpoints: timelines)
        }
        list = newList
        timeline = next
    }

    /// The cache key of `list`'s state: its newest applied edit over the
    /// base, or "" for none.
    private static func key(of list: AudioEditList) -> String {
        list.entriesOverBase.last?.id.uuidString ?? ""
    }

    /// Makes the processed stretches of the timeline again when this Mac's
    /// caches no longer hold one of them, as when macOS empties the Caches
    /// folder while the editor is open: what reads the edited audio calls
    /// it first, so a filter's stretch is made again when it is next needed
    /// (a preview, a stretch copied, an export, or a filter over it) rather
    /// than failing. The list is applied again; the processor finds every
    /// stretch it still holds and renders only the missing ones, under the
    /// names they had (`AudioFilterProcessor`), so the timelines kept for
    /// undo and redo stay good too.
    ///
    /// Callers at once, as a preview and the level measurement of the one
    /// before it, share one rebuild of the list as it is. A rebuild made for
    /// a list that changed meanwhile is not taken: the timeline follows the
    /// list as it is now, which is looked at again.
    private func restorePurgedStretches() async throws {
        while lacksProcessedStretch(timeline) {
            let key = Self.key(of: list)
            let rebuild: Task<AudioEditTimeline, Error>
            if let shared = purgedRebuild, shared.key == key {
                rebuild = shared.task
            } else {
                let (list, base, processor) = (list, base, processor)
                rebuild = Task { try await Self.timeline(of: list, over: base, processor: processor) }
                purgedRebuild = (key, rebuild)
            }
            let rebuilt: AudioEditTimeline
            do {
                rebuilt = try await rebuild.value
            } catch {
                if purgedRebuild?.task == rebuild { purgedRebuild = nil }
                throw error
            }
            if purgedRebuild?.task == rebuild { purgedRebuild = nil }
            guard Self.key(of: list) == key else { continue }
            if let last = list.entriesOverBase.last {
                timelines.keep(rebuilt, after: last, cursor: list.cursor)
            }
            timeline = rebuilt
        }
    }

    /// Whether `timeline` holds a processed stretch whose file this Mac's
    /// caches no longer hold.
    private func lacksProcessedStretch(_ timeline: AudioEditTimeline) -> Bool {
        timeline.segments.contains { segment in
            guard case .processed(let name) = segment.source else { return false }
            return !FileManager.default.fileExists(atPath: scratch.appendingPathComponent(name).path)
        }
    }

    // MARK: The Route From the Saved File

    /// Takes `newList`, which the history now holds after an edit, an undo,
    /// or a redo, as `adopt` does. When that fails, the history has changed
    /// in a way the route didn't follow, so the route is no longer known.
    private func follow(
        _ newList: AudioEditList, expecting expected: AudioEditTimeline? = nil, after before: AudioEditList? = nil,
        rendered: AudioEditTimeline.Segment? = nil
    ) async throws {
        do {
            try await adopt(newList, expecting: expected, after: before, rendered: rendered)
        } catch {
            savedFileRoute = nil
            throw error
        }
    }

    /// Extends `savedFileRoute` by `entry`, just made or redone, which took
    /// the audio from `before` seconds to its length now.
    private func noteMade(_ entry: AudioEditEntry, from before: TimeInterval) {
        lengthsBefore.append(before)
        savedFileRoute?.make(AudioEditorTimeMap.Crossing(entry, before: before, after: duration))
    }

    /// Extends `savedFileRoute` by `entry`, just undone, which had made the
    /// audio `edited` seconds long; a route the undo doesn't fit no longer
    /// describes the audio, and is dropped.
    private func noteUndone(_ entry: AudioEditEntry, from edited: TimeInterval) {
        _ = lengthsBefore.popLast()
        guard var route = savedFileRoute else { return }
        savedFileRoute = route.undo(AudioEditorTimeMap.Crossing(entry, before: duration, after: edited)) ? route : nil
    }

    /// The timeline `list` leaves `base` as, and the route from the book's
    /// file, as the book's record says it was last saved, to that timeline
    /// (`savedFileRoute`). The edits made since the save are crossed as they
    /// are applied; the edits the file holds that are undone now are applied
    /// again past the end, only to learn the lengths around them, and then
    /// crossed as undone. While the save that wrote the file isn't finished,
    /// the route begins with the one it noted, from the audio before it
    /// (B260). The route is nil when the file holds edits the
    /// list no longer has, or when an undone edit can't be applied again;
    /// the timeline is made all the same.
    private static func timelineAndRoute(
        of list: AudioEditList,
        over base: AudioEditBase,
        processor: (any AudioEditProcessing)?,
        lengths: inout [TimeInterval],
        checkpoints: Checkpoints
    ) async throws -> (AudioEditTimeline, AudioEditorTimeMap.Route?) {
        var timeline = base.timeline
        // One crossing for each applied edit over the base, oldest first.
        var crossings: [AudioEditorTimeMap.Crossing] = []
        let entries = list.entriesOverBase
        for index in entries.indices {
            let entry = entries[index]
            let before = timeline.duration
            let result = try await timeline.apply(entry.edit, processor: processor)
            checkpoints.keep(timeline, after: entry, cursor: index + 1, rendered: result)
            crossings.append(AudioEditorTimeMap.Crossing(entry, before: before, after: timeline.duration))
        }
        lengths = crossings.map(\.before)
        // The file holds the list's first `saved` entries, and the base
        // those before the first crossing, which the file therefore holds.
        let first = min(list.baseCursor, list.cursor)
        let toFile = list.isSavedOnlyInFile ? list.unfinishedSave?.move?.route : AudioEditorTimeMap.Route()
        guard var route = toFile, let saved = list.renderedCursor, saved >= first else { return (timeline, nil) }
        if saved <= list.cursor {
            for crossing in crossings[(saved - first)...] {
                route.make(crossing)
            }
            return (timeline, route)
        }
        var ahead = timeline
        var held: [AudioEditorTimeMap.Crossing] = []
        for index in list.cursor..<saved {
            let entry = list.entries[index]
            let before = ahead.duration
            do {
                let result = try await ahead.apply(entry.edit, processor: processor)
                checkpoints.keep(ahead, after: entry, cursor: index + 1, rendered: result)
            } catch {
                return (timeline, nil)
            }
            held.append(AudioEditorTimeMap.Crossing(entry, before: before, after: ahead.duration))
        }
        // Undone newest first. The file's edits are the newest the route has
        // made, if it has made any, so it takes each of them.
        for crossing in held.reversed() {
            guard route.undo(crossing) else { return (timeline, nil) }
        }
        return (timeline, route)
    }

    // MARK: Helpers

    /// Replay from the closest earlier checkpoint. A purged stretch must
    /// be made again, so that caller deliberately passes no checkpoints.
    private static func timeline(
        of list: AudioEditList,
        over base: AudioEditBase,
        processor: (any AudioEditProcessing)?,
        checkpoints: Checkpoints? = nil
    ) async throws -> AudioEditTimeline {
        let entries = list.entriesOverBase
        let point = checkpoints?.latest(in: entries)
        var timeline = point?.timeline ?? base.timeline
        for index in (point?.next ?? entries.startIndex)..<entries.endIndex {
            let entry = entries[index]
            let cached = checkpoints?.processor(for: entry, cursor: index + 1)
            let result = try await timeline.apply(entry.edit, processor: cached ?? processor)
            checkpoints?.keep(timeline, after: entry, cursor: index + 1, rendered: result)
        }
        return timeline
    }

    /// The audio `list`'s edits start from: its original, or the book's file
    /// as last rendered.
    private static func loadBase(of list: AudioEditList, place: AudioBookPlace) async throws -> AudioEditBase {
        let file = list.original?.file ?? list.audioFile
        guard let url = AudioEditPackage.url(of: file, in: place.package) else { throw AudioEditError.fileOutsidePackage }
        return try await AudioEditBase.load(url, name: file)
    }

    /// The same audio with the section starts the editor shows, and the
    /// manifest they come from.
    private static func loadEditorBase(of list: AudioEditList, place: AudioBookPlace) async throws -> AudioEditBase {
        var base = try await loadBase(of: list, place: place)
        let duration = base.timeline.duration
        (base.sectionMarks, base.sectionManifest) = try await OffMainWork.runThrowing {
            try sectionMarks(of: list, lasting: duration, place: place)
        }
        return base
    }

    /// Where the sections start in the audio `list`'s edits begin with, and
    /// the checksum of their manifest. Nil for a book without sections.
    /// - Throws: `AudioEditError.editDoesNotFit` where the times kept for the
    ///   original don't give the sections as they are now. The manifest was
    ///   changed by hand, or another version wrote the list without them.
    nonisolated private static func sectionMarks(
        of list: AudioEditList, lasting duration: Double, place: AudioBookPlace
    ) throws -> (marks: [AudioEditMarker]?, manifest: String?) {
        let folder = place.package.appendingPathComponent(place.bookFile)
        do {
            guard list.audioFile.hasPrefix(place.bookFile + "/"),
                  let found = try AudioEditorTracks.manifest(in: folder, package: place.package),
                  let sections = found.manifest.segments, !sections.isEmpty else {
                if list.original?.sections != nil { throw AudioEditError.sectionTiming }
                return (nil, nil)
            }
            try list.checkSectionOriginal(in: place.package)
            let path = String(list.audioFile.dropFirst(place.bookFile.count + 1))
            var edit = AudioSectionEdit(previous: list.original?.sections, clock: AudioSectionClock(duration: duration))
            _ = try edit.sections(sections, file: found.location.name(ofTrackAt: path))
            return (edit.marks, FingerprintHasher.md5.digestOfData(found.bytes))
        } catch let error as AudioEditError where list.original != nil && [.sectionTiming, .fileChanged].contains(error) {
            throw AudioEditError.editDoesNotFit("The original's times don't give the sections of the manifest.") // l10n: no (for the debug log)
        }
    }

    /// The checksum of the book's file, when `list`'s edits start from it, no
    /// original being kept; otherwise nil. It is read whole for it, which
    /// takes about half a second for a gigabyte, the first time only
    /// (`AudioEditPackage.knownChecksum(of:in:)`).
    /// - Throws: `AudioEditError.editDoesNotFit` when it isn't the file the
    ///   list's edits were made in, or nobody can tell which of them it holds
    ///   (B260); `.unreadableAudio` when it can't be read.
    private static func checksumOfBase(of list: AudioEditList, place: AudioBookPlace) async throws -> String? {
        guard list.original == nil else { return nil }
        return try await OffMainWork.runThrowing {
            guard let checksum = AudioEditPackage.knownChecksum(of: list.audioFile, in: place.package) else {
                throw AudioEditError.unreadableAudio
            }
            guard list.continues(from: checksum) else { throw AudioEditError.anotherFile }
            return checksum
        }
    }

    /// How long the audio file at `url` lasts, in seconds.
    private static func length(of url: URL) async throws -> TimeInterval {
        try await OffMainWork.runThrowing {
            let file = try AVAudioFile(forReading: url)
            return Double(file.length) / file.processingFormat.sampleRate
        }
    }

    /// Takes the edits of `audioFile` out of the book's history, keeping a
    /// copy of them in its package, with one line in the debug log. The
    /// podcast chapters set aside for the audio as it was before those edits
    /// go, as when a history is started over: they fit no audio that an undo
    /// now reaches.
    private static func setAsideEdits(of audioFile: String, place: AudioBookPlace) async throws {
        try await changeHistory(place: place) { history in
            guard let list = history.list(for: audioFile) else { return }
            let copy = try AudioEditPackage.keepSetAside(list, inPackage: place.package)
            history.removeList(for: audioFile)
            DiagnosticLog.event(
                .storage,
                "AUDIO_EDITS_FILE: \(list.entries.count) edit(s) no longer fit the audio and were set aside; preserved copy: \(copy)"
            )
        }
        guard audioFile == place.bookFile else { return }
        await OffMainWork.run {
            StorageBoundary.shared.perform(.audioEditing) { _ in AudioEditPackage.discardSetAsidePodcastChapters(inPackage: place.package) }
        }
    }

    /// Changes the book's history with `change`, off the main thread, as
    /// storage work, and returns what it returns.
    private static func changeHistory<Result: Sendable>(
        place: AudioBookPlace,
        startingOver: Bool = false,
        _ change: @escaping @Sendable (inout AudioEditHistory) throws -> Result
    ) async throws -> Result {
        try await OffMainWork.runThrowing {
            try StorageBoundary.shared.perform(.audioEditing) { _ in
                try AudioEditHistoryStore.update(package: place.package, bookFile: place.bookFile, startingOver: startingOver, change)
            }
        }
    }
}

// MARK: - Edits That Were Set Aside

/// What Kept Copies does with what starting over set aside (FR127, `AudioEditSetAside`): it plays it, and puts edits back.
/// The caller holds a use of the book meanwhile, so that no sync takes the package half changed.
extension AudioEditSession {
    /// What putting edits back came to.
    enum PutBackOutcome: Equatable, Sendable {
        /// They are the edits of their track again. `setAside` says whether others were there, which now are set aside in turn.
        case done(setAside: Bool)
        /// The track has these very edits already.
        case unchanged
    }

    /// The sound of `list`, edits of `book` that were set aside, over its audio as it is now.
    /// - Throws: `AudioEditError.editDoesNotFit` where that isn't the audio they were made in, and the errors of `open`.
    static func preview(
        ofSetAside list: AudioEditList, in book: Book, scratch: URL, makeProcessor: AudioEditProcessorFactory
    ) async throws -> AudioEditComposition {
        let audio = try await audioNow(for: list, in: book)
        let result = try await preview(of: audio.forPreview(list), in: book, scratch: scratch, makeProcessor: makeProcessor)
        try await OffMainWork.runThrowing { try audio.requireUnchanged() }
        return result
    }

    /// The sound of `list` over the audio it names. One without edits gives a sound that was set aside by itself. The takes
    /// that `list` uses are played from where they were set aside.
    static func preview(
        of list: AudioEditList, in book: Book, scratch: URL, makeProcessor: AudioEditProcessorFactory
    ) async throws -> AudioEditComposition {
        let place = AudioBookPlace(book: book), package = place.package
        let base = try await loadBase(of: list, place: place)
        try AudioEditScratch.make(scratch)
        let sources = AudioEditComposition.Sources(base: base, package: package, scratch: scratch)
        let timeline = try await Self.timeline(of: list, over: base, processor: makeProcessor(sources))
        return try await AudioEditComposition.make(timeline, sources: sources)
    }

    /// Makes `list`, edits of `book` that were set aside, the edits of their track in the editor again. The book's audio stays
    /// as it is until they are saved, and the copy they come from stays with its sounds.
    ///
    /// The edits must first prove to fit, or the editor would ask to start over again. The rest is one locked change of the
    /// history: their sounds are copied back, whole; edits that are there now are set aside in turn; then the history is
    /// replaced in one step. So a stop leaves either today's edits or these, and a sound goes only when it has a copy.
    /// - Parameters:
    ///   - requireCopy: Throws when the copy isn't the one that the listener chose any more. Asked within the change.
    ///   - copy: Copies a sound; a test can stop it part way.
    /// - Throws: Why the edits can't be put back, with nothing changed.
    static func putBack(
        _ list: AudioEditList, in book: Book, makeProcessor: AudioEditProcessorFactory,
        requiring requireCopy: @escaping @Sendable () throws -> Void,
        copyingBy copy: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    ) async throws -> PutBackOutcome {
        try await OffMainWork.runThrowing { try requireCopy() }
        let audio = try await audioNow(for: list, in: book)
        // A separate editor may still have files in the book's scratch folder.
        let scratch = AudioEditCaches.newClipFolder(home: book.home)
        defer { AudioEditCaches.endClipFolder(scratch) }
        _ = try await preview(of: audio.forPreview(list), in: book, scratch: scratch, makeProcessor: makeProcessor)
        let place = AudioBookPlace(book: book)
        return try await changeHistory(place: place) { history in
            try requireCopy()
            try audio.requireUnchanged()
            let package = place.package, today = history.list(for: audio.path)
            // The note of a save that was cut short is all that the next launch can finish it by (B260).
            guard today?.unfinishedSave == nil else { throw CocoaError(.fileWriteUnknown) }
            // An original lets us play a copy on its own. It doesn't
            // identify the current book unless both histories share it
            // and today's list recognizes the file now in the book.
            let shared = list.original != nil && today?.original?.file == list.original?.file
            if list.original != nil, list.file.checksum != audio.checksum, !(shared && today?.file.checksum == audio.checksum) {
                throw AudioEditError.anotherFile
            }
            let back = list.goingOn(in: audio.path, holding: audio.checksum, over: today)
            if let original = back.original {
                _ = try Self.sectionMarks(of: back, lasting: original.sections?.clock.duration ?? 0, place: place)
            }
            let same = today?.isSameState(as: back) == true
            let setsAside = !same && (today?.hasEdits == true || today?.original != nil || today?.lastRenderedAt != nil)
            // Don't strand an older list that has no proven way back.
            if let today, setsAside, !shared, today.file.checksum != audio.checksum || (today.original == nil && today.renderedCursor == nil) {
                throw CocoaError(.fileReadUnknown)
            }
            // Apply the same checks to the edits being displaced. A
            // missing redo sound would prevent putting them back later.
            let displaced = try (setsAside ? today : nil).map { try CheckedAudio($0, at: audio.path, in: package) }
            let repaired = try AudioEditPackage.bringBackTakes(back.takesInUse, inPackage: package, copyingBy: copy) {
                if let today, setsAside {
                    // Reuse a copy only if it could come back over the
                    // list we are installing. The same edits can name
                    // an older render, recognizable only by a shared original.
                    let isKept = try AudioEditSetAside.copies(in: package, before: history).contains {
                        $0.identifiesTrack && (shared || $0.list?.file.checksum == audio.checksum)
                            && $0.list?.isSameState(as: today) == true
                    }
                    if isKept {
                        try AudioEditPackage.keepTakes(today.takesNamed, inPackage: package, copyingBy: copy)
                    } else {
                        _ = try AudioEditPackage.keepSetAside(today, inPackage: package)
                    }
                }
                // A long copy can outlive a change of book or recording.
                // Refuse it while bringBackTakes can still undo its work.
                try requireCopy()
                try audio.requireUnchanged()
                try displaced?.requireUnchanged()
            }
            // Identical lists can still be missing a recording. Repair
            // just that file without changing any edit or marker IDs.
            if same { return repaired ? .done(setAside: false) : .unchanged }
            history.setList(back)
            DiagnosticLog.event(.storage, "AUDIO_EDITS_FILE: \(back.entries.count) edit(s) put back from a copy; others set aside: \(setsAside)")
            return .done(setAside: setsAside)
        }
    }

    /// Pin the exact files that the preview verified, including redo.
    private struct CheckedAudio: Sendable {
        let path: String
        let checksum: String
        let takes: [String: String]
        let inputs: [URL: OriginalFileStamp]

        /// Check all of the files needed in either direction, including
        /// the original and the sounds of undone edits.
        init(_ list: AudioEditList, at path: String, in package: URL) throws {
            guard !AudioEditPackage.holdsLink(in: package) else { throw AudioEditError.fileOutsidePackage }
            var inputs: [URL: OriginalFileStamp] = [:], takes: [String: String] = [:]
            /// Keep the identity of the local file at this relative path.
            func requireInput(_ name: String) throws {
                guard let file = AudioEditPackage.url(of: name, in: package),
                      AudioEditPackage.path(of: file, in: package) == name else { throw AudioEditError.fileOutsidePackage }
                try AudioEditBase.requireOpenable(file, name: name)
                guard let stamp = OriginalFileStamp(of: file) else { throw AudioEditError.unreadableAudio }
                inputs[file] = stamp
            }
            try requireInput(path)
            if let original = list.original {
                guard AudioEditPackage.isOriginal(original.file) else { throw AudioEditError.fileOutsidePackage }
                try requireInput(original.file)
            }
            for take in list.takesInUse {
                guard AudioEditPackage.isTake(take) else { throw AudioEditError.fileOutsidePackage }
                let copy = AudioEditPackage.setAsideCopy(ofTake: take)
                let sound = FileIdentity(itemAt: package.appendingPathComponent(copy)) == nil ? take : copy
                try requireInput(sound)
                takes[take] = sound
            }
            guard let checksum = AudioEditPackage.knownChecksum(of: path, in: package) else { throw AudioEditError.unreadableAudio }
            self.path = path
            self.checksum = checksum
            self.takes = takes
            self.inputs = inputs
        }

        /// Read the saved takes directly, without putting any back.
        func forPreview(_ list: AudioEditList) throws -> AudioEditList {
            let preview = list.goingOn(in: path, holding: checksum)
            guard preview.original != nil || preview.continues(from: checksum) else { throw AudioEditError.anotherFile }
            return preview.movingTakes { takes[$0] ?? $0 }
        }

        /// Refuse a replacement or in-place change even at the same date.
        func requireUnchanged() throws {
            for (file, before) in inputs {
                guard !FileImportService.isSymbolicLink(file), let now = OriginalFileStamp(of: file), before.stillHoldsArchive(now) else {
                    throw AudioEditError.anotherFile
                }
            }
        }
    }

    /// The audio file of `book` that `list`, edits set aside, goes on over: its path inside the package, and the checksum of its
    /// bytes.
    /// - Throws: `AudioEditError.audioInCloud` while a track is still to be downloaded, `.missingAudio` where this one is gone,
    ///   or `.unreadableAudio`.
    private static func audioNow(for list: AudioEditList, in book: Book) async throws -> CheckedAudio {
        return try await OffMainWork.runThrowing {
            try LibraryViewModel.requireWholeAudio(of: book)
            // A path in an old history can point to a discarded track
            // still on disk. Only the tracks the book plays count.
            let path: String
            switch try AudioEditorTracks.of(book) {
            case .oneFile where BookOrigin.isPlainFileName(list.audioFile): path = book.fileInPackage
            case .tracks(let tracks) where tracks.contains(where: { $0.path == list.audioFile }): path = list.audioFile
            default: throw AudioEditError.anotherFile
            }
            return try CheckedAudio(list, at: path, in: book.tmbDirectory)
        }
    }
}
