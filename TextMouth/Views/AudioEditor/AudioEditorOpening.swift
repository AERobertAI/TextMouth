import Foundation
import TextMouthBase

// MARK: - The Editor's Windows

/// What the launcher needs to know of the editor's windows: which books'
/// are open, and which are being opened. The app's controller
/// (`AudioEditorWindowController`), or a stand-in in tests, which opens no
/// window.
@MainActor
protocol AudioEditorWindowing: AnyObject {
    /// Whether `bookID`'s editor is open.
    func isOpen(_ bookID: UUID) -> Bool
    /// The window of `bookID`'s editor, while it is open.
    func window(for bookID: UUID) -> PlatformWindow?
    /// Brings `bookID`'s editor forward, if it is open.
    func bringForward(_ bookID: UUID)
    /// Notes that `bookID`'s editor is being opened, unless it is open or
    /// opening already; the result says whether it may open.
    func beginOpening(_ bookID: UUID) -> Bool
    /// Notes that opening `bookID`'s editor has ended, opened or not.
    func endOpening(_ bookID: UUID)
}

// MARK: - Opening the Editor

/// Opens the audio editor on a book (FR04), from a library row's Edit
/// Audio… (its context menu or its VoiceOver action) or the reader's Book
/// menu: asks which track for a book of several, closes the book's reader
/// first with a sentence saying why, opens the book's edit session, and
/// opens the window around it. Each refusal is said in a sentence.
///
/// The steps are shared by both apps (FR53, phase E1). What each app does at
/// a step, its questions, its reader, and its editor's window or screen, is
/// its own `Services`: the Mac's in `Platform/macOS` (`Services.app`), the
/// iPhone's in `Platform/iOS` (`Services.phone`), each beside its
/// `edit(_:in:from:)`, the way in that shared views call.
@MainActor
enum AudioEditorLauncher {
    /// Whether `book`'s audio can be edited: an audiobook kept in a package
    /// of its own, as the edit history and the originals live there, the
    /// same books a transcript can be saved for, and never a feed's episode
    /// (`LibraryAudioCommand.isAudioEditable(_:)`), so the reader's Book menu
    /// offers Edit Audio… as the library's rows do.
    static func canEdit(_ book: Book) -> Bool {
        LibraryAudioCommand.isAudioEditable(book)
    }

    /// How opening ended.
    enum Outcome: Equatable {
        /// The editor opened on the book (or the track named).
        case opened(track: String?)
        /// The book's editor was open already and came forward.
        case broughtForward
        /// The user cancelled a question.
        case cancelled
        /// Nothing opened, for the reason given, which was said.
        case refused(String)
    }

    /// Why the editor asks to start a book's edits over.
    enum StartOverReason: Equatable {
        /// The edit history can't be read.
        case historyUnreadable
        /// Saved edits no longer fit the audio (B208).
        case editsDoNotFit

        /// The question asked about `book`.
        @MainActor
        func question(book: String) -> String {
            switch self {
            case .historyUnreadable: return AudioEditorWording.historyUnusableQuestion(book: book)
            case .editsDoNotFit: return AudioEditorWording.editsDoNotFitQuestion(book: book)
            }
        }

        /// What starting over does.
        @MainActor
        var explanation: String {
            switch self {
            case .historyUnreadable: return AudioEditorWording.historyUnusableExplanation
            case .editsDoNotFit: return AudioEditorWording.editsDoNotFitExplanation
            }
        }
    }

    /// What opening reaches outside itself: the app's alerts, reader
    /// windows, edit sessions, and windows, or stand-ins in tests.
    struct Services {
        /// Reads a book's tracks (`AudioEditorTracks.of`), off the main
        /// thread.
        var readTracks: @Sendable (Book) throws -> AudioEditorTracks
        /// Asks which of the tracks to edit; nil when cancelled.
        var chooseTrack: @MainActor (_ book: Book, _ tracks: [AudioEditorTrack], _ window: PlatformWindow?) async -> AudioEditorTrack?
        /// Asks whether to start over, for the reason given.
        var confirmStartOver: @MainActor (_ book: Book, _ reason: StartOverReason, _ window: PlatformWindow?) async -> Bool
        /// Asks the reader of a book to close.
        var closeReader: @MainActor (UUID) -> Void
        /// Opens a book's edit session (`AudioEditSession.open`).
        var openSession: @MainActor (_ bookID: UUID, _ audioFile: String?, _ library: LibraryViewModel, _ startingOver: Bool) async throws -> AudioEditSession
        /// Makes the window's model for an open session and shows it;
        /// `closedReader` says the book's reader was closed to open it, so
        /// the window reopens it as it closes.
        var present: @MainActor (_ book: Book, _ track: AudioEditorTrack?, _ session: AudioEditSession, _ closedReader: Bool) -> Void
        /// Says a sentence through VoiceOver, from a window.
        var announce: @MainActor (_ sentence: String, _ window: PlatformWindow?) -> Void
        /// Shows an alert saying why the editor couldn't open.
        var showFailure: @MainActor (_ message: String, _ window: PlatformWindow?) -> Void
        /// How long a reader is given to close, in seconds.
        var readerCloseTimeout: TimeInterval = 3
    }

