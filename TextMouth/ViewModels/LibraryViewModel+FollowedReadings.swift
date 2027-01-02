import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Library Follows the Switches of a Reading (FR58, DR15, DR16)

/// Changing "Say column names before cells" (`SpreadsheetPreferences.namesColumns`)
/// reads the spreadsheets already in the library again, and then the other
/// books that have such tables (`BookTableReading`, FR25), one after another,
/// each as Book Settings' own choices read a book again
/// (`readTextAgain`): its places go with their cells (`TableCellMap`), a
/// reader that has it open shows the new text, and a stop half-way is undone
/// at the next launch. A new book is read as the switch says when it
/// is added.
///
/// Changing "Read headers and footers", "Read comments" or "Read slide numbers"
/// (`DocumentPreferences`) does the same for the library's documents, whose
/// places go with their words (`PlaceRelocator`).
extension LibraryViewModel {
    /// Follows the switches in `preferences` from now on, wherever one is
    /// changed, in Settings or in config.json. A change made while TextMouth
    /// was closed, and what an earlier pass left, wait for the launch's own
    /// maintenance to end (`startupMaintenanceDidEnd()`).
    func observeReadingSwitches(in preferences: UserDefaults = TextMouthRuntime.current.preferences) {
        observeColumnNamesSwitch(in: preferences)
        documentSwitchesObserver = PreferenceObserver(keys: MarginReading.switches.map(\.key), in: preferences) { [weak self] _ in
            self?.followDocumentSwitches(in: preferences)
        }
    }

    /// Follows "Say column names before cells" in `preferences` from now on.
    func observeColumnNamesSwitch(in preferences: UserDefaults = TextMouthRuntime.current.preferences) {
        columnNamesObserver = PreferenceObserver(keys: TableReading.switches.map(\.key), in: preferences) { [weak self] _ in
            self?.followColumnNamesSwitch(in: preferences)
        }
    }

    /// Has the tables of every book of the library, the spreadsheets first,
    /// read as the switch in `preferences` now says, in the background
    /// (`follow(_:in:atLaunch:access:)`), and then says once what that did.
    /// Nothing begins while a pass runs, which sees the change by itself
    /// between two books.
    func followColumnNamesSwitch(
        in preferences: UserDefaults = TextMouthRuntime.current.preferences,
        atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) {
        guard columnNamesPass == nil else { return }
        // A workbook can follow both switches. Wait for the pass that
        // already exists, never one started later that may wait for us.
        let earlier = documentSwitchesPass
        columnNamesPass = Task {
            defer { columnNamesPass = nil }
            await earlier?.value
            // Turned while either kind is read, the switch is followed by
            // both, and only the last of what each came to is told.
            var isLaunchLook = atLaunch
            var sheets: Followed?, others: Followed?
            while true {
                let nowSheets = await follow(TableReading.self, in: preferences, atLaunch: isLaunchLook, access: access)
                let nowOthers = await follow(BookTableReading.self, in: preferences, atLaunch: isLaunchLook, access: access)
                guard nowSheets != nil || nowOthers != nil else { break }
                sheets = nowSheets ?? sheets
                others = nowOthers ?? others
                isLaunchLook = false
            }
            announce([sheets, others])
        }
    }

    /// Has every document of the library read as the switches in
    /// `preferences` now say, the same way. Take the two passes in the
    /// order the listener asked for them, one book at a time.
    func followDocumentSwitches(
        in preferences: UserDefaults = TextMouthRuntime.current.preferences,
        atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) {
        guard documentSwitchesPass == nil else { return }
        let earlier = columnNamesPass
        documentSwitchesPass = Task {
            defer { documentSwitchesPass = nil }
            await earlier?.value
            announce([await follow(MarginReading.self, in: preferences, atLaunch: atLaunch, access: access)])
        }
    }

    /// What it came to that books of one kind followed their switches.
    private struct Followed {
        /// What the listener is told of it; nil for nothing.
        let outcome: String?
    }

    /// Says what following the switches came to, in one announcement.
    private func announce(_ followed: [Followed?]) {
        let outcomes = followed.compactMap { $0?.outcome }
        guard !outcomes.isEmpty else { return }
        VoiceOverAnnouncer.announce(SentenceWording.joined(outcomes))
    }

