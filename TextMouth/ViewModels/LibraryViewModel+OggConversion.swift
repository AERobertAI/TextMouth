import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - Why a Book Waits

/// Why a book's audio was not converted to AAC now (B06): it stays as it was
/// and waits for a later launch, or for its next Play, with one
/// `OGG_CONVERSION_WAITS` line in the debug log.
enum OggConversionWait: Equatable, Sendable {
    /// Its folder or its files are only in the cloud: nothing is downloaded.
    case inCloud
    /// The disk can't hold its converted copy plus the import's reserve:
    /// `needed` bytes must be free, and `free` are.
    case space(needed: Int64, free: Int64)
    /// A track could not be converted, or the result not committed, for
    /// `reason`, which names files, never paths.
    case failed(String)
    /// The book moved, or left the library, while it was converted, or its
    /// file changed.
    case bookChanged

    /// A conversion failure can quote the original file, whose name can hold
    /// the title of a book the log may not name.
    func logLine(for book: Book) -> String {
        let reason: String
        if book.opaqueLogTag != nil, case .failed = self { reason = "its conversion failed" } // l10n: no (debug log)
        else { reason = logReason }
        return "OGG_CONVERSION_WAITS: \(book.diagnosticTitle): \(reason)"
    }

    /// The reason the debug log gives.
    var logReason: String {
        switch self {
        case .inCloud:
            return "its files are only in the cloud"
        case let .space(needed, free):
            return "it needs \(needed) bytes free to convert, and \(free) are"
        case let .failed(reason):
            return "its conversion failed: \(reason)"
        case .bookChanged:
            return "the book moved, changed, or left the library while it was converted"
        }
    }
}

/// What converting one book's audio came to.
enum OggBookConversionResult: Equatable, Sendable {
    /// The book has no audio to convert: nothing was done.
    case noOggAudio
    /// The book's `tracks` files were converted, and the book plays from the
    /// converted ones now. `notice` tells the listener, as an import does, of
    /// sound that could not be decoded; nil when all of it was.
    case converted(tracks: Int, notice: String? = nil)
    /// The book waits for a later launch or its next Play, as it was, unless
    /// some of its files were converted before another failed (FU107).
    case waiting(OggConversionWait)
    /// The conversion was cancelled, and the book left as it was (FR118).
    case cancelled

    /// Whether files of the book were converted.
    var isConverted: Bool {
        if case .converted = self { return true }
        return false
    }
}

/// Why a book's audio can't be opened now: a file of it must be converted
/// first (`AudioFormatExtensions.mustBeConverted`, B06, B88), since no reader
/// may decode it. Its words are what the reader says at Play, and the
/// reason the audio editor and a transcription give.
enum AudioConversionNeeded: LocalizedError, LogDescribing {
    /// The conversion is under way, or waits its turn.
    case underWay
    /// The conversion begins now, since the audio was asked for.
    case begun

    var errorDescription: String? {
        switch self {
        case .underWay: return ReaderOggWording.beingConverted
        case .begun: return ReaderOggWording.needsConverting
        }
    }

    var logDescription: String {
        switch self {
        case .underWay: return "its audio is being converted" // l10n: no (debug log text)
        case .begun: return "its audio must be converted first, which begins now" // l10n: no (debug log text)
        }
    }
}

/// The words of the alert that says a book's audio waits for disk space, and
/// of a conversion's end.
enum OggConversionWording {
    /// Said once the audio of the book titled `title`, which someone tried to
    /// open, has been converted.
    static func ready(title: String) -> String {
        // Translators: Announced once audio conversion finishes for a book the user tried to play. %@: book title.
        InterfaceText.line("oggConversion.ready", "“\(title)” is ready to play.")
    }

    /// Said once the conversion of the book titled `title` was cancelled.
    static func cancelled(title: String) -> String {
        // Translators: Announced after cancelling audio conversion. %@: book title.
        InterfaceText.line("oggConversion.cancelled", "Conversion cancelled. “\(title)” is unchanged.")
    }

    /// Said once the conversion of the book titled `title` was stopped from
    /// outside TextMouth: by iOS, or by the listener's Cancel on the lock
    /// screen, which TextMouth can't tell apart, so it names neither (FU110).
    static func stoppedBySystem(title: String) -> String {
        // Translators: Announced when audio conversion was stopped from lock screen by user or iPhone. %@: book title.
        InterfaceText.line("oggConversion.stoppedBySystem", "The conversion of the audio of “\(title)” was stopped. The book is unchanged.")
    }

    /// Said as TextMouth runs again, once it could not for a while and the
    /// conversion of the book titled `title` stood still with it, as on a Mac
    /// asleep or an iPhone with another app in front.
    static func stoodStill(title: String) -> String {
        // Translators: Announced when audio conversion resumes after sleep or backgrounding; book won't start by itself. %@: book title.
        InterfaceText.line("oggConversion.stoodStill", "TextMouth was paused, and so was the conversion of “\(title)”. It goes on now, but the book won't start by itself.")
    }

    /// What a reader shows while its book waits for another's conversion.
    static var inLine: String {
        // Translators: Shown instead of percent while a book waits in the audio conversion queue.
        InterfaceText.line("oggConversion.inLine", "Waiting for another conversion to finish")
    }

    /// The Library can be downloading and importing at the same time. Name what this Cancel stops, as those buttons do.
    static var cancelButtonLabel: String {
        // Translators: VoiceOver label of Cancel on Library audio conversion progress.
        InterfaceText.line("oggConversion.cancelButtonLabel", "Cancel Audio Conversion")
    }

    /// Stop what's left. Only the result can say whether a track was already converted (FU107).
    static var cancelHint: String {
        // Translators: Hint of Cancel button during audio format conversion.
        InterfaceText.line("oggConversion.cancelHint", "Stops converting this book's audio.")
    }

    /// The alert's title.
    static var notEnoughSpaceTitle: String {
        // Translators: Title of low-space audio conversion alert. Title case.
        InterfaceText.line("oggConversion.notEnoughSpaceTitle", "Not Enough Space to Convert Audio")
    }

    /// The alert's message for `books`, each a title and the bytes it needs
    /// free: "“Harbor Dramas” needs 4.2 GB free to convert its audio. Free
    /// some space, then play the book, and TextMouth converts it."
    static func notEnoughSpace(_ books: [(title: String, needed: Int64)]) -> String {
        let needs = books.map {
            // Translators: Book's needed free space inside low-space conversion alert. %1$@: book title. %2$@: size with unit (like "4.2 GB").
            InterfaceText.line("oggConversion.notEnoughSpace.needs", "“\($0.title)” needs \(ImportProgressWording.size($0.needed)) free")
        }
        let listed = CountWording.list(needs)
        return books.count == 1
            // Translators: Low-space alert for one book's audio conversion. %@: space needed (like "“Harbor Dramas” needs 4.2 GB free").
            ? InterfaceText.line("oggConversion.notEnoughSpace.converts", "\(listed) to convert its audio. Free some space, then play the book, and TextMouth converts it.")
            // Translators: Low-space alert for several books' audio conversion. %@: joined list of needs.
            : InterfaceText.line("oggConversion.notEnoughSpace.their", "\(listed) to convert their audio. Free some space, then play each book, and TextMouth converts it.")
    }
}

