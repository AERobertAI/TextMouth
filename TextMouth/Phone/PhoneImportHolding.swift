import Foundation
import TextMouthArchives
import TextMouthBase

/// What the iPhone's importing holds between the moments it acts (the
/// spec's "From other apps", the engineering review's F14): files another
/// app sent before the library had started, the time of the last hand-off to
/// the shared import, and the decisions that follow from them, which are when
/// the scratch copies may be swept and whether an opened file's book opens.
///
/// A value type with time passed in, so the Mac's tests decide every case.
struct PhoneImportHolding: Equatable {
    /// What happens to the books of files another app sent.
    enum Route: Equatable {
        /// Imported, and the book opens once it is in the library, with
        /// focus on Play, as the Mac's opened file does.
        case importAndOpen
        /// Imported and not opened: the listener's book goes on, and focus
        /// stays where it is.
        case importOnly
    }

    /// When the scratch copies may be swept.
    enum SweepDecision: Equatable {
        /// Now: nothing imports, copies, waits, or asks.
        case now
        /// Once this many more seconds have passed quietly: a hand-off was
        /// just made, and the shared import's queue may not have counted it
        /// yet.
        case after(TimeInterval)
        /// Not while something is under way; asked again when it ends.
        case notNow
    }

    /// How long nothing must have been handed to the shared import before the
    /// scratch copies are swept. The import queue counts an import on the
    /// main queue's next turn after it is queued (`SerialImportQueue`), so
    /// for a moment after a hand-off the library says nothing imports while
    /// a copy still waits to be read. A few seconds is far longer than that.
    static let quietPeriod: TimeInterval = 5

    /// The files another app sent while the library couldn't take them yet,
    /// oldest first.
    private(set) var heldFiles: [URL] = []
    /// When the last copies were handed to the shared import; nil before any.
    private(set) var lastHandOff: Date?

    /// Nil until the phone can check the previous record. An empty record means it has checked and owes no report.
    private(set) var lastRun: PhoneImportRecord?

    /// A launch before unlock cannot decide that a record is missing. Retry on activation or when the library
    /// returns. Only a successful read lets this run start its own record (FU74).
    mutating func readLastRun(
        at file: URL, protectedDataAvailable: Bool, reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) {
        guard lastRun == nil, protectedDataAvailable else { return }
        lastRun = PhoneImportRecord.load(from: file, startingIfMissing: true, reader: reader)
    }

    /// Keep the report as the first entries of the ordinary record until the
    /// alert appears or the words finish. A second close then needs no special
    /// handling. A new copy may start, or finish, before either happens.
    mutating func updateLastRun(
        _ pending: PhoneImportRecord, starting copies: [PhoneImportRecord.Entry] = [], at file: URL
    ) -> Bool {
        guard let lastRun, var all = PhoneImportRecord.load(from: file, startingIfMissing: true),
              all.entries.starts(with: lastRun.entries) else { return false }
        if pending == lastRun, copies.isEmpty { return true }
        all.entries.replaceSubrange(..<lastRun.entries.count, with: pending.entries)
        all.entries += copies
        do {
            try all.saveOrRemove(at: file)
            self.lastRun = pending
            return true
        } catch {
            // Keep the previous report. Another launch can repeat it.
            return false
        }
    }

    /// An idle sweep may retire only this run's imports, never a report
    /// waiting to be read, spoken or shown.
    func clearFinishedImports(at file: URL) {
        guard let lastRun, let all = PhoneImportRecord.load(from: file),
              all.entries.starts(with: lastRun.entries), lastRun.entries.isEmpty || all != lastRun else { return }
        try? lastRun.saveOrRemove(at: file)
    }

    // MARK: Holding

    /// Holds `urls`, sent by another app, until the library has started.
    mutating func hold(_ urls: [URL]) {
        heldFiles.append(contentsOf: urls)
    }

    /// The files held, in the order they came, which are no longer held.
    mutating func takeHeldFiles() -> [URL] {
        let taken = heldFiles
        heldFiles = []
        return taken
    }

