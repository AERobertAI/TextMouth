import AppIntents
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

/// What TextMouth's actions in Shortcuts and Siri (FR128) ask of the running
/// app. The actions are one set of files for the Mac and the iPhone; where
/// the two differ, each app gives its own way here as it launches (`App`),
/// before the system runs the action it may have launched the app for.
///
/// Each action goes through the function that the app's own command uses.
/// What that function would have VoiceOver say becomes the action's answer,
/// which Siri or Shortcuts says, so that nothing is heard twice.
@MainActor
enum AppActions {
    /// What the Mac's and the iPhone's app each do in a way of their own.
    struct App {
        /// The open reader that a command reaches when no window or screen of
        /// TextMouth's gives it: the one heard, or else the one in front. Nil
        /// with no book open.
        var readerInReach: () -> ReaderViewModel? = { nil }
        /// The library, once TextMouth has opened it.
        var library: () -> LibraryViewModel? = { nil }
        /// Plays the book in reach, or else the one last read, which opens for
        /// it, and never pauses one. False when there is no book to play.
        var playFromAnywhere: () -> Bool = { false }
        /// Whether a play still waits for its book to open and load.
        var aPlayWaits: () -> Bool = { false }
        /// Whether a reader's book, which Siri has paused to hear the command,
        /// plays on by itself as Siri goes. The Mac's Siri pauses none.
        var playsOnByItself: (ReaderViewModel) -> Bool = { _ in false }
        /// Runs what it is given, and returns the sentences in which Play was
        /// refused meanwhile, which the app then leaves unsaid: the iPhone
        /// plays nothing during a call or into a recording. The Mac's Play
        /// refuses nothing.
        var collectingPlayRefusals: @MainActor (@MainActor () async throws -> Void) async throws -> [String] = { play in
            try await play()
            return []
        }
        /// Pauses the book heard, and any that is about to play.
        var pause: () -> Void = {}
        /// Imports these files, copies of what a shortcut gave, into the
        /// library's top folder, and opens none. It says nothing as it begins,
        /// which is the action's to say.
        var importCopies: ([URL]) -> Void = { _ in }
    }

    /// The ways of the app that runs.
    private static var app = App()

    /// Takes the app's own ways, and hands the system the phrases for Siri.
    ///
    /// The app must refer to its actions somewhere. The system finds an
    /// action's type by its name, but the build that ships drops every type
    /// that nothing in the program uses: Shortcuts would still list the
    /// actions, and each would fail. Naming the phrases' provider here keeps
    /// it, and with it every action it offers; the log's line keeps the others.
    static func install(_ app: App) {
        Self.app = app
        // A test's app has nothing to tell this device's Siri.
        guard !TextMouthRuntime.current.isHostedTest else { return }
        TextMouthShortcuts.updateAppShortcutParameters()
        DiagnosticLog.trace(.app, "actions without a phrase for Siri: \(withoutPhrase.map { "\($0)" })")
    }

    /// The actions that no one would say to Siri: they take a file or a web
    /// address, which another step of a shortcut or a share sheet gives.
    private static let withoutPhrase: [any AppIntent.Type] = [AddFromURLIntent.self, AddToLibraryIntent.self]

    // MARK: - The Library

    /// How long an action waits in all, in seconds: for the library, and for
    /// a book to open and load. The iPhone ends an action in the background
    /// after 30.
    static let longestWait: TimeInterval = 20

