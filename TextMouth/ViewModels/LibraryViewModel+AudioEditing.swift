import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Original Policy (FR04)

extension LibraryViewModel {
    /// Applies the original policy to every audiobook in the library
    /// (`AudioOriginalSweep`), at `now`, on a background queue as storage
    /// work, and hands what it did to `completion` there. What a stopped edit
    /// left half-written goes too (B175). Does nothing while
    /// the data directory can't be used. The library runs it at launch,
    /// after each recording is saved, after each edit is rendered, and after
    /// a book's own policy changes; tests call it with a clock of their own.
    /// Books open in a reader, or whose audio is being edited or rendered,
    /// keep their originals (`audioEditActivity`).
    func sweepAudioOriginalsInBackground(
        now: Date = Date(),
        completion: (@Sendable (AudioOriginalSweep.Result) -> Void)? = nil
    ) {
        guard dataDirectoryUnavailability == nil else { return }
        // Where each audiobook's package is, by folder and package name: its
        // full path is taken inside the storage work, under the data
        // directory current then, which a move may have changed meanwhile.
        let places = library.books
            .filter { $0.format.isAudio && !$0.tmbDirectoryName.isEmpty }
            .map(AudioBookPlace.init(book:))
        // Asked only for a book that records no policy: the longest one this
        // device has had, so that no number of days passed in Settings on the
        // way to another deletes an original.
        let global = AudioOriginalPolicy.forOlderBooks(in: TextMouthRuntime.current.preferences)
        let activity = audioEditActivity
        DispatchQueue.global(qos: .utility).async {
            let result = StorageBoundary.shared.perform(.audioEditing) { _ in
                AudioOriginalSweep.sweep(
                    packages: places.map(\.sweepPackage),
                    global: global,
                    now: now,
                    isInUse: activity.isInUse
                )
            }
            completion?(result)
        }
    }

    /// Applies the original policy at launch, and then finishes the saves of
    /// edited audio that TextMouth's end cut short (FU119). Only a launch
    /// does, for a temporary book that comes back too (FR131): each save
    /// sweeps when it is done, and one that can't be finished would be tried
    /// again without end. `completion` is called once all of it has ended.
    func sweepAudioOriginalsAtLaunch(then completion: @escaping @MainActor @Sendable () -> Void = {}) {
        sweepAudioOriginalsInBackground { [weak self] result in
            Task { @MainActor in
                await self?.finishStoppedSaves(result.stoppedSaves)
                completion()
            }
        }
    }

    /// Finishes `saves`, one after the other: their audio is in place, so each
    /// book's length, chapters, and places are brought into step with it, and
    /// nothing is rendered. Until then its row describes the audio before the
    /// save. A book in use by now, as one a reader opened again, is left for
    /// the editor, or for the next launch.
    func finishStoppedSaves(_ saves: [AudioOriginalSweep.StoppedSave]) async {
        for save in saves where !audioEditActivity.isInUse(save.bookID) {
            do {
                _ = try await saveAudioEdits(ofBook: save.bookID, audioFile: save.audioFile, timeRoute: save.route)
            } catch {
                let name = bookByID(save.bookID)?.opaqueLogTag ?? save.audioFile
                DiagnosticLog.event(
                    .storage,
                    "AUDIO_EDITS_LEFT_UNFINISHED: \(name): a stopped save couldn't be finished (\(AudioEditorLauncher.describe(error)))"
                )
            }
        }
    }

    /// Removes what audio editing left in this Mac's caches when TextMouth
    /// last ended with editors open, as a crash leaves it
    /// (`AudioEditCaches.removeStale`): off the main thread, never a folder
    /// an open editor or a save uses, with one AUDIO_EDIT_CACHES_SWEPT line
    /// in the debug log when anything was removed. The library runs it at
    /// launch; tests hand it a completion, which gets what it did there.
    func removeStaleAudioEditCachesInBackground(completion: (@Sendable (AudioEditCaches.Result) -> Void)? = nil) {
        let activity = audioEditActivity
        DispatchQueue.global(qos: .utility).async {
            let result = AudioEditCaches.removeStale(isBookInUse: activity.isBeingEdited)
            if result.removed > 0 {
                DiagnosticLog.event(
                    .storage,
                    "AUDIO_EDIT_CACHES_SWEPT: removed \(result.removed) folder(s) a crash left in this Mac's audio editing caches"
                )
            }
            completion?(result)
        }
    }

