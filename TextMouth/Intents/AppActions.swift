import AppIntents
import TextMouthBase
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
        /// Pauses the book heard, and any that is about to play.
        var pause: () -> Void = {}
    }

    /// The ways of the app that runs.
    private static var app = App()

    /// Takes the app's own ways, and hands the system the phrases for Siri.
    ///
    /// The app must refer to its actions somewhere. The system finds an
    /// action's type by its name, but the build that ships drops every type
    /// that nothing in the program uses: Shortcuts would still list the
    /// actions, and each would fail. Naming the phrases' provider here keeps
    /// it, and with it every action it offers.
    static func install(_ app: App) {
        Self.app = app
        // A test's app has nothing to tell this device's Siri.
        guard !TextMouthRuntime.current.isHostedTest else { return }
        TextMouthShortcuts.updateAppShortcutParameters()
    }

    // MARK: - The Library

    /// How long an action waits for the library, in seconds. The iPhone ends
    /// an action in the background after 30.
    static let longestWaitForTheLibrary: TimeInterval = 20

    /// The library. TextMouth may have been started for this action, and the
    /// library comes a moment later: on the Mac with its first window, and on
    /// either once it is fetched from the cloud. Throws why it can't be used.
    static func library(within limit: TimeInterval = longestWaitForTheLibrary) async throws -> LibraryViewModel {
        let deadline = Date(timeIntervalSinceNow: limit)
        // One that was shut as TextMouth started, as an iPhone's is until its
        // first unlock (B98), opens as TextMouth comes to the screen, which an
        // action in the background never has it do.
        app.library()?.openLibraryIfItIsBack()
        while true {
            let library = app.library()
            let trouble = library?.dataDirectoryUnavailability
            if let library, trouble == nil { return library }
            let mayStillCome = trouble?.isGettingFromCloud ?? true
            guard mayStillCome, Date.now < deadline else {
                throw ActionRefusal(words: trouble?.explanation ?? ReaderViewModel.noBookIsLoaded)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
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
    static func continueListening() async throws {
        if app.readerInReach() == nil { _ = try await library() }
        guard app.playFromAnywhere() else { throw ActionRefusal(words: ReaderViewModel.noBookIsLoaded) }
    }

    /// Pauses the book heard, as Pause on the AirPods does. With none heard,
    /// what the listener wants is so already.
    static func pause() {
        app.pause()
    }

    /// Opens the book with this ID in its reader, as an import that was asked
    /// to open its book does.
    static func open(_ bookID: UUID) async throws {
        let library = try await library()
        guard library.bookByID(bookID) != nil else {
            throw ActionRefusal(words: AudioEditError.bookNotInLibrary.localizedDescription)
        }
        library.readerOpener(bookID)
    }

    /// The minutes a sleep timer takes, as the field of the app's own sheet.
    static var sleepTimerMinutes: ClosedRange<Int> { SleepTimerView.customMinutesRange }

    /// Sets a sleep timer of `minutes` for the book in reach, and plays the
    /// book if it is paused, as the app's own sheet does. Returns what the
    /// sheet says then.
    static func setSleepTimer(minutes: Int) throws -> String {
        guard let reader = app.readerInReach() else { throw ActionRefusal(words: ReaderViewModel.noBookIsLoaded) }
        let duration = SleepTimerDuration.minutes(minutes)
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            reader.startSleepTimer(duration: duration, startPlaybackIfNeeded: true)
        }
        return SentenceWording.joined([SleepTimerView.announcement(forSetting: duration)] + said.map(\.message))
    }
}
