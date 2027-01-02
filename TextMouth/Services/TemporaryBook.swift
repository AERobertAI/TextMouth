import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// What was chosen holds several books, and a temporary book is one (FR131). None was imported: which one it should be is for
/// whoever opens it to ask.
struct SeveralBooksFound: Error {
    /// The names of the books' files and folders, in the order in which they would be imported.
    let names: [String]
}

/// The owner of a finished book that isn't in the library (FR131): a copy of the listener's file in a private home, which a
/// reader may change without the file or the library hearing of it.
///
/// While nobody has claimed the book, ending or losing this object takes the home off the disk, so a command that comes to
/// nothing leaves nothing. `claim()` hands the book to one reader. From then on only `end()` takes the home away, since a
/// reader outlives the command that opened it, and its closing decides what becomes of the book.
final class TemporaryBook: Sendable {
    /// The book in its home, with what its import has to say about it.
    let imported: ImportedBook

    private enum State { case waiting, claimed, ended }
    private let state = OSAllocatedUnfairLock(initialState: State.waiting)
    /// Homes go one after the other on a queue of their own: no window waits for its book's removal.
    private static let removals = DispatchQueue(label: "com.textmouth.temporaryBookRemoval", qos: .utility)

    /// Whether the home goes when this object is lost unclaimed: true for a book that an import just made, which then
    /// was a command that came to nothing. A book that an earlier run left with the listener's changes stays
    /// (`reopen(at:)`), since losing its owner decides nothing about it.
    private let removesUnclaimed: Bool

    /// Only `make(from:observers:chapterNames:)` and `reopen(at:)` make one, for a home that nobody else owns.
    private init(_ imported: ImportedBook, removesUnclaimed: Bool = true) {
        self.imported = imported
        self.removesUnclaimed = removesUnclaimed
    }

    deinit {
        if removesUnclaimed, passes(from: [.waiting], to: .ended) { removeHome() }
    }

    // MARK: What becomes of the book

    /// The library of this one book, for the reader that shows it. Only the first call gets it, and none does once the book
    /// has ended.
    @MainActor
    func claim() -> LibraryViewModel? {
        guard passes(from: [.waiting], to: .claimed) else { return nil }
        let model = LibraryViewModel(home: imported.book.home)
        model.library.books.append(imported.book)
        return model
    }

    /// Takes the book's home off the disk, claimed or not, and with it everything the listener did in the book. Its reader has
    /// to be closed. A second call does nothing.
    func end() {
        if passes(from: [.waiting, .claimed], to: .ended) { removeHome() }
    }

    /// Waits until every home given up so far is off the disk.
    static func waitForRemovals() { removals.sync {} }

    /// Goes from one of `states` to `next`; false in any other state.
    private func passes(from states: Set<State>, to next: State) -> Bool {
        state.withLock { state in
            guard states.contains(state) else { return false }
            state = next
            return true
        }
    }

    /// Queues the removal with the home alone, as this object may be on its way out.
    private func removeHome() {
        let home = imported.book.home
        home.giveUp()
        Self.removals.async { home.remove() }
    }

    // MARK: A book that an earlier run left

    /// The owner of the temporary book that an earlier run of TextMouth left in `directory`, a folder among the temporary
    /// books, as its own record describes it (FR131). The folder is checked as a new home is and the package as an
    /// import checks one, and nothing on the disk changes. No line of the log says what the book is.
    /// - Throws: Why this is no book to open again. The folder then stays as it is.
    static func reopen(at directory: URL) throws -> TemporaryBook {
        try DiagnosticLog.$protectedBookID.withValue(UUID()) {
            let home = try LibraryHome.reopened(at: directory)
            guard let package = home.package else { throw CocoaError(.fileReadNoSuchFile) }
            let record = try FileImportService.inspectTMBPackage(at: package).info
            let book = FileImportService.bookFromPackageInfo(
                record, packageURL: package, folderPath: "", tmbName: package.lastPathComponent, home: home
            )
            return TemporaryBook(ImportedBook(book: book), removesUnclaimed: false)
        }
    }

    // MARK: The import

    /// Imports `source`, a file or a folder, as a temporary book, on the import queue that calls it
    /// (`LibraryViewModel.importTemporaryBook(from:)`).
    ///
    /// It is the library's own import with another destination (`ImportRun.home`), so it reads, limits and refuses as that
    /// does. It always makes a copy with an ID of its own, whatever the library holds, and `source` is only read. Nobody is
    /// asked anything: a question's default stands, and a protected archive is refused. No line of the log says what it was.
    /// - Throws: `SeveralBooksFound`, `ImportCancelled`, or the reason in the library's words. Nothing is left on the disk then.
    static func make(
        from source: URL, observers: CollectionImportObservers = CollectionImportObservers(),
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) throws -> TemporaryBook {
        do {
            return try DiagnosticLog.$protectedBookID.withValue(UUID()) {
                try ImportCancellation.throwIfCancelled()
                let home = try ImportRun.perform(importing: source.lastPathComponent) { run in
                    try run.begin(.preparingPackage)
                    return try LibraryHome.temporary()
                }
                do {
                    let imported = try ImportRun.$home.withValue(home) {
                        try importOne(from: source, observers: observers, chapterNames: chapterNames)
                    }
                    // A Cancel during the last step still counts, since nobody has the book yet.
                    try ImportCancellation.throwIfCancelled()
                    guard imported.book.home == home else { throw CocoaError(.fileWriteUnknown) }
                    return TemporaryBook(imported)
                } catch {
                    home.remove()
                    throw error
                }
            }
        } catch let failure as ImportFailure {
            // The step and the kind of error, which name nothing, are all that the log may keep.
            DiagnosticLog.event(
                .import, "IMPORT_FAILED: a temporary book: \(failure.step.logPhrase) (\(type(of: failure.underlying)))" // l10n: no (a log line)
            )
            throw failure
        }
    }