    /// Gives the book `bookID` an original policy of its own, or, for nil,
    /// has it follow the global setting again, then applies the policy, so
    /// "don't keep" deletes the book's original at once when nothing needs
    /// it. A recording never edited keeps the policy beside its take in its
    /// origin record; any other book keeps it in its edit history.
    /// - Throws: `AudioEditError.bookNotInLibrary`, or the history's own
    ///   error (only in the cloud, from a newer version, or damaged).
    func setAudioOriginalPolicy(_ policy: AudioOriginalPolicy?, forBook bookID: UUID) async throws {
        guard let book = bookByID(bookID), book.format.isAudio, !book.tmbDirectoryName.isEmpty else {
            throw AudioEditError.bookNotInLibrary
        }
        let place = AudioBookPlace(book: book)
        try await OffMainWork.runThrowing {
            try StorageBoundary.shared.perform(.audioEditing) { _ in
                try AudioEditHistoryStore.update(package: place.package, bookFile: place.bookFile) { history in
                    history.policyOverride = policy
                }
            }
        }
        sweepAudioOriginalsInBackground()
    }
}

// MARK: - Saving Edited Audio (FR04)

/// What saving a book's edited audio did.
struct AudioEditSaveOutcome: Equatable, Sendable {
    /// The book as the library lists it now.
    let book: Book
    /// The audio file saved, by its path inside the package: another name
    /// when its format's extension changed.
    let audioFile: String
    /// How long the saved file lasts, in seconds.
    let duration: TimeInterval
    /// Whether anything was rendered: false when the file already held
    /// every applied edit.
    let rendered: Bool
    /// What the encoder could not include, before the editor reloads the file.
    var chapterLoss: AudioEditRenderer.ChapterLoss?
}