    /// Looks every tenth of a second whether `isOver`, until it is or the
    /// `deadline` has come.
    private static func wait(until deadline: Date, or isOver: () -> Bool) async throws {
        while !isOver(), Date.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// The library. TextMouth may have been started for this action, and the
    /// library comes a moment later: on the Mac with its first window, and on
    /// either once it is fetched from the cloud. One that TextMouth is about to
    /// leave, opening again with another, is not taken: what an action began
    /// there would end with it. Throws why there is none to use.
    static func library(by deadline: Date = Date(timeIntervalSinceNow: longestWait)) async throws -> LibraryViewModel {
        // One that was shut as TextMouth started, as an iPhone's is until its
        // first unlock (B98), opens as TextMouth comes to the screen, which an
        // action in the background never has it do.
        app.library()?.openLibraryIfItIsBack()
        try await wait(until: deadline) {
            app.library().map { !$0.librarySwitchPending && $0.dataDirectoryUnavailability?.isGettingFromCloud != true } ?? false
        }
        guard let library = app.library(), !library.librarySwitchPending else {
            throw ActionRefusal(words: DataDirectoryUnavailableText.title)
        }
        if let trouble = library.dataDirectoryUnavailability { throw ActionRefusal(words: trouble.explanation) }
        return library
    }

    /// Refuses to open a book while `library` moves to another place (FR02),
    /// in the sentence that a Library window shows then. The window would
    /// refuse it too, but to VoiceOver alone, and whoever asked would hear of
    /// a book that opened.
    private static func refuseToOpenWhileMoving(_ library: LibraryViewModel) throws {
        // The sentence is the same for every book.
        guard library.dataDirectoryMove != nil,
              let words = DataDirectoryMoveWording.refusal(of: .openBookWindow(UUID())) else { return }
        throw ActionRefusal(words: words)
    }

    // MARK: - Books by Name

    /// How many of the books opened last an action offers to choose from: a
    /// list that Siri may read aloud.
    private static let mostOffered = 20

    /// The books that a search of the Library's All Items for `text` finds.
    static func books(matching text: String) async throws -> [BookEntity] {
        try await listed(.allItems, matching: text).map(BookEntity.init)
    }

    /// The books opened last, newest first, as Recently Opened lists them.
    static func booksOpenedLast() async throws -> [BookEntity] {
        try await listed(.recent, matching: "").prefix(mostOffered).map(BookEntity.init)
    }

    /// Those of the books with `ids` that are still in the library.
    static func books(withIDs ids: [UUID]) async throws -> [BookEntity] {
        let library = try await library()
        return ids.compactMap(library.bookByID).map(BookEntity.init)
    }

    /// The books that the Library shows under `category` for a search.
    private static func listed(_ category: LibraryCategory, matching text: String) async throws -> [Book] {
        try await library().displayedBooks(at: LibraryLocation(category: category, folderPath: ""), matching: text)
    }

    // MARK: - The Actions

    /// What Where Am I? says of the reader in reach. A book with a password
    /// gives its place without its text, such as the name of a heading: the
    /// shortcut that asked can keep an answer, or send it anywhere.
    static func whereAmI() -> String {
        guard let reader = app.readerInReach(), reader.content != nil else { return ReaderViewModel.noBookIsLoaded }
        return reader.buildBriefWhereAmI(quotingTheBook: !reader.book.privateForLogs)
    }

    /// Goes on with the book in reach, or else the one last read, which the
    /// library names. A book that plays already plays on.
    ///
    /// It ends once the book plays. An iPhone that is locked, or shows another
    /// app, may let a book begin only while the action runs; and the next
    /// action of a shortcut, such as Set Sleep Timer, needs the book's reader.
    /// When nothing plays, as with a finished book or during a call, it says
    /// why in the words that Play would otherwise tell VoiceOver alone.
    static func continueListening() async throws {
        let deadline = Date(timeIntervalSinceNow: longestWait)
        if app.readerInReach() == nil {
            // The book last read opens for it, which a moving library refuses.
            try refuseToOpenWhileMoving(try await library(by: deadline))
        }
        var isFound = false
        var said: [VoiceOverAnnouncement] = []
        let refusals = try await app.collectingPlayRefusals {
            said = VoiceOverAnnouncer.collectingAnnouncements { isFound = app.playFromAnywhere() }
            if aBookPlaysOrWillSoon {
                // Such as "Starting: Dune", of the book that comes next.
                said.forEach { VoiceOverAnnouncer.announce($0.message, priority: $0.priority) }
                said = []
            }
            try await wait(until: deadline) { aBookPlays || !aBookPlaysOrWillSoon }
        }
        guard isFound else { throw ActionRefusal(words: ReaderViewModel.noBookIsLoaded) }
        guard !aBookPlaysOrWillSoon, let words = whyNothingPlays(after: refusals + said.map(\.message)) else { return }
        throw ActionRefusal(words: words)
    }

    /// Whether the book in reach plays, or will as Where Am I? ends.
    private static var aBookPlays: Bool { app.readerInReach()?.playsOrWillPlayOn == true }

    /// Whether a book plays, or is on its way to: a play waits for it to open
    /// and load, or a finished book hands over to the next. One that asks for
    /// its password is not, since it waits for the listener.
    private static var aBookPlaysOrWillSoon: Bool {
        let reader = app.readerInReach()
        guard reader?.unlockPrompt == nil else { return false }
        return aBookPlays || app.aPlayWaits() || reader?.nextBookHandOver?.isUnderWay == true
    }

    /// Why a play came to nothing: what Play said of it as it was pressed, or
    /// else what became of the book that had to load first. Nil when nothing
    /// was said, as when the listener took the play back meanwhile.
    private static func whyNothingPlays(after said: [String]) -> String? {
        guard said.isEmpty else { return SentenceWording.joined(said) }
        let reader = app.readerInReach()
        if reader?.unlockPrompt != nil { return ProtectionWording.lockedRefusal }
        return reader?.loadErrorMessage ?? reader?.lastAnnouncement
    }

    /// Pauses the book heard, as Pause on the AirPods does. With none heard,
    /// what the listener wants is so already.
    static func pause() {
        app.pause()
    }

    /// Opens the book with this ID in its reader, as an import that was asked
    /// to open its book does.
    ///
    /// It ends once a command reaches that reader, or a book that is heard. A
    /// Mac's window takes a moment to come up, and the next action of a
    /// shortcut, such as Continue Listening, would play the book open before.
    static func open(_ bookID: UUID) async throws {
        let deadline = Date(timeIntervalSinceNow: longestWait)
        let library = try await library(by: deadline)
        guard library.bookByID(bookID) != nil else {
            throw ActionRefusal(words: AudioEditError.bookNotInLibrary.localizedDescription)
        }
        try refuseToOpenWhileMoving(library)
        library.readerOpener(bookID)
        try await wait(until: deadline) {
            app.readerInReach().map { $0.isHeard || $0.book.id == bookID } ?? false
        }
    }

    /// The app's own Add from URL with `address` filled in, for the library's
    /// top folder, and Add not pressed yet. What it would have VoiceOver say is
    /// the action's to say. Throws for an address TextMouth can't open.
    static func addFromURLSheet(for address: URL, network: FeedNetwork = .app) async throws -> AddFromURLModel {
        let sheet = AddFromURLModel(
            library: try await library(), folderPath: "", address: address, network: network, announce: { _ in }
        )
        guard sheet.canAdd else {
            throw ActionRefusal(words: AddLink.refusal)
        }
        return sheet
    }

    /// Presses Add in `sheet`. Once the file is fetched and the library has it
    /// to import, returns what the iPhone says as an import begins. Stopping
    /// the shortcut meanwhile stops the fetch, as the sheet's Cancel does.
    static func pressAdd(in sheet: AddFromURLModel) async throws -> String {
        let fetch = sheet.add()
        await withTaskCancellationHandler { await fetch?.value } onCancel: { fetch?.cancel() }
        guard sheet.isAdded, let url = sheet.url, let words = ImportProgressWording.importing([FeedHost.of(url)]) else {
            throw sheet.failureMessage.map(ActionRefusal.init(words:)) ?? CancellationError()
        }
        return words
    }

    /// Adds `files` to the library as the app's own Add to Library does, and
    /// returns what the iPhone says as an import begins.
    ///
    /// The files are the action's only while it runs, and the import goes on
    /// after it, so copies of the app's own are imported.
    static func add(_ files: [IntentFile]) async throws -> String {
        guard !files.isEmpty else { throw ActionRefusal(words: ImportProgressWording.nothingImportedTitle) }
        _ = try await library()
        do {
            let copies = try await Task.detached { try Self.copies(of: files) }.value
            app.importCopies(copies)
            return ImportProgressWording.starting(copies) ?? ""
        } catch {
            throw ActionRefusal(words: error.localizedDescription)
        }
    }

    /// Copies `files` by their own names into a new folder, and returns the
    /// copies. The folder lies beside what Add from URL fetches, and as long: a
    /// question about a file may be answered hours after its import. Nothing
    /// stays when one of the files can't be copied.
    private nonisolated static func copies(of files: [IntentFile]) throws -> [URL] {
        WebFetcher.sweepStaleDownloads(now: Date())
        let folder = MachineLocalPaths.webDownloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try files.map { try copy($0, into: folder) }
        } catch {
            WebFetcher.discard(folder)
            throw error
        }
    }

