import Combine
import SwiftUI
import TextMouthBase
import UIKit

/// The iPhone's one step before the shared import, for the whole process
/// (the spec's "Importing"): every file a person picks with Add to Library,
/// and every file another app sends, is copied under coordination into a
/// scratch folder of the app's own (`PhoneImportCopyRun`), and only the
/// copy is handed to the library. Files that arrive while a copy runs wait
/// their turn.
///
/// It also does what the shared import can't on a phone:
/// - holds files sent before the library has started, and gives them to it
///   once it has (`PhoneImportHolding`);
/// - never stops a playing book for a file another app sends;
/// - presents the waiting import question itself, since the Mac's presenter
///   never shows one on iOS, and answers at once the two it never shows
///   (`PhoneImportQuestion.automaticAnswer(for:)`);
/// - keeps a background task while anything imports, and the screen awake
///   while the app is in front;
/// - sweeps its scratch copies once nothing imports and no question waits,
///   and at launch;
/// - leaves a file another app sent in the Inbox until the library has it,
///   and offers one that failed again (`PhoneSentFiles`, B274);
/// - keeps the names of what imports in a small file, so a close that stops
///   an import is named at the next launch (`PhoneImportRecord`).
@MainActor
final class PhoneImportCopier: ObservableObject {
    /// The process's one copier, over the app's one model.
    static let shared = PhoneImportCopier(model: TextMouthAppDelegate.model)

    /// What a request's books do once copied.
    enum Destination {
        /// Picked with Add to Library: imported into the folder the Library
        /// showed, and not opened, so focus stays where it was. Picked while
        /// the Reading List showed, the books also join that list, as on the
        /// Mac (FU64).
        case library(PhoneAddToLibraryRequest)
        /// Sent by another app: imported at the library's top, as the Mac's
        /// opened files are, and opened or not as the route says.
        case opened(PhoneImportHolding.Route)
    }

    /// One batch of files to copy and import.
    private struct Request {
        let urls: [URL]
        let destination: Destination
        /// The names a resent volume needs in the scratch folder only.
        var volumeNames: [URL: String] = [:]
    }

    /// The copy under way, for the progress card; nil between copies.
    @Published private(set) var copyStatus: PhoneImportCopyRun.Status?
    /// Whether anything imports: a copy, a copy waiting its turn, or the
    /// shared import. The progress card shows while it does.
    @Published private(set) var isUnderWay = false
    /// The question the sheet asks now, nil while none waits.
    @Published private(set) var question: PhoneImportQuestion?
    /// The files other apps sent that the library doesn't have and nothing
    /// imports now, which Settings lists under Storage (B274).
    @Published private(set) var keptFiles: [PhoneSentFiles.Kept] = []
    /// The folder the Add to Library sheet imports into while it shows; nil
    /// while it doesn't.
    @Published var addToLibraryFolder: PhoneAddToLibraryRequest?
    /// Returns VoiceOver to the button that opened that sheet (FR109). Nil when a keyboard shortcut opened it, and once
    /// something was chosen in it.
    private var returnToButton: (@MainActor () -> Void)?
    /// The kept file whose row in Settings opened the alert about it, and what sends VoiceOver on when that row goes with
    /// the file (B325). Nil when no row opened the alert, and once the row is known to stay.
    private var askedRow: (file: PhoneSentFiles.Kept.ID, leave: @MainActor () -> Void)?

    /// The app's model.
    private let model: PhoneAppModel
    /// What is held, and when the last hand-off was.
    private var holding = PhoneImportHolding()
    /// Activation can come again while the launch report is still queued.
    private var isReportingLastRun = false
    /// Only replace provisional entries when this copy actually wrote them.
    private var recordedCopy = false
    /// The files other apps sent, and which of them the library has.
    private var sentFiles: PhoneSentFiles
    /// Those of them that Cancel Import kept from the library, to be told of.
    private var stoppedFiles: [URL] = []
    /// Removes the app's own files, one removal after another, so that a list
    /// of the Inbox made for an earlier one never replaces a later one's.
    private let removals = DispatchQueue(label: "com.textmouth.phone-import-removals", qos: .utility)
    /// Requests waiting for the copy under way.
    private var waiting: [Request] = []
    /// The copy under way.
    private var run: PhoneImportCopyRun?
    /// Ends the background task held while anything imports.
    private var endHold: (@MainActor () -> Void)?
    /// Lets go of this copier's hold on the screen's sleep, while it has one.
    private var endScreenHold: (@MainActor () -> Void)?
    /// The pending re-check of the sweep's moment after a quiet period.
    private var sweepCheck: DispatchWorkItem?
    /// Whether `install()` has run.
    private var isInstalled = false
    /// The library's publishers and the notification this copier follows.
    private var subscriptions = Set<AnyCancellable>()
    /// The observer of the library becoming available.
    private var availabilityObserver: NSObjectProtocol?