extension LibraryViewModel {
    /// Renders the edits of the audio file `audioFile` (by its path inside
    /// the package; the book's own file when nil) of the book `bookID` into
    /// that file, replacing it, and publishes the book as its files are now
    /// (`AudioEditBookRender`): its file, its fingerprint, its duration, and
    /// its content index, chapters included, measured afresh. A transcript
    /// made of the old audio no longer matches its fingerprints, so the
    /// transcription engine treats it as stale; the reading text kept of the
    /// book is dropped. The render runs off the main thread as storage work,
    /// holding a use of the book so the original policy keeps its original,
    /// and the original policy is applied afterwards ("don't keep" deletes
    /// the original at once).
    ///
    /// A file written under a new name, as an MP3 book's becomes an .m4a,
    /// replaces the old one only once the library and the book's record name
    /// it: the old file is deleted after both are written, so a crash before
    /// that leaves the book playable. Under either name, the edit history
    /// notes the save as unfinished until the record is written (B260), and
    /// a save asked for again finishes it without rendering anything.
    ///
    /// The book's bookmarks and saved reading position follow the sound
    /// along `timeRoute`, the way from the file as it is to the edited audio
    /// being saved (`AudioEditSession.savedFileRoute`), through the book's
    /// chapters as they lay over the file before the save and after it
    /// (`AudioEditPlaces`); without a route they stay where they are. The
    /// note of the save keeps the route and where they were, so that a save
    /// stopped at any moment still moves each of them, and only once.
    /// - Throws: `AudioEditError.bookNotInLibrary`, `.bookIsOpen` for a book
    ///   open in a reader, `.audioInCloud` (`requireWholeAudio(of:)`), or the
    ///   render's errors.
    func saveAudioEdits(
        ofBook bookID: UUID,
        audioFile: String? = nil,
        timeRoute: AudioEditorTimeMap.Route? = nil,
        now: Date = Date(),
        cancellation: ImportCancellation? = nil,
        sectionClock: AudioSectionClock? = nil,
        sectionManifest: String? = nil,
        previewedEdits: AudioEditList? = nil,
        exchange: @escaping AudioSectionSave.Exchange = SavedFile.swapItems,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> AudioEditSaveOutcome {
        // A removal of the book's download whose last look has said yes ends first (FR46): no render writes into a
        // package whose files are going. The book is then looked at as it is.
        await booksBeingFreed.waitUntilFreed([bookID])
        guard let book = bookByID(bookID), book.format.isAudio, !book.tmbDirectoryName.isEmpty else {
            throw AudioEditError.bookNotInLibrary
        }
        guard !isBookOpenNow(bookID) else { throw AudioEditError.bookIsOpen }
        let place = AudioBookPlace(book: book)
        let file = audioFile ?? place.bookFile
        let global = AudioOriginalPolicy.global(in: TextMouthRuntime.current.preferences)
        let metadata = AudioRenderMetadata(title: book.title, author: book.author)
        let engine = audioFilterEngine()
        let makeProcessor = audioEditProcessorFactory(engine: engine)
        let activity = audioEditActivity
        // The chapters as they lay over the file before the save are read
        // only when a route will move places along them.
        let hasPlaces = !book.bookmarks.isEmpty || book.readingPosition != nil
        let readsLayout = hasPlaces && timeRoute.map { !$0.isEmpty } == true

        // The use begins before the render reads the history, so the
        // original policy keeps the original it renders from.
        activity.beginUse(of: bookID)
        defer { activity.endUse(of: bookID) }
        let saved = try await OffMainWork.runThrowing {
            try StorageBoundary.shared.perform(.audioEditing) { _ in
                try book.withBookLogging {
                    try Self.renderAndAnalyze(
                        book: book,
                        place: place,
                        request: AudioEditBookRender.Request(
                            package: place.package,
                            bookFile: place.bookFile,
                            audioFile: file,
                            globalPolicy: global,
                            metadata: metadata,
                            scratch: try AudioEditScratch.folder(for: bookID, home: book.home),
                            makeProcessor: makeProcessor,
                            ffmpeg: engine.ffmpeg,
                            mayReplace: { !activity.isOpenInReader(bookID) },
                            move: timeRoute.map { AudioEditHistoryStore.move(of: book, along: $0, in: place.package) },
                            cancellation: cancellation, expectedClock: sectionClock, expectedManifest: sectionManifest,
                            expectedEdits: previewedEdits
                        ),
                        readsLayout: readsLayout,
                        exchange: exchange,
                        now: now,
                        progress: progress
                    )
                }
            }
        }

        guard let analysis = saved.analysis,
              let row = libraryBookIndex(bookID) else {
            return AudioEditSaveOutcome(
                book: bookByID(bookID) ?? book,
                audioFile: saved.render.audioFile,
                duration: saved.render.duration,
                rendered: saved.render.rendered,
                chapterLoss: saved.render.chapterLoss
            )
        }
        haveSharingBooksFollow(library.books[row], toFile: saved.bookFilePath, index: analysis, editedHash: saved.hash)
        library.books[row].filePath = saved.bookFilePath
        let rowHash = library.books[row].md5Hash
        if let hash = saved.hash {
            library.books[row].takeEditedAudioHash(hash)
        }
        library.books[row].applyContentAnalysis(analysis, cacheFormatVersion: nil)
        // The save that finishes now may have had the library written before
        // it was stopped: its note tells which places are still to follow.
        let noted = saved.render.leftUnfinished?.move ?? saved.render.sectionMove
        movePlaces(
            ofBookAt: row,
            along: noted?.route ?? timeRoute,
            from: saved.previousLayout,
            to: analysis,
            track: AudioEditPlaces.Track.changed(from: saved.render.replacedFile ?? file, to: saved.render.audioFile, in: place.bookFile),
            edition: saved.edition,
            noted: noted,
            rowHash: rowHash
        )
        let updated = library.books[row]
        home.save(library, updating: updated, index: analysis)
        home.readingTexts().remove(bookID: bookID)
        AudioEditScratch.remove(for: bookID, home: home)
        DiagnosticLog.event(
            .storage,
            "AUDIO_EDITS_SAVED: \(updated.diagnosticTitle): \(String(format: "%.3f", saved.render.duration)) seconds"
                + (saved.render.replacedFile == nil ? "" : ", written under a new name")
        )
        // The library on the disk names the new file before the old one goes, as
        // the record does (`finishSave`): should TextMouth end in between, its
        // next launch finds the file the book names. A library that can't be
        // written now still names the old file, which stays, or has the old
        // places and length of this one: the note stays, so that the next
        // launch, or the editor when it opens the book, finishes the save.
        if home.saveAndWait(library) {
            await finishSave(saved.render, of: updated, place: place)
        } else {
            DiagnosticLog.event(.storage, "AUDIO_EDITS_SAVED: \(updated.diagnosticTitle): the save stays noted as unfinished until the library can be written")
        }
        sweepAudioOriginalsInBackground()
        return AudioEditSaveOutcome(
            book: updated,
            audioFile: saved.render.audioFile,
            duration: saved.render.duration,
            rendered: true,
            chapterLoss: saved.render.chapterLoss
        )
    }

    /// Throws `AudioEditError.audioInCloud` while any audio file of `book` is
    /// still to be downloaded, whichever track the edits are of. A save reads
    /// every track afresh: one that isn't here would lose its chapter, and a
    /// bookmark in it would name another. Lists the package, so call it off
    /// the main thread.
    nonisolated static func requireWholeAudio(of book: Book) throws {
        let access = MaintenanceFileAccess.live
        if let away = access.fileInCloud(of: book, reading: .content), access.canBeDownloaded(away) {
            throw AudioEditError.audioInCloud
        }
    }

    /// Makes what renders the filters and gain changes of a book's edits on
    /// `engine`, or, when nil, on the one in force now: the installed ffmpeg
    /// when the setting allows and one is found, or TextMouth's own filters
    /// (`audioFilterEngine`). It is chosen once, so one session or save runs
    /// every filter on the same engine.
    func audioEditProcessorFactory(engine: AudioFilterEngine? = nil) -> AudioEditProcessorFactory {
        let engine = engine ?? audioFilterEngine()
        return { sources in AudioFilterProcessor(sources: sources, engine: engine) }
    }

    /// What rendering a book's edits and analyzing the result gave.
    private struct RenderedBook: Sendable {
        /// What the render did.
        let render: AudioEditBookRender.Result
        /// The book's content index, measured afresh; nil when nothing was
        /// rendered.
        let analysis: BookContentIndex?
        /// The book's content index as it was before the render, which says
        /// how its chapters lay over the file then; nil unless asked for, or
        /// when it couldn't be read.
        let previousLayout: BookContentIndex?
        /// All saved routes through this render, for places the reader
        /// hasn't yet moved to the last download.
        let edition: AudioEditPlaces.Edition?
        /// The book's file, or folder of tracks, as a full path now.
        let bookFilePath: String
        /// The edited file or set of tracks. Nil without a render or when
        /// an earlier edit can no longer be identified.
        let hash: String?
    }

    /// Renders `request` and, when anything was rendered, analyzes `book`'s
    /// audio afresh from its files: storage work's body, on a background
    /// thread, which waits for the asynchronous render. With `readsLayout`,
    /// the book's content index as it is before the render is read first,
    /// as the reader reads it (`BookContentAnalysisService.load`).
    nonisolated private static func renderAndAnalyze(
        book: Book,
        place: AudioBookPlace,
        request: AudioEditBookRender.Request,
        readsLayout: Bool,
        exchange: AudioSectionSave.Exchange,
        now: Date,
        progress: (@Sendable (Double) -> Void)?
    ) throws -> RenderedBook {
        try requireWholeAudio(of: book)
        let sections = try AudioSectionSave(book: book, request: request)
        defer { sections?.stage.discard() }
        let previousLayout = sections?.previous ?? (readsLayout ? try? BookContentAnalysisService.load(book: book).index : nil)
        var prepared = request
        if let sections {
            prepared.package = sections.stage.directory
            prepared.stagingSections = true
            if prepared.move == nil { prepared.move = AudioEditHistoryStore.move(of: book, along: .init(), in: request.package) }
        } else if prepared.move != nil {
            // Another device can still have unmarked places, even when
            // this one has none. Name the layout actually being replaced.
            if request.audioFile == request.bookFile {
                if let layout = previousLayout ?? BookContentAnalysisService.trustedSavedIndex(for: book, audioBaseURL: nil),
                   layout.audioLayout == .singleFile, layout.chapters.count > 1 {
                    prepared.move?.source = .chapters(starts: layout.chapters.map(\.startCharacterOffset))
                }
            } else if let tracks = BookFileReading.editedTracks(in: book),
                      let hash = BookFileReading.checksum(of: tracks, in: book) {
                prepared.move?.source = .tracks(hash: hash)
            }
        }
        let request = prepared
        var render = try AsyncBridge.waitForResult {
            try await AudioEditBookRender.run(request, now: now, progress: progress)
        }
        let isOneFile = request.audioFile == place.bookFile
        let bookFile = isOneFile ? render.audioFile : place.bookFile
        let bookURL = request.package.appendingPathComponent(bookFile)
        guard render.rendered else {
            return RenderedBook(render: render, analysis: nil, previousLayout: previousLayout, edition: nil, bookFilePath: bookURL.path, hash: nil)
        }
        if !isOneFile, let replaced = render.replacedFile {
            // A track of a book of several, renamed: its folder's manifest
            // follows it, so the book keeps its order and its sections.
            try AudioEditBookRender.renameTrack(
                replaced,
                to: render.audioFile,
                inManifestOf: request.package.appendingPathComponent(place.bookFile),
                folderInPackage: place.bookFile,
                bookID: sections == nil ? book.id : nil
            )
        }
        // The podcast's chapters kept beside a book of one file were timed
        // to the audio before any edit. While the file holds edits they are
        // set aside, and the analysis below must not take them even when
        // they could not be: the file left would lay the old chapters over
        // the new audio. Once every edit is undone and saved, the original
        // audio is back and so are its chapters.
        var readsPodcastChapters = false
        if isOneFile {
            if render.appliedEditCount > 0 {
                setAsidePodcastChapters(of: book, in: request.package)
            } else {
                restorePodcastChapters(of: book, in: request.package)
                readsPodcastChapters = true
            }
        }
        var analyzed = book
        if let sections {
            analyzed = sections.stage.staged(book, file: bookFile)
            try sections.retime(render, in: analyzed)
        } else {
            analyzed.filePath = bookURL.path
        }
        // A track written under a new name leaves the old file beside it
        // until the book's record names the new one (`finishSave`):
        // the reading passes it over, or the track would be listed twice.
        let replacedTrack = render.replacedFile.flatMap {
            AudioEditPlaces.Track.changed(from: $0, to: render.audioFile, in: place.bookFile)?.before
        }
        var index = try BookContentAnalysisService.analyzeAudio(
            book: analyzed,
            url: bookURL,
            readingPodcastChapters: readsPodcastChapters,
            leavingOut: replacedTrack.map { [$0] } ?? []
        ).index
        // The two devices that imported the same archive must see the
        // edited copy on the first sync, even if nobody edits it again.
        let hash = try isOneFile ? FileImportService.md5Hash(of: bookURL) : BookFileReading.checksumOfTracks(in: analyzed, after: render)
        if hash == nil {
            DiagnosticLog.event(.storage, "AUDIO_EDITS_SAVED: could not identify all edited tracks, keeping the previous checksum")
        }
        if let hash { analyzed.takeEditedAudioHash(hash) }
        if let sections {
            guard hash != nil, index.audioLayout == .segmented,
                  index.validationFailure(for: book.format, audioBaseURL: bookURL) == nil else { throw AudioEditError.sectionTiming }
            try sections.finish(book: analyzed, render: &render, request: request, index: &index)
        }
        let edition = readsLayout || sections != nil
            ? AudioEditHistoryStore.edition(of: analyzed, index: index, finishing: render.audioFile) : nil
        if let sections, render.leftUnfinished == nil {
            guard let edition, let move = render.sectionMove else { throw AudioEditError.sectionTiming }
            analyzed.applyContentAnalysis(index, cacheFormatVersion: nil)
            // A reader reopening after a power cut finds the new places
            // in the same package as the corresponding recording.
            let places = AudioEditPlaces.follow(
                move.route, bookmarks: book.bookmarks, position: book.readingPosition, track: nil,
                from: sections.previous, to: index, noted: move, edition: edition, rowHash: book.md5Hash
            )
            analyzed.bookmarks = places.bookmarks
            analyzed.readingPosition = places.position
            try sections.publish(analyzed, index: index, request: request, exchange: exchange)
        }
        return RenderedBook(
            render: render,
            analysis: index,
            previousLayout: previousLayout,
            edition: edition,
            bookFilePath: sections?.stage.published(analyzed).filePath ?? bookURL.path,
            hash: hash
        )
    }

    /// Sets aside the podcast episode's chapters kept in `package` beside the
    /// audio of `book`, a book of one file whose audio an edit has just
    /// replaced (FMT25): they were timed to the audio before the edit, so
    /// they no longer fit it. They are kept, hidden, not deleted, so that
    /// undoing every edit and saving brings them back with the original
    /// audio (`restorePodcastChapters(of:in:)`). A file not there is no
    /// error. A file set aside is said in one `PODCAST_CHAPTERS_SET_ASIDE`
    /// line; one that cannot be, in one `PODCAST_CHAPTERS_LEFT` line, and
    /// the save goes on.
    nonisolated static func setAsidePodcastChapters(of book: Book, in package: URL) {
        do {
            try DatalessFiles.withoutDownloading {
                let chapters = TextMouthPaths.podcastChaptersPath(in: package)
                try SavedFile.moveReplacing(chapters, TextMouthPaths.podcastChaptersSetAsidePath(in: package))
                StoreFetch.noteDeleted([chapters.lastPathComponent], in: package)
            }
            DiagnosticLog.event(
                .storage,
                "PODCAST_CHAPTERS_SET_ASIDE: \(book.diagnosticTitle): the audio was edited, so the podcast's chapters no longer fit it"
            )
        } catch where BookCloudStorageService.isMissingItem(error) {
            return
        } catch {
            // Named by its domain and code: its own words can name the
            // package's folder by its absolute path.
            let failure = error as NSError
            DiagnosticLog.event(
                .storage,
                "PODCAST_CHAPTERS_LEFT: \(book.diagnosticTitle): the audio was edited, but the podcast's chapters "
                    + "could not be set aside: error \(failure.code) in \(failure.domain)"
            )
        }
    }

    /// Brings back the podcast episode's chapters set aside in `package`
    /// (`setAsidePodcastChapters(of:in:)`), once every edit of the audio of
    /// `book` is undone and saved, so the original audio they were timed to
    /// is back. Nothing set aside is no error and says nothing; chapters in
    /// their place already (a new download's) are left as they are, and the
    /// set-aside file with them. A file brought back is said in one
    /// `PODCAST_CHAPTERS_RESTORED` line; one that cannot be, in one
    /// `PODCAST_CHAPTERS_LEFT` line, and the save goes on without them.
    nonisolated static func restorePodcastChapters(of book: Book, in package: URL) {
        let live = TextMouthPaths.podcastChaptersPath(in: package)
        var brought = false
        do {
            try DatalessFiles.withoutDownloading {
                guard !FileManager.default.fileExists(atPath: live.path) else { return }
                let setAside = TextMouthPaths.podcastChaptersSetAsidePath(in: package)
                try FileManager.default.moveItem(at: setAside, to: live)
                StoreFetch.noteDeleted([setAside.lastPathComponent], in: package)
                brought = true
            }
            if brought {
                DiagnosticLog.event(
                    .storage,
                    "PODCAST_CHAPTERS_RESTORED: \(book.diagnosticTitle): every edit was undone, so the podcast's chapters fit the audio again"
                )
            }
        } catch where BookCloudStorageService.isMissingItem(error) {
            return
        } catch {
            let failure = error as NSError
            DiagnosticLog.event(
                .storage,
                "PODCAST_CHAPTERS_LEFT: \(book.diagnosticTitle): every edit was undone, but the podcast's chapters "
                    + "could not be brought back: error \(failure.code) in \(failure.domain)"
            )
        }
    }

    // MARK: The Book's Places

    /// Moves the bookmarks and the saved reading position of the book at
    /// `row` along `route`, through `previous`, its content index before the
    /// save, and `current`, its index now (`AudioEditPlaces`); `track` names
    /// the track saved in a book of several, `noted` is the note of a
    /// save stopped before, whose places may have moved, and `rowHash` the
    /// file the row named before the save. Without a route, or without the
    /// index from before, they stay where they are, with a line in the debug
    /// log when there were any to move.
    private func movePlaces(
        ofBookAt row: Int,
        along route: AudioEditorTimeMap.Route?,
        from previous: BookContentIndex?,
        to current: BookContentIndex,
        track: AudioEditPlaces.Track?,
        edition: AudioEditPlaces.Edition?,
        noted: AudioEditPlaces.Move?,
        rowHash: String
    ) {
        let book = library.books[row]
        guard !book.bookmarks.isEmpty || book.readingPosition != nil,
              route?.isEmpty != true || noted?.sections != nil else { return }
        guard let route, let previous else {
            DiagnosticLog.event(
                .storage,
                "AUDIO_EDITS_SAVED: \(book.diagnosticTitle): the bookmarks and the reading position stay where they were, "
                    + (route == nil ? "as how the edits moved the sound isn't known" : "as the book's chapters couldn't be read before the save")
            )
            return
        }
        let moved = AudioEditPlaces.follow(
            route,
            bookmarks: book.bookmarks,
            position: book.readingPosition,
            track: track,
            from: previous,
            to: current,
            noted: noted,
            edition: edition,
            rowHash: rowHash
        )
        library.books[row].bookmarks = moved.bookmarks
        library.books[row].readingPosition = moved.position
    }

    /// Finishes the save that `render` is of, once `book`'s record describes
    /// the file it put in place: the record queued for the book is written at
    /// once, the file whose place it took under another name is deleted, and
    /// the edit history notes that the save is finished (B260). Before a file
    /// is deleted, the record is read back: one that doesn't name the new file
    /// keeps the old one and the note, with a line in the debug log; the next
    /// save of the book ends it.
    private func finishSave(_ render: AudioEditBookRender.Result, of book: Book, place: AudioBookPlace) async {
        let bookID = book.id
        await OffMainWork.run {
            StorageBoundary.shared.perform(.audioEditing) { _ in
                book.home.writePendingRecord(of: bookID)
                let package = place.package
                if let replaced = render.replacedFile {
                    // The record names a book of one file by that file's
                    // name, and a book of several by its folder's.
                    let expected = ((place.bookFile == replaced ? render.audioFile : place.bookFile) as NSString).lastPathComponent
                    guard (try? StoredBookRecord.read(from: package))?.info.metadata.originalFileName == expected else {
                        DiagnosticLog.event(
                            .storage,
                            "AUDIO_EDITS_SAVED: \(book.diagnosticTitle): the replaced audio file stays until the book's record names its new file"
                        )
                        return
                    }
                    if render.sectionMove != nil || render.leftUnfinished?.move?.sections != nil {
                        // The old track went with the old package. Never
                        // remove a new file that has since taken its name.
                        StoreFetch.noteDeleted([replaced], replacedBy: render.audioFile, in: package)
                    } else if let old = AudioEditPackage.url(of: replaced, in: package) {
                        try? FileManager.default.removeItem(at: old)
                        StoreFetch.noteDeleted([replaced], replacedBy: render.audioFile, in: package)
                    }
                }
                do {
                    try AudioEditHistoryStore.finishSave(
                        of: render.audioFile, inPackage: package, bookFile: place.bookFile,
                        bookHash: render.audioFile == book.fileInPackage ? book.md5Hash : book.audioTrackSourceHash
                    )
                } catch {
                    let failure = error as NSError
                    DiagnosticLog.event(
                        .storage,
                        "AUDIO_EDITS_SAVED: \(book.diagnosticTitle): the history keeps the save as unfinished: error \(failure.code) in \(failure.domain)"
                    )
                }
            }
        }
    }
}

/// Where an audiobook's package is in the library: its library folder, or,
/// for a feed item, its feed's folder (FR11), and its package's name, the
/// parts that do not change with the data directory's location, and the
/// book's file inside the package.
struct AudioBookPlace: Sendable {
    /// The book's identity.
    let bookID: UUID
    /// Where its package is: its library folder or its feed, and its name.
    /// The file path it holds is not used: the package is found again under
    /// the data directory in use whenever it is asked for.
    let location: Book.FileLocation
    /// The book's file, by its path inside the package: its one file, or
    /// "audio", the folder of a book of several tracks.
    let bookFile: String