    // MARK: Routing

    /// What happens to the books of files another app sends while a book
    /// `isBookPlaying` or not: a playing book is never stopped by one.
    static func route(isBookPlaying: Bool) -> Route {
        isBookPlaying ? .importOnly : .importAndOpen
    }

    // MARK: Sweeping

    /// Notes that copies were handed to the shared import at `date`.
    mutating func noteHandOff(at date: Date) {
        lastHandOff = date
    }

    /// Whether the scratch copies may be swept at `date`: only
    /// when the library imports nothing, no question waits, nothing is being
    /// copied, nothing is held, and the last hand-off is `quietPeriod` old.
    func sweepDecision(isImporting: Bool, hasQuestion: Bool, isCopying: Bool, at date: Date) -> SweepDecision {
        guard !isImporting, !hasQuestion, !isCopying, heldFiles.isEmpty else { return .notNow }
        guard let lastHandOff else { return .now }
        let quiet = date.timeIntervalSince(lastHandOff)
        return quiet >= Self.quietPeriod ? .now : .after(Self.quietPeriod - quiet)
    }
}

/// The names of the imports under way, kept in a small file so that an
/// import TextMouth's closing stopped can be named at the next launch: "
/// Importing “Dune” was stopped when TextMouth closed. Add it again." (the
/// spec's "Progress"). It is written as a copy starts and as its copies are
/// handed over, and removed once nothing imports and no report waits.
struct PhoneImportRecord: Codable, Equatable {
    /// Only counts survive a close. The next launch makes the sentence
    /// of them, in the language then in use.
    struct FinishedArchive: Codable, Equatable {
        let imported: Int
        let skipped: Int
        let failed: Int
    }

    /// One item being imported.
    struct Entry: Codable, Equatable {
        /// Its display name, as the sentence says it.
        let name: String
        /// The path of its scratch copy, once made: a book whose
        /// `sourceFilePath` is this path was imported before the close.
        var copyPath: String?
        /// Absent in older records and for unfinished imports.
        var finished: FinishedArchive?
        /// The name, in the Inbox, of the file another app sent; absent for
        /// one that was picked (B274).
        var sentFile: String?
        /// The books that account for the sent file. Older records list
        /// only new books, so a file of duplicates could have an empty list.
        var wholeIn: [UUID]?
        /// The names, in the Inbox, of an archive's later volumes that these
        /// books were read from too; absent for any other file (B281).
        var laterFiles: [String]?
        /// A pick has no scratch path until the copy finishes. Retain its
        /// file name, including the extension, without the listener's path.
        var pickedFile: String?
    }

    /// The record's file name, in its folder.
    static let fileName = "importing.json"

    /// The items, in the order they started.
    var entries: [Entry] = []

    /// The record's file in `folder`.
    static func file(in folder: URL) -> URL {
        folder.appendingPathComponent(fileName, isDirectory: false)
    }

    /// Only a missing file lets the copier start an empty record. A read failure leaves the previous run
    /// untouched. Keep a damaged record beside the new one before replacing it.
    static func load(
        from url: URL, startingIfMissing: Bool = false, reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> PhoneImportRecord? {
        switch SavedFile.read(url, using: reader) {
        case .missing: return startingIfMissing ? PhoneImportRecord() : nil
        case .inCloud, .unreadable: return nil
        case .contents(let data):
            do {
                return try JSONDecoder().decode(PhoneImportRecord.self, from: data)
            } catch {
                guard startingIfMissing, SavedFile.preserveUnusable(
                    url, bytes: data, because: error.localizedDescription, logging: "IMPORT_RECORD", in: .import,
                    standIn: "a new import record can start once a copy is kept" // l10n: no (debug log text)
                ) != nil else { return nil }
                return PhoneImportRecord()
            }
        }
    }

    /// Writes the record to `url` in one replacement, making its folder.
    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SavedFile.write(JSONEncoder().encode(self), to: url)
    }