    /// Copies `file` into `folder`, and returns the copy.
    private nonisolated static func copy(_ file: IntentFile, into folder: URL) throws -> URL {
        let copy = freePlace(for: file.filename, in: folder)
        guard let original = file.fileURL else {
            try file.data.write(to: copy)
            return copy
        }
        let isLent = original.startAccessingSecurityScopedResource()
        defer { if isLent { original.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: original, to: copy)
        return copy
    }

    /// A place in `folder` that nothing has yet, for a file called `name`:
    /// "Dune.epub", or "Dune 2.epub" beside one. A name that leads elsewhere,
    /// such as "..", counts as taken.
    private nonisolated static func freePlace(for name: String, in folder: URL) -> URL {
        let file = (name as NSString).lastPathComponent as NSString
        let ending = file.pathExtension.isEmpty ? "" : ".\(file.pathExtension)"
        var place = folder.appendingPathComponent(file as String)
        var number = 1
        while FileManager.default.fileExists(atPath: place.path) {
            number += 1
            place = folder.appendingPathComponent("\(file.deletingPathExtension) \(number)\(ending)")
        }
        return place
    }

    /// The minutes a sleep timer takes, as the field of the app's own sheet.
    static var sleepTimerMinutes: ClosedRange<Int> { SleepTimerView.customMinutesRange }

    /// Sets a sleep timer of `minutes` for the book in reach, and plays the
    /// book if it is paused, as the app's own sheet does. Returns what the
    /// sheet says then, and after it why the book could not be played, when
    /// Play was refused: the timer is set all the same, as by the sheet.
    static func setSleepTimer(minutes: Int) async throws -> String {
        guard let reader = app.readerInReach() else { throw ActionRefusal(words: ReaderViewModel.noBookIsLoaded) }
        let duration = SleepTimerDuration.minutes(minutes)
        let playsOnByItself = app.playsOnByItself(reader)
        var said: [VoiceOverAnnouncement] = []
        let refusals = try await app.collectingPlayRefusals {
            said = VoiceOverAnnouncer.collectingAnnouncements {
                reader.startSleepTimer(duration: duration, startPlaybackIfNeeded: !playsOnByItself)
                // The time counts from when the book plays on.
                if playsOnByItself { reader.haltSleepTimerOverSilence() }
            }
        }
        return SentenceWording.joined([SleepTimerView.announcement(forSetting: duration)] + said.map(\.message) + refusals)
    }
}