// MARK: - Once for the Library

extension LibraryViewModel {
    /// The preference that records the one-time conversion of the library's
    /// Ogg audio (`convertOggBooksOnce`) as made on this Mac for the library
    /// this Mac expects (`DataDirectoryPreferences.expectedIdentity`), so
    /// each library has it once, as the hand-edit pass of FR18 is recorded:
    /// its version, `oggAudioConvertedVersion`, once made.
    nonisolated static func oggAudioConvertedKey(in preferences: UserDefaults) -> String {
        let base = "library.oggAudioConvertedVersion"
        guard let identity = DataDirectoryPreferences.expectedIdentity.read(from: preferences) else { return base }
        return base + "." + identity.uuidString
    }

    /// The version of the one-time conversion this TextMouth makes.
    nonisolated static let oggAudioConvertedVersion = 1

    /// What the one-time conversion did, counts alone.
    struct OggConversionOutcome: Equatable, Sendable {
        /// The books converted.
        var converted = 0
        /// The books left for a later launch.
        var waiting = 0
    }

    /// Converts the Ogg audio of every book of the library's own to AAC,
    /// once for each library on this Mac (B06): a folder of tracks, a
    /// single Ogg file, or a DAISY package's audio. The books convert one at
    /// a time, off the main thread, each committed on its own
    /// (`convertOggBookAudio(ofBook:holding:access:)`), while the Library window's
    /// overlay shows how far the book under way has got. Each book takes its
    /// place in line as the one before it ends, so a book somebody wants to
    /// play goes ahead of the rest. A book that waits, for the cloud or for
    /// disk space, leaves the pass to be made again at the next launch, and
    /// so does Cancel, which ends it; it is recorded as made only once
    /// nothing waits. The books that wait for space are named in one alert.
    /// - Parameters:
    ///   - preferences: Where the pass is recorded as made.
    ///   - access: How the pass reaches the books' files (FR02).
    ///   - completion: Called on the main actor with what the pass did, or
    ///     with nil, at once, when it was made already.
    func convertOggBooksOnce(
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        access: MaintenanceFileAccess = .live,
        then completion: (@MainActor @Sendable (OggConversionOutcome?) -> Void)? = nil
    ) {
        let key = Self.oggAudioConvertedKey(in: preferences)
        guard preferences.integer(forKey: key) < Self.oggAudioConvertedVersion else {
            completion?(nil)
            return
        }
        let bookIDs = library.books.filter { $0.format.isAudio && !$0.tmbDirectoryName.isEmpty }.map(\.id)
        convertNextBook(of: OggConversionPass(bookIDs: bookIDs[...], access: access) { [weak self] pass in
            if !pass.waitingForSpace.isEmpty {
                self?.presentAlert(OggConversionWording.notEnoughSpace(pass.waitingForSpace), title: OggConversionWording.notEnoughSpaceTitle)
            }
            if pass.outcome.waiting == 0 {
                preferences.set(Self.oggAudioConvertedVersion, forKey: key)
            }
            completion?(pass.outcome)
        })
    }

    /// How far the one-time conversion has come.
    private struct OggConversionPass {
        /// The books it has not looked at yet.
        var bookIDs: ArraySlice<UUID>
        let access: MaintenanceFileAccess
        var outcome = OggConversionOutcome()
        /// The books that wait for disk space, and the bytes each needs free.
        var waitingForSpace: [(title: String, needed: Int64)] = []
        /// Told once no book is left.
        let ended: @MainActor (OggConversionPass) -> Void
    }

    /// Puts the next book of `pass` in line, and the one after it once that
    /// has ended, until none is left or the listener cancels one.
    private func convertNextBook(of pass: OggConversionPass) {
        guard let bookID = pass.bookIDs.first else { return pass.ended(pass) }
        oggConversion.enqueue(bookID: bookID, asked: false) { [weak self] in
            await self?.convertOggBookAudio(ofBook: bookID, access: pass.access) ?? .cancelled
        } then: { [weak self] result in
            guard let self else { return }
            var pass = pass
            pass.bookIDs.removeFirst()
            let title = self.bookByID(bookID)?.title
            switch result {
            case .noOggAudio:
                break
            case let .converted(_, notice):
                pass.outcome.converted += 1
                if let notice, let title { self.presentAlert(notice, title: title) }
            case let .waiting(wait):
                pass.outcome.waiting += 1
                if case let .space(needed, _) = wait, let title { pass.waitingForSpace.append((title, needed)) }
            case .cancelled:
                pass.outcome.waiting += 1
                // A removal stopped the conversion of its own book alone.
                guard title != nil, !self.booksBeingRemoved.contains(bookID) else { break }
                // Those left wait for the next launch too.
                pass.outcome.waiting += pass.bookIDs.count
                pass.bookIDs = []
            }
            self.convertNextBook(of: pass)
        }
    }

    /// Converts every file of the book `bookID` that no reader may open, as
    /// soon as the conversions before it end, as is asked when one is found
    /// just before it would be opened (B06, B88): from now until then, the
    /// book counts as converting, so its reader doesn't play it. A book
    /// already asked for is left in its place. One whose conversion failed or
    /// was cancelled before is tried again. A book that moved or changed
    /// meanwhile is converted once more, as it is then.
    ///
    /// The reader whose Play waits for the book is told how this ends
    /// (`OggConversionProgress.wait(for:until:)`), and starts the book or
    /// tells the listener why it can't. When none waits any more, the
    /// listener is told here: aloud once the book can be played, and in an
    /// alert when it can't.
    /// - Parameter byPlay: Whether a reader's Play asks
    ///   (`OggConversionProgress.isStartedByPlay(_:)`).
    func requestOggConversion(ofBook bookID: UUID, byPlay: Bool = false, access: MaintenanceFileAccess = .live) {
        guard !oggConversion.isAskedFor(bookID) else { return }
        oggConversion.enqueue(bookID: bookID, byPlay: byPlay) { [weak self] in
            var result = OggBookConversionResult.waiting(.bookChanged)
            for _ in 1...2 where result == .waiting(.bookChanged) {
                guard let self, !Task.isCancelled else { break }
                result = await self.convertOggBookAudio(
                    ofBook: bookID, holding: ImportAudioConverter.mustBeConverted, access: access
                )
            }
            return result
        } then: { [weak self] result in
            // Whoever cancelled it told the reader and the listener then
            // (`cancelConversion(ofBook:saying:)`). A reader that waits now
            // was asked to play since, and waits for the next conversion. Of a
            // book on its way out nobody hears that it can or can't be played.
            guard let self, result != .cancelled, !self.booksBeingRemoved.contains(bookID) else { return }
            guard let title = self.bookByID(bookID)?.title else {
                // The book was removed: a reader still open waits no more.
                self.oggConversion.tellWaiting(for: bookID, .cancelled)
                return
            }
            let ending = Self.ending(of: result, title: title)
            if case .ready = ending { self.oggConversion.converted.send(bookID) }
            guard !self.oggConversion.tellWaiting(for: bookID, ending) else { return }
            switch ending {
            case .ready(notice: nil):
                self.tellOfImport(OggConversionWording.ready(title: title))
            case let .ready(notice?):
                // The alert says both: it would cut an announcement short.
                self.presentAlert(SentenceWording.joined([OggConversionWording.ready(title: title), notice]), title: title)
            case let .failed(alertTitle, message):
                self.presentAlert(message, title: alertTitle)
            case .cancelled, .stoodStill:
                // Whoever cancelled it is told by `cancelConversion(ofBook:saying:)`.
                break
            }
        }
    }

