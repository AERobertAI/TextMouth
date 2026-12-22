import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Library Follows the Column Names Switch (FR58)

/// Changing "Say column names before cells" (`SpreadsheetPreferences.namesColumns`)
/// reads the spreadsheets already in the library again, one after another,
/// each as Book Information's own choices read a book again
/// (`readTextAgain`): its places go with their cells (`SheetCellMap`), a
/// reader that has it open shows the new text, and a stop half-way is undone
/// at the next launch. A new spreadsheet is read as the switch says when it
/// is added.
extension LibraryViewModel {
    /// Follows the switch in `preferences` from now on, wherever it is
    /// changed, in Settings or in config.json. A change made while TextMouth
    /// was closed, and what an earlier pass left, wait for the launch's own
    /// maintenance to end (`startupMaintenanceDidEnd()`).
    func observeColumnNamesSwitch(in preferences: UserDefaults = TextMouthRuntime.current.preferences) {
        columnNamesObserver = PreferenceObserver(keys: [SpreadsheetPreferences.namesColumns.key], in: preferences) { [weak self] _ in
            self?.followColumnNamesSwitch(in: preferences)
        }
    }

    /// Has every spreadsheet of the library read as the switch in
    /// `preferences` now says, in the background, when the switch changed
    /// since the library last followed it, and then says what that did.
    ///
    /// Nothing begins while a pass runs, which sees the change by itself
    /// between two books, nor while the library can't be used, which leaves
    /// the change to the next launch.
    /// - Parameters:
    ///   - atLaunch: Whether this is a launch's own look, which also tries
    ///     the spreadsheets an earlier pass couldn't read, and says nothing,
    ///     since nobody has just turned the switch.
    ///   - access: How the books' files are reached (FR02).
    func followColumnNamesSwitch(
        in preferences: UserDefaults = TextMouthRuntime.current.preferences,
        atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) {
        guard columnNamesPass == nil else { return }
        columnNamesPass = Task {
            defer { columnNamesPass = nil }
            var isLaunchLook = atLaunch
            while let pass = await nextColumnNamesPass(in: preferences, takingWhatWaits: isLaunchLook) {
                await readSpreadsheetsAgain(pass, in: preferences, announcing: !isLaunchLook, access: access)
                isLaunchLook = false
            }
        }
    }

    /// What is to be read again now: every spreadsheet that doesn't read as
    /// the switch says, when the switch changed since the library last
    /// followed it; what an earlier pass left, when `takingWhatWaits`; nil
    /// when there is nothing to do, or the library can't be used now.
    private func nextColumnNamesPass(in preferences: UserDefaults, takingWhatWaits: Bool) async -> ColumnNamesProgress? {
        guard indexRecovery == nil, dataDirectoryUnavailability == nil else { return nil }
        let names = SpreadsheetPreferences.namesColumns.read(from: preferences)
        let followed = SpreadsheetPreferences.progress.read(from: preferences)
        guard followed.names != names else {
            return takingWhatWaits && !followed.waiting.isEmpty ? followed : nil
        }
        let spreadsheets = library.libraryBooks.filter { $0.format.isSpreadsheet && !$0.tmbDirectoryName.isEmpty }
        // A row that lost its reading takes its record's, a file each, which
        // is read off the main thread and never downloaded.
        let waiting = await OffMainWork.run {
            DatalessFiles.withoutDownloading { spreadsheets.filter { $0.saysColumnNames != names }.map(\.id) }
        }
        return ColumnNamesProgress(names: names, waiting: waiting)
    }

    /// Reads the spreadsheets of `pass` again, in order, and says what came
    /// of it when `announcing`. What is left is on disk from before the first
    /// is read, so a quit in the middle leaves it to the next launch.
    private func readSpreadsheetsAgain(
        _ pass: ColumnNamesProgress, in preferences: UserDefaults, announcing: Bool, access: MaintenanceFileAccess
    ) async {
        SpreadsheetPreferences.progress.write(pass, to: preferences)
        var changed = 0
        var kept = 0
        var waiting: [UUID] = []
        for id in pass.waiting {
            switch await readSpreadsheetAgain(id, namingColumns: pass.names, access: access) {
            case .changed: changed += 1
            case .kept: kept += 1
            case .waits: waiting.append(id)
            // The next launch tries it again, as the listener is told, and
            // is the last to: no launch reads the same file for ever.
            case .refused: if announcing { waiting.append(id) }
            case .gone: break
            }
            // Turned again meanwhile: the next pass looks at every
            // spreadsheet afresh, and says what the two did together.
            guard SpreadsheetPreferences.namesColumns.read(from: preferences) == pass.names else { return }
        }
        SpreadsheetPreferences.progress.write(ColumnNamesProgress(names: pass.names, waiting: waiting), to: preferences)
        if announcing, let outcome = SpreadsheetWording.outcome(names: pass.names, changed: changed, kept: kept, waiting: waiting.count) {
            VoiceOverAnnouncer.announce(outcome)
        }
    }

    /// What became of one spreadsheet in a pass.
    private enum ColumnNamesStep {
        /// It reads as the switch says.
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
        /// It left the library.
        case gone
    }

    /// Has the spreadsheet `id` say its columns' names, or no longer, once
    /// nothing else rewrites its text.
    private func readSpreadsheetAgain(_ id: UUID, namingColumns names: Bool, access: MaintenanceFileAccess) async -> ColumnNamesStep {
        await textExtraction.ended()
        await textRereads.ended(id)
        guard let book = bookByID(id) else { return .gone }
        let reading: TableReading = names ? .columnNames : .commas
        // A book that came by sync and was never opened here is read so when
        // it is, and a place another device saved in the other reading is
        // found by its words then: one without any waits until it has some.
        if book.recordsNoReadingHere {
            guard book.placesWithoutAnchors == 0 else { return .waits }
            updateBook(id: id) { $0.tableReading = reading }
            return .changed
        }
        let standing: ColumnNamesStep? = await OffMainWork.run {
            DatalessFiles.withoutDownloading { () -> ColumnNamesStep? in
                // Read so already: before a quit stopped the pass, or by a
                // sync since it began.
                if book.saysColumnNames == names { return .changed }
                let stays = book.isPasswordProtected || (try? Self.unwrittenText(of: book, access: access)) != nil
                return stays ? .kept : nil
            }
        }
        if let standing { return standing }
        // Reading it again would end an edit under way, without a word. Asked
        // last, since one may have begun while the files were looked at.
        guard !textEditSessions.isEditing(id) else { return .waits }
        var isRefused = false
        let outcome = await readTextAgain(
            bookID: id, choosing: .tableReading(reading), quietly: true, access: access, notingLastingRefusal: { isRefused = true }
        )
        switch outcome {
        case .success:
            return .changed
        case .failure(let reason):
            DiagnosticLog.event(.storage, "\(Self.tableReadingChangedLogTag): \(book.title): not read again (\(reason))") // l10n: no (debug log text)
            return isRefused ? .refused : .waits
        }
    }
}