    /// Has every book of the library that `Reading` concerns read as its
    /// switches in `preferences` now say, when one changed since the library
    /// last followed them. While the library can't be used, the change is left
    /// to the next launch.
    /// - Parameters:
    ///   - atLaunch: Whether this is a launch's own look, which also tries
    ///     the books an earlier pass couldn't read, and has nothing to say,
    ///     since nobody has just turned a switch.
    ///   - access: How the books' files are reached (FR02).
    /// - Returns: What it came to; nil when there was nothing to do.
    private func follow<Reading: FollowedReading>(
        _ reading: Reading.Type, in preferences: UserDefaults, atLaunch: Bool, access: MaintenanceFileAccess
    ) async -> Followed? {
        var isLaunchLook = atLaunch
        var followed: Followed?
        while let pass = await nextPass(of: reading, in: preferences, takingWhatWaits: isLaunchLook) {
            followed = Followed(outcome: await readBooksAgain(pass, in: preferences, announcing: !isLaunchLook, access: access))
            isLaunchLook = false
        }
        return followed
    }

    /// What is to be read again now: every book that doesn't read as the
    /// switches say, when one changed since the library last followed them;
    /// what an earlier pass left, when `takingWhatWaits`; nil when there is
    /// nothing to do, or the library can't be used now.
    private func nextPass<Reading: FollowedReading>(
        of reading: Reading.Type, in preferences: UserDefaults, takingWhatWaits: Bool
    ) async -> ReadingProgress<Reading>? {
        guard indexRecovery == nil, dataDirectoryUnavailability == nil else { return nil }
        let chosen = Reading.chosen(in: preferences)
        let followed = Reading.progress.read(from: preferences)
        guard followed.reading != chosen else {
            return takingWhatWaits && !followed.waiting.isEmpty ? followed : nil
        }
        let books = library.libraryBooks.filter { Reading.concerns($0.format) && !$0.tmbDirectoryName.isEmpty }
        // A row that lost its reading takes its record's, a file each, which
        // is read off the main thread and never downloaded.
        return await OffMainWork.run {
            DatalessFiles.withoutDownloading {
                var pass = ReadingProgress(reading: chosen)
                for book in books { pass.consider(book, since: followed) }
                return pass
            }
        }
    }

    /// Reads the books of `pass` again, in order, and returns what the
    /// listener is to be told of it when `announcing`. What is left is on disk
    /// from before the first is read, so a quit in the middle leaves it to the
    /// next launch.
    private func readBooksAgain<Reading: FollowedReading>(
        _ pass: ReadingProgress<Reading>, in preferences: UserDefaults, announcing: Bool, access: MaintenanceFileAccess
    ) async -> String? {
        Reading.progress.write(pass, to: preferences)
        var changed = 0
        var kept = 0
        var waiting = 0
        var remaining = ReadingProgress(reading: pass.reading)
        for id in pass.waiting {
            let change = pass.changes[id]
            switch await readBookAgain(id, as: change?.to ?? pass.reading, replacing: change?.from, access: access) {
            case .changed: changed += 1
            case .kept: kept += 1
            // The next launch tries it again, as the listener is told, and
            // is the last to: no launch reads the same file for ever.
            case .refused where !announcing, .gone, .unconcerned: break
            case let step:
                if step != .unseen { waiting += 1 }
                remaining.waiting.append(id)
                remaining.changes[id] = change
            }
            // Turned again meanwhile: the next pass looks at every book
            // afresh, and says what the two did together.
            guard Reading.chosen(in: preferences) == pass.reading else { return nil }
        }
        Reading.progress.write(remaining, to: preferences)
        return announcing ? pass.reading.outcome(changed: changed, kept: kept, waiting: waiting) : nil
    }

    /// What became of one book in a pass.
    private enum FollowingStep {
        /// It reads as the switches say.
        case changed
        /// It stays as it is, for good: its text is the listener's own, or
        /// its file has a password. No pass reads a file over an edit (B12),
        /// and a protected book keeps no words around its places to find
        /// them by, nor a text to move them from (FR41).
        case kept
        /// It couldn't be read now, or the listener is editing its text.
        case waits
        /// Its file is damaged or gone, and would be refused again as it is.
        case refused
        /// It left the library or a newer reading superseded this change.
        case gone
        /// It stays as it is, having nothing that the switches concern, and
        /// the listener isn't told of it.
        case unconcerned
        /// Whether the switches concern it can't be told before its file is
        /// here. The next launch looks again, and the listener isn't told.
        case unseen
    }

    /// How to apply a switch to a book whose row records no reading.
    /// An interrupted save may already have written the package record.
    enum FirstSwitchReading: Sendable {
        case unopened
        case reread
        case kept
        case waits
    }