    /// An empty record is no longer needed after the last import or report.
    fileprivate func saveOrRemove(at url: URL) throws {
        if entries.isEmpty {
            try FileManager.default.removeItem(at: url)
        } else {
            try save(to: url)
        }
    }

    /// Keeps what `archive` brought in, or, with no `result`, retires its
    /// row in the record at `file`: the folder question told of it. The same
    /// display name can arrive twice, so only the scratch path identifies
    /// an archive. Just its row goes, since another import may still need
    /// the record.
    static func recordArchive(_ archive: URL, finishedWith result: ZipImportResult?, in file: URL) {
        guard var record = load(from: file),
              let index = record.entries.firstIndex(where: { $0.copyPath == archive.path }) else { return }
        if let result {
            record.entries[index].finished = FinishedArchive(
                imported: result.books.count, skipped: result.skippedDuplicates, failed: result.failedCount
            )
        } else {
            record.entries.remove(at: index)
        }
        try? record.save(to: file)
    }

    /// Notes in the record at `file` that `books` have all that the scratch copy
    /// `copy` holds, whose sent file goes once the import is over, and with it
    /// an archive's later volumes, `laterFiles` by their names in the Inbox.
    static func noteWhole(_ copy: URL, in books: [UUID], laterFiles: [String] = [], recordedIn file: URL) {
        guard var record = load(from: file),
              let index = record.entries.firstIndex(where: { $0.copyPath == copy.path }) else { return }
        record.entries[index].wholeIn = books
        record.entries[index].laterFiles = laterFiles.isEmpty ? nil : laterFiles
        try? record.save(to: file)
    }

    /// Takes out the items whose sent file a close left in the Inbox though the
    /// library has all it holds: it lists their books, `listed`, or one that
    /// came from their copy, as after Replace Existing (`importedPaths`). An
    /// archive's report stays, to be told.
    /// - Returns: The names of those files, which can be removed.
    mutating func takeSentFilesInLibrary(listed: Set<UUID>, importedPaths: Set<String>) -> [String] {
        /// Whether the library has all that the file of `entry` holds.
        func isIn(_ entry: Entry) -> Bool {
            guard let books = entry.wholeIn else { return false }
            if listed.isSuperset(of: books) { return true }
            // Replace Existing takes the old ID and can keep its transcript instead of the one inside an
            // archive. The source path alone then proves only that the recording came in (B284).
            guard let path = entry.copyPath, importedPaths.contains(path) else { return false }
            return !ArchiveInspection.isArchiveOrCompressedFile(named: (path as NSString).lastPathComponent)
        }
        let names = entries.filter(isIn).flatMap { [$0.sentFile].compactMap { $0 } + ($0.laterFiles ?? []) }
        entries.removeAll { isIn($0) && $0.finished == nil }
        return names
    }

    /// Takes out the items a close stopped whose sent file `isHere`, by its
    /// name: they are offered again, where the others can only be added again.
    mutating func takeStoppedSentFiles(importedPaths: Set<String>, isHere: (String) -> Bool) -> [Entry] {
        let taken = stopped(importedPaths: importedPaths).filter { $0.sentFile.map(isHere) == true }
        entries.removeAll(where: taken.contains)
        return taken
    }

    /// One retry answers one interrupted import with the same file name.
    /// A pick and an Inbox file can share a name. Keep an older record
    /// with only the spoken title when we cannot tell what it was.
    mutating func leaveOut(addedAgain copies: [Entry]) {
        let inUse = Set(copies.compactMap(\.sentFile))
        var sent = inUse
        var picked: [String: Int] = [:]
        for name in copies.compactMap(\.pickedFile) { picked[name, default: 0] += 1 }
        entries.removeAll { entry in
            guard entry.finished == nil else { return false }
            if let name = entry.sentFile { return sent.remove(name) != nil }
            guard let name = entry.pickedFile ?? entry.copyPath.map({ ($0 as NSString).lastPathComponent }),
                  let count = picked[name], count > 0 else { return false }
            picked[name] = count - 1
            return true
        }
        keepSentFiles(inUse: inUse)
    }