    /// What `result`, of the conversion of the book titled `title`, means to
    /// somebody who wants to open the book.
    private static func ending(of result: OggBookConversionResult, title: String) -> AudioConversionEnding {
        switch result {
        case let .converted(_, notice):
            return .ready(notice: notice)
        case .noOggAudio:
            // What had to be converted is gone or replaced.
            return .ready(notice: nil)
        case .cancelled:
            return .cancelled
        case let .waiting(.space(needed, _)):
            return .failed(title: OggConversionWording.notEnoughSpaceTitle, message: OggConversionWording.notEnoughSpace([(title, needed)]))
        case .waiting(.inCloud):
            return .failed(title: title, message: ReaderCloudWording.partNotOnThisMac(title: title))
        case .waiting(.failed), .waiting(.bookChanged):
            return .failed(title: title, message: ReaderOggWording.conversionFailed)
        }
    }

    /// Cancels the conversion of the book `bookID`, under way or in line, as
    /// its Cancel buttons do (FR118): the reader that waits for it stops
    /// waiting at once, and the listener hears that the book is unchanged,
    /// once that is certain. One that has come as far as the book's own files
    /// is finished instead, and says so as any other does, or that it failed,
    /// when only some of them are converted (FU107). The next Play converts
    /// what is left.
    /// - Parameters:
    ///   - words: What the listener hears, given the book's title.
    ///   - goingToPlay: Whether VoiceOver goes to Play meanwhile. The words
    ///     then come a moment later, as after the feed downloads' Cancel, so
    ///     that the move doesn't cut them off (REV13 item 3).
    func cancelConversion(
        ofBook bookID: UUID,
        saying words: @escaping (_ title: String) -> String = OggConversionWording.cancelled(title:),
        goingToPlay: Bool = false
    ) {
        // A book removed meanwhile is known by the conversion alone.
        let underWay = oggConversion.underWay.flatMap { $0.id == bookID ? $0.title : nil }
        guard let title = bookByID(bookID)?.title ?? underWay else { return }
        let isUnchanged = oggConversion.cancel(bookID)
        oggConversion.tellWaiting(for: bookID, .cancelled)
        Task {
            // Played again meanwhile, it is converted anew, as Play said.
            guard await isUnchanged.value, !oggConversion.isAskedFor(bookID) else { return }
            let say: @MainActor () -> Void = { VoiceOverAnnouncer.announceAfterReaderCloses(words(title), from: nil) }
            if goingToPlay { VoiceOverAnnouncer.afterSheetCloses(say) } else { say() }
        }
    }

    /// Cancels the conversion under way, whichever book's it is, as the
    /// Library's Cancel does.
    func cancelConversionUnderWay() {
        guard let book = oggConversion.underWay else { return }
        cancelConversion(ofBook: book.id)
    }

    /// Where the conversion of the book `bookID` stands, now that a file of
    /// it was found that no reader may open: it is asked for, unless it is
    /// already.
    func askForConversion(ofBook bookID: UUID) -> AudioConversionNeeded {
        if oggConversion.isAskedFor(bookID) { return .underWay }
        requestOggConversion(ofBook: bookID)
        return .begun
    }

    /// Returns when the audio of the book `bookID` can be opened, as the
    /// audio editor and a transcription ask before they open any of it.
    /// - Throws: `AudioConversionNeeded` when a file of the book must be
    ///   converted first, which this asks for (`askForConversion(ofBook:)`).
    func requireConvertedAudio(ofBook bookID: UUID) async throws {
        guard let book = bookByID(bookID) else { return }
        if !oggConversion.isConverting(bookID) {
            let found = await OffMainWork.run {
                Self.oggFiles(of: book, holding: ImportAudioConverter.mustBeConverted, access: .live)
            }
            guard found?.files.isEmpty == false else { return }
        }
        throw askForConversion(ofBook: bookID)
    }

    // MARK: One Book

    /// Converts to AAC the files of the book `bookID` that `mustConvert`
    /// accepts, the Ogg ones unless told otherwise, and commits them, as one
    /// step for the book (B06). Call it only from a conversion in line
    /// (`OggConversionProgress.enqueue`), so one book converts at a time.
    ///
    /// Every such file of the book is converted beside it, under a hidden
    /// name the reader never lists, and checked. Then, in one block on the
    /// manifest sessions' queue, so no look at a manifest comes between
    /// (FR18): each file takes its final name, the tracks are renamed in
    /// the book's manifest, and its record's content index names the .m4a
    /// files, the order and lengths of its tracks unchanged, so its
    /// positions, bookmarks, and skips stay exactly as they are. The library
    /// row and any open reader follow (`commitManifestEdit`). Only then do
    /// the files they were made from go, deleted or kept as an import does
    /// (`retireSources(of:from:book:unchangedSince:)`). A single file's book takes the .m4a
    /// as its file, as a save in the audio editor does. A conversion stopped
    /// before the commit leaves the book as it was, and the files it left are
    /// removed when the book is converted again; what a stop during the commit
    /// leaves is settled at the next launch (`AudioConversionJournal`).
    ///
    /// A file with one of MPEG-4's names keeps it instead (B88): its
    /// converted file takes its place, so nothing about the book changes
    /// (`commitReplacements(_:of:in:unchangedSince:)`).
    ///
    /// Before converting, the disk must hold the book's converted copy plus
    /// the import's one-gigabyte reserve; a book that doesn't fit, and one
    /// whose files are only in the cloud, waits. Nothing is downloaded.
    /// One `OGG_CONVERTED` line in the debug log counts a book converted:
    /// its tracks, the minutes taken, and its bytes before and after.
    func convertOggBookAudio(
        ofBook bookID: UUID,
        holding mustConvert: @escaping @Sendable (URL) -> Bool = ImportAudioConverter.isOgg, // lint-ok: the pass at launch converts Ogg books, the one format converted at import before October 18
        access: MaintenanceFileAccess = .live
    ) async -> OggBookConversionResult {
        // A removal of the book's download whose last look has said yes ends
        // first (FR46), so no file going is read or written.
        await booksBeingFreed.waitUntilFreed([bookID])
        guard let book = bookByID(bookID), book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return .noOggAudio }
        settleStoppedConversions(ofBook: bookID, access: access)
        let started = Date()
        let search = await OffMainWork.run { Self.oggFiles(of: book, holding: mustConvert, access: access) }
        guard let search else { return await wait(.inCloud, for: book) }
        let found = search.files
        guard !found.isEmpty else { return .noOggAudio }
        let keepingNames = found.filter(NeroChapterReader.mayHoldChapterList)
        let takingNames = found.filter { !NeroChapterReader.mayHoldChapterList($0) }