    /// Opens the editor on `book`, in `library`, asked from `window`, through
    /// `controller`'s windows and `services`, and returns how it ended. A
    /// temporary book of `temporaryBooks` stays although its reader closes, and
    /// has it back should nothing open (FR131).
    static func open(
        _ book: Book,
        in library: LibraryViewModel,
        from window: PlatformWindow?,
        controller: AudioEditorWindowing,
        services: Services,
        temporaryBooks: TemporaryBookSessions = .shared
    ) async -> Outcome {
        guard canEdit(book) else {
            let reason = book.isFeedItem ? AudioEditorWording.feedEpisodeNotEditable : AudioEditorWording.notAnAudiobook
            return refuse(reason, from: window, services: services)
        }
        if controller.isOpen(book.id) {
            controller.bringForward(book.id)
            services.announce(AudioEditorWording.alreadyOpen(book: book.title), controller.window(for: book.id) ?? window)
            return .broughtForward
        }
        // A second Edit Audio… while the first is still asking or opening
        // does nothing more.
        guard controller.beginOpening(book.id) else { return .cancelled }
        defer { controller.endOpening(book.id) }

        // Which file: the book's own, or the track the user chooses.
        let tracks: AudioEditorTracks
        do {
            let read = services.readTracks
            tracks = try await OffMainWork.runThrowing { try read(book) }
        } catch {
            return refuse(AudioEditorWording.openFailed(book: book.title, reason: error.localizedDescription), from: window, services: services, alert: true)
        }
        var track: AudioEditorTrack?
        switch tracks {
        case .oneFile:
            track = nil
        case .tracks(let list):
            guard let first = list.first else {
                return refuse(AudioEditorWording.noTracks(book: book.title), from: window, services: services, alert: true)
            }
            if list.count == 1 {
                track = first
            } else {
                guard let chosen = await services.chooseTrack(book, list, window) else { return .cancelled }
                track = chosen
            }
        }

        // The book's reader closes first: a save replaces the file it plays.
        let closesReader = library.isBookOpenNow(book.id)
        var isOpened = false
        defer { if !isOpened { temporaryBooks.audioEditorClosed(on: book.id) } }
        if closesReader {
            services.announce(AudioEditorWording.closingReader(book: book.title), window)
            temporaryBooks.audioEditorOpens(on: book.id)
            services.closeReader(book.id)
            let deadline = Date().addingTimeInterval(services.readerCloseTimeout)
            while library.isBookOpenNow(book.id), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !library.isBookOpenNow(book.id) else {
                return refuse(AudioEditorWording.readerStillOpen(book: book.title), from: window, services: services)
            }
        }

        // The session; a history that can't be read is started over only
        // when the user says so.
        let session: AudioEditSession
        do {
            session = try await openSession(book, track: track, library: library, window: window, services: services)
        } catch is CancellationError {
            return .cancelled
        } catch {
            DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(book.diagnosticTitle) could not be opened for editing (\(Self.describe(error)))")
            return refuse(AudioEditorWording.openFailed(book: book.title, reason: error.localizedDescription), from: window, services: services, alert: true)
        }
        isOpened = true
        services.present(book, track, session, closesReader)
        return .opened(track: track?.title)
    }

    // MARK: Helpers

    /// Opens `book`'s session on `track`, asking to start over when its
    /// history can't be read, or its saved edits no longer fit the audio.
    /// - Throws: `CancellationError` when the user declines to start over,
    ///   or the session's own errors.
    private static func openSession(
        _ book: Book,
        track: AudioEditorTrack?,
        library: LibraryViewModel,
        window: PlatformWindow?,
        services: Services
    ) async throws -> AudioEditSession {
        let reason: StartOverReason
        do {
            return try await services.openSession(book.id, track?.path, library, false)
        } catch AudioEditError.historyUnusable {
            reason = .historyUnreadable
        } catch AudioEditError.editDoesNotFit {
            reason = .editsDoNotFit
        }
        guard await services.confirmStartOver(book, reason, window) else { throw CancellationError() }
        return try await services.openSession(book.id, track?.path, library, true)
    }

    /// Says `sentence`, as an alert too when `alert`, and returns the
    /// refusal.
    private static func refuse(_ sentence: String, from window: PlatformWindow?, services: Services, alert: Bool = false) -> Outcome {
        if alert {
            services.showFailure(sentence, window)
        } else {
            services.announce(sentence, window)
        }
        return .refused(sentence)
    }
}