    /// A copier over `model`'s library and session, and the files in `inbox`: the app's one, or a test's own.
    init(model: PhoneAppModel, inbox: URL? = PhoneImportCopier.inboxFolder) {
        self.model = model
        sentFiles = PhoneSentFiles(inbox: inbox)
    }

    /// The library imports go to.
    private var library: LibraryViewModel { model.library }

    // MARK: - Installing

    /// Starts the copier, once: it takes the files other apps send from the
    /// life cycle, follows the library's imports and questions, and sweeps
    /// what an earlier run left. Safe before any window exists, so the app
    /// delegate may call it at launch; the root view calls it too, as it
    /// first appears.
    ///
    /// **Not verified:** a file sent at a cold launch arrives in the scene's
    /// connection options, before the root appears, and goes the
    /// foundation's way (imported directly, its scope taken by the shared
    /// import) unless the app delegate has called this first.
    func install() {
        guard !isInstalled else { return }
        isInstalled = true
        model.lifeCycle.openedFiles = { [weak self] urls in
            self?.receiveOpenedFiles(urls)
        }
        model.lifeCycle.onDidBecomeActive { [weak self] in
            self?.releaseHeldFiles()
        }
        // A talking book's chapters are named from its audio only while the
        // app is on the screen (FMT63, D4): leaving it stops the naming, and
        // the book keeps its own names.
        PhoneChapterNamingLifeCycle.install(
            on: model.lifeCycle,
            launchedInBackground: UIApplication.shared.applicationState == .background
        )
        // A batch's quarters are said only while no book plays.
        library.importProgress.isBookPlaying = { [weak session = model.session] in
            session?.isAnyBookPlaying == true
        }
        // What imports have to tell waits while a recording runs, as it does
        // while a book plays (`PhoneSession`), and comes as the last ends.
        PhoneAudioSession.shared.$recordingHolds
            .dropFirst()
            .filter { $0 == 0 }
            .sink { [weak library = library] _ in library?.bringWhatWaitsOnceClosed() }
            .store(in: &subscriptions)
        // The library's own values, delivered on the main queue, a turn
        // after each change, as the team's rule asks.
        library.$isImporting
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.importsChanged() }
            .store(in: &subscriptions)
        // A question that arose while the library's alert showed is asked
        // once the alert has closed (`PhoneImportQuestion.toShow(in:)`).
        library.$importDecisions.map { _ in () }
            .merge(with: library.$phoneImportSheet.map { _ in () })
            .merge(with: library.$importPasswordRequest.map { _ in () })
            .merge(with: library.$collectionQuestion.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.questionsChanged() }
            .store(in: &subscriptions)
        // A library that wasn't there at launch takes the files held for it
        // once Try Again finds it.
        availabilityObserver = NotificationCenter.default.addObserver(
            forName: .dataDirectoryDidBecomeAvailable,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.releaseHeldFiles()
                self?.tellOfLastRun()
            }
        }
        // Update the launch report synchronously, before a question
        // can appear. The record holds no book text or secret.
        library.archiveReport = { archive, result in
            PhoneImportRecord.recordArchive(archive, finishedWith: result, in: Self.recordFile)
        }
        // A sent file whose import failed is still here, to be offered again.
        // Each volume of an archive is told of with its first (B281).
        library.importEnded = { [weak self] sources, books in
            guard let self else { return [] }
            let files = sources.map { sentFiles.ended($0, wholeIn: books) }
            guard let books else { return sentFiles.stillHere(files.compactMap { $0 }) }
            if let source = sources.first, files.first != .some(nil) {
                PhoneImportRecord.noteWhole(
                    source, in: books, laterFiles: files.dropFirst().compactMap { $0?.lastPathComponent }, recordedIn: Self.recordFile
                )
            }
            return []
        }
        // What came beside a book the library has, and is in no book now, stays, and no alert says so (B281).
        library.companionsLeftOut = { [weak self] source, withItsBook in
            guard let self else { return }
            let staying = sentFiles.stillHere(sentFiles.leaveOut(companionsOf: source, withItsBook: withItsBook))
            guard !staying.isEmpty else { return }
            library.tellOfImport(PhoneImportWording.alertMessage("", keeping: staying.map(\.lastPathComponent)))
        }
        readLastRun()
        questionsChanged()
        updateUnderWay()
    }

    /// Read the previous report before the first sweep or a new import, once the phone allows it.
    private func readLastRun() {
        holding.readLastRun(at: Self.recordFile, protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable)
    }

    /// Whether `rootAppeared()` has run.
    private var hasRootAppeared = false

    /// Takes the first appearance of the root view: the copier is installed
    /// if it wasn't, and once VoiceOver has settled on the first screen,
    /// what a close stopped importing is said.
    func rootAppeared() {
        install()
        guard !hasRootAppeared else { return }
        // The app delegate may have installed the copier before unlock.
        if holding.lastRun == nil { readLastRun() }
        hasRootAppeared = true
        #if DEBUG
        // Exercise the real import sheet once without unpacking gigabytes.
        // No importer waits on this answer or acts on it.
        if let name = PhoneLaunchRequest.largeArchiveName(ProcessInfo.processInfo.environment) {
            library.askLargeCollection(
                id: UUID(), name: name, unpackedSize: 5_000_000_000, suggested: .oneAudiobook, answer: CollectionAnswer()
            )
        }
        #endif
        guard holding.lastRun?.entries.isEmpty == false else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchSentenceDelay) {
            self.tellOfLastRun()
        }
    }

    /// Tells the earlier run's report, once. An unfinished import asks for a
    /// retry, and an archive whose books came in gives only its counts. An
    /// unfinished import of a file still in the Inbox is offered again in the
    /// alert a failed one has (B274). Only a library that has started knows
    /// what came in: one that is found later is asked then.
    private func tellOfLastRun() {
        guard hasRootAppeared, library.hasStartedLibrary, !isReportingLastRun,
              var record = holding.lastRun, !record.entries.isEmpty else { return }
        isReportingLastRun = true
        // Requests still waiting for a copy have not yet changed the record.
        record.keepSentFiles(inUse: Set(busyFiles.compactMap(sentName(of:))))
        let whole = record.reportAfterClose(in: library, sentFiles: sentFiles) { [weak self] pending in
            self?.holding.updateLastRun(pending, at: Self.recordFile) == true
        }
        remove(whole)
    }

    /// How long after the first screen appears what a close stopped is said:
    /// time for VoiceOver to land on the screen and read it first.
    private static let launchSentenceDelay: TimeInterval = 1.5

    // MARK: - Arriving

    /// Shows the Add to Library sheet over `location`, the Library's: books
    /// go into the current folder or Library Root outside Folders. At the
    /// Reading List, they also join the list (FU64). `returning` sends
    /// VoiceOver back to the button that asked, if nothing is chosen.
    func showAddToLibrary(at location: LibraryLocation, returning: @escaping @MainActor () -> Void) {
        returnToButton = returning
        addToLibraryFolder = PhoneAddToLibraryRequest(location: location)
    }

    /// Something was chosen in the Add to Library sheet. What the choice
    /// brings takes VoiceOver, so the sheet's closing returns it nowhere.
    func choseInAddToLibrary() {
        returnToButton = nil
    }

    /// The Add to Library sheet has closed: with nothing chosen, VoiceOver
    /// goes back to the button that opened it (FR109). An alert or a question
    /// that waited for the sheet comes up in a moment and takes VoiceOver, so
    /// then nothing is asked for.
    func addToLibraryClosed() {
        let returning = returnToButton
        returnToButton = nil
        if !library.hasWaitingImportPresentation { returning?() }
    }

    /// Copies and imports `urls`, picked in the Add to Library sheet that
    /// `request` made, into its folder, and into the reading list when it
    /// asks (FU64), once that sheet has closed (`afterPicking`). The book is
    /// not opened.
    func addPicked(_ urls: [URL], for request: PhoneAddToLibraryRequest) {
        guard !urls.isEmpty else { return }
        Self.afterPicking(urls, batch: library.importOperationQueue.currentCancellation) { [weak self] in
            self?.enqueue(Request(urls: urls, destination: .library(request)))
        }
    }

    /// Copies and imports `urls`, which an action in Shortcuts gave (FR128),
    /// as if picked over All Items: into Library Root, and not opened. Opened,
    /// the book would be the one that Continue Listening goes on with. The
    /// action says "Importing Dune" itself.
    func addForAnAction(_ urls: [URL]) {
        let top = LibraryLocation(category: .allItems, folderPath: "")
        enqueue(Request(urls: urls, destination: .library(PhoneAddToLibraryRequest(location: top))))
    }

    /// Says why the picker gave no files, `error`, in the library's alert, as
    /// the Mac's does: the system's own words, with no file to name. The
    /// sheet only stayed as it was, and nothing was heard (B85).
    func pickingFailed(_ error: Error) {
        library.presentAlert(error.localizedDescription, title: ImportProgressWording.nothingImportedTitle)
    }

    /// Says "Importing Dune" of `urls`, just picked, and then runs `start`,
    /// both once the picker and the sheet over the Library have closed, which
    /// would cut the sentence off. It goes first, and waits for VoiceOver's
    /// own speech, so an import that ends at once, as that of a package the
    /// library already has does, is never heard to end before it began (B85).
    /// The files already belong to the batch while the picker closes, so
    /// Cancel Import in that interval stops their announcement and copy.
    static func afterPicking(_ urls: [URL], batch: ImportCancellation, start: @escaping @MainActor () -> Void) {
        VoiceOverAnnouncer.afterSheetCloses {
            guard !batch.isCancelled else { return }
            if let sentence = ImportProgressWording.starting(urls) {
                VoiceOverAnnouncer.announce(sentence, priority: .low)
            }
            start()
        }
    }

    /// Takes `urls`, sent by another app: held until the library has
    /// started, then copied and imported. With a book playing, the book goes
    /// on and nothing is said until the import ends; otherwise "Importing
    /// Dune" is said, and the book opens once imported.
    func receiveOpenedFiles(_ urls: [URL], numberedNames: [URL: String] = [:]) {
        guard !urls.isEmpty else { return }
        guard library.hasStartedLibrary else {
            holding.hold(urls)
            return
        }
        let route = PhoneImportHolding.route(isBookPlaying: model.session.isAnyBookPlaying)
        if route == .importAndOpen,
           let sentence = ImportProgressWording.starting(urls) {
            PhoneAnnouncer.say(sentence)
        }
        // The volumes of an archive sent one by one join what the Inbox already holds of it (B281).
        let selection = PhoneSentFiles.volumeSelection(urls, in: sentFiles.inbox)
        let names = selection.names.merging(numberedNames) { conventional, _ in conventional }
        enqueue(Request(urls: selection.files, destination: .opened(route), volumeNames: names))
    }

    /// Activation and the library's return both give a locked report another chance before a new copy starts.
    private func releaseHeldFiles() {
        let wasWaiting = holding.lastRun == nil
        if wasWaiting { readLastRun() }
        if library.hasStartedLibrary, !holding.heldFiles.isEmpty { receiveOpenedFiles(holding.takeHeldFiles()) }
        if wasWaiting { tellOfLastRun() }
    }

    // MARK: - Files That Stay (B274)

    /// Notes that the row of `file` in Settings was pressed, which opens the alert about it. Try Again and Remove take the
    /// file off the list, and the row from under VoiceOver: `leave` runs then, and sends VoiceOver to another (B325).
    func rowAsks(about file: PhoneSentFiles.Kept, leave: @escaping @MainActor () -> Void) {
        askedRow = (file.id, leave)
    }

    /// The files of the alert stay, and so does the row that opened it, where VoiceOver returns by itself.
    func keepSentFiles() {
        askedRow = nil
    }

    /// Imports `files` again, each still in the Inbox, as if just sent, with
    /// the files their import needs (`PhoneSentFiles.withCompanions(_:in:)`):
    /// once the alert that offered it has closed, which would cut off
    /// "Importing Dune".
    func tryAgain(_ files: [URL]) {
        library.filesTriedAgain.formUnion(files.map(\.lastPathComponent))
        let inbox = sentFiles.inbox
        VoiceOverAnnouncer.afterSheetCloses { [weak self] in
            Task { @MainActor in
                let sent = await Task.detached(priority: .userInitiated) {
                    PhoneSentFiles.withCompanions(files, in: inbox)
                }.value
                self?.receiveOpenedFiles(sent.files, numberedNames: sent.names)
            }
        }
    }

    /// Removes `files` for good, as the listener asked in the alert about
    /// them. What is gone is said once the alert has closed (B325), and why
    /// one couldn't be removed comes in an alert of its own.
    func removeSentFiles(_ files: [URL]) {
        remove(sentFiles.stillHere(files)) { [weak self] gone, problem in
            if let words = PhoneImportWording.deleted(gone.map(\.lastPathComponent)) {
                PhoneLibraryEdit.announceResult(words)
            }
            guard let problem else { return }
            self?.keepSentFiles()
            self?.library.presentAlert(problem.localizedDescription)
        }
    }

    /// Removes `items`, the app's own files, off the main thread, then lists
    /// what stays in the Inbox. `then` hears which of them have gone, and the
    /// first error, if any.
    private func remove(_ items: [URL], then: (@MainActor (_ gone: [URL], _ problem: Error?) -> Void)? = nil) {
        let inbox = sentFiles.inbox
        removals.async { [weak self] in
            var gone: [URL] = []
            var problems: [Error] = []
            for item in items {
                do {
                    try FileManager.default.removeItem(at: item)
                    gone.append(item)
                } catch {
                    problems.append(error)
                }
            }
            // Constants, for the closure that crosses to the main thread.
            let (copier, removed, problem, found) = (self, gone, problems.first, PhoneSentFiles.list(in: inbox))
            DispatchQueue.main.async {
                // Another file sent later under the name of one that has gone is tried for the first time. Only here is the
                // whole Inbox known: the rows shown lack a file that just failed until the sweep after its import.
                copier?.library.filesTriedAgain.formIntersection(found.map(\.id))
                copier?.showKeptFiles(among: found)
                then?(removed, problem)
            }
        }
    }

    /// The files waiting to be copied, being copied, or being imported, held ones aside.
    private var busyFiles: [URL] { waiting.flatMap(\.urls) + (run?.sources ?? []) + sentFiles.underWay }

    /// Publishes the files of the Inbox, `found`, that nothing imports now. VoiceOver leaves the row that asked about a
    /// file with that file.
    private func showKeptFiles(among found: [PhoneSentFiles.Kept]) {
        let names = Set((holding.heldFiles + busyFiles).map(\.lastPathComponent))
        let kept = found.filter { !names.contains($0.id) }
        if kept != keptFiles { keptFiles = kept }
        if let row = askedRow, !kept.contains(where: { $0.id == row.file }) {
            askedRow = nil
            row.leave()
        }
    }

    // MARK: - Copying

    /// Queues `request` behind any copy under way, and starts it when none is.
    private func enqueue(_ request: Request) {
        waiting.append(request)
        showKeptFiles(among: keptFiles)
        startNextCopy()
        updateUnderWay()
    }

    /// Starts copying the oldest request waiting, when no copy runs.
    private func startNextCopy() {
        guard run == nil, !waiting.isEmpty else { return }
        let request = waiting.removeFirst()
        recordedCopy = record(starting: request.urls)
        let copy = PhoneImportCopyRun(sources: request.urls, stillDownloading: { elapsed in
            // Said over no book that plays, as nothing of an import is.
            VoiceOverAnnouncer.announceProgress(ReaderCloudWording.stillDownloading(elapsed: elapsed), priority: .low)
        }, statusChanged: { [weak self] status in
            self?.copyStatus = status
        })
        run = copy
        let batch = library.importOperationQueue.currentCancellation
        copy.start(volumeNames: request.volumeNames) { [weak self] outcome in
            // Detection can hash a large file. Keep the run and its
            // scratch copies until it finishes, even across Cancel.
            Task { @MainActor in
                var protected: [ImportPasswordRequest.File] = []
                if case .copied(let copies) = outcome, !batch.isCancelled {
                    protected = await Task.detached(priority: .userInitiated) {
                        LibraryViewModel.protectedFiles(in: copies)
                    }.value
                }
                self?.copied(request, outcome: batch.isCancelled ? .cancelled : outcome, protected: protected)
            }
        }
    }

    /// Only matching pairs reach Inbox settlement. Replace all provisional
    /// entries, even those of failed downloads, and tell of those once.
    private func copied(_ request: Request, outcome: PhoneImportCopyRun.Outcome, protected: [ImportPasswordRequest.File]) {
        let copies = run?.copies ?? []
        let origins = run?.copiedSources ?? []
        let leftOut = run?.leftOut ?? []
        run = nil
        switch outcome {
        case .copied(let books):
            let sources = LibraryViewModel.bookSources(books)
            sentFiles.handOver(
                origins, copiedTo: copies, books: sources.books + sources.laterVolumes.values.joined(),
                cancellation: library.importOperationQueue.currentCancellation, allCopied: leftOut.isEmpty
            )
            record(books: sources.books, among: copies, of: origins, replacing: request.urls.count)
            if !leftOut.isEmpty {
                library.presentAlert(
                    leftOut.map(\.reason), title: ImportProgressWording.someFilesNotImportedTitle,
                    keeping: sentFiles.stillHere(leftOut.map(\.source))
                )
            }
            Self.handOver(books, protected: protected, to: request.destination, into: library) { [weak self] in
                // A long answer can outlast the sweep grace. Start it
                // only now, before the import queue publishes activity.
                self?.holding.noteHandOff(at: Date())
            }
        case .noRoom:
            let names = request.urls.map(\.lastPathComponent)
            let reason = names.count == 1
                ? ImportFailure(fileName: names[0], step: .copying, underlying: CocoaError(.fileWriteOutOfSpace)).errorDescription
                : ImportFailure.outOfSpaceDescription
            library.presentAlert(
                reason ?? ImportFailure.outOfSpaceDescription, title: ImportProgressWording.nothingImportedTitle,
                keeping: sentFiles.stillHere(request.urls)
            )
        case .stalled(let name) where request.urls.count == 1:
            library.tellOfImport(PhoneImportWording.downloadFailed(name))
        case .cancelled:
            // The library says so as Cancel Import is pressed, or as the
            // import it stops with this copy ends.
            stoppedFiles += request.urls
        case .stalled, .failed:
            // If joining archive volumes failed after copying, name that failure too.
            var reasons = leftOut.map(\.reason)
            if (reasons.isEmpty || !copies.isEmpty), let reason = outcome.reason { reasons.append(reason) }
            library.presentAlert(
                reasons, title: ImportProgressWording.nothingImportedTitle, keeping: sentFiles.stillHere(request.urls)
            )
        }
        startNextCopy()
        updateUnderWay()
    }

    /// Hands `copies` to the shared import, as `destination` says. A
    /// TextMouth package is opened only when the destination opens books:
    /// the Mac's Open Book opens one, which would stop a playing book here.
    static func handOver(
        _ copies: [URL], protected: [ImportPasswordRequest.File], to destination: Destination,
        into library: LibraryViewModel, starting: @escaping @MainActor () -> Void
    ) {
        let proceed: @MainActor (ImportPasswordAsking) -> Void = { [weak library] passwords in
            guard let library else { return }
            starting()
            switch destination {
            // A question can wait for hours. A book started meanwhile,
            // as from the headphones, plays on like one that was playing.
            case .opened(.importAndOpen) where !library.importProgress.isBookPlaying():
                library.importAndOpenFiles(urls: copies, from: nil, passwords: passwords)
            case .opened:
                importWithoutOpening(copies, into: library, for: nil, passwords: passwords)
            case .library(let request):
                importWithoutOpening(copies, into: library, for: request, passwords: passwords)
            }
        }
        // Asked before only about one protected file (`protectedFiles`):
        // what else comes in locked is asked about once it is in (FU10).
        if !library.askForPasswords(of: protected, proceed: { proceed(.never) }) { proceed(.atEnd) }
    }

    /// Import the picker's copies without opening a reader. Keep the sheet's
    /// request intact until here, even while another copy is running. A file
    /// sent by another app has no request and goes to Library Root alone.
    /// `copies` are scratch copies this copier made itself, swept once the
    /// import is over, so they skip "After Importing a Book" (B43).
    private static func importWithoutOpening(
        _ copies: [URL], into library: LibraryViewModel, for request: PhoneAddToLibraryRequest?,
        passwords: ImportPasswordAsking
    ) {
        let folderPath = request?.folderPath ?? ""
        let addingToReadingList = request?.addsToReadingList ?? false
        let packages = copies.filter(FileImportService.isBookPackage)
        for package in packages {
            library.openTMBPackage(
                from: package, toFolder: folderPath, addingToReadingList: addingToReadingList, opensReader: false
            )
        }
        let others = copies.filter { !FileImportService.isBookPackage($0) }
        if !others.isEmpty {
            library.importFiles(
                urls: others,
                toFolder: folderPath,
                addingToReadingList: addingToReadingList,
                passwords: passwords,
                applyingAfterImportingBehavior: false
            )
        }
    }

    /// Stops the copy under way and those waiting, and the shared imports:
    /// the progress card's Cancel Import.
    func cancelImports() {
        stoppedFiles += waiting.flatMap(\.urls)
        waiting.removeAll()
        run?.cancel()
        library.cancelImports()
        updateUnderWay()
    }

    // MARK: - Questions

    /// Takes the library's questions as they change: one the phone never
    /// shows is answered at once, and the sheet shows any other.
    private func questionsChanged() {
        if let current = library.importDecisions.current,
           let answer = PhoneImportQuestion.automaticAnswer(for: current.kind) {
            // Settling it publishes the queue again, which brings the next.
            library.answerImportDecision(current.id, with: answer)
            return
        }
        let next = PhoneImportQuestion.toShow(in: library)
        if next != question { question = next }
        updateUnderWay()
    }

    /// Offers the waiting question to the sheet again, a turn after it is
    /// withdrawn: SwiftUI presents a sheet as its item appears, so a question
    /// that appeared while another sheet showed would otherwise never show.
    func presentQuestionAgain() {
        guard question != nil else { return }
        question = nil
        DispatchQueue.main.async { [weak self] in self?.questionsChanged() }
    }

    /// Answers the question the sheet shows with `answer`, off the main actor
    /// where the answer takes long (Replace Existing of a braille book that
    /// is read again).
    /// - Returns: The library's outcome, whose failure the sheet shows.
    func answer(_ question: PhoneImportQuestion, with answer: ImportDecisionAnswer) async -> OperationOutcome {
        await library.answerImportDecisionOffMain(question.decisionID, with: answer)
    }

    // MARK: - Under Way, Held, and Swept

    /// Takes the shared import's start or end.
    private func importsChanged() {
        updateUnderWay()
    }

    /// Works out whether anything imports, and follows it: the background
    /// task while it does, the screen kept awake while files are copied, and
    /// the sweep once nothing imports and no question waits.
    private func updateUnderWay() {
        let copying = run != nil || !waiting.isEmpty
        let underWay = copying || library.isImporting
        if isUnderWay != underWay { isUnderWay = underWay }
        if underWay {
            // A background task while anything imports, ended by its
            // expiry too (the app delegate's `beginBackgroundTask(named:)`).
            if endHold == nil { endHold = model.lifeCycle.beginHold("Importing books") } // l10n: no (a background task's name, in the system's diagnostics only)
        } else {
            endHold?()
            endHold = nil
        }
        // For the library's own imports `LibraryWorkPower` does this.
        setScreenKeptAwake(copying)
        considerSweeping()
    }

    /// Keeps the screen from locking while files are copied and the app is in
    /// front, so Auto-Lock doesn't stop it; puts back only what this copier
    /// changed. It holds the screen through `PhoneScreenSleep`, the one keeper
    /// that Book content shares, so neither lets the screen lock under the
    /// other.
    private func setScreenKeptAwake(_ awake: Bool) {
        if awake {
            if endScreenHold == nil { endScreenHold = PhoneScreenSleep.hold() }
        } else {
            endScreenHold?()
            endScreenHold = nil
        }
    }

    /// A password can wait longer than the grace period, including
    /// while another app is in front. Keep both the copy and its record.
    static func needsCopies(in library: LibraryViewModel) -> Bool {
        library.importDecisions.current != nil || library.importPasswordRequest != nil
            || library.collectionQuestion != nil || !library.waitingProtectedImports.isEmpty
    }

    /// Sweeps now, later, or not, as `PhoneImportHolding` decides.
    private func considerSweeping() {
        sweepCheck?.cancel()
        sweepCheck = nil
        let decision = holding.sweepDecision(
            isImporting: library.isImporting,
            hasQuestion: Self.needsCopies(in: library),
            isCopying: run != nil || !waiting.isEmpty,
            at: Date()
        )
        switch decision {
        case .now:
            sweep()
        case .after(let seconds):
            let check = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.considerSweeping() }
            }
            sweepCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: check)
        case .notNow:
            break
        }
    }

    /// Removes every scratch copy, the sent files the library now has, and
    /// the record of what imported: the app's own files, at run time, which
    /// nothing needs once the import is over. What to remove is listed here,
    /// on the main thread, so a copy that starts a moment later is never in
    /// the list; the removing is done off it.
    ///
    /// A sent file goes only once the library's index with its book is on the
    /// disk. While that can't be written, nothing goes: the next sweep looks
    /// again, or the next launch, from the record. The listener hears of the
    /// files that stay because of Cancel Import or of a question cancelled,
    /// which no alert told of.
    private func sweep() {
        guard let (whole, untold) = sentFiles.settle(
            stillListed: { library.bookByID($0) != nil },
            importedPaths: Set(library.library.books.compactMap(\.sourceFilePath)),
            saving: { LibraryPersistenceService.saveAndWait(library.library) }
        ) else { return }
        let manager = FileManager.default
        holding.clearFinishedImports(at: Self.recordFile)
        let scratchRoot = PhoneImportCopyPlan.scratchRoot(in: manager.temporaryDirectory)
        let scratch = (try? manager.contentsOfDirectory(at: scratchRoot, includingPropertiesForKeys: nil)) ?? []
        remove(scratch + whole)
        let staying = Set(sentFiles.stillHere(stoppedFiles + untold).map(\.lastPathComponent)).subtracting(whole.map(\.lastPathComponent))
        stoppedFiles = []
        if !staying.isEmpty { library.tellOfImport(PhoneImportWording.alertMessage("", keeping: Array(staying))) }
    }

    /// `Documents/Inbox`, where iOS puts a copy of a file Mail and other
    /// apps send; nil if there is no Documents folder.
    private static var inboxFolder: URL? {
        #if DEBUG
        if let folder = PhoneLaunchRequest.inbox(ProcessInfo.processInfo.environment) { return folder }
        #endif
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    // MARK: - The Record of What Imports

    /// The record's file: `Library/Application Support/PhoneImport/importing.json`.
    private static var recordFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return PhoneImportRecord.file(in: support.appendingPathComponent(PhoneImportCopyPlan.scratchFolderName, isDirectory: true))
    }

    /// Adds the items of `urls` to the record as their copy starts. One the
    /// last close stopped, sent again before its report was told, needs no
    /// report.
    private func record(starting urls: [URL]) -> Bool {
        guard var lastRun = holding.lastRun else { return false }
        let copies = urls.map { url in
            let sent = sentName(of: url)
            return PhoneImportRecord.Entry(
                name: PhoneImportWording.displayName(of: url), copyPath: nil,
                sentFile: sent, pickedFile: sent == nil ? url.lastPathComponent : nil
            )
        }
        if !isReportingLastRun { lastRun.leaveOut(addedAgain: copies) }
        return holding.updateLastRun(lastRun, starting: copies, at: Self.recordFile)
    }

    /// Only one copy runs at a time. Replace its provisional entries
    /// together, so grouped tracks never look interrupted after a restart
    /// and identically named books keep their own paths. `books` are those
    /// of `copies`, the copies of `sources` in the same order, that are
    /// imported as books.
    private func record(books: [URL], among copies: [URL], of sources: [URL], replacing count: Int) {
        guard recordedCopy, let lastRun = holding.lastRun, var record = PhoneImportRecord.load(from: Self.recordFile),
              record.entries.count >= lastRun.entries.count + count, record.entries.starts(with: lastRun.entries) else { return }
        let origins = Dictionary(zip(copies, sources)) { first, _ in first }
        record.entries.removeLast(count)
        record.entries += books.map { book in
            PhoneImportRecord.Entry(
                name: PhoneImportWording.displayName(of: book), copyPath: book.path, sentFile: origins[book].flatMap(sentName(of:))
            )
        }
        try? record.save(to: Self.recordFile)
    }

    /// The name in the Inbox of `url`, a file another app sent; nil for one
    /// that was picked or opened in place.
    private func sentName(of url: URL) -> String? {
        sentFiles.isSent(url) ? url.lastPathComponent : nil
    }
}

/// A request to show the Add to Library sheet, importing into the folder at
/// `folderPath`; identified afresh each time, so the sheet shows again for
/// the same folder. It is made from the Library's location, so the sheet's
/// every way of adding a book (the Files picker, New from Text…, Add from
/// URL…) asks the one rule of both apps, `addsImportedBooksToReadingList`
/// (FU64).
struct PhoneAddToLibraryRequest: Identifiable, Equatable {
    let id = UUID()
    /// The library folder the books go in.
    let folderPath: String
    /// Whether the books added also join the end of the reading list: the
    /// Library showed the Reading List.
    let addsToReadingList: Bool

    /// A keyboard choice goes straight to the same picker or next sheet.
    let shortcut: ShortcutAction?

    /// The request made over `location`: its folder, and the reading list
    /// when `location` is the Reading List.
    init(location: LibraryLocation, shortcut: ShortcutAction? = nil) {
        self.shortcut = shortcut
        folderPath = location.folderPath
        addsToReadingList = location.addsImportedBooksToReadingList
    }
}