        let bookURL = URL(fileURLWithPath: book.filePath)
        let isFolder = search.isFolder
        // A folder book's commit reads its saved index (`commitTracks`). It
        // is read here first, with the same call, so a book whose index the
        // commit would refuse waits before any minutes of conversion are
        // spent: nothing is converted and no hidden file is made (REV17a).
        if isFolder, !takingNames.isEmpty {
            do {
                try await OffMainWork.runThrowing { _ = try BookContentAnalysisService.load(book: book) }
            } catch {
                return await wait(.failed(Self.loggable(error)), for: book)
            }
        }
        let container = isFolder ? bookURL : bookURL.deletingLastPathComponent()
        let tool = oggConversion.tool
        let estimate = await book.withAsyncBookLogging { await ImportAudioConverter.estimatedSize(of: found, using: tool.info) }
        let needed = estimate + ArchiveLimits.standard.freeSpaceReserve
        if let free = ArchiveLimits.volumeFreeSpace(at: container), free < needed {
            return await wait(.space(needed: needed, free: free), for: book)
        }

        guard !Task.isCancelled else { return .cancelled }
        oggConversion.begin(bookID: bookID, title: book.title, tracks: found.count)
        let following = followConversion(of: found, expecting: needed - ArchiveLimits.standard.freeSpaceReserve)
        var isConverted = false
        defer {
            following.cancel()
            // What came of this book is told next, in its own words.
            endWaitIfConversionStoodStill(endOf: bookID)
            oggConversion.end(bookID: bookID, isConverted: isConverted)
        }
        let progress = oggConversion
        let stamps = await OffMainWork.run { () -> [URL: AudioConversionJournal.Source] in
            ImportAudioConverter.removeLeftovers(in: container)
            return found.reduce(into: [:]) { $0[$1] = AudioConversionJournal.Source(of: $1) }
        }
        var renamed: [ImportAudioConverter.Conversion] = []
        var replaced: [ImportAudioConverter.Conversion] = []
        do {
            try await book.withAsyncBookLogging {
                renamed = try await ImportAudioConverter.convertEach(takingNames, naming: false, using: tool) { done in
                    Task { @MainActor in progress.reach(done) }
                }
                replaced = try await ImportAudioConverter.convertEach(
                    keepingNames, naming: false, using: tool, keepingChapters: true
                ) { done in
                    Task { @MainActor in progress.reach(takingNames.count + done) }
                }
            }
            // The files these were made from go next, and may be the only copies.
            (renamed, replaced) = try await OffMainWork.runThrowing { [renamed, replaced] in
                (try renamed.map { try $0.readyToCommit() }, try replaced.map { try $0.readyToCommit() })
            }
            // The last moment to cancel: what follows changes the book, and is finished.
            try Task.checkCancellation()
        } catch {
            ImportAudioConverter.discard(renamed + replaced)
            guard !Task.isCancelled else {
                DiagnosticLog.event(.storage, "OGG_CONVERSION_CANCELLED: \(book.diagnosticTitle)")
                return .cancelled
            }
            return await wait(.failed(Self.loggable(error)), for: book)
        }