    /// Where `book`'s package is.
    init(book: Book) {
        bookID = book.id
        location = book.fileLocation
        bookFile = book.fileInPackage
    }

    /// The package, under the data directory in use now, in its library
    /// folder or its feed's, as `Book.tmbDirectory` places it, so the
    /// original policy's sweep and a save look where a feed item's package
    /// is. Call it inside the storage work, so a data-directory move cannot
    /// change it meanwhile.
    var package: URL {
        location.packageDirectory(inDataDirectory: TextMouthPaths.root)
    }

    /// The package as the original policy's sweep looks at it.
    var sweepPackage: AudioOriginalSweep.Package {
        AudioOriginalSweep.Package(bookID: bookID, url: package, bookFile: bookFile)
    }
}

extension Book {
    /// The book's file, or its folder of tracks, by its path inside its
    /// package: "Ferry.m4b", or "audio". Worked out from the paths as they
    /// are spelled, reading nothing, so it is safe on the main thread; a
    /// file path outside the package, as only a book from the earliest
    /// releases has, gives the file's own name.
    var fileInPackage: String {
        let packagePath = tmbDirectory.path
        guard filePath.hasPrefix(packagePath + "/") else {
            return bookFileURL.lastPathComponent
        }
        return String(filePath.dropFirst(packagePath.count + 1))
    }
}