    /// Check the same files for a local switch and a choice from sync.
    /// A missing download cannot tell us whether a book has a password or
    /// the listener has edited it. Never stamp a new choice on an old text.
    nonisolated static func firstSwitchReading(of book: Book, access: MaintenanceFileAccess) -> FirstSwitchReading {
        guard access.fileInCloud(of: book, reading: .all) == nil else { return .waits }
        guard !book.isPasswordProtected else { return .kept }
        let state = book.ownStoredRecord()?.state
        guard state?.editedText == nil else { return .kept }
        if state?.cacheFormatVersion != nil || state?.textCacheFingerprint != nil { return .reread }
        // A place from an earlier device may have only an offset. Let
        // the first opening locate it in the original reading before
        // either sync or a local switch inserts words before it.
        guard book.placesWithoutAnchors == 0 else { return .waits }
        return .unopened
    }

    /// A synced "off" can be the first explicit choice for a document
    /// already read that way. The matching record and file stamps must
    /// confirm it before the row takes the choice without a new extraction.
    nonisolated static func documentAlreadyRead(_ book: Book, as reading: MarginReading) -> Bool {
        guard book.editedText == nil, let fingerprint = book.textCacheFingerprint,
              let record = book.ownStoredRecord(), record.state.editedText == nil,
              record.state.textCacheFingerprint == fingerprint,
              (record.metadata.marginReading ?? .neither) == reading else { return false }
        let source = book.bookFileURL, cache = MarkdownCacheService.cacheURL(for: book)
        return fingerprint.source.comparison(with: FileStamp(of: source), isDataless: DatalessFiles.isDataless(source)) == .same
            && fingerprint.cache.comparison(with: FileStamp(of: cache), isDataless: DatalessFiles.isDataless(cache)) == .same
    }

    /// Has the book `id` read as `reading` says, once nothing else rewrites
    /// its text.
    private func readBookAgain<Reading: FollowedReading>(
        _ id: UUID, as reading: Reading, replacing original: Reading?, access: MaintenanceFileAccess
    ) async -> FollowingStep {
        await textExtraction.ended()
        await textRereads.ended(id)
        guard let book = bookByID(id), type(of: reading).concerns(book.format) else { return .gone }
        let (present, mayChange, state) = await OffMainWork.run {
            DatalessFiles.withoutDownloading { () -> (Reading, Bool?, FirstSwitchReading) in
                let current = Reading.present(in: book)
                let mayChange = current == reading ? true : reading.mayChange(book, access: access)
                guard mayChange == true else { return (current, mayChange, .waits) }
                if book.recordsNoReadingHere { return (current, true, Self.firstSwitchReading(of: book, access: access)) }
                let stays = book.isPasswordProtected || (try? Self.hasEditedText(book, access: access)) == true
                return (current, true, stays ? .kept : .reread)
            }
        }
        // Already read before a quit, or superseded by a later sync.
        if present == reading { return .changed }
        if let original, original != present { return .gone }
        guard let mayChange else { return .unseen }
        guard mayChange else { return .unconcerned }
        if state == .kept { return .kept }
        if state == .waits { return .waits }
        // The row can take a newer reading while its files are checked.
        // A reader moving through the book, on the other hand, is fine.
        guard let latest = bookByID(id), latest.format == book.format,
              latest.marginReading == book.marginReading, latest.tableReading == book.tableReading else { return .waits }
        // Reading it again would end an edit under way, without a word. Asked
        // last, since one may have begun while the files were looked at.
        guard !textEditSessions.isEditing(id) else { return .waits }
        // A protected import also has no cache or version. Only after the
        // password check may an unopened book take its first reading. Its
        // places need words to find them by when it opens. Recheck the row
        // in case it was opened or replaced while we looked at the file.
        if state == .unopened {
            guard bookByID(id) == book, textEncodingChangeRefusal(of: book) == nil else { return .waits }
            updateBook(id: id) { reading.record(in: &$0) }
            return .changed
        }
        let choice = reading.choice(for: book)
        var isRefused = false
        var hasNoNames = false
        let outcome = await readTextAgain(
            bookID: id, choosing: choice, quietly: true, access: access,
            notingNoColumnNames: { hasNoNames = true }, notingLastingRefusal: { isRefused = true }
        )
        switch outcome {
        case .success:
            return .changed
        case .failure where hasNoNames:
            return .unconcerned
        case .failure(let reason):
            DiagnosticLog.event(.storage, "\(choice.logTag): \(book.diagnosticTitle): not read again (\(reason))") // l10n: no (debug log text)
            // A save between the first check and the write is kept for
            // good, just as one already here is. Never queue it as damage.
            if isRefused, await OffMainWork.run({ (try? Self.hasEditedText(book, access: access)) == true }) {
                return .kept
            }
            return isRefused ? .refused : .waits
        }
    }
}