        // What replaced a file meanwhile was not converted, and must not go.
        guard await OffMainWork.run({ Self.areUnchanged(found, since: stamps) }) else {
            ImportAudioConverter.discard(renamed + replaced)
            return await wait(.bookChanged, for: book)
        }
        // An edit saved in Edit Text and not taken yet goes into the transcript before that follows the audio. The
        // session then goes on from the converted book's transcript, or the listener's next save would be refused (B509).
        let editor = bookTextEditor(), wasEditing = await editor.pauseEditing(of: bookByID(bookID) ?? book)
        var committed = OggBookConversionResult.noOggAudio
        if !renamed.isEmpty {
            // Noted until only one of each two files is left: TextMouth may end before that (FU107).
            let journal = await OffMainWork.run { [renamed] in
                AudioConversionJournal.begin(
                    for: bookID, renamed, in: container, sources: stamps,
                    folder: book.home.localFolder(MachineLocalPaths.conversionJournals)
                )
            }
            committed = isFolder
                ? await commitConvertedTracks(renamed, of: book, folder: bookURL, unchangedSince: stamps)
                : await commitConvertedFile(renamed, of: book, unchangedSince: stamps)
            await OffMainWork.run { journal?.finishIfDone(in: container) }
            // The files that keep their names may still fail (FU107).
            if committed.isConverted { oggConversion.noteChange(of: bookID) }
        }
        if case .waiting = committed {
            ImportAudioConverter.discard(replaced)
        } else if !replaced.isEmpty {
            committed = await commitReplacements(replaced, of: book, in: container, unchangedSince: stamps)
        }
        if wasEditing, let row = bookByID(bookID) { await editor.resumeEditing(of: row) }
        if case let .waiting(wait) = committed { return await self.wait(wait, for: book) }
        isConverted = true
        let conversions = renamed + replaced
        let before = conversions.reduce(0) { $0 + $1.bytesBefore }
        let after = conversions.reduce(0) { $0 + $1.bytesAfter }
        DiagnosticLog.event(
            .storage,
            "OGG_CONVERTED: \(book.diagnosticTitle): \(conversions.count) track(s) in "
                + String(format: "%.1f", Date().timeIntervalSince(started) / 60)
                + " minute(s), \(before) bytes before, \(after) bytes after"
        )
        return .converted(tracks: conversions.count, notice: Self.notice(of: conversions, isEpisode: book.feedLink != nil))
    }

    /// What the listener is told of `conversions`, a book's files: which lack
    /// sound, and that their originals stay in the package
    /// (`originalsToKeep(of:)`), which a feed's episode's don't. Nil when all
    /// have all of theirs.
    private static func notice(of conversions: [ImportAudioConverter.Conversion], isEpisode: Bool) -> String? {
        guard let lost = FileImportService.partlyDecodedNotice(of: conversions) else { return nil }
        return isEpisode ? lost : SentenceWording.joined([lost, FFmpegImportWording.originalKeptInBook])
    }

    /// Every source must still have its identity, size and time. Two
    /// unsuccessful looks at a file cannot establish that it is unchanged.
    nonisolated private static func areUnchanged(_ files: [URL], since stamps: [URL: AudioConversionJournal.Source]) -> Bool {
        files.allSatisfy { file in
            guard let before = stamps[file] else { return false }
            return AudioConversionJournal.Source(of: file) == before
        }
    }

    /// Follows the conversion under way of `sources`, the files of a book,
    /// until it is cancelled: every few seconds, how much of the `expected`
    /// bytes is written, without which a book of one long file would show
    /// nothing until its end, and whether TextMouth stood still meanwhile.
    private func followConversion(of sources: [URL], expecting expected: Int64) -> Task<Void, Never> {
        let progress = oggConversion
        let folders = Set(sources.map { $0.deletingLastPathComponent() })
        return Task { [weak self] in
            while true {
                try? await Task.sleep(for: progress.lookInterval)
                guard !Task.isCancelled else { return }
                self?.endWaitIfConversionStoodStill()
                let written = await OffMainWork.run { Self.convertedBytes(in: folders) }
                // The next book may be under way by now.
                guard !Task.isCancelled else { return }
                progress.reach(bytes: written, of: expected)
            }
        }
    }

    /// The bytes of the converted files that wait in `folders` under their
    /// hidden names, whole or still being written.
    nonisolated private static func convertedBytes(in folders: Set<URL>) -> Int64 {
        folders.reduce(0) { total, folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.filter { $0.hasPrefix(".") && $0.hasSuffix(ImportAudioConverter.temporarySuffix) }.reduce(total) {
                $0 + ImportAudioConverter.fileSize(of: folder.appendingPathComponent($1))
            }
        }
    }

    /// Ends the wait of the reader that waits when TextMouth could not run for
    /// a while: its book doesn't start by itself any more, and the listener
    /// hears so, unless the conversion of that very book, `endedBookID`, has
    /// ended, which is told of by itself.
    private func endWaitIfConversionStoodStill(endOf endedBookID: UUID? = nil) {
        guard let bookID = oggConversion.endWaitIfItStoodStill(), let book = bookByID(bookID) else { return }
        DiagnosticLog.event(.storage, "OGG_CONVERSION_STOOD_STILL: \(book.diagnosticTitle)")
        guard bookID != endedBookID else { return }
        tellOfImport(OggConversionWording.stoodStill(title: book.title))
    }

    /// Commits the converted tracks of `book`, a book of tracks in
    /// `folder`, as `convertOggBookAudio(ofBook:holding:access:)` describes: named,
    /// renamed in the manifest, and in the record, on the manifest sessions'
    /// queue; then the row and the open readers; then the old files retired.
    private func commitConvertedTracks(
        _ conversions: [ImportAudioConverter.Conversion],
        of book: Book,
        folder: URL,
        unchangedSince stamps: [URL: AudioConversionJournal.Source]
    ) async -> OggBookConversionResult {
        let sessions = BookManifestEditSessions.shared
        let result = await OffMainWork.run(on: sessions.queue) {
            Result { try Self.commitTracks(conversions, of: book, folder: folder) }
        }
        let edit: BookManifestEdit
        let named: [ImportAudioConverter.Conversion]
        switch result {
        case let .success(committed?):
            (edit, named) = committed
        case .success(nil):
            return .waiting(.bookChanged)
        case let .failure(error):
            return .waiting(.failed(Self.loggable(error)))
        }
        publishConvertedTracks(edit)
        await retireSources(of: named, from: folder, book: book, unchangedSince: stamps)
        return .converted(tracks: conversions.count)
    }

    /// The folder's own path did not change, so a row update alone cannot
    /// tell a second reader the new names. Send the same index before the
    /// old tracks go, keeping each reader's own title, places and bookmarks.
    func publishConvertedTracks(_ edit: BookManifestEdit) {
        commitManifestEdit(edit)
        // Delivery can synchronously save a reader's place back into the library.
        let others = rowsSharingContent(of: edit.committed).map { library.books[$0] }
        for other in others {
            bookUpdates.tracksRearranged(bookID: other.id, by: BookManifestEdit(
                committed: other, index: edit.index, pauses: edit.pauses,
                transcript: edit.transcript, title: nil, author: nil
            ))
        }
    }

    /// Which of the files `book` had stay in its package once they are
    /// converted: all of them when Settings asks for that, as at an import,
    /// and always one whose sound or chapters could not all be taken, since the
    /// book may hold the only copy. A feed's episode can be downloaded again.
    private func originalsToKeep(of book: Book) -> @Sendable (ImportAudioConverter.Conversion) -> Bool {
        let keepsAll = FileImportService.keepsOriginalsOfConvertedAudio(feedLink: book.feedLink)
        let isEpisode = book.feedLink != nil
        return { keepsAll || ($0.isIncomplete && !isEpisode) }
    }

    /// Takes the files `conversions` were made from, in the folder `base` of
    /// `book`, out of the way as an import does, now that the book plays
    /// their converted ones, which have their final names: kept in its
    /// package (`originalsToKeep(of:)`), else deleted. Either way each is
    /// gone from its place, so a sync takes it from the listener's other
    /// devices as well. Check the original once more after saving the
    /// book, since a different file could have arrived during those writes.
    private func retireSources(
        of conversions: [ImportAudioConverter.Conversion], from base: URL, book: Book,
        unchangedSince stamps: [URL: AudioConversionJournal.Source]
    ) async {
        let keepsOriginal = originalsToKeep(of: book)
        let package = book.tmbDirectory
        await OffMainWork.run {
            // Each on its own, so one that can't go keeps no other.
            for conversion in conversions where Self.areUnchanged([conversion.source], since: stamps) {
                try? FileImportService.retireSource(
                    of: conversion, from: base, inPackage: package, keepingOriginal: keepsOriginal(conversion)
                )
            }
        }
    }

    /// Commits the converted files of `book` that take their sources' places
    /// in the folder `base`, each under the name its source has (B88). The
    /// book's row, record, and manifest, and the places in it, stay as they
    /// are, and an open reader plays the new files from its next Play. A
    /// transcript of the book goes on being its transcript.
    /// - Parameter stamps: Each source's identity, size and time before it was
    ///   converted: a book whose file changed since is left as it is.
    private func commitReplacements(
        _ conversions: [ImportAudioConverter.Conversion],
        of book: Book,
        in base: URL,
        unchangedSince stamps: [URL: AudioConversionJournal.Source]
    ) async -> OggBookConversionResult {
        // The book may have moved or left the library while it converted.
        guard bookByID(book.id)?.filePath == book.filePath else {
            ImportAudioConverter.discard(conversions)
            return .waiting(.bookChanged)
        }
        let keepsOriginal = originalsToKeep(of: book)
        do {
            let (text, failure) = try await OffMainWork.runThrowing {
                try StorageBoundary.shared.perform(.audioEditing) { _ in
                    try Self.replaceSources(
                        of: conversions, in: base, book: book, unchangedSince: stamps, keepsOriginal: keepsOriginal
                    )
                }
            }
            if let text { bookUpdates.transcriptReplaced(bookID: book.id, with: text) }
            if let failure { throw failure }
            return .converted(tracks: conversions.count)
        } catch {
            ImportAudioConverter.discard(conversions)
            guard !(error is SourceChanged) else { return .waiting(.bookChanged) }
            // The files before the one that failed are converted (FU107).
            let isWhole = await OffMainWork.run { Self.areUnchanged(conversions.map(\.source), since: stamps) }
            if !isWhole { oggConversion.noteChange(of: book.id) }
            return .waiting(.failed(Self.loggable(error)))
        }
    }

    /// Thrown when a file changed while it was converted.
    private struct SourceChanged: Error {}

    /// The storage work of `commitReplacements(_:of:in:unchangedSince:)`,
    /// whose parameters it takes.
    /// - Returns: The text of the book's transcript, saved again for the
    ///   files as they are now; nil when it has none to keep. With it, the
    ///   file system's error that kept a file, and those after it, from
    ///   being replaced.
    /// - Throws: `SourceChanged`, with nothing replaced.
    nonisolated private static func replaceSources(
        of conversions: [ImportAudioConverter.Conversion],
        in base: URL,
        book: Book,
        unchangedSince stamps: [URL: AudioConversionJournal.Source],
        keepsOriginal: (ImportAudioConverter.Conversion) -> Bool
    ) throws -> (transcript: TranscriptText?, failure: Error?) {
        // Again: whatever held the storage until now may have changed one.
        guard areUnchanged(conversions.map(\.source), since: stamps) else { throw SourceChanged() }
        var placed = conversions
        var failure: Error?
        makeWritable(conversions.map(\.source), of: book)
        do {
            try ImportAudioConverter.replaceSources(
                of: conversions, from: base, inPackage: book.tmbDirectory, keepsOriginal: keepsOriginal
            )
        } catch {
            // The files before the one that failed are converted, and the transcript follows those alone (FU107): one
            // that fits only some of its files would be out of use for good.
            failure = error
            placed = conversions.filter { !areUnchanged([$0.source], since: stamps) }
        }
        return (TranscriptStore.follow(placed, in: base, renaming: false, of: book)?.text, failure)
    }

    /// The commit's block on the manifest sessions' queue: `conversions`,
    /// under their hidden names beside `book`'s tracks in `folder`, take
    /// their final names, the manifest and the record's content index
    /// rename them, and the edit an open reader takes is returned. Should
    /// any step fail, restore the saved index and the manifest's names
    /// before removing the converted files. Once the record names them,
    /// the book's transcript and edits follow (`haveKeptDataFollow`).
    /// - Returns: The edit, and the conversions with their final names; nil
    ///   when the record could not take it now (it is only in the cloud, or
    ///   the book moved meanwhile).
    nonisolated static func commitTracks(
        _ conversions: [ImportAudioConverter.Conversion],
        of book: Book,
        folder: URL,
        save: (Book, BookContentIndex) throws -> Book? = { book, index in
            try LibraryPersistenceService.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil)
        }
    ) throws -> (edit: BookManifestEdit, named: [ImportAudioConverter.Conversion])? {
        // The index as the book plays it now, read before any file is
        // named, so it names the Ogg files.
        let current: BookContentIndex
        do {
            current = try BookContentAnalysisService.load(book: book).index
        } catch {
            // Nothing is named yet: the hidden converted files go, so a
            // failed commit leaves no gigabytes behind (REV17a).
            ImportAudioConverter.discard(conversions)
            throw error
        }
        var named: [ImportAudioConverter.Conversion] = []
        do {
            for conversion in conversions {
                named.append(try ImportAudioConverter.givingFinalName(conversion))
            }
        } catch {
            ImportAudioConverter.discard(named + conversions.dropFirst(named.count))
            throw error
        }
        let renames = Dictionary(
            named.map { (AudioBookParser.relativeName(of: $0.source, in: folder), AudioBookParser.relativeName(of: $0.converted, in: folder)) },
            uniquingKeysWith: { first, _ in first }
        )
        // The index is written before the record, which a full disk can still refuse. No load would doubt an index that
        // names files which are gone, and the book would play nothing.
        let indexBefore = PackageFileBeforeInstall(TextMouthPaths.contentIndexPath(in: book.tmbDirectory))
        /// The index decides which tracks the book plays. Restore it first,
        /// then the manifest. The journal checks that index at launch.
        /// If either still names the new files, leave both sets for that
        /// recovery. A full disk can stop the undo itself (B315).
        func undo() {
            PackageFileBeforeInstall.putBack(
                [(indexBefore, FileStamp(of: indexBefore.url))],
                of: book,
                after: "the conversion", // l10n: no (written to the debug log)
                logTag: "OGG_CONVERSION_NOT_UNDONE"
            )
            let restored = PackageFileBeforeInstall(indexBefore.url)
            guard indexBefore.isKept, restored.isKept, indexBefore.keptBytes == restored.keptBytes,
                  (try? ImportAudioConverter.renameTracks(of: named.map(\.reversed), inManifestOf: folder, bookID: book.id)) == true else {
                DiagnosticLog.event(.storage, "OGG_CONVERSION_NOT_UNDONE: \(book.diagnosticTitle): kept both sets of tracks")
                return
            }
            ImportAudioConverter.discard(named)
        }
        // A manifest midway through an edit cannot follow the new names.
        // Its change is atomic. Until it succeeds neither file has changed,
        // and only our new tracks need removing.
        do {
            guard try ImportAudioConverter.renameTracks(of: named, inManifestOf: folder, bookID: book.id) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            ImportAudioConverter.discard(named)
            throw error
        }
        do {
            var index = current.renamingAudioFiles(renames)
            // The text of a transcript deleted since the index was read doesn't come back with it.
            if !TranscriptStore.hasTranscript(of: book) { index.transcript = nil }
            guard let committed = try save(book, index) else {
                undo()
                return nil
            }
            let shown = haveKeptDataFollow(named, of: committed, in: folder)
            let edit = BookManifestEdit(
                committed: shown?.recordedBook ?? committed,
                index: shown?.index ?? index,
                pauses: ChapterPauses.betweenTracks(of: index, inAudioFolder: folder),
                transcript: shown?.text,
                title: nil,
                author: nil
            )
            return (edit, named)
        } catch {
            undo()
            throw error
        }
    }

    /// Has what the package of `book` keeps of its audio by name follow the
    /// files of `conversions`, in the folder `base`, to their new names: the
    /// audio editor's edits and markers, and the transcript
    /// (`TranscriptStore.follow(_:in:renaming:of:hasher:)`), each as it is now. The
    /// sound is the same, so both still fit it. What can't follow stays as it
    /// is, with a line in the debug log.
    /// - Returns: The transcript as it is saved now; nil without one.
    nonisolated private static func haveKeptDataFollow(
        _ conversions: [ImportAudioConverter.Conversion],
        of book: Book,
        in base: URL
    ) -> TranscriptInstallation? {
        let package = book.tmbDirectory
        do {
            try StorageBoundary.shared.perform(.audioEditing) { _ in
                try AudioEditHistoryStore.update(package: package, bookFile: book.fileInPackage) { history in
                    for conversion in conversions {
                        guard let old = AudioEditPackage.path(of: conversion.source, in: package),
                              let new = AudioEditPackage.path(of: conversion.converted, in: package) else { continue }
                        history.renameFile(old, to: new)
                    }
                }
            }
        } catch {
            DiagnosticLog.event(
                .storage,
                "AUDIO_EDITS_LEFT_BEHIND: \(book.diagnosticTitle): its audio was converted, and its edits could not follow: "
                    + loggable(error, for: book)
            )
        }
        return TranscriptStore.follow(conversions, in: base, renaming: true, of: book)
    }

    /// Commits the converted file of `book`, a book of one file: the
    /// file takes its final name and is read as the reader will, then the
    /// row and the record name it, as a save in the audio editor does, the
    /// book's transcript and edits follow it (`haveKeptDataFollow`), and the
    /// old file is retired. An open reader follows the row's new path.
    private func commitConvertedFile(
        _ conversions: [ImportAudioConverter.Conversion], of book: Book,
        unchangedSince stamps: [URL: AudioConversionJournal.Source]
    ) async -> OggBookConversionResult {
        guard let conversion = conversions.first else { return .noOggAudio }
        let folder = conversion.source.deletingLastPathComponent()
        let analyzed: (named: ImportAudioConverter.Conversion, index: BookContentIndex)
        do {
            analyzed = try await OffMainWork.runThrowing {
                let named = try ImportAudioConverter.givingFinalName(conversion)
                do {
                    var renamed = book
                    renamed.filePath = named.converted.path
                    let index = try BookContentAnalysisService.analyzeAudio(book: renamed, url: named.converted).index
                    return (named, index)
                } catch {
                    ImportAudioConverter.discard([named])
                    throw error
                }
            }
        } catch {
            ImportAudioConverter.discard([conversion])
            return .waiting(.failed(Self.loggable(error)))
        }
        // The book may have moved or left the library while it converted. A move under way ends first, since the
        // row tells the book's new place only then: its transcript and edits, which follow the file to its new
        // name, would be looked for at the old one.
        while StorageBoundary.shared.heldFor != nil {
            await StorageBoundary.shared.waitForRelease(after: StorageBoundary.shared.releases)
        }
        guard let row = libraryBookIndex(book.id),
              library.books[row].filePath == book.filePath else {
            ImportAudioConverter.discard([analyzed.named])
            return .waiting(.bookChanged)
        }
        library.books[row].filePath = analyzed.named.converted.path
        library.books[row].applyContentAnalysis(analyzed.index, cacheFormatVersion: nil)
        haveSharingBooksFollow(book, toFile: analyzed.named.converted.path, index: analyzed.index)
        let updated = library.books[row]
        // The two writes can fail independently. If either still names
        // the source, keep both files for the journal to settle at launch.
        home.saveRecordNow(updated, index: analyzed.index)
        let isSaved = home.saveAndWait(library)
        let (text, recordedName) = await OffMainWork.run {
            let text = Self.haveKeptDataFollow([analyzed.named], of: updated, in: folder)?.text
            return (text, StoredBookRecord.sourceName(in: updated.tmbDirectory))
        }
        if let text { bookUpdates.transcriptReplaced(bookID: book.id, with: text) }
        if isSaved, recordedName == analyzed.named.converted.lastPathComponent {
            await retireSources(of: [analyzed.named], from: folder, book: updated, unchangedSince: stamps)
        }
        return .converted(tracks: 1)
    }

    /// Logs that `book` waits, for `wait`, and says so. A book that fails is
    /// tried again only when somebody asks for it, or at the next launch
    /// (B09). One that moved or left the library meanwhile took along the
    /// files the converter was at, so it hasn't failed: it only changed.
    private func wait(_ wait: OggConversionWait, for book: Book) async -> OggBookConversionResult {
        var wait = wait
        if case .failed = wait {
            // A move under way ends first: the book's row says where it is then.
            await StorageBoundary.shared.waitForRelease(after: StorageBoundary.shared.releases)
            if bookByID(book.id)?.filePath != book.filePath { wait = .bookChanged }
        }
        DiagnosticLog.event(.storage, wait.logLine(for: book))
        return .waiting(wait)
    }

    /// The files of a book to convert, and whether it is a folder of tracks.
    struct OggFilesFound: Sendable {
        /// The files, in Finder's order; empty for a book without any.
        let files: [URL]
        /// Whether the book is a folder of tracks, rather than one file.
        let isFolder: Bool
    }

    /// The files `book` plays that `mustConvert` accepts, found off the main
    /// thread by the reader's rules: its one file, or tracks of its folder, in
    /// Finder's order; none for a book without any. Nil when its folder or
    /// any of those files is only in the cloud, so the book waits.
    nonisolated static func oggFiles(
        of book: Book,
        holding mustConvert: (URL) -> Bool,
        access: MaintenanceFileAccess
    ) -> OggFilesFound? {
        let url = URL(fileURLWithPath: book.filePath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return OggFilesFound(files: [], isFolder: false)
        }
        guard isDirectory.boolValue else {
            guard mustConvert(url) else { return OggFilesFound(files: [], isFolder: false) }
            return access.isDataless(url) ? nil : OggFilesFound(files: [url], isFolder: false)
        }
        guard !access.isDataless(url) else { return nil }
        let files = ImportAudioConverter.tracks(in: url, scan: .package, where: mustConvert)
        return files.contains(where: access.isDataless) ? nil : OggFilesFound(files: files, isFolder: true)
    }

    /// `error` as the debug log may give it: a conversion's own words, which
    /// name files, never paths, or else only its domain and code, which is
    /// all there is of a book the log may not name.
    nonisolated static func loggable(_ error: Error, for book: Book? = nil) -> String {
        if book?.opaqueLogTag != nil { return error.logSummary }
        if let failure = error as? ImportAudioConverter.Failure, let words = failure.errorDescription { return words }
        return error.logSummary
    }
}