    /// A new request owns its Inbox name. Retire the previous cleanup
    /// for the entire set of volumes while keeping the archive's counts.
    mutating func keepSentFiles(inUse names: Set<String>) {
        guard !names.isEmpty else { return }
        for index in entries.indices where entries[index].wholeIn != nil {
            let entry = entries[index]
            guard entry.sentFile.map(names.contains) == true || !names.isDisjoint(with: entry.laterFiles ?? []) else { continue }
            entries[index].sentFile = nil
            entries[index].laterFiles = nil
        }
    }

    /// Offer the files still in the Inbox and say what happened to the others.
    /// Return only the files accounted for in the library and retired in the record.
    @MainActor
    func reportAfterClose(
        in library: LibraryViewModel, sentFiles: PhoneSentFiles, save: @escaping @MainActor (PhoneImportRecord) -> Bool
    ) -> [URL] {
        var record = self
        let books = library.library.books
        let imported = Set(books.compactMap(\.sourceFilePath))
        let whole = record.takeSentFilesInLibrary(listed: Set(books.map(\.id)), importedPaths: imported)
        var stopped = record.takeStoppedSentFiles(importedPaths: imported) { !sentFiles.files(named: [$0]).isEmpty }
        // A completed archive still has counts to tell. Once its Inbox file
        // goes, a later launch must never remove a new file of the same name.
        record.entries = record.entries.compactMap { entry in
            if entry.finished == nil, let path = entry.copyPath, imported.contains(path) { return nil }
            return Entry(name: entry.name, copyPath: entry.copyPath, finished: entry.finished, pickedFile: entry.pickedFile)
        }
        // Either the alert or the words can wait behind another question.
        // Keep just the part still owed, ahead of any new imports (B127).
        let keepPending: @MainActor () -> Bool = { save(PhoneImportRecord(entries: record.entries + stopped)) }
        let removable = keepPending() ? sentFiles.files(named: whole) : []
        if let report = record.launchReport(importedPaths: imported) {
            library.launchImportReport = (report, {
                record.entries = []
                _ = keepPending()
            })
            library.tellOfImport(report)
        }
        if let words = PhoneImportWording.stoppedWhenClosed(stopped.map(\.name), asksToAddAgain: false) {
            // An archive's later volumes stay with the first, which the record names.
            let kept = PhoneSentFiles.withVolumes(sentFiles.files(named: stopped.compactMap(\.sentFile)), in: sentFiles.inbox)
            library.presentAlert(words, title: ImportProgressWording.nothingImportedTitle, keeping: kept) {
                stopped = []
                _ = keepPending()
            }
        }
        return removable
    }

    /// Tell completed archives first. "Add it again" applies only to
    /// the items that still had work to do when TextMouth closed.
    func launchReport(importedPaths: Set<String>) -> String? {
        var words = entries.compactMap { entry -> String? in
            guard let finished = entry.finished, let path = entry.copyPath else { return nil }
            return ImportProgressWording.finished(
                batch: URL(fileURLWithPath: path).lastPathComponent, imported: finished.imported,
                skippedDuplicates: finished.skipped, failed: finished.failed
            )
        }
        if let stopped = PhoneImportWording.stoppedWhenClosed(stoppedNames(importedPaths: importedPaths)) {
            words.append(stopped)
        }
        return words.isEmpty ? nil : SentenceWording.joined(words)
    }

    /// The names of the items TextMouth's closing stopped: every entry whose
    /// copy isn't the source of a book the library holds, `importedPaths`
    /// being those books' `sourceFilePath`s. A completed archive has
    /// its own report even when the books name their individual files.
    func stoppedNames(importedPaths: Set<String>) -> [String] {
        stopped(importedPaths: importedPaths).map(\.name)
    }

    /// The entries `stoppedNames(importedPaths:)` names.
    private func stopped(importedPaths: Set<String>) -> [Entry] {
        entries.filter { entry in
            guard entry.finished == nil else { return false }
            guard let copyPath = entry.copyPath else { return true }
            return !importedPaths.contains(copyPath)
        }
    }
}
