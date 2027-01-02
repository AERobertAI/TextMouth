import SwiftUI
import Combine
import ZIPFoundation
import TextMouthBase
import TextMouthParsers
import TextMouthArchives

/// Serial background executor for imports. Activity callbacks are delivered on
/// the main queue, while operations always run off the UI thread.
///
/// Each import is storage work (TODO S04): a data-directory move waits for
/// the import under way to finish, adding its book to the library, and
/// holds the imports queued after it until the move has published, so they
/// choose their destinations in the new data directory.
///
/// `@unchecked Sendable`: the queue and boundary are constants, and every
/// variable is read and written only under `stateLock`, since the main
/// thread and the import queue both reach them.
final class SerialImportQueue: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.textmouth.imports", qos: .userInitiated)
    /// Where each import runs as storage work.
    private let boundary: StorageBoundary
    private let stateLock = NSLock()
    private var activeCount = 0
    /// The cancellation the imports enqueued since the last
    /// `cancelEnqueued()` share (TODO I05).
    private var cancellation = ImportCancellation()
    /// Backs `stepObserver`; guarded by `stateLock`.
    private var storedStepObserver: (@Sendable (ImportStep, URL) throws -> Void)?
    /// Backs `onActivityChanged`; guarded by `stateLock`.
    private var storedActivityObserver: (@MainActor @Sendable (Int) -> Void)?

    /// Told on the main queue how many imports are queued or running, each
    /// time that number changes. It may be set at any time, from any thread:
    /// the import queue reads it as each import finishes.
    var onActivityChanged: (@MainActor @Sendable (Int) -> Void)? {
        get { stateLock.withLock { storedActivityObserver } }
        set { stateLock.withLock { storedActivityObserver = newValue } }
    }

    /// A queue whose imports run as storage work of `boundary`: the app's,
    /// unless a test passes its own.
    init(boundary: StorageBoundary = .shared) {
        self.boundary = boundary
    }

    /// Told as each step of a queued single-file, text, or package import,
    /// or of an audio or DAISY ZIP, each one book, begins on its staged
    /// package (see `ImportStepObserver`), on the import queue, after the
    /// import overlay is told (FR10); nil in the app. Tests set it before
    /// enqueueing to hold an import at a step of their choosing. A ZIP batch
    /// of books does not report its steps here.
    var stepObserver: (@Sendable (ImportStep, URL) throws -> Void)? {
        get { stateLock.withLock { storedStepObserver } }
        set { stateLock.withLock { storedStepObserver = newValue } }
    }

    /// The cancellation an import enqueued now shares with every import
    /// already waiting or running: `cancelEnqueued()` cancels it.
    var currentCancellation: ImportCancellation {
        stateLock.withLock { cancellation }
    }

    /// Cancels every import enqueued so far, running or waiting, and gives
    /// the imports enqueued afterwards a cancellation of their own, which
    /// this cancel never reaches (TODO I05).
    func cancelEnqueued() {
        let cancelled = stateLock.withLock {
            defer { cancellation = ImportCancellation() }
            return cancellation
        }
        cancelled.cancel()
    }

    /// Queues `operation`, one import, behind those already queued. It runs
    /// as storage work: while a data-directory move holds such work, it
    /// tells `whileHeld` and waits for the move to finish.
    func enqueue(whileHeld: (@Sendable () -> Void)? = nil, _ operation: @escaping @Sendable () -> Void) {
        updateCount(by: 1)
        let boundary = self.boundary
        // The cancellation this import shares with those enqueued since the
        // last cancel. Bound around the import, it lets the Cancel button
        // stop a conversion the import is waiting on (a helper program),
        // which the import's own checks between steps could not.
        let cancellation = currentCancellation
        queue.async { [weak self] in
            boundary.perform(.importing, whileHeld: whileHeld) { _ in
                ImportCancellation.$current.withValue(cancellation) {
                    operation()
                }
            }
            self?.updateCount(by: -1)
        }
    }

    /// Changes the number of imports queued or running by `delta`, and tells
    /// the activity observer the new number on the main queue.
    private func updateCount(by delta: Int) {
        let (count, callback) = stateLock.withLock {
            activeCount += delta
            // The public getter would take this same lock again.
            return (activeCount, storedActivityObserver)
        }
        DispatchQueue.main.async { callback?(count) }
    }
}

/// Extension for file import operations — importing from Finder, ZIP archives,
/// TMB packages, and text input.
extension LibraryViewModel {

    /// Imports the items opened from Finder and opens each book once it is
    /// in the library and its questions are answered. The Library window the
    /// router chooses for the items calls this (TODO A05), and asks their
    /// questions (TODO I01).
    ///
    /// - Parameter origin: The Library window importing the items.
    func importAndOpenFiles(urls: [URL], from origin: ImportOrigin? = nil, passwords: ImportPasswordAsking = .whenNeeded) {
        // A protected book chosen by itself is asked about first (FR41); the
        // import carries on from the answer. Others are asked about once the
        // import has ended (FU10).
        if passwords == .whenNeeded,
           askForPasswordsBeforeImporting(urls, from: origin, proceed: { [weak self] in
               self?.importAndOpenFiles(urls: urls, from: origin, passwords: .never)
           }) {
            return
        }
        let asks = passwords != .never
        // A transcript file (`TimedTextFormat.cueFileFormats`) opened with its
        // audio is attached to that audio's book as it is imported, and a page
        // file opened with its Kindle book is kept in the book's package (DR13).
        // The volumes of a RAR archive opened together are one archive (FMT58).
        // A tar archive, plain or compressed, is one too (FMT61); a single
        // compressed file is imported as the book it holds.
        let sources = chosenBookSources(urls)
        for url in sources.books {
            if FileImportService.isBookPackage(url) {
                openTMBPackage(from: url)
            } else if Self.importsAsArchive(url) {
                importZipAsync(
                    from: url, toFolder: "", origin: origin, laterVolumes: sources.laterVolumes[url] ?? [],
                    asksAboutLockedBooks: asks
                )
            } else {
                importSingleFileAsync(from: url, toFolder: "", openAfterImport: true, origin: origin,
                                      asksAboutLockedBooks: asks, pageFile: sources.pageFiles[url])
            }
        }
    }

    /// Open, drop and Add all use the same companion rules. A caption
    /// beside selected audio that cannot use it keeps the attachment advice.
    private func chosenBookSources(_ urls: [URL]) -> ChosenSources {
        let sources = Self.bookSources(urls)
        let kept = sources.unmatched.flatMap { endImport(of: [$0], wholeIn: nil) }
        if let notice = TranscriptPairing.unmatchedNotice(sources.unmatched.map(\.lastPathComponent)) {
            presentAlert(notice, title: TranscriptionWording.attachCommandTitle, keeping: kept)
        }
        return sources
    }

    /// Whether `url` goes to the archive import: an archive by its name, or a later volume of an older-named RAR set
    /// (".r00", ".s00") chosen without its first, so that it is refused in the archive's words, which name the first.
    nonisolated static func importsAsArchive(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return ArchiveInspection.isArchive(named: name)
            || RARVolumeNames.isLaterVolume(name) && ["r", "s"].contains((name as NSString).pathExtension.lowercased().prefix(1))
    }

    /// Files chosen together, sorted by what becomes of them: those imported
    /// as books of their own; the volumes that follow a RAR archive's first,
    /// by that first, which is among the books; and the captions beside audio
    /// that no audio among them can use. Keep each chosen page file's URL
    /// with its book so the import can open it even before it downloads.
    typealias ChosenSources = (books: [URL], laterVolumes: [URL: [URL]], unmatched: [URL], pageFiles: [URL: URL])

    /// An import takes its transcript, page file or WavPack correction
    /// with the book. Never queue that same file again as a book.
    nonisolated static func bookSources(_ urls: [URL]) -> ChosenSources {
        let sources = TranscriptPairing.bookSources(urls)
        let kindle = KindlePageFile.selection(sources.books)
        let books = OwnAudioConverter.droppingCorrectionsChosenWithTheirAudio(kindle.books)
        let volumes = RARVolumeNames.laterVolumes(amongFiles: books)
        let later = Set(volumes.values.joined())
        return (books.filter { !later.contains($0) }, volumes, sources.unmatched, kindle.pageFiles)
    }

    /// What the item `url`, chosen with Import Folder… or in the Open
    /// Book... panel, or opened from Finder, is imported from, each source
    /// one book: a folder whose top level holds several DAISY books' package
    /// files gives each of those files; any other item is imported as
    /// itself. A folder holding one DAISY book is imported as that book's
    /// package with every file it needs, a book kept unpacked (an EPUB, a
    /// Word or OpenDocument file, FR79) as that book, whatever package
    /// files it has, a folder of audio tracks as one audiobook (FR17), and
    /// a folder holding none is refused, saying what it holds
    /// (`FileImportService.importFileWithReport`) (TODO I02). A folder that
    /// Mail exported mailboxes into gives each mailbox, a folder itself
    /// (`EmailMailbox.exportedMailboxes(in:)`, FMT45).
    nonisolated static func importSources(for url: URL) -> [URL] {
        let packageFiles = DAISYParser.packageEntryPoints(in: url)
        // A folder that Mail exported mailboxes into gives each of them, a
        // book of its own (FMT45), after the folder itself when it is an
        // audiobook's tracks too. Any other folder with them would only be
        // refused as holding no book. A mailbox chosen by itself is none of
        // these, and is imported as itself, below.
        if packageFiles.isEmpty {
            let mailboxes = EmailMailbox.exportedMailboxes(in: url)
            if !mailboxes.isEmpty { return (FileImportService.isFolderOfTracks(url) ? [url] : []) + mailboxes }
        }
        // An unpacked book is one book, however many package files it has.
        // Only several entry points need a marker read on the import
        // queue to tell one book from a folder of them.
        guard packageFiles.count > 1, PublicationFolder.detect(at: url) == nil else { return [url] }
        return packageFiles
    }

    /// What importing the item `url` does: each source (`importSources(for:)`)
    /// and whether it is asked to be a book's index file, which stands for the
    /// book kept unpacked in its folder (FR79). Only an item chosen by itself
    /// is asked. A package file found inside a folder that the folder check
    /// turned down is one of that folder's books' own, never asked: asking
    /// would send each to a folder's import, or tell someone who chose a
    /// folder to choose a folder (B60).
    nonisolated static func importPlan(for url: URL) -> [(source: URL, asksIfIndexFile: Bool)] {
        let sources = importSources(for: url)
        guard sources == [url] else { return sources.map { ($0, false) } }
        let captions = TranscriptPairing.standaloneBooks(in: url)
        return captions.isEmpty ? [(url, true)] : captions.map { ($0, false) }
    }