// MARK: - The Transcript of a Converted Book

extension ImportAudioConverter.Conversion {
    /// This conversion with its converted file whole on the disk, and with
    /// the fingerprints of both its files, for a transcript to follow. That
    /// reads both whole, a second or more for a long book, so it comes before
    /// the book changes: whichever transcript the book has at the commit then
    /// follows at once, and a stop can hardly come between the book's record
    /// and the transcript. A file that can't be read leaves both out.
    func readyToCommit() throws -> ImportAudioConverter.Conversion {
        try SavedFile.flushToDisk(converted)
        var ready = self
        if let before = FileFingerprint(of: source, hasher: .md5), let after = FileFingerprint(of: converted, hasher: .md5) {
            ready.fingerprints = Fingerprints(source: before, converted: after)
        }
        return ready
    }
}

extension Transcript {
    /// This transcript as it is to describe the converted files of
    /// `conversions`, which hold the sound of the files in the folder `base`
    /// that they were made from; nil when it describes none of them, neither
    /// as it was converted nor as it is now.
    /// - Parameter renaming: Whether each converted file has its own final
    ///   name; else it has taken its source's.
    func following(_ conversions: [ImportAudioConverter.Conversion], in base: URL, renaming: Bool) -> Transcript? {
        var transcript = self
        var follows = false
        for conversion in conversions {
            guard let fingerprints = conversion.fingerprints else { continue }
            let before = AudioBookParser.relativeName(of: conversion.source, in: base)
            let now = renaming ? AudioBookParser.relativeName(of: conversion.converted, in: base) : before
            guard let file = transcript.files.firstIndex(where: {
                $0.path == before && fingerprints.source.fitsTranscript(of: $0.fingerprint)
                    || $0.path == now && fingerprints.converted.fitsTranscript(of: $0.fingerprint)
            }) else { continue }
            transcript.files[file].path = now
            transcript.files[file].fingerprint = fingerprints.converted
            follows = true
        }
        return follows ? transcript : nil
    }
}