    /// Imports the one book that `source` is or holds into the home of the import under way, by the route that the library
    /// takes for such an item.
    private static func importOne(
        from source: URL, observers: CollectionImportObservers, chapterNames: (any ChapterNameTranscriber)?
    ) throws -> ImportedBook {
        let name = source.lastPathComponent
        if FileImportService.isBookPackage(source) {
            try requireRoom(for: source)
            return try FileImportService.importTMBPackageWithReport(from: source, observer: observers.book())
        }
        if FolderContents.isFolder(source) {
            try FileImportService.requireSeparateDestination(for: source, toFolder: "")
            let chosen = FileIdentity(of: source)
            let found = try FileImportService.folderBooks(in: source)
            // Looking through a folder takes time, and another can have its name by now.
            guard chosen != nil, FileIdentity(of: source) == chosen else { throw OriginalFileChanged() }
            if let found {
                let batch = found.batch(includingSingles: true)
                let archives = LibraryViewModel.bookSources(found.archives).books
                // One that can't be imported counts as well: opening the other without a word would hide it.
                let names = (batch.books + archives).map(\.lastPathComponent) + found.failures.map(\.fileName)
                guard names.count <= 1 else { throw SeveralBooksFound(names: names) }
                if let archive = archives.first {
                    return try importOne(from: archive, observers: observers, chapterNames: chapterNames)
                }
                if let book = batch.books.first { try requireRoom(for: book) }
                return try onlyBook(of: FileImportService.importFolderBooks(
                    batch, of: found, toFolder: "", progress: observers.batch,
                    isCancelled: { ImportCancellation.current?.isCancelled == true }, chapterNames: chapterNames
                ), from: name)
            }
        } else if LibraryViewModel.importsAsArchive(source) {
            try requireRoom(for: source)
            switch try FileImportService.importArchiveUnasked(at: source, observers: observers, chapterNames: chapterNames) {
            case .book(let imported): return imported
            case .batch(let result): return try onlyBook(of: result, from: name)
            }
        }
        // The loose package documents of a folder stand for no book, as in the library's import of one item.
        let sources = LibraryViewModel.importPlan(for: source).filter {
            $0.asksIfIndexFile || PublicationIndexFile.role(ofFileAt: $0.source) != .packageDocument
        }
        guard sources.count <= 1 else { throw SeveralBooksFound(names: sources.map(\.source.lastPathComponent)) }
        guard let only = sources.first else { throw LibraryEditFailure(message: IndexFileWording.loosePackages(in: name)) }
        try requireRoom(for: only.source)
        return try LibraryViewModel.importSource(
            only.source, asksIfIndexFile: only.asksIfIndexFile, observer: observers.book(), chapterNames: chapterNames
        )
    }

    /// The book of a batch that held one at most, with what the batch would say beside it, or why there is none.
    private static func onlyBook(of result: ZipImportResult, from name: String) throws -> ImportedBook {
        if result.cancellation != nil { throw ImportCancelled() }
        let said = result.failureSummary
        guard let book = result.books.first else {
            throw LibraryEditFailure(message: said ?? ImportProgressWording.nothingImported(from: name, result: result))
        }
        return ImportedBook(
            book: book, isLocked: result.lockedBookIDs.contains(book.id), notice: said, lacksSound: result.lacksSound
        )
    }

    /// Refuses `source` unless twice its size is free where its book goes: once for the book, and once for what an import
    /// unpacks or converts on its way. A step that knows better still asks for itself, as the copy of a playlist's tracks does.
    private static func requireRoom(for source: URL) throws {
        guard let directory = ImportRun.home.directory else { return }
        try ImportRun.perform(importing: source.lastPathComponent) { run in
            try run.begin(.preparingPackage)
            let size = try byteCount(of: source)
            try FileImportService.requireRoom(forWriting: size.clampedPlus(size), onVolumeOf: directory)
        }
    }

    /// The bytes of a file, or of all files in a folder. The hidden ones of a package count too, since they are copied, such as
    /// the original of a converted track. What can't be read counts as nothing: its import says why.
    private static func byteCount(of source: URL) throws -> Int64 {
        guard FolderContents.isFolder(source) else { return FileStamp(of: source)?.byteCount ?? 0 }
        let isPackage = FileImportService.isBookPackage(source)
        var total: Int64 = 0
        try ImportCancellation.attempt {
            try FolderContents.allRegularFilePaths(in: source, keepsHidden: { _ in isPackage }, checkingFile: { attributes in
                try ImportCancellation.throwIfCancelled()
                total = total.clampedPlus((attributes[.size] as? NSNumber)?.int64Value ?? 0)
            })
        }
        return total
    }
}