    /// What the import overlay says while a data-directory move holds an
    /// import back (TODO S04).
    nonisolated static var importWaitingForMoveMessage: String {
        // Translators: Import overlay line while data directory moves. Ends with three dots.
        InterfaceText.line("libraryViewModel.importWaitingForMoveMessage", "Waiting for the data directory move to finish...")
    }

    /// Queues `operation`, one import, on the import queue. While a
    /// data-directory move holds imports back, the overlay says why this one
    /// waits, until it starts and says what it imports. Internal, not
    /// private, so a recording's save queues the same way
    /// (LibraryViewModel+Recording).
    func enqueueImport(_ operation: @escaping @Sendable () -> Void) {
        let progress = importProgress
        importOperationQueue.enqueue(whileHeld: { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.importProgress.show(Self.importWaitingForMoveMessage)
            }
        }) {
            // Keep the format in step order on the same queue as the
            // book's start and its progress, including inside a batch.
            ImportRun.$recognizedFormat.withValue({ format in
                DispatchQueue.main.async { progress.recognized(format) }
            }, operation: operation)
        }
    }

    /// A recording or typed book has no other source to import again.
    /// Keep the storage boundary and queue ordering, but hide the batch's
    /// cancellation from every step, including readers that check it.
    func enqueueSave(_ operation: @escaping @Sendable () -> Void) {
        enqueueImport {
            ImportCancellation.$current.withValue(nil, operation: operation)
        }
    }

    /// The request for an import queued now from the Library window
    /// `origin`: it joins the batch of every import queued so far, which the
    /// overlay's Cancel stops along with the batch's questions (TODO I05,
    /// I01). With `addingToReadingList`, made at the Reading List, the books
    /// it adds join the reading list (FR09). With
    /// `appliesAfterImportingBehavior` false, the "After Importing a Book"
    /// setting leaves working copies TextMouth made itself alone (B43).
    private func importRequest(
        from origin: ImportOrigin?,
        opensAfterImport: Bool = false,
        addingToReadingList: Bool = false,
        appliesAfterImportingBehavior: Bool = true,
        asksAboutLockedBooks: Bool = true
    ) -> ImportRequest {
        ImportRequest(
            origin: origin,
            opensAfterImport: opensAfterImport,
            addsToReadingList: addingToReadingList,
            appliesAfterImportingBehavior: appliesAfterImportingBehavior,
            asksAboutLockedBooks: asksAboutLockedBooks,
            batch: importOperationQueue.currentCancellation
        )
    }

    // MARK: - Import Folder…

    #if os(macOS)
    /// The settings of the panel the Import Folder… command presents (TODO I02, FR17): it
    /// chooses folders, several at once, and no files, since a DAISY book
    /// kept as loose files is imported by its folder, and so is a folder of
    /// audio tracks, as one audiobook. Here Return on a folder chooses it;
    /// the standard Open Book... panel offers files only, so Return on a
    /// folder there keeps opening the folder. A TextMouth package counts as
    /// a file, so it cannot be chosen here. Settings only; the panel is
    /// built where it is presented.
    static func makeDAISYFolderPanel() -> FolderPanelSettings {
        FolderPanelSettings(
            allowsMultipleSelection: true,
            // Translators: Title of folder-import panel. Title case.
            title: InterfaceText.line("libraryViewModel.makeDAISYFolderPanel.import", "Import Folder"),
            // Translators: Folder-import panel message. Formats: EPUB, Word, OpenDocument, DAISY; files: ncc.html, .opf.
            message: InterfaceText.line("libraryViewModel.makeDAISYFolderPanel.audiobook", "Choose each folder to import: a book kept unpacked in its folder (an EPUB, a Word or OpenDocument file, or a DAISY book with its ncc.html or .opf file), or a folder of audio tracks, which becomes one audiobook."),
            // Translators: Confirm button in Import Folder panel and other import dialogs (such as OPML).
            prompt: InterfaceText.line("common.import", "Import")
        )
    }
    #endif

    /// Imports the folders chosen with Import Folder… into the library
    /// folder `folderPath`, each as the book or books it holds: a folder
    /// holding one DAISY book as that book with every file it needs, a
    /// folder holding several books' package files as each of them, a
    /// folder of audio tracks as one audiobook (FR17), and a folder holding
    /// none is refused through the library's alert, which says what it holds
    /// (TODO I02). The Library window `origin` that presented the
    /// panel asks the imports' questions (TODO I01). With
    /// `addingToReadingList`, as at the Reading List, the books join the
    /// end of the reading list (FR09).
    func importDAISYFolders(
        _ folders: [URL],
        toFolder folderPath: String,
        from origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false
    ) {
        for folder in folders {
            importSingleFileAsync(
                from: folder, toFolder: folderPath, origin: origin, addingToReadingList: addingToReadingList, chosenAsFolder: true
            )
        }
    }

    // MARK: - TMB Package Opening

    /// Open a .tmb package — find the matching book in library or import it, then open the reader.
    /// A package the library does not list is imported: a package Remove
    /// from Library Only retained is taken back where it is, and any other
    /// is copied into the library (`FileImportService.importTMBPackage`).
    /// The import overlay names the package and the step it is at, from
    /// checking it on, as it names a file imported (FR10).
    ///
    /// A package the library does not list takes the place the listener
    /// chose, as a file imported there does: it is moved to `folderPath`
    /// once imported, and with `addingToReadingList` it joins the end of the
    /// reading list (FR09), VoiceOver hearing both. A book already in the
    /// library can join the reading list too, without moving to another
    /// folder. Several packages chosen at once open one
    /// reader, for the first, so `opensReader` is false for the others, as
    /// for every package picked on the iPhone: they are imported and not
    /// opened, and the library's alert names each book it already has (B85).
    func openTMBPackage(
        from url: URL,
        toFolder folderPath: String = "",
        from origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false,
        opensReader: Bool = true
    ) {
        let request = importRequest(from: origin, addingToReadingList: addingToReadingList)
        let queue = importOperationQueue
        let progress = importProgress
        enqueueImport { [weak self] in
            guard let self, self.mayStart(url.lastPathComponent) else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let observer = progress.observeBook(url.lastPathComponent, startingAt: .checkingPackage, then: queue.stepObserver)
            do {
                let source = try FileImportService.identifyTMBPackage(at: url)
                // A book listed by its ID opens whatever its checksum is.
                if DispatchQueue.main.sync(execute: { self.bookByID(source.bookID) }) == nil {
                    self.lookForFile(withChecksum: source.md5Hash)
                }
                var isListed = false
                // On the main thread: the library is read there, and the
                // window opens there.
                DispatchQueue.main.sync {
                    if let listedBookID = self.listedBookID(for: source) {
                        isListed = true
                        self.endImport(of: [url], wholeIn: [listedBookID])
                        progress.clear()
                        self.finishListedPackage(
                            source.title, listed: self.bookByID(listedBookID), opensReader: opensReader, request: request
                        )
                    }
                }
                guard !isListed else { return }
                let imported = try FileImportService.importTMBPackage(source, observer: observer)
                DispatchQueue.main.sync {
                    let kept = self.endImport(of: [url], wholeIn: imported.holdsAllOfOriginal ? [imported.book.id] : nil)
                    self.completePackageImport(
                        imported, openAfterImport: opensReader, toFolder: self.folderNow(at: folderPath),
                        request: request, keeping: kept
                    )
                }
            } catch {
                DispatchQueue.main.async { self.presentImportError(error, importing: [url]) }
            }
        }
    }

    /// The library's own listing of the book `source` holds, found by book
    /// ID or, failing that, by content, for the caller to open; nil when the
    /// library does not list the book, which must then be imported.
    ///
    /// When the package is the listed book's own managed package, the
    /// listing's storage fields are first repaired from it: when it is the
    /// very package the listing names, however its path is spelled, or when
    /// the package the listing names is gone, so this one is the only copy
    /// of the book the library has. Another managed package naming the book
    /// while the listing's own is still there, such as Replace Existing's
    /// old copy put back from the Trash (it records its replacement's ID) or
    /// a copy made in the Finder, never takes the book's place: the listing
    /// is left as it is, on the package holding its places and transcript,
    /// and one TMB_ID_LISTED line names the other package's folder and name.
    ///
    /// A package that Remove from Library Only retired never counts as the
    /// listed book's own: that book lives in another package now, and
    /// repairing its listing toward the retired one would point it at a
    /// package the next launch takes out of the library.
    func listedBookID(for source: TMBImportSource) -> UUID? {
        if let existingIndex = libraryBookIndex(source.bookID) {
            let existing = library.books[existingIndex]
            if let inspection = source.inspection,
               !RemovedFromLibraryMarker.retires(source.bookID, in: source.packageURL),
               let managedPackageBook = FileImportService.bookFromManagedPackage(
                   inspection: inspection,
                   packageURL: source.packageURL
               ) {
                if Self.mayRepair(existing, fromPackageAt: source.packageURL) {
                    let repaired = FileImportService.reconciledLibraryBook(existing, with: managedPackageBook)
                    library.books[existingIndex] = repaired
                    if repaired != existing {
                        save()
                        // The line says whether the book's file exists, never where it is.
                        let pathExists = FileManager.default.fileExists(atPath: repaired.filePath)
                        DiagnosticLog.event(
                            .import,
                            "TMB_RECONCILE: book=\(existing.id.logTag) "
                                + "folder='\(existing.folderPath)'→'\(repaired.folderPath)' pathExists=\(pathExists)"
                        )
                    }
                } else {
                    // A second copy of the listed book: the line names it by
                    // its library folder and its name, never by its path.
                    DiagnosticLog.event(
                        .import,
                        "TMB_ID_LISTED: folder='\(managedPackageBook.folderPath)' "
                            + "package='\(managedPackageBook.tmbDirectoryName)': its record names a book the library "
                            + "lists in another package, so the listing was left as it is"
                    )
                }
            }
            return existing.id
        }
        // A hash-only match can represent a deliberate second package with
        // a different ID. Open the known book without relocating its
        // Library record.
        return library.books.first(where: { $0.md5Hash == source.md5Hash })?.id
    }

    /// Whether the managed package at `packageURL`, which holds the book
    /// `listing` lists, may repair that listing (`listedBookID(for:)`): when
    /// it is the listing's own package, the same item on disk however its
    /// path is spelled, or when the listing has no package of its own left,
    /// because its row names none or nothing is where the row names it.
    private static func mayRepair(_ listing: Book, fromPackageAt packageURL: URL) -> Bool {
        // A row whose spelling names no package of the library's (an empty
        // or malformed package name, or a folder path with traversal) has
        // no package of its own to keep.
        guard FileImportService.namesManagedPackage(listing) else { return true }
        let ownPackage = listing.tmbDirectory
        return !FileManager.default.fileExists(atPath: ownPackage.path)
            || FileImportService.isSameItem(ownPackage, packageURL)
    }

    /// Publish the book a package import produced, and with
    /// `openAfterImport` open it. A book whose import has something to tell
    /// (`ImportedBook.announcement`) is announced through the library's
    /// alert instead of opened, so its reader window does not take focus
    /// from the words. The package the user chose is never deleted.
    /// VoiceOver hears the end of the import as for a file imported (FR10).
    ///
    /// A package imported for a folder (`folderPath`, not the top level) is
    /// moved there first, as the packages move off the main actor, and the
    /// rest follows once it has: `request` adds the book to the reading list
    /// then, whose announcement names the folder the book is in, and the
    /// reader opens. `kept` is the package if it stays on the iPhone (B274).
    func completePackageImport(
        _ imported: ImportedBook,
        openAfterImport: Bool,
        toFolder folderPath: String = "",
        request: ImportRequest = ImportRequest(),
        keeping kept: [URL] = []
    ) {
        // A matching book can arrive while the package is being copied,
        // after listedBookID checked it. Never announce or open a missing row.
        guard listImportedBook(imported.book) else {
            endRefusedPackageImport(imported, request: request)
            return
        }
        noteLockedArrival(imported, request: request)
        let end = importProgress.endHoldingAnnouncement(.book)
        save()
        guard !folderPath.isEmpty else {
            finishPackageImport(imported, endingWith: end, openAfterImport: openAfterImport, request: request, keeping: kept)
            return
        }
        let move = moveBook(imported.book, toFolder: folderPath)
        Task { [weak self] in
            await move.value
            self?.finishPackageImport(imported, endingWith: end, openAfterImport: openAfterImport, request: request, keeping: kept)
        }
    }

    /// Has the library ask for the password of a book that came in locked,
    /// once the imports have ended. Noted before the book can open a reader,
    /// which waits for that question (FU10).
    private func noteLockedArrival(_ imported: ImportedBook, request: ImportRequest) {
        guard imported.isLocked, request.asksAboutLockedBooks, !request.isCancelled else { return }
        lockedArrivals.append(imported.book.id)
    }

    /// Adds `book`, whose package an import has published, to the library.
    /// The launch's repair may have listed it first: it adopts a package it
    /// finds unlisted, as one just imported is until its import completes on
    /// the main thread. That package is then the library's, and the import
    /// ends as if it had added it.
    /// - Returns: Whether the library lists `book` in that very package;
    ///   false if another package with this ID or content arrived first.
    func listImportedBook(_ book: Book) -> Bool {
        // A package carries its original ID. A sync can list a different
        // revision between identification and publication. addBook alone
        // compares only content and would give two rows the same ID.
        if let listed = bookByID(book.id) {
            return FileImportService.isSameItem(listed.tmbDirectory, book.tmbDirectory)
        }
        guard library.addBook(book) else { return false }
        followFolder(of: book)
        return true
    }

    /// Ends the import of a package whose book the library refused, since a
    /// book with the same content joined it meanwhile (B85). The library's
    /// alert says so, and the package is left as the import found it:
    /// - a copy this import made is removed, or it would stay in the library
    ///   folder unlisted;
    /// - a package Remove from Library Only kept, which the import took back
    ///   where it lies, stays. Its removal marker is put back, or the launch
    ///   after the matching book is removed would list this one again.
    private func endRefusedPackageImport(_ imported: ImportedBook, request: ImportRequest) {
        importProgress.clear()
        let book = imported.book
        finishListedPackage(book.title, listed: bookByID(book.id) ?? duplicateMatch(for: book), opensReader: false, request: request)
        putBackRefusedPackages([imported])
    }

    /// Open the library's copy or explain the match in an alert the listener can read again.
    /// A pick at the Reading List adds that copy even if it arrived during the import (FU75).
    /// The list's words wait for the alert, and name the book's actual folder.
    private func finishListedPackage(_ title: String, listed: Book?, opensReader: Bool, request: ImportRequest) {
        if opensReader, let listed {
            openReader(afterImportOf: listed.id)
        } else {
            let sentence = ImportProgressWording.alreadyInLibrary(title, listedAs: listed?.title ?? title)
            presentAlert(sentence, title: ImportProgressWording.alreadyInLibraryTitle)
            tellEnd(ImportEndWords(sentence: sentence, isToldInLibrary: true))
        }
        if let listed { addImportedBooksToReadingList([listed], request: request) }
    }

    /// The end of a package's import, once the book is where it belongs:
    /// what the import has to tell (what is missing from the book, or the
    /// edited text it replaced), or else the reader, is shown, and the book
    /// joins the reading list when `request` asks. VoiceOver hears `end`,
    /// the import's end, and what joined. `kept` is the package if it stays on
    /// the iPhone.
    private func finishPackageImport(
        _ imported: ImportedBook,
        endingWith end: ImportEndWords?,
        openAfterImport: Bool,
        request: ImportRequest,
        keeping kept: [URL]
    ) {
        // The book as the library holds it now, in its folder.
        let book = bookByID(imported.book.id) ?? imported.book
        var end = end
        if let announcement = imported.announcement {
            presentAlert(
                ImportedBookNotice(bookID: book.id, name: book.title, title: book.title, text: announcement), keeping: kept
            )
            end?.isToldInLibrary = true
        } else if openAfterImport {
            openReader(afterImportOf: book.id)
        }
        tell(end, of: [book], opensReader: openAfterImport && imported.announcement == nil, request: request)
    }

    /// Ends an import made with `request`, once it has raised its alert and
    /// its questions: VoiceOver hears `end`, and `books`, which the import
    /// added, join the reading list when `request` asks. The list's words
    /// tell of them too, as does the reader when the import `opensReader`
    /// (`tellEnd(_:isToldOtherwise:)`).
    private func tell(_ end: ImportEndWords?, of books: [Book], opensReader: Bool = false, request: ImportRequest) {
        tellEnd(end, isToldOtherwise: opensReader || request.addsToReadingList)
        addImportedBooksToReadingList(books, request: request)
    }

    // MARK: - Async Zip Import

    /// Check if a ZIP file contains audio files (for audio book ZIP import).
    /// An archive holding a TextMouth package never does: an audiobook's
    /// package holds only its tracks beside its record, and the batch
    /// imports it as the package, with its places and transcript
    /// (`FileImportService.liesInTMBPackage(_:)`).
    nonisolated static func isAudioZip(url: URL) -> Bool {
        guard let archive = Archive.openedForReading(at: url) else { return false }
        return holdsOnlyTracks(archive.entries.lazy.map(\.path))
    }

    /// Whether an archive whose entries are at `paths` holds an audiobook's
    /// tracks and no book beside them: what makes a ZIP archive one
    /// audiobook (`isAudioZip(url:)`), and the answer a large RAR archive's
    /// question suggests (FR66, `CollectionArchive`).
    nonisolated static func holdsOnlyTracks(_ paths: some Sequence<String>) -> Bool {
        let audioExtensions = Set(BookFormat.audio.fileExtensions)
        var hasAudio = false
        var hasNonAudio = false
        for path in paths {
            guard !FileImportService.liesInTMBPackage(path) else { return false }
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            if ext.isEmpty || ext == "json" { continue } // Skip directories and manifest
            if audioExtensions.contains(ext) {
                hasAudio = true
            } else if BookFormat.detect(from: URL(fileURLWithPath: path))?.isBookBesideTracks == true {
                // A cover picture, or a comic book archive, beside the tracks
                // leaves them one audiobook, as before TextMouth read either
                // (FMT34).
                hasNonAudio = true
            }
        }
        return hasAudio && !hasNonAudio
    }

    /// At startup, clear abandoned extraction directories and the temporary
    /// ZIPs a quit left behind, off the main thread. Both sweeps leave
    /// active imports alone, including another running copy's.
    func removeLeftoverArchiveExtractions() {
        DispatchQueue.global(qos: .utility).async {
            ArchiveStandIn.removeLeftovers()
            ArchiveExtractionDirectory.removeLeftovers()
        }
    }

    /// Stops the import under way and those waiting behind it (TODO I05): a
    /// running batch stops before its next entry or book, keeps the books it
    /// already imported, and its summary says where it stopped; one that
    /// waits never starts (`mayStart(_:)`). The import overlay's Cancel
    /// button calls this, and the overlay says the imports are cancelling in
    /// place of the time left (FR10). Once they have stopped, VoiceOver hears
    /// that too (`endCancelledImport()`). Every question the stopped imports
    /// raised is withdrawn with them, and one they raise later is never asked
    /// (TODO I01): a duplicate's new copy is discarded, an original file is
    /// kept, and a ZIP archive's books stay where they are. Imports started
    /// afterwards, and their questions, are not affected.
    func cancelImports() {
        importOperationQueue.cancelEnqueued()
        withdrawProtectedImports()
        // On the phone Cancel also stops files still being copied, before
        // any import of theirs is queued. No import then ends to say so, or
        // to clear the progress, which would stay cancelling and keep the
        // next Cancel from being heard (B85).
        let nothingBegan = !isImporting && importProgress.state == ImportProgressState()
        importProgress.cancel()
        if nothingBegan {
            endCancelledImport()
        }
        withdrawCancelledImportDecisions()
    }

    /// Whether the import of the file named `fileName`, whose turn on the
    /// import queue has come, may start. It may not once Cancel was pressed
    /// while it waited: Cancel's hint says that it stops the waiting imports
    /// too, but only ZIP archives stopped, and the files chosen together with
    /// the one cancelled went on coming in (B85). Text typed in New from Text
    /// and a recording don't ask, since their import holds the only copy.
    private nonisolated func mayStart(_ fileName: String) -> Bool {
        guard ImportCancellation.current?.isCancelled == true else { return true }
        ImportCancellation.log(fileName, stopped: "before it started")
        DispatchQueue.main.async { self.endCancelledImport() }
        return false
    }

    /// A folder's archives wait in the queue separately. The listing
    /// and the destination must still be valid when each starts.
    private nonisolated func stillChosen(
        _ file: URL, in source: FileImportService.FolderSource?, toFolder path: String
    ) -> Bool {
        guard let source else { return true }
        do {
            guard source.isCurrent else { throw OriginalFileChanged() }
            try FileImportService.requireSeparateDestination(for: source.url, toFolder: path)
            return true
        } catch {
            DispatchQueue.main.async { self.presentImportError(error, importing: [file]) }
            return false
        }
    }

    /// Ends an import that Cancel stopped. VoiceOver hears so once for each
    /// press, from the first import to end after it: "Cancelling now..." was
    /// the last word, and nobody heard that it had stopped (B85). That end
    /// clears the progress, so those behind it add nothing. Nor is anything
    /// added to what an alert or other words said of an import, since such
    /// an end clears the progress too.
    private func endCancelledImport() {
        guard importProgress.state.isCancelling else { return }
        importProgress.clear()
        tellImportCancelled()
    }

    /// Has VoiceOver hear that an import was cancelled, once the overlay it
    /// was cancelled in has closed.
    func tellImportCancelled() {
        importWordsToTell.add(ImportEndWords(sentence: ImportCancelled().localizedDescription))
        bringWhatWaitsOnceClosed()
    }

    // MARK: - The Import Queue's Activity (FR10)

    /// Starts following the import queue's count of imports queued or
    /// running (`importActivityChanged(to:)`). The library starts it once,
    /// with its other observers.
    func observeImportActivity() {
        importOperationQueue.onActivityChanged = { [weak self] activeCount in
            self?.importActivityChanged(to: activeCount)
        }
    }

    /// Takes the import queue's new count of imports queued or running:
    /// the import overlay shows while any is, says how many wait behind the
    /// one it shows (FR10), and is cleared once none is, when the Mac tells
    /// of the short ones (B85).
    func importActivityChanged(to activeCount: Int) {
        // Assigned only when it changes, as `noteImportsQueued` publishes
        // only a change: each assignment publishes the library model, which
        // every Library window's list observes, and the count moves with
        // every import queued and every import done (REV13).
        let importing = activeCount > 0
        if isImporting != importing {
            isImporting = importing
        }
        importProgress.noteImportsQueued(activeCount)
        if activeCount == 0 {
            importProgress.clear()
            askAboutLockedArrivals()
            bringWhatWaitsOnceClosed()
        }
    }

    /// Starts telling what imports left to tell as the listener arrives
    /// where it is heard (`listenerPlace`), which `center` posts (B85), and
    /// bringing back an editor that waited for them (B106). The library
    /// starts it once, with its other observers.
    func observeTheListenersPlace(in center: NotificationCenter = .default) {
        center.publisher(for: ListenerPlace.arrivalNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                textDrafts.schedule(in: self)
                guard !importWordsToTell.isEmpty || hasWaitingImportPresentation else { return }
                bringWhatWaitsOnceClosed()
            }
            .store(in: &cancellables)
    }

    // MARK: - Speak Import Progress (FR10)

    /// Starts answering Speak Import Progress, from the Library menu or the
    /// key the user gave it, from any window. The library starts it once,
    /// with its other observers.
    func observeImportProgressRequests() {
        NotificationCenter.default.publisher(for: .speakImportProgress)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.speakImportProgress() }
            .store(in: &cancellables)
    }

    /// Has VoiceOver speak how the imports under way have got, every line
    /// the import overlay shows, or that none is under way, wherever the
    /// user is, without finding the overlay (FR10).
    func speakImportProgress() {
        VoiceOverAnnouncer.announce(importProgress.spokenStatus(whileImporting: isImporting))
    }

    /// Import a zip file asynchronously with progress tracking. The import
    /// takes the queue's cancellation as it is enqueued, so `cancelImports()`
    /// stops it while it waits as well as while it runs (TODO I05). The
    /// Library window `origin` that started it asks its questions (TODO I01).
    /// With `addingToReadingList`, as at the Reading List, the books it adds
    /// join the end of the reading list (FR09). With
    /// `applyingAfterImportingBehavior` false, the archive is a working copy
    /// TextMouth made itself and skips "After Importing a Book" (B43).
    ///
    /// `laterVolumes` are the files chosen with `url` whose names follow its
    /// own, as a RAR archive's volumes do. Those the archive was read from
    /// share its fate. Any other is imported by itself, once the archive's
    /// own import has ended: it is an archive of its own, or it is refused,
    /// and then `wholeArchive`, the name of the one that came in without it,
    /// is said (B281).
    func importZipAsync(
        from url: URL,
        toFolder folderPath: String,
        origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false,
        applyingAfterImportingBehavior: Bool = true,
        laterVolumes: [URL] = [],
        leftOutOf wholeArchive: String? = nil,
        asksAboutLockedBooks: Bool = true,
        web: WebImportOrigin? = nil,
        sourceFolder: FileImportService.FolderSource? = nil
    ) {
        let request = importRequest(
            from: origin,
            addingToReadingList: addingToReadingList,
            appliesAfterImportingBehavior: applyingAfterImportingBehavior,
            asksAboutLockedBooks: asksAboutLockedBooks
        )
        let cancellation = request.batch
        let progress = importProgress
        let queue = importOperationQueue
        // Read here, on the main actor, for the import queue.
        let chapterNames = self.chapterNames
        // Imports each of the files given by itself, as this one was asked for, unless Cancel came in between. With
        // `isWhole` the archive came in without them.
        let importAlone: @MainActor @Sendable ([URL], Bool) -> Void = { [weak self] files, isWhole in
            guard let self, !cancellation.isCancelled else { return }
            for file in files {
                importZipAsync(
                    from: file, toFolder: folderPath, origin: origin, addingToReadingList: addingToReadingList,
                    applyingAfterImportingBehavior: applyingAfterImportingBehavior,
                    leftOutOf: isWhole ? url.lastPathComponent : nil,
                    asksAboutLockedBooks: asksAboutLockedBooks, sourceFolder: sourceFolder
                )
            }
        }
        enqueueImport { [weak self] in
            guard let self, self.mayStart(url.lastPathComponent) else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let folderPath = DispatchQueue.main.sync { self.folderNow(at: folderPath) }
            guard self.stillChosen(url, in: sourceFolder, toFolder: folderPath) else { return }
            let request = request.importing(url)
            DispatchQueue.main.async { progress.showArchive(url.lastPathComponent) }
            do {
                // A RAR archive is unpacked once, into the ZIP archive that
                // stands in for it (FMT58), or straight to disk when it is
                // too large for one (FR66); a protected archive asks for its
                // password once and is read plain (FR65). Each is then
                // imported as a plain ZIP archive is.
                let questions = LibraryCollectionQuestions(library: self, request: request)
                let collection = try CollectionArchive(of: url, questions: questions, isCancelled: cancellation.check)
                defer { collection.remove() }
                // An archive holding one book, a DAISY book or an audiobook's
                // tracks, is named in the overlay with each step it begins,
                // as a single file is (FR10).
                let observers = progress.observeCollection {
                    progress.observeBook(url.lastPathComponent, then: queue.stepObserver)
                }
                let imported = try FileImportService.importCollection(
                    collection,
                    chosen: url,
                    toFolder: folderPath,
                    observers: observers,
                    existingBooks: { DispatchQueue.main.sync { self.archiveMatches } },
                    match: { self.lookForFile(withChecksum: $0) },
                    isCancelled: cancellation.check,
                    chapterNames: chapterNames,
                    web: web
                )
                if case .book(let imported) = imported { self.lookForFile(withChecksum: imported.book.md5Hash) }
                let request = request.reading(laterVolumes: collection.laterFiles, stamps: collection.laterFileStamps)
                let unread = RARVolumeNames.files(laterVolumes, without: collection.laterFiles)
                DispatchQueue.main.sync {
                    switch imported {
                    case .book(let book):
                        self.completeSingleImportedBook(book, originalURL: url, request: request)
                    case .batch(let result):
                        self.completeZIPImport(result, originalURL: url, folderPath: folderPath, request: request)
                    }
                    importAlone(unread, true)
                }
            } catch is CollectionImportDeclined {
                // The person cancelled the archive's question: nothing is
                // added, and nothing more is said, unless the overlay's
                // Cancel took the question away.
                ImportCancellation.log(url.lastPathComponent, stopped: "at its question")
                let others = laterVolumes.filter(OwnArchives.standsAlone)
                // Before this import counts as over, when the iPhone may sweep its scratch copies.
                DispatchQueue.main.sync {
                    self.endCancelledImport()
                    importAlone(others, false)
                }
            } catch is ImportCancelled {
                // Cancelled while the RAR archive was unpacked: said as a ZIP
                // batch cancelled while it was extracted is.
                DispatchQueue.main.sync {
                    self.completeZIPImport(
                        ZipImportResult(books: [], failures: [], cancellation: .whileExtracting),
                        originalURL: url, folderPath: folderPath, request: request.reading(unread: laterVolumes))
                }
            } catch {
                // An archive of its own among them didn't fail with this one.
                let others = laterVolumes.filter(OwnArchives.standsAlone)
                let failed = [url] + RARVolumeNames.files(laterVolumes, without: others)
                let refusal = ArchiveRefusal(error, ofFileNamed: url.lastPathComponent, leftOutOf: wholeArchive)
                DispatchQueue.main.sync {
                    self.presentImportError(refusal ?? error, importing: failed)
                    importAlone(others, false)
                }
            }
        }
    }

    /// Imports one chosen item on the import queue, as the Library window `origin`
    /// asked, and with `openAfterImport` opens its book once the book is in
    /// the library and its questions are answered (TODO I01). Other files
    /// import meanwhile; their questions wait their turn. With
    /// `addingToReadingList`, as at the Reading List, the book joins the
    /// end of the reading list (FR09). Only an item chosen by itself can
    /// stand for its folder (`importPlan(for:)`). With
    /// `applyingAfterImportingBehavior` false, `url` is a working copy
    /// TextMouth made itself and skips "After Importing a Book" (B43).
    func importSingleFileAsync(
        from url: URL,
        toFolder folderPath: String,
        openAfterImport: Bool = false,
        origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false,
        applyingAfterImportingBehavior: Bool = true,
        asksAboutLockedBooks: Bool = true,
        pageFile: URL? = nil,
        chosenAsFolder: Bool = false,
        sourceFolder: FileImportService.FolderSource? = nil
    ) {
        let request = importRequest(
            from: origin,
            opensAfterImport: openAfterImport,
            addingToReadingList: addingToReadingList,
            appliesAfterImportingBehavior: applyingAfterImportingBehavior && !chosenAsFolder,
            asksAboutLockedBooks: asksAboutLockedBooks
        )
        let queue = importOperationQueue
        let progress = importProgress
        // Read here, on the main actor, for the import queue.
        let chapterNames = self.chapterNames
        enqueueImport { [weak self] in
            guard let self, self.mayStart(url.lastPathComponent) else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let folderPath = DispatchQueue.main.sync { self.folderNow(at: folderPath) }
            guard self.stillChosen(url, in: sourceFolder, toFolder: folderPath) else { return }
            // The panel chose a folder. A file that took its name while the
            // import waited was never chosen, even if it looks like a book.
            if chosenAsFolder && !url.isFolder {
                let error = CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
                DispatchQueue.main.async { self.presentImportError(error, importing: [url]) }
                return
            }
            // A folder of several books is imported as a batch (FR79).
            if chosenAsFolder || FolderContents.isFolder(url),
               self.importsFolderOfBooks(url, toFolder: folderPath, request: request.importing(url),
                                         chapterNames: chapterNames, progress: progress) {
                return
            }
            let didAccessPages = pageFile?.startAccessingSecurityScopedResource() == true
            defer { if didAccessPages { pageFile?.stopAccessingSecurityScopedResource() } }
            // Inspect a folder's books together off the main thread, keeping
            // the folder's access until every child has had its turn.
            let plan = Self.importPlan(for: url)
            var looseIndexes = 0
            for (source, asksIfIndexFile) in plan {
                guard self.mayStart(source.lastPathComponent) else { return }
                // A loose EPUB index looks like a DAISY package by name.
                // Neither pack unrelated files nor send the listener back
                // to Import Folder for every one (B60, FU48).
                if !asksIfIndexFile, PublicationIndexFile.role(ofFileAt: source) == .packageDocument {
                    looseIndexes += 1
                    continue
                }
                let request = request.importing(source)
                do {
                    let observer = progress.observeBook(source.lastPathComponent, then: queue.stepObserver)
                    let imported = try Self.importSource(
                        source, asksIfIndexFile: asksIfIndexFile, toFolder: folderPath, observer: observer,
                        pageFile: source == url ? pageFile : nil, chapterNames: chapterNames
                    )
                    self.lookForFile(withChecksum: imported.book.md5Hash)
                    DispatchQueue.main.sync {
                        self.completeSingleImportedBook(imported, originalURL: source, request: request)
                    }
                } catch {
                    DispatchQueue.main.async { self.presentImportError(error, importing: [source]) }
                }
            }
            if looseIndexes > 0 {
                let allLoose = looseIndexes == plan.count
                DispatchQueue.main.async {
                    self.presentImportFailure(
                        IndexFileWording.loosePackages(in: url.lastPathComponent), importing: [url],
                        title: allLoose ? ImportProgressWording.nothingImportedTitle : ImportProgressWording.someFilesNotImportedTitle
                    )
                }
            }
        }
    }

    /// Imports `source`, one of the sources of a chosen item (`importPlan(for:)`), on the import queue: a folder as the book it
    /// is, a file chosen by itself as the book it is or stands for, and a file of a chosen folder as itself. A book that isn't
    /// added to the library is imported by it too (`TemporaryBook`).
    nonisolated static func importSource(
        _ source: URL, asksIfIndexFile: Bool, toFolder folderPath: String = "", observer: ImportStepObserver?, pageFile: URL? = nil,
        chapterNames: (any ChapterNameTranscriber)?
    ) throws -> ImportedBook {
        if FolderContents.isFolder(source) {
            return try FileImportService.importFolderItem(
                from: source, toFolder: folderPath, observer: observer, chapterNames: chapterNames
            )
        }
        if asksIfIndexFile {
            return try FileImportService.importChosenFile(from: source, toFolder: folderPath, observer: observer, pageFile: pageFile)
        }
        var imported = try FileImportService.importFileWithReport(from: source, toFolder: folderPath, observer: observer)
        // A folder import never offers to remove any of its files.
        imported.isFromFolder = true
        return imported
    }

    /// Looks through the folder `url` for books of their own (FR79), on the
    /// import queue, asking about its single files when it has any, and
    /// imports them as a batch, ending as a ZIP archive's batch ends, then
    /// its archives each by itself; false when the folder is imported as one
    /// item.
    nonisolated private func importsFolderOfBooks(
        _ url: URL, toFolder folderPath: String, request: ImportRequest, chapterNames: any ChapterNameTranscriber,
        progress: ImportProgress
    ) -> Bool {
        let cancellation = request.batch
        do {
            guard let original = FileIdentity(of: url) else { throw CocoaError(.fileReadNoSuchFile) }
            try FileImportService.requireSeparateDestination(for: url, toFolder: folderPath)
            let scanned = try FileImportService.folderBooks(
                in: url, looking: { DispatchQueue.main.async { progress.showFolder(url.lastPathComponent) } }
            )
            // A scan can take time even when it finds just one book.
            guard FileIdentity(of: url) == original else { throw OriginalFileChanged() }
            guard let found = scanned else { return false }
            // With no unpacked book to bring in there is nothing to ask: the
            // refusal is told alone, and the other files stay where they are.
            var everything = !found.unpacked.isEmpty
            let singles = found.singleFileCount
            if everything, singles > 0 {
                let questions = LibraryCollectionQuestions(library: self, request: request)
                guard let choice = questions.folder(url.lastPathComponent, books: found.unpacked.count, files: singles) else {
                    // Cancelled as an archive's question is.
                    ImportCancellation.log(url.lastPathComponent, stopped: "at its question")
                    DispatchQueue.main.sync { self.endCancelledImport() }
                    return true
                }
                everything = choice == .everything
            }
            // Neither a replacement folder nor its files were chosen, even
            // if their names match the ones we asked about.
            guard FileIdentity(of: url) == original else { throw OriginalFileChanged() }
            try FileImportService.requireSeparateDestination(for: url, toFolder: folderPath)
            let books = found.batch(includingSingles: everything)
            let existing = DispatchQueue.main.sync { self.archiveMatches }
            let result = FileImportService.importFolderBooks(
                books,
                of: found,
                toFolder: folderPath,
                existingHashes: existing.hashes,
                existingBookIDs: existing.ids,
                match: { self.lookForFile(withChecksum: $0) },
                progress: { report in DispatchQueue.main.async { progress.receive(report) } },
                isCancelled: cancellation.check,
                chapterNames: chapterNames
            )
            // A move during this batch also invalidates the archives
            // waiting to be queued, which came from the same listing.
            let archives = everything && found.source.isCurrent ? found.archives : []
            DispatchQueue.main.sync {
                // A folder of archives alone has no batch to sum up.
                if !books.books.isEmpty || !books.failures.isEmpty || archives.isEmpty {
                    self.completeZIPImport(result, originalURL: url, folderPath: folderPath, request: request)
                } else {
                    self.endImport(of: [url], wholeIn: nil)
                }
                // Queued before this import counts as over, when the iPhone
                // may sweep its copy of the folder.
                if !cancellation.isCancelled {
                    self.importArchives(archives, in: found.source, toFolder: folderPath, request: request)
                }
            }
        } catch {
            DispatchQueue.main.async { self.presentImportError(error, importing: [url]) }
        }
        return true
    }

    /// Imports each of the archives of a folder by itself, as when it is
    /// chosen alone (FR79), and never offers to delete one.
    private func importArchives(
        _ archives: [URL], in source: FileImportService.FolderSource, toFolder folderPath: String, request: ImportRequest
    ) {
        let sources = Self.bookSources(archives)
        for file in sources.books {
            if Self.importsAsArchive(file) {
                importZipAsync(
                    from: file, toFolder: folderPath, origin: request.origin,
                    addingToReadingList: request.addsToReadingList, applyingAfterImportingBehavior: false,
                    laterVolumes: sources.laterVolumes[file] ?? [], asksAboutLockedBooks: request.asksAboutLockedBooks,
                    sourceFolder: source
                )
            } else {
                importSingleFileAsync(
                    from: file, toFolder: folderPath, origin: request.origin,
                    addingToReadingList: request.addsToReadingList, applyingAfterImportingBehavior: false,
                    asksAboutLockedBooks: request.asksAboutLockedBooks, sourceFolder: source
                )
            }
        }
    }

    // MARK: - From a Web Address (FR67)

    /// Imports `download`, the file a web address answered with, into the
    /// library folder `folderPath`, as a file chosen in Open Book… is
    /// imported, on the import queue, with the import's own progress,
    /// duplicate question, and failure alert. Its book records the address
    /// (`Book.webSource`), and a web page starts in reader mode. The
    /// download's folder is removed once the import ends.
    ///
    /// An archive is imported as an archive chosen in Open Book… is: each
    /// book it holds for itself, with the path that identifies it on
    /// reload (`WebSource.archiveMember`). Its working copy skips
    /// "After Importing a Book" (B43), and its folder waits for the sweep
    /// of stale downloads (`WebFetcher.sweepStaleDownloads(now:)`), since
    /// the archive's questions may come after its import was queued.
    ///
    /// `reading` is how a web page is read: reader mode's article, or, for
    /// an address the library already holds a book of, that book's own
    /// reading, so Replace Existing reads the new copy as the old (FU24).
    ///
    /// With `addingToReadingList`, made at the Reading List, the book, or an
    /// archive's books, join the end of the reading list as files chosen
    /// there do (FU64).
    func importWebDownload(
        _ download: WebDownload, toFolder folderPath: String, from origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false, reading: HTMLReading = .article
    ) {
        guard !download.isArchive else {
            // One download, so there are no other volumes to group.
            // HTML inside an archive still opens as a local file does.
            importZipAsync(
                from: download.file,
                toFolder: folderPath,
                origin: origin,
                addingToReadingList: addingToReadingList,
                applyingAfterImportingBehavior: false,
                web: WebImportOrigin(source: download.source, reading: .wholePage)
            )
            return
        }
        let request = importRequest(
            from: origin,
            addingToReadingList: addingToReadingList,
            appliesAfterImportingBehavior: false
        )
        let queue = importOperationQueue
        let progress = importProgress
        enqueueImport { [weak self] in
            defer { WebFetcher.discard(download) }
            guard let self, self.mayStart(download.file.lastPathComponent) else { return }
            let folderPath = DispatchQueue.main.sync { self.folderNow(at: folderPath) }
            do {
                let observer = progress.observeBook(download.file.lastPathComponent, then: queue.stepObserver)
                let fetched = download.readingPage(as: reading)
                let imported = try FileImportService.importFileWithReport(
                    from: download.file,
                    checksum: nil,
                    toFolder: folderPath,
                    observer: observer,
                    web: WebImportOrigin(source: fetched.source, reading: reading, page: fetched.page)
                )
                self.lookForFile(withChecksum: imported.book.md5Hash)
                DispatchQueue.main.sync {
                    self.completeSingleImportedBook(imported, originalURL: download.file, request: request)
                }
            } catch {
                DispatchQueue.main.async { self.presentImportError(error) }
            }
        }
    }

    /// Imports `download` as a copy that is not added to the library: the
    /// new copy a reload puts in the place of the book it reloads
    /// (`replaceBook(_:with:prepare:)`), published in a package of its own
    /// in `folderPath` as a duplicate's new copy is, and read as `web`
    /// says. It runs on the import queue, after whatever waits there, with
    /// the import's progress; the download's folder is removed when it ends.
    /// - Returns: the copy, or why the file could not be imported.
    func importWebCopy(_ download: WebDownload, as web: WebImportOrigin, toFolder folderPath: String) async -> Result<Book, Error> {
        // Read here, on the main actor, for the import queue.
        let chapterNames = self.chapterNames
        return await importApart(named: download.file.lastPathComponent, cleanUp: { WebFetcher.discard(download) }) { observer in
            if download.isArchive {
                return try FileImportService.reloadArchive(
                    at: download.file, web: web, toFolder: folderPath, observer: observer, chapterNames: chapterNames
                )
            }
            return try FileImportService.importFileWithReport(
                from: download.file,
                checksum: nil,
                toFolder: folderPath,
                observer: observer,
                web: web
            ).book
        }
    }

    /// Imports `url`, a file or a folder, as a book that isn't added to the library (FR131): the one way in, on the Mac and the
    /// iPhone, for every command that opens something so. It runs on the import queue, after whatever waits there, with the
    /// import's progress and its Cancel. `url` is only read, "After Importing a Book" isn't asked, and nothing is announced.
    /// - Returns: The owner of the finished book, whose home goes with it unless somebody claims the book, or why there is none
    ///   (`TemporaryBook.make(from:observers:chapterNames:)`).
    func importTemporaryBook(from url: URL) async -> Result<TemporaryBook, Error> {
        // Read here, on the main actor, for the import queue.
        let chapterNames = self.chapterNames
        let progress = importProgress
        return await importApart(named: url.lastPathComponent) { observer in
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            return try TemporaryBook.make(from: url, observers: progress.observeCollection { observer }, chapterNames: chapterNames)
        }
    }

    /// Opens `url`, a file or a folder, in a reader as a temporary book (FR131): imported apart from the library
    /// (`importTemporaryBook(from:)`), registered as open, and shown by whatever opens this library's readers
    /// (`readerOpener`), which finds the book's own library among `sessions`.
    /// - Returns: The ID of the book that a reader was asked for, or why there is no book. Nothing is said or shown for a
    ///   failure: the command that asked does that.
    @discardableResult
    func openTemporaryBook(from url: URL, sessions: TemporaryBookSessions = .shared) async -> Result<UUID, Error> {
        await importTemporaryBook(from: url).flatMap { owner in
            // Nobody else has seen the owner, so the book is there to claim.
            guard let id = sessions.begin(owner) else { return .failure(CocoaError(.fileNoSuchFile)) }
            readerOpener(id)
            Task { await lookAtAudiobooks(temporaryBooks: sessions) }
            return .success(id)
        }
    }

    /// Takes back `owners`, the changed temporary books that an earlier run left (FR131), and has each shown
    /// (`temporaryBookReturner`) once what the stop cut off in it is settled (`settleAfterAStop(access:)`): in a reader of
    /// its own, unless the app shows it another way.
    ///
    /// A book that the library has too was being saved when TextMouth stopped. It is the library's then, and the private
    /// copy goes, so that one save never leaves two books.
    func bringBackTemporaryBooks(_ owners: [TemporaryBook], sessions: TemporaryBookSessions = .shared) async {
        let ids = sessions.takeBack(owners.filter { owner in
            let left = owner.imported.book
            guard let listed = bookByID(left.id) else {
                removeUnfinishedSave(of: left)
                return true
            }
            // What the listener did while the library's copy was made is only in the private record. Once the library's
            // book has been opened, its own state counts.
            if (listed.lastOpened ?? .distantPast) <= (left.lastOpened ?? .distantPast) { takeOver(left) }
            PhoneFileEditorDrafts.shared.takeDrafts(ofBook: left.id, from: left.home)
            owner.end()
            return false
        })
        for id in ids {
            await sessions.library(ofBook: id)?.settleAfterAStop()
            // A quit's Delete can have come first.
            guard sessions.holds(id) else { continue }
            if let temporaryBookReturner { temporaryBookReturner(id) } else { readerOpener(id) }
        }
        if !ids.isEmpty { await lookAtAudiobooks(temporaryBooks: sessions) }
    }

    /// Lays over the library's row of a temporary book what the listener did in it after the library's copy was made:
    /// `latest` is the book as its own library had it last. Everything else came with the copy.
    private func takeOver(_ latest: Book) {
        updateBook(id: latest.id) { row in
            if row.readingState != latest.readingState { row.readingState = latest.readingState }
            if row.editableMetadata != latest.editableMetadata { row.editableMetadata = latest.editableMetadata }
        }
    }

    /// Save to Library (FR131): makes the open temporary book `id` a book of this library, with its place, its bookmarks
    /// and everything else that was done in it, and turns its readers to the library's book, where what is read aloud goes
    /// on. Only `TemporaryBookSessions.save(_:)` calls it, which sees to it that a book is saved once.
    ///
    /// The library's own import of a TextMouth package copies the private package, keeping the book's ID, so the copy is
    /// checked and published as every import's. The row is in the index on the disk before anything else happens
    /// (`listOnceSaved(_:)`). Until then, and after any failure, the book stays temporary and as it was. The private copy
    /// goes only when the library has the book and the last reader of the copy has closed.
    ///
    /// Whether to keep both, when the library has a copy of the same file, is asked first and where the listener is
    /// (`TemporaryBookSessions.dialogs`). The library's own question can't be: it shows in a Library window, and none may
    /// be open, and its Replace Existing would let go of what was done in this book. A failure is told there too, and so is
    /// what works on the book just now (`workInTheWay(of:namingBook:)`): what comes of it would be the private copy's alone.
    ///
    /// Edit Text and Edit Manifest stop for the book, with words, since the files that the other app has open are those of
    /// the private copy.
    /// - Returns: Whether the library now has the book.
    func saveTemporaryBook(_ id: UUID, sessions: TemporaryBookSessions = .shared) async -> Bool {
        guard home == .shared, let own = sessions.library(ofBook: id), let start = own.bookByID(id) else { return false }
        do {
            // Said before the question, not after its answer.
            try own.checkNothingWorks(on: start)
            if let existing = duplicateMatch(for: start), await sessions.dialogs?.keepsBoth(start, existing) != true { return false }
            try await listCopy(of: start, from: own)
        } catch is ImportCancelled {
            // The Cancel of the import's progress, which stops a save as it stops an import.
            endCancelledImport()
            return false
        } catch {
            await sessions.dialogs?.tellsFailure(start, ImportFailure.reason(for: error))
            return false
        }
        // The copy took a while, and what the listener did meanwhile comes along.
        let readers = own.openReaders.readers(of: id)
        readers.forEach { $0.savePositionIfMoved() }
        if let latest = own.bookByID(id) { takeOver(latest) }
        readers.forEach { $0.turn(to: self) }
        let stopped = own.endFileEdits(ofReplaced: start)
        PhoneFileEditorDrafts.shared.takeDrafts(ofBook: id, from: own.home)
        sessions.finishSaved(id, in: self)
        // One announcement: a second would cut off the first.
        VoiceOverAnnouncer.announce(SentenceWording.joined([TemporaryBookWording.saved] + stopped))
        return true
    }

    /// Copies the package of the temporary book `book`, which its library `own` has written to the disk first, into this
    /// library and lists the copy. When that takes longer than two seconds, VoiceOver hears what it is waiting for.
    ///
    /// The book can be edited while it is copied. So the package is looked at before and after, and a copy of one that
    /// changed is thrown away and made again, up to three times.
    private func listCopy(of book: Book, from own: LibraryViewModel) async throws {
        // Said at once, not after a long copy.
        if dataDirectoryUnavailability != nil || LibraryPersistenceService.areIndexWritesSuspended {
            throw LibraryEditFailure(message: reasonIndexWasNotSaved)
        }
        // A large recording takes its time, and so does an import that waits in the queue ahead of this one.
        let patience = Task { @MainActor in
            try await Task.sleep(for: .seconds(2))
            VoiceOverAnnouncer.announce(TemporaryBookWording.saving)
        }
        defer { patience.cancel() }
        let (home, package) = (own.home, book.tmbDirectory)
        // Looks where the record is written, so that it finds no half-made one.
        let look = { try await OffMainWork.runThrowing(on: home.writes) { try PackageStamps(of: package) } }
        // The record changes with the place, all the time. `takeOver(_:)` brings what the copy's lacks.
        let record = "/" + TextMouthPaths.bookInfoFileName
        for isLastTry in [false, false, true] {
            // An edit that was saved in another app a moment ago is taken first, and once more after the look, so that
            // the look shows no text that the book's record doesn't know.
            try await own.takePendingEdits(of: book)
            let before = try await look()
            try await own.takePendingEdits(of: book)
            // What the readers and the queue still hold reaches the book's record. Where a save of the private book
            // failed, a copy made now could lack what the listener did last.
            own.openReaders.readers(of: book.id).forEach { $0.savePositionIfMoved() }
            try await OffMainWork.runThrowing { try home.waitForSaves() }
            let made = await importApart(named: book.title) { observer in
                try FileImportService.importTMBPackageWithReport(from: package, alwaysCopies: true, observer: observer).book
            }
            let after = try? await look()
            switch made {
            case .success(let copy):
                if after?.leavingOut(record) == before.leavingOut(record), own.workInTheWay(of: book) == nil {
                    return try listOnceSaved(copy)
                }
                removePackage(ofUnsaved: copy)
                try own.checkNothingWorks(on: book)
            case .failure(let error):
                // Where nothing changed, another try would fail as well.
                if isLastTry || after == before || error is ImportCancelled { throw error }
            }
        }
        throw LibraryEditFailure(message: TemporaryBookWording.changedWhileSaving)
    }

    /// Runs `work`, an import whose result the caller takes and the library doesn't, on the import queue, after whatever waits
    /// there. Its progress is shown under `name`, and a Cancel while it waited ends it before it begins. `cleanUp` runs at its
    /// end, however it ends.
    private func importApart<Made: Sendable>(
        named name: String, cleanUp: @escaping @Sendable () -> Void = {},
        _ work: @escaping @Sendable (@escaping ImportStepObserver) throws -> Made
    ) async -> Result<Made, Error> {
        let queue = importOperationQueue
        let progress = importProgress
        return await withCheckedContinuation { continuation in
            enqueueImport {
                let made: Result<Made, Error> = Result {
                    defer { cleanUp() }
                    try ImportCancellation.throwIfCancelled()
                    return try work(progress.observeBook(name, then: queue.stepObserver))
                }
                DispatchQueue.main.async {
                    progress.clear()
                    continuation.resume(returning: made)
                }
            }
        }
    }

    /// Publish one imported book, a document or a DAISY or audio ZIP, through
    /// the same duplicate question. A duplicate's question is queued behind
    /// any already waiting, holding the book, its original, and `request`, so
    /// the answer acts on this book whatever imports finish meanwhile (TODO
    /// I01). The original is handled, and the book opened when `request`
    /// asks, once the book is in the library: a question about the original
    /// comes first, and the book opens once it is answered.
    ///
    /// An import that left part of its book out still adds it, but announces
    /// what is missing once through the library's alert (or, for a duplicate,
    /// with the duplicate question, so the two never compete), and its
    /// original is never deleted or offered for deletion, whatever the
    /// preference. Such a book is not opened automatically either: the
    /// reader window would take focus from the warning in the library window.
    /// The entries a playlist import skipped (`ImportedBook.notice`) are
    /// presented the same way, with the same effect on opening.
    /// The original of a book copied from a folder of files, a DAISY book or
    /// a folder of tracks, is never deleted or offered for deletion either
    /// (`ImportedBook.mayDeleteOriginal`): the folder holds files the import
    /// did not copy. Nor is an RTFD's original, a folder, the archive a
    /// DAISY book's audio was taken from, which may hold the only copy of
    /// text that has no audio (FR113), an archive with another book beside
    /// the one imported (B261, B268) or with the track list that arranged it
    /// (FR59), or an EPUB imported as its narration (FMT46), the only copy of
    /// its pictures and layout; when the preference would have deleted one of
    /// them or asked, the reader is told once that it was kept and why
    /// (`originalKeptNotice`), as a book with parts left out is told.
    func completeSingleImportedBook(
        _ imported: ImportedBook,
        originalURL: URL,
        request: ImportRequest = ImportRequest()
    ) {
        let book = imported.book
        noteLockedArrival(imported, request: request)
        let kept = endImport(of: [originalURL] + request.laterVolumes, wholeIn: imported.holdsAllOfOriginal ? [book.id] : nil)
        // VoiceOver hears the end of the import (FR10), and how the naming
        // of a talking book's chapters went (FMT63), once the book is in the
        // library: a duplicate's new copy is asked about and may be
        // discarded, the old copy staying, so what it says waits for the
        // answer and is lost with a copy that is not kept (B60, B69).
        var finishedWords = importProgress.endHoldingAnnouncement(.book, chapterNaming: imported.chapterNaming)
        // Without an original to offer, a later duplicate answer cannot
        // delete it either.
        let deletableOriginal = imported.mayDeleteOriginal && request.appliesAfterImportingBehavior ? originalURL : nil
        // What the import has to tell (what is missing, an original kept
        // that the preference would have deleted, what a playlist skipped)
        // is presented in an alert, so the book is not opened over it.
        let announcement = imported.announcement(
            warning: importWarning(for: imported, tellsOfOriginal: mayLetOriginalGo(request) || !kept.isEmpty)
        )
        var request = request
        if announcement != nil {
            request.opensAfterImport = false
        }
        guard addBookCheckingDuplicate(
            book, originalURL: deletableOriginal, warning: announcement, request: request, finishedWords: finishedWords
        ) else {
            return
        }
        save()
        if let announcement {
            presentAlert(
                ImportedBookNotice(bookID: book.id, name: originalURL.lastPathComponent, title: book.title, text: announcement),
                keeping: kept
            )
            // How its chapters were named is not in the alert.
            finishedWords?.isToldInLibrary = imported.chapterNaming == nil
        }
        finishAddedBook(book, originalURL: deletableOriginal, request: request)
        // After Cancel no reader opens to tell of the book.
        tell(finishedWords, of: [book], opensReader: request.opensAfterImport && !request.isCancelled, request: request)
    }

    /// What an import of `imported` tells the reader once: its warning when
    /// it left part of the book out, or, when it `tellsOfOriginal`, that an
    /// original that may not be deleted (an RTFD's, an archive that holds
    /// more than the book imported, or a narrated EPUB) was kept and why
    /// (`ImportedBook.originalKeptNotice`): one the "After Importing a Book"
    /// preference would have deleted or asked about (`mayLetOriginalGo(_:)`),
    /// or a file another app sent that stays (B274). Nil when there is
    /// nothing to tell.
    private func importWarning(for imported: ImportedBook, tellsOfOriginal: Bool) -> String? {
        imported.warning ?? (tellsOfOriginal ? imported.originalKeptNotice : nil)
    }

    /// Whether the "After Importing a Book" preference deletes the originals
    /// of `request` or asks about them, so that one kept has to be told of.
    func mayLetOriginalGo(_ request: ImportRequest) -> Bool {
        request.appliesAfterImportingBehavior && configService.config.importDeleteBehavior != .keepOriginal
    }

    /// Both at the start of an archive and when it finishes, check every ID but only the library's own
    /// checksums. A feed item can share a file with a book, as in `Library.addBook` (FR11).
    private var archiveMatches: (hashes: Set<String>, ids: Set<UUID>) {
        (Set(library.books.lazy.filter { !$0.isFeedItem }.map(\.md5Hash)), Set(library.books.lazy.map(\.id)))
    }

    /// Publish a batch result while retaining an archive that still contains
    /// failed or unimported content, a book imported without all it
    /// holds, or books a cancel left unimported (`ZipImportResult
    /// .keepsOriginal`), or the only copy of the rest of a book
    /// (`tookOnlyPartOfABook`). This also covers empty/duplicate-only ZIPs.
    ///
    /// The batch's questions, whether to delete the archive and whether to
    /// put several books in a folder of their own, are queued in that order
    /// behind any already waiting, each holding this archive and these books
    /// and `request` (TODO I01); then, when the offer after importing is on,
    /// whether to transcribe each audiobook among them (FR05).
    ///
    /// A batch that brought no new book, and in which nothing failed, asks
    /// nothing, so the library's alert, titled "Nothing Imported", says what
    /// it found: that its books were already in the library, or what the
    /// archive held instead of a book.
    func completeZIPImport(
        _ result: ZipImportResult,
        originalURL: URL,
        folderPath: String,
        request: ImportRequest = ImportRequest()
    ) {
        // Matches can arrive during the import. Check the current rows once, then publish the new books
        // together so neither the duplicate check nor the library's observers rescan the list per book.
        var listed = archiveMatches
        var acceptedBooks: [Book] = []
        for book in result.books {
            guard !listed.ids.contains(book.id), !listed.hashes.contains(book.md5Hash) else { continue }
            listed.ids.insert(book.id)
            if !book.isFeedItem { listed.hashes.insert(book.md5Hash) }
            acceptedBooks.append(book)
        }
        if !acceptedBooks.isEmpty { library.books.append(contentsOf: acceptedBooks) }
        if request.asksAboutLockedBooks && !request.isCancelled {
            lockedArrivals += acceptedBooks.map(\.id).filter(result.lockedBookIDs.contains)
        }
        save()
        let acceptedIDs = Set(acceptedBooks.map(\.id))
        // A match at insertion proves nothing about the other copy's
        // files. Its transcript may be only in the package we couldn't
        // list (B284). Keep a sent archive just as we keep a chosen one.
        let lateDuplicates = result.books.count - acceptedBooks.count
        if lateDuplicates > 0 {
            let refused = result.refusedPackages(excluding: acceptedIDs)
            putBackRefusedPackages(refused, originals: [(originalURL, request.originalStamp)] + request.laterOriginals)
        }
        // A skipped book may have gone since verification. The same row
        // must still be there at insertion and at the iPhone's Inbox check.
        var missing = result.skippedLibraryHashes
        var wholeIDs = acceptedIDs
        for book in library.books where !book.isFeedItem {
            if missing.isEmpty { break }
            if let verified = result.skippedBookIDs[book.md5Hash], verified != book.id { continue }
            if missing.remove(book.md5Hash) != nil { wholeIDs.insert(book.id) }
        }
        let unproven = result.skippedUnproven || lateDuplicates > 0 || !missing.isEmpty
        let foundNothing = result.foundNoNewBook && result.skippedDuplicates == 0
        // A folder is never deleted, and may hold files that are in no book.
        let isFolder = result.isFolder || FolderContents.isFolder(originalURL)
        let whole = !result.keepsOriginal && !foundNothing && !unproven && !isFolder
        let kept = endImport(
            of: [originalURL] + request.laterVolumes, wholeIn: whole ? Array(wholeIDs) : nil
        )
        // VoiceOver counts only the books that joined.
        var progressResult = ZipImportResult(
            books: acceptedBooks, failures: result.failures,
            notices: result.notices.filter { acceptedIDs.contains($0.bookID) }, lacksSound: result.lacksSound,
            incompleteBooks: result.incompleteBooks, cancellation: result.cancellation,
            skippedDuplicates: result.skippedDuplicates + lateDuplicates,
            skippedUnproven: unproven && (mayLetOriginalGo(request) || !kept.isEmpty),
            nonBookFiles: result.nonBookFiles
        )
        progressResult.isFolder = isFolder
        progressResult.notices.forEach { $0.log() }
        var end = importProgress.endHoldingAnnouncement(.batch(progressResult))
        // Count only accepted books in the alert too. A matching book
        // can arrive between the archive's snapshot and insertion.
        if let failureSummary = progressResult.failureSummary {
            // Never the bare "Error": the books that came in are in the
            // library, so the title says what the batch left out.
            presentAlert(
                failureSummary,
                title: ImportProgressWording.zipAlertTitle(for: result, addedBooks: acceptedBooks.count),
                keeping: kept, batchSummary: true
            )
        } else if progressResult.foundNoNewBook {
            presentAlert(
                ImportProgressWording.nothingImported(from: originalURL.lastPathComponent, result: progressResult),
                title: ImportProgressWording.nothingImportedTitle,
                keeping: kept
            )
        }
        if whole, !result.tookOnlyPartOfABook, !acceptedBooks.isEmpty,
           let question = originalFileQuestion(for: originalURL, of: nil, request: request) {
            ask(question)
        }
        // The books are in. A close while a question waits, this archive's
        // or another import's, must never ask the listener to import them
        // again (B121).
        archiveReport?(originalURL, progressResult)
        let isAskedAboutAFolder = acceptedBooks.count > 1 && !request.isCancelled
        if isAskedAboutAFolder {
            var batch = ImportDecision.ZipBatch(archiveURL: originalURL, books: acceptedBooks, folderPath: folderPath)
            batch.isFolder = isFolder
            let question = ImportDecision(kind: .zipFolder(batch), request: request)
            ask(question)
            // An alert still reports a partial import even after withdrawal.
            if !progressResult.hasSummary { end?.folderQuestion = question.id }
        }
        // Cancel may also have arrived between finishing and asking.
        if acceptedBooks.count > 1, !progressResult.hasSummary, request.isCancelled {
            end?.isToldInLibrary = false
        }
        // Each audiobook the archive held is offered for transcription, one
        // at a time, after the archive's own questions (FR05).
        for book in acceptedBooks {
            offerTranscription(of: book, request: request)
        }
        tellEnd(end, isToldOtherwise: request.addsToReadingList)
        // The answer about a folder, which may move them, tells where
        // several books are.
        addImportedBooksToReadingList(acceptedBooks, request: request, isToldNow: !isAskedAboutAFolder)
    }

    /// Tells the reader why an import failed: the library's alert says why,
    /// and a listener in another window, who does not hear it come up, hears
    /// that it failed (FR10). `sources` is the file that failed, and after an
    /// archive's its later volumes: they stay on the iPhone if another app sent
    /// them, whatever ended the import (B274).
    private func presentImportError(_ error: Error, importing sources: [URL] = []) {
        // An import the reader cancelled (the Cancel button killed the
        // conversion it was waiting on) is no failure, and has nothing to
        // alert.
        guard !(error is ImportCancelled) else {
            endCancelledImport()
            return
        }
        presentImportFailure(error.localizedDescription, importing: sources)
    }

    /// A failure may cover one file or several files of a folder at once.
    private func presentImportFailure(_ message: String, importing sources: [URL], title: String? = nil) {
        let kept = sources.isEmpty ? [] : endImport(of: sources, wholeIn: nil)
        #if os(iOS)
        // The phone's alert for a failed import is titled as the spec asks.
        presentAlert([message], title: title ?? ImportProgressWording.nothingImportedTitle, keeping: kept)
        #else
        presentAlert([message], title: title, keeping: kept)
        #endif
        tellEnd(importProgress.endHoldingAnnouncement(.failure))
    }

    // MARK: - Import

    /// Create a new book from user-entered text (paste/type). The package is
    /// staged and published like every import's, so a failure leaves nothing
    /// in the library. A submitted editor returns with its fields intact
    /// and the reason, even if the draft itself could not be written. The Library window
    /// `origin` asks the duplicate question, if one arises (TODO I01). With
    /// `addingToReadingList`, as at the Reading List, the book joins the
    /// end of the reading list (FR09). The import overlay names the book by
    /// its title and the step it is at, as it names a file imported (FR10).
    func createBookFromText(
        title: String,
        author: String,
        text: String,
        toFolder folderPath: String = "",
        from origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false,
        editor: NewFromTextModel? = nil
    ) {
        let bookTitle = TextImportPolicy.resolvedTitle(title)
        let fileName = TextImportPolicy.textFilename(for: bookTitle)
        // Like a recording, give the duplicate question its own batch.
        // Cancel Import must never answer it by discarding the new text.
        let request = ImportRequest(origin: origin, addsToReadingList: addingToReadingList)
        let queue = importOperationQueue
        let progress = importProgress
        enqueueSave { [self] in
            let folderPath = DispatchQueue.main.sync { self.folderNow(at: folderPath) }
            do {
                // The overlay names the book by the title typed, and the
                // step it is at, from creating its package on (FR10).
                let imported = try FileImportService.importText(
                    text,
                    title: bookTitle,
                    author: author,
                    fileName: fileName,
                    toFolder: folderPath,
                    observer: progress.observeBook(bookTitle, startingAt: .preparingPackage, then: queue.stepObserver)
                )
                // A text discarded as one the library has is gone.
                self.lookForFile(withChecksum: imported.book.md5Hash)
                // Synchronously, as every import adds its book: before the
                // import's storage work ends (TODO S04).
                DispatchQueue.main.sync {
                    // VoiceOver hears the end of the import once the book is
                    // in the library, not before a duplicate's question is
                    // answered (B69).
                    let finishedWords = self.importProgress.endHoldingAnnouncement(.book)
                    let added = self.addAuthoredBook(
                        imported.book, request: request, finishedWords: finishedWords
                    ) { [weak self] outcome in
                        switch outcome {
                        case .failure(let error) where !(error is ImportCancelled):
                            self?.returnText(editor, titled: bookTitle, from: origin, error: error)
                        case .success, .failure:
                            // Cancel on the duplicate's question discards
                            // the copy, as its hint says. The library holds
                            // the same text, which is what it matched by.
                            editor?.retire()
                        }
                    }
                    if added {
                        self.tell(finishedWords, of: [imported.book], request: request)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.returnText(editor, titled: bookTitle, from: origin, error: error)
                }
            }
        }
    }

    /// Gives a text whose book, `title`, could not be made back to its
    /// editor, which shows the reason and has it said, so no alert does. A
    /// listener in another window, who sees no editor come back, hears that
    /// the book failed, as for every import (`presentImportError(_:)`).
    private func returnText(
        _ editor: NewFromTextModel?, titled title: String, from origin: ImportOrigin?, error: Error
    ) {
        guard let editor else {
            presentImportError(error)
            return
        }
        importProgress.clear()
        editor.saveFailure = error.localizedDescription
        textDrafts.reopen(editor, from: origin, in: self)
        tellEnd(ImportEndWords(sentence: ImportProgressWording.failed(title), isToldInLibrary: true))
    }

    /// Import one or more files from URLs into the specified folder. A
    /// DAISY book's folder is imported as that book (`importSources(for:)`).
    /// The Library window `origin` that chose them asks their questions
    /// (TODO I01). With `addingToReadingList`, as for files chosen at the
    /// Reading List, the books join the end of the reading list in the order
    /// they reach the library (FR09).
    ///
    /// A TextMouth package, which the Open Book… panel offers, is opened as
    /// the book it holds, as when it is opened from Finder
    /// (`openTMBPackage(from:toFolder:from:addingToReadingList:opensReader:)`):
    /// a book the library lists opens where it is, and any other is imported
    /// into `folderPath` and, with `addingToReadingList`, the reading list,
    /// as a file is. Of several packages chosen at once, only the first
    /// opens a reader.
    ///
    /// Pass `applyingAfterImportingBehavior: false` when `urls` are working
    /// copies TextMouth made itself (such as Add from URL's downloads or the
    /// iPhone's scratch copies), so "After Importing a Book" never asks
    /// about or deletes them (B43).
    func importFiles(
        urls: [URL],
        toFolder folderPath: String = "",
        from origin: ImportOrigin? = nil,
        addingToReadingList: Bool = false,
        passwords: ImportPasswordAsking = .whenNeeded,
        applyingAfterImportingBehavior: Bool = true
    ) {
        // A protected book chosen by itself is asked about first (FR41); the
        // import carries on from the answer. Others are asked about once the
        // import has ended (FU10).
        if passwords == .whenNeeded,
           askForPasswordsBeforeImporting(urls, from: origin, proceed: { [weak self] in
               self?.importFiles(
                   urls: urls, toFolder: folderPath, from: origin,
                   addingToReadingList: addingToReadingList, passwords: .never,
                   applyingAfterImportingBehavior: applyingAfterImportingBehavior
               )
           }) {
            return
        }
        let asks = passwords != .never
        // Only the first package opens a window; the others are imported.
        var hasOpenedPackage = false
        // A transcript file (`TimedTextFormat.cueFileFormats`) chosen with its
        // audio is attached to that audio's book as it is imported, and a page
        // file chosen with its Kindle book is kept in the book's package (DR13).
        // The volumes of a RAR archive chosen together are one archive (FMT58).
        let sources = chosenBookSources(urls)
        for url in sources.books {
            if FileImportService.isBookPackage(url) {
                openTMBPackage(
                    from: url,
                    toFolder: folderPath,
                    from: origin,
                    addingToReadingList: addingToReadingList,
                    opensReader: !hasOpenedPackage
                )
                hasOpenedPackage = true
            } else if Self.importsAsArchive(url) {
                importZipAsync(
                    from: url,
                    toFolder: folderPath,
                    origin: origin,
                    addingToReadingList: addingToReadingList,
                    applyingAfterImportingBehavior: applyingAfterImportingBehavior,
                    laterVolumes: sources.laterVolumes[url] ?? [],
                    asksAboutLockedBooks: asks
                )
            } else {
                importSingleFileAsync(
                    from: url,
                    toFolder: folderPath,
                    origin: origin,
                    addingToReadingList: addingToReadingList,
                    applyingAfterImportingBehavior: applyingAfterImportingBehavior,
                    asksAboutLockedBooks: asks,
                    pageFile: sources.pageFiles[url]
                )
            }
        }
    }
}