extension TranscriptStore {
    /// Has the transcript of `book` describe the converted files of
    /// `conversions`, now that they are the book's, and returns what it saved
    /// (`Transcript.following(_:in:renaming:)`, whose parameters it takes).
    ///
    /// The transcript is read here, at the last moment, and only that very
    /// one is replaced (`Revision`, B474): an edit, a cleanup, a new
    /// transcription or a sync that was saved while the audio was converted,
    /// or even while this is written, is what the converted book goes on with
    /// (B509). One deleted meanwhile stays deleted. The copy that Undo
    /// Cleanup puts back follows as well.
    ///
    /// Nil when there is nothing to follow, or when it can't all be saved,
    /// which the debug log tells. The next open of the book writes the text
    /// and its index from a transcript that followed; one that could not, as
    /// when it is only in the cloud, leaves the book saying that its audio
    /// changed since it was transcribed.
    static func follow(
        _ conversions: [ImportAudioConverter.Conversion],
        in base: URL,
        renaming: Bool,
        of book: Book,
        hasher: FingerprintHasher = .md5
    ) -> TranscriptInstallation? {
        /// Has the transcript in the file at `url` follow, in the place of itself alone; nil when none there has to.
        func follow(at url: URL, of book: Book) throws -> (transcript: Transcript, revision: Revision)? {
            guard let kept = PackageFileBeforeInstall(url).keptFile,
                  let transcript = (try? decoded(kept.bytes))?.following(conversions, in: base, renaming: renaming),
                  transcript.validationFailure() == nil else { return nil }
            let bytes = try encoded(transcript)
            guard try installText(bytes, replacing: kept, for: book, at: url) != nil else { throw OutsideTranscriptError.changedMeanwhile }
            return (transcript, Revision(bytes))
        }
        /// Has the transcript as it is now follow, then the book's text and record, which a full disk may still refuse.
        func followOnce(of book: Book) throws -> TranscriptInstallation? {
            guard let now = try follow(at: TextMouthPaths.transcriptPath(in: book.tmbDirectory), of: book) else { return nil }
            _ = try follow(at: TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory), of: book)
            return try install(now.transcript, for: book, reviewed: now.revision, fillsEmptyPlace: false, hasher: hasher)
        }
        let boundary = StorageBoundary.shared
        do {
            return try boundary.perform(.textExtraction) { _ in
                let book = boundary.rebasedToCurrent(book)
                // Each refusal means that somebody saved another one just then. Nobody does that ten times running, but
                // a file that no exchange accepts would be refused for ever.
                for _ in 1..<10 {
                    do { return try followOnce(of: book) } catch OutsideTranscriptError.changedMeanwhile { continue }
                }
                return try followOnce(of: book)
            }
        } catch {
            DiagnosticLog.event(
                .storage,
                "TRANSCRIPT_LEFT_BEHIND: \(book.diagnosticTitle): its audio was converted, and its transcript could not follow: "
                    + LibraryViewModel.loggable(error, for: book)
            )
            return nil
        }
    }
}

// MARK: - Renamed Files

extension ImportAudioConverter.Conversion {
    /// This conversion the other way round, from its converted file back to
    /// its source, to put a manifest's names back.
    var reversed: ImportAudioConverter.Conversion {
        ImportAudioConverter.Conversion(
            source: converted,
            converted: source,
            duration: duration,
            secondsTaken: secondsTaken,
            bytesBefore: bytesAfter,
            bytesAfter: bytesBefore,
            bitRate: bitRate
        )
    }
}

extension BookContentIndex {
    /// This index with every audio file `names` maps renamed, each chapter's
    /// and each of its clips', paths relative to the book's audio folder
    /// (B06). Nothing else changes: a book whose tracks were converted
    /// keeps their order and lengths, so its chapters, headings, and the
    /// places saved in them stay as they are.
    func renamingAudioFiles(_ names: [String: String]) -> BookContentIndex {
        var renamed = self
        for chapter in renamed.chapters.indices {
            guard var audio = renamed.chapters[chapter].audio else { continue }
            if let path = audio.relativeFilePath, let new = names[path] {
                audio.relativeFilePath = new
            }
            audio.clips = audio.clips?.map { clip in
                var clip = clip
                if let path = clip.relativeFilePath, let new = names[path] {
                    clip.relativeFilePath = new
                }
                return clip
            }
            renamed.chapters[chapter].audio = audio
        }
        return renamed
    }
}
