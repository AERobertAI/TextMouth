#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import TextMouthBase

/// Routes each app-wide action to the one window that should take it
/// (TODO A05): an action asked for by a menu command, a keyboard shortcut,
/// Finder, or a finished book, whichever window is key, or with no window
/// open.
///
/// It keeps weak references to the open Library windows, each with its way
/// of taking an action, and to the open reader windows, each with its way of
/// opening another reader: SwiftUI gives `openWindow` only to views, never to
/// the app or its delegate. A reader or Settings window can be key when an
/// action arrives, so routing cannot depend solely on a key Library window.
///
/// Every action goes through `route(_:)`, which decides once who takes it
/// (`handler(for:keyWindow:registeredLibraryWindows:readerWindows:)`), so it
/// is taken exactly once whatever windows exist. Receivers in each Library
/// window could not promise that: SwiftUI keeps closed Library windows alive,
/// and their views go on receiving every notification. An action no open
/// window can take waits (`PendingGlobalActions`) while a Library window
/// opens, and is handed to it once it has registered.
@MainActor
final class LibraryWindowRouter: ObservableObject {
    /// Shared registry used by both SwiftUI views and the AppKit delegate.
    static let shared = LibraryWindowRouter()

    /// Runs `work` on the main queue once `delay` seconds have passed.
    typealias Scheduler = @MainActor (
        _ delay: TimeInterval,
        _ work: @escaping @MainActor @Sendable () -> Void
    ) -> Void

    /// The current time: the system clock, unless a test controls it.
    private let now: @MainActor () -> Date
    /// The window receiving keystrokes now.
    private let currentKeyWindow: @MainActor () -> PlatformWindow?
    /// Runs the router's later work: handing waiting actions to a Library
    /// window that has registered, and asking for a Library window.
    private let schedule: Scheduler

    /// Opens a new Library window and reports whether one opened. The app
    /// delegate supplies SwiftUI's way at launch; until then nothing opens.
    var openLibraryWindow: @MainActor () -> Bool = { false }

    /// Creates a router. The app's shared router uses the system clock, the
    /// application's key window, and the main queue; a test passes its own.
    init(
        now: @escaping @MainActor () -> Date = { Date() },
        keyWindow: @escaping @MainActor () -> PlatformWindow? = { PlatformApplication.keyWindow },
        schedule: @escaping Scheduler = LibraryWindowRouter.scheduleOnMainQueue
    ) {
        self.now = now
        self.currentKeyWindow = keyWindow
        self.schedule = schedule
    }

    // MARK: - Library Windows

    /// A registered Library window and its way of taking app-wide actions.
    /// Weak storage avoids extending an `NSWindow`'s lifetime after SwiftUI
    /// closes its scene.
    private final class LibraryWindowEntry {
        weak var window: PlatformWindow?
        var perform: @MainActor (GlobalAction) -> Void

        init(window: PlatformWindow, perform: @escaping @MainActor (GlobalAction) -> Void) {
            self.window = window
            self.perform = perform
        }
    }

    /// The registered Library windows, in the order they registered.
    private var libraryWindowEntries: [LibraryWindowEntry] = []

    /// The registered Library windows still open, in the order they
    /// registered.
    var registeredLibraryWindows: [PlatformWindow] {
        pruneClosedWindows()
        return libraryWindowEntries.compactMap(\.window)
    }

    /// Whether at least one Library scene has supplied its hosting window.
    var hasRegisteredWindow: Bool {
        !registeredLibraryWindows.isEmpty
    }

    /// Registers a Library window, with its way of taking app-wide actions,
    /// once its hosting AppKit window is available. Registering a window
    /// again replaces its action and keeps its place.
    ///
    /// Actions waiting for a Library window are handed on just after, on
    /// the next turn of the main queue, to the window the decision names
    /// then. SwiftUI can build a Library window for a book opened from Finder
    /// and discard it within the same turn, and that window must not take
    /// the waiting actions with it.
    func register(_ window: PlatformWindow, perform: @escaping @MainActor (GlobalAction) -> Void) {
        pruneClosedWindows()
        if let entry = libraryWindowEntries.first(where: { $0.window === window }) {
            entry.perform = perform
        } else {
            libraryWindowEntries.append(LibraryWindowEntry(window: window, perform: perform))
        }
        // A Library window is here, whichever was asked for: the next
        // action that finds none open asks for one again.
        libraryWindowRequestedAt = nil
        if !pendingActions.isEmpty {
            schedule(0) { [weak self] in
                self?.deliverWaitingActions()
            }
        }
    }

    /// Removes a Library window when its SwiftUI scene disappears.
    func unregister(_ window: PlatformWindow) {
        libraryWindowEntries.removeAll { $0.window == nil || $0.window === window }
    }

    /// Pure selection core used by production routing and deterministic tests.
    /// A key window only wins when it is itself one of the Library candidates.
    static func selectedWindow(
        from libraryWindows: [PlatformWindow],
        keyWindow: PlatformWindow?
    ) -> PlatformWindow? {
        if let keyWindow,
           libraryWindows.contains(where: { $0 === keyWindow }) {
            return keyWindow
        }
        return libraryWindows.first
    }

    /// The window receiving keystrokes now; a sheet counts as the window under it.
    private var windowInUse: PlatformWindow? { currentKeyWindow().map { WindowCommandRouting.rootWindow(for: $0) } }

    /// The Library window the listener is in, itself or under its sheets, if they are in one. With none open the key window
    /// isn't asked for: at launch there may be no application yet to know it.
    var libraryWindowInUse: PlatformWindow? {
        let windows = registeredLibraryWindows
        guard !windows.isEmpty, let key = windowInUse else { return nil }
        return windows.first { $0 === key }
    }

    /// The Library window the listener is in, or else the first open one that isn't in the Dock, if any: where the library's
    /// alert comes up.
    var libraryWindowInFront: PlatformWindow? {
        let windows = registeredLibraryWindows
        #if os(macOS)
        let onScreen = windows.first { !$0.isMiniaturized }
        #else
        let onScreen = windows.first
        #endif
        return libraryWindowInUse ?? onScreen ?? windows.first
    }

    /// The Library window that `origin` names, while it is open.
    func window(of origin: ImportOrigin?) -> PlatformWindow? {
        origin.flatMap { origin in registeredLibraryWindows.first { ImportOrigin(window: $0) == origin } }
    }

    /// Whether `window` shows what came up in the Library window `origin`, such as the library's alert: `origin` alone does
    /// while it is open, or else the first open one. With none open, any window SwiftUI still keeps may show it. A view that
    /// doesn't know its window yet shows nothing, and looks again once it does.
    func shows(_ window: PlatformWindow?, whatCameUpIn origin: PlatformWindow?) -> Bool {
        guard let window else { return false }
        let shown = Self.selectedWindow(from: registeredLibraryWindows, keyWindow: origin)
        return shown == nil || shown === window
    }

    /// Whether `window` is the Library window that asks the questions of an import, an offer or a text started in `origin`
    /// (`ImportDecisionQueue.askingWindow(for:among:)`): that one while it is open, or else the first open one. A view that
    /// doesn't know its window yet asks nothing.
    func asks(_ window: PlatformWindow?, for origin: ImportOrigin?) -> Bool {
        guard let here = ImportOrigin(window: window) else { return false }
        return ImportDecisionQueue.askingWindow(for: origin, among: registeredLibraryWindows.compactMap { ImportOrigin(window: $0) }) == here
    }

    /// Drops Library and reader windows that SwiftUI has already released.
    private func pruneClosedWindows() {
        libraryWindowEntries.removeAll { $0.window == nil }
        readerWindowOpeners.removeAll { $0.window == nil }
    }

    // MARK: - Reader Windows

    /// An open reader window, and the action that opens a reader window
    /// from it.
    private final class ReaderWindowOpener {
        weak var window: PlatformWindow?
        let openReader: (UUID) -> Void

        init(window: PlatformWindow, openReader: @escaping (UUID) -> Void) {
            self.window = window
            self.openReader = openReader
        }
    }

    /// The open reader windows, in the order they registered.
    private var readerWindowOpeners: [ReaderWindowOpener] = []

    /// The registered reader windows still open, in the order they
    /// registered.
    var registeredReaderWindows: [PlatformWindow] {
        pruneClosedWindows()
        return readerWindowOpeners.compactMap(\.window)
    }

    /// Registers a reader window with the action that opens a reader window
    /// from it, replacing any action the window registered before.
    ///
    /// SwiftUI gives `openWindow` only to views; the app and its delegate
    /// have none of their own. While no Library window is open, the router
    /// opens a book's reader through one of these instead.
    func registerReaderWindow(_ window: PlatformWindow, openReader: @escaping (UUID) -> Void) {
        unregisterReaderWindow(window)
        readerWindowOpeners.append(ReaderWindowOpener(window: window, openReader: openReader))
    }

    /// Removes a reader window when its SwiftUI scene disappears.
    func unregisterReaderWindow(_ window: PlatformWindow) {
        readerWindowOpeners.removeAll { $0.window == nil || $0.window === window }
    }

    /// Pure choice of the reader window another reader opens through: the
    /// key window when it is one of `readerWindows`, otherwise the one
    /// registered most recently, the last of them.
    static func selectedReaderWindow(
        from readerWindows: [PlatformWindow],
        keyWindow: PlatformWindow?
    ) -> PlatformWindow? {
        if let keyWindow,
           readerWindows.contains(where: { $0 === keyWindow }) {
            return keyWindow
        }
        return readerWindows.last
    }

    // MARK: - App-Wide Actions (TODO A05)

    /// Pure decision of who takes `action`, given the windows open now.
    /// Every arrangement is decided here, so each is tested without opening
    /// a window:
    ///
    /// 1. A registered Library window takes every action whenever there is
    ///    one: the key window when it is one of them, otherwise the first
    ///    registered, even while a reader or Settings is key
    ///    (`selectedWindow(from:keyWindow:)`).
    /// 2. With no Library window, an action that only opens a book's reader
    ///    goes to a registered reader window, which opens it through the
    ///    action it lent the router (`selectedReaderWindow(from:keyWindow:)`).
    /// 3. Otherwise no open window can take it, as on a cold launch, while
    ///    only readers are open (for an action that needs a Library window),
    ///    or with every window closed and the app still running: a new
    ///    Library window opens and takes the action once it has registered.
    ///
    /// - Parameters:
    ///   - action: The app-wide action to take.
    ///   - keyWindow: The window currently receiving keystrokes, if any, or
    ///     the one under it for a sheet.
    ///   - registeredLibraryWindows: The registered Library windows, in the
    ///     order they registered.
    ///   - readerWindows: The registered reader windows, in the order they
    ///     registered.
    static func handler(
        for action: GlobalAction,
        keyWindow: PlatformWindow?,
        registeredLibraryWindows: [PlatformWindow],
        readerWindows: [PlatformWindow]
    ) -> GlobalActionHandler {
        if let library = selectedWindow(from: registeredLibraryWindows, keyWindow: keyWindow) {
            return .libraryWindow(library)
        }
        if action.bookToOpen != nil,
           let reader = selectedReaderWindow(from: readerWindows, keyWindow: keyWindow) {
            return .readerWindow(reader)
        }
        return .newLibraryWindow
    }

    /// How many of the most recent decisions `recordedDecisions` keeps.
    static let recordedDecisionLimit = 50

    /// The router's most recent decisions, oldest first: each app-wide
    /// action and who took it. Tests read them to see that every action was
    /// decided exactly once; they also leave a trail for diagnosis.
    private(set) var recordedDecisions: [GlobalActionDecision] = []

    /// Takes `action` exactly once: through the Library window or reader
    /// window the decision names, or, when no open window can take it, by
    /// keeping it waiting while a Library window opens.
    func route(_ action: GlobalAction) {
        switch decide(action) {
        case .libraryWindow(let window):
            libraryWindowEntries.first { $0.window === window }?.perform(action)
        case .readerWindow(let window):
            guard let bookID = action.bookToOpen else { return }
            readerWindowOpeners.first { $0.window === window }?.openReader(bookID)
        case .newLibraryWindow:
            pendingActions.add(action, at: now())
            routingLog(.trace, "no open window can take \(action.logDescription); it waits for a Library window")
            requestLibraryWindow(after: libraryWindowRequestDelay(for: action))
        }
    }

    /// Decides who takes `action` with the windows registered now, and
    /// records the decision.
    private func decide(_ action: GlobalAction) -> GlobalActionHandler {
        let handler = Self.handler(
            for: action,
            keyWindow: windowInUse,
            registeredLibraryWindows: registeredLibraryWindows,
            readerWindows: registeredReaderWindows
        )
        recordedDecisions.append(GlobalActionDecision(action: action, handler: handler))
        if recordedDecisions.count > Self.recordedDecisionLimit {
            recordedDecisions.removeFirst(recordedDecisions.count - Self.recordedDecisionLimit)
        }
        return handler
    }

    // MARK: - Waiting for a Library Window

    /// The actions waiting for a Library window to take them.
    private var pendingActions = PendingGlobalActions()

    /// The actions waiting for a Library window now, oldest first.
    var waitingActions: [GlobalAction] {
        pendingActions.actions
    }

    /// When the Library window on its way was asked for, or nil when none
    /// is on its way. While one is, actions wait for it instead of asking
    /// for another, so one Library window opens for any number of them.
    private var libraryWindowRequestedAt: Date?

    /// Notes that a Library window is on its way without asking for one.
    /// SwiftUI opens the first Library window itself at launch, after any
    /// book Finder hands over, so an action that arrives before that window
    /// registers waits for it instead of opening a second. Does nothing
    /// once a Library window has registered.
    func expectLibraryWindow() {
        guard !hasRegisteredWindow else { return }
        libraryWindowRequestedAt = now()
    }

    /// Opens a Library window if the launch has brought none of its own,
    /// nor a reader, once the time for it is over. macOS can start TextMouth
    /// without a window after TextMouth was ended by force with one open
    /// (B388). It would then run unseen, and hear no command from Terminal,
    /// which only a Library window listens for.
    func openLibraryWindowIfNoneCame() {
        schedule(Self.finderOpenGracePeriod) { [weak self] in
            // One that came and was closed again is not on its way any more.
            guard let self, self.libraryWindowRequestedAt != nil, self.registeredReaderWindows.isEmpty else { return }
            self.libraryWindowRequestedAt = self.now()
            let opened = self.openLibraryWindow()
            self.routingLog(.event, "the launch brought no window, so a Library window was asked for: \(opened ? "opened" : "refused")")
        }
    }

    /// How long items opened from Finder wait for a Library window before
    /// the router asks for one, in seconds. SwiftUI shows a Library window
    /// itself for items opened from Finder, before the app delegate hears of
    /// them: it brings back the Library window closed most recently, or
    /// opens a new one. In the running app that window has registered by the
    /// time the items reach the router, so this is only a safety net. On a
    /// cold launch the items wait for the first Library window instead
    /// (`expectLibraryWindow()`).
    static let finderOpenGracePeriod: TimeInterval = 2

    /// How long `action` waits for a Library window before the router asks
    /// for one: no time at all, except for what macOS hands the app from
    /// outside, items opened from Finder and a link from another program
    /// (FR73), for which SwiftUI shows a Library window itself
    /// (`finderOpenGracePeriod`).
    private func libraryWindowRequestDelay(for action: GlobalAction) -> TimeInterval {
        switch action {
        case .openFiles, .addFromURL:
            return Self.finderOpenGracePeriod
        case .openBookFile, .newFromText, .importDAISYFolder, .goToLibrary, .openBookWindow, .continueToNextBook:
            return 0
        }
    }

    /// Asks for a Library window once `delay` seconds have passed, if one
    /// is still needed then (`openLibraryWindowIfStillNeeded()`).
    private func requestLibraryWindow(after delay: TimeInterval) {
        schedule(delay) { [weak self] in
            self?.openLibraryWindowIfStillNeeded()
        }
    }

    /// Opens a Library window for the actions waiting, unless none is
    /// waiting any more, a Library window has registered (its registration
    /// hands them on), or one asked for less than an action's lifetime ago
    /// is still on its way.
    private func openLibraryWindowIfStillNeeded() {
        discardExpiredActions()
        guard !pendingActions.isEmpty, !hasRegisteredWindow else { return }
        let date = now()
        if let requestedAt = libraryWindowRequestedAt,
           abs(date.timeIntervalSince(requestedAt)) <= PendingGlobalActions.lifetime {
            return
        }
        libraryWindowRequestedAt = date
        let waiting = pendingActions.actions.map(\.logDescription).joined(separator: ", ")
        if openLibraryWindow() {
            routingLog(.trace, "opened a Library window for \(waiting)")
        } else {
            routingLog(.event, "could not open a Library window for \(waiting)")
        }
    }

    /// Hands every waiting action on, oldest first, through the decision,
    /// which names a Library window for each while one is registered.
    private func deliverWaitingActions() {
        discardExpiredActions()
        guard hasRegisteredWindow else { return }
        for action in pendingActions.takeAll() {
            route(action)
        }
    }

    /// Throws away the waiting actions too old to take, and logs each.
    private func discardExpiredActions() {
        for action in pendingActions.discardExpired(at: now()) {
            routingLog(.event, "\(action.logDescription) waited too long for a Library window and was dropped")
        }
    }

    // MARK: - Notifications

    /// The subscriptions to the center the router takes actions from.
    private var notificationSubscriptions: [AnyCancellable] = []

    /// The center the router takes app-wide actions from, if any.
    private(set) weak var listenedCenter: NotificationCenter?

    /// Takes every app-wide action asked for on `center`
    /// (`GlobalAction.routedNotificationNames`), each exactly once, in place
    /// of any center listened to before. The app delegate listens to the
    /// default center from launch.
    func listen(to center: NotificationCenter) {
        listenedCenter = center
        notificationSubscriptions = GlobalAction.routedNotificationNames.map { name in
            center.publisher(for: name).sink { [weak self] notification in
                guard let action = GlobalAction(notification: notification) else { return }
                self?.route(action)
            }
        }
    }

    // MARK: - Scheduling and Logging

    /// The app's scheduler: runs `work` on the main queue once `delay`
    /// seconds have passed.
    static func scheduleOnMainQueue(
        _ delay: TimeInterval,
        _ work: @escaping @MainActor @Sendable () -> Void
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            work()
        }
    }

    /// Records how an app-wide action was routed, in the debug log, as
    /// `app-wide action: <message>` in the app category (`DiagnosticLog`).
    /// What goes wrong is an event, always written: a Library window that
    /// could not be opened, and an action dropped after waiting too long for
    /// one. The routine path of an action that waits for a Library window is
    /// trace, written only while tracing is on. A line names each action by
    /// its `GlobalAction.logDescription`, so a book by the first eight
    /// characters of its ID, never by its title.
    private func routingLog(_ level: DiagnosticLog.Level, _ message: @autoclosure () -> String) {
        DiagnosticLog.log(level, .app, "app-wide action: \(message())")
    }
}

// MARK: - App-Wide Action Vocabulary

/// An action the app takes as a whole, asked for by a menu command, a
/// keyboard shortcut, Finder, or a finished book, whichever window is key,
/// or with no window open at all (TODO A05). The router decides who takes
/// each one
/// (`LibraryWindowRouter.handler(for:keyWindow:registeredLibraryWindows:readerWindows:)`),
/// so it is taken exactly once whatever windows exist.
enum GlobalAction: Equatable {
    /// File > Open Book...: a Library window presents the Open panel.
    case openBookFile
    /// File > New from Text...: a Library window presents the sheet that
    /// makes a book from pasted or typed text.
    case newFromText
    /// Library > Import Folder…: a Library window presents the
    /// folder-only panel (TODO I02).
    case importDAISYFolder
    /// Navigate > Go to Library, or its shortcut: a Library window comes to
    /// the front.
    case goToLibrary
    /// Items opened from Finder, with Open With, a drop on the Dock icon,
    /// or a launch to open them: a Library window imports them, showing its
    /// progress and any question or failure, and each book then opens.
    case openFiles([URL])
    /// A link from another program that hands over a web address (FR73,
    /// `AddLink`): a Library window opens Add from URL with the address
    /// filled in, or for a link it can't use, nil, with why. Nothing is
    /// fetched until the listener presses Add.
    case addFromURL(URL?)
    /// Open a book's reader window, or bring it forward when it is already
    /// open: a book just imported, or a package from Finder the library
    /// already lists.
    case openBookWindow(UUID)
    /// Continue to Next Book: open the reader window of the book after the
    /// one that finished, which then starts playing (`ReaderAutoplayRequests`).
    case continueToNextBook(UUID)

    /// The book whose reader window this action opens, or nil for an action
    /// that needs a Library window. An action that only opens a reader can
    /// be taken by any window that lent the router a way to open readers:
    /// a reader window as well as a Library window.
    var bookToOpen: UUID? {
        switch self {
        case .openBookWindow(let bookID), .continueToNextBook(let bookID):
            return bookID
        case .openBookFile, .newFromText, .importDAISYFolder, .goToLibrary, .openFiles, .addFromURL:
            return nil
        }
    }

    /// The notifications that ask for app-wide actions, which the router
    /// listens for (`LibraryWindowRouter.listen(to:)`). Items opened from
    /// Finder arrive by the app delegate instead, which routes them itself.
    static let routedNotificationNames: [Notification.Name] = [
        .openBookFile,
        .newFromText,
        .importDAISYFolder,
        .goToLibrary,
        .openBookWindow,
        .continueToNextBook,
    ]

    /// The action `notification` asks for, or nil when it asks for none: a
    /// name the router does not route, or a book action naming no book.
    init?(notification: Notification) {
        switch notification.name {
        case .openBookFile:
            self = .openBookFile
        case .newFromText:
            self = .newFromText
        case .importDAISYFolder:
            self = .importDAISYFolder
        case .goToLibrary:
            self = .goToLibrary
        case .openBookWindow:
            guard let bookID = notification.object as? UUID else { return nil }
            self = .openBookWindow(bookID)
        case .continueToNextBook:
            guard let bookID = notification.nextBookID else { return nil }
            self = .continueToNextBook(bookID)
        default:
            return nil
        }
    }

    /// A short description for the debug log. It names a book by the start
    /// of its identifier and never a file.
    var logDescription: String {
        switch self {
        case .openBookFile:
            return "Open Book"
        case .newFromText:
            return "New from Text"
        case .importDAISYFolder:
            return "Import Folder"
        case .goToLibrary:
            return "Go to Library"
        case .openFiles(let items):
            return "open \(items.count) item(s) from Finder"
        case .addFromURL(let address):
            // Never the address: another program wrote it.
            return address == nil ? "Add from URL, for a link that can't be used" : "Add from URL, for a link"
        case .openBookWindow(let bookID):
            return "open book \(bookID.logTag)"
        case .continueToNextBook(let bookID):
            return "Continue to Next Book \(bookID.logTag)"
        }
    }
}

/// App-wide actions waiting for a Library window to take them (TODO A05).
///
/// When no open window can take an action, the router keeps it here while
/// a Library window opens, and hands it on once one has registered. Taking
/// the actions removes them, so no later window takes them again. An action
/// older than `lifetime` is thrown away instead of taken, so a window that
/// never opened cannot leave an Open panel to appear, unasked, in a Library
/// window opened much later. The limit holds in both directions, so a clock
/// set back cannot keep an action waiting any longer either.
struct PendingGlobalActions {
    /// How long an action waits, in seconds. A Library window opens and
    /// registers in well under a second, and on a cold launch as soon as
    /// the library has loaded; the margin covers a slow launch. It is as
    /// long as a Continue to Next Book autoplay request lasts
    /// (`ReaderAutoplayRequests.lifetime`), so a waiting Continue to Next
    /// Book still finds its request when its reader opens.
    static let lifetime: TimeInterval = 30

    /// One waiting action and when it began to wait.
    private struct Entry {
        let action: GlobalAction
        let queuedAt: Date
    }

    /// The waiting actions, oldest first.
    private var waiting: [Entry] = []

    /// Whether no action is waiting.
    var isEmpty: Bool { waiting.isEmpty }

    /// The waiting actions, oldest first, including any too old to take.
    var actions: [GlobalAction] { waiting.map(\.action) }

    /// Keeps `action` waiting from `date` on.
    mutating func add(_ action: GlobalAction, at date: Date) {
        waiting.append(Entry(action: action, queuedAt: date))
    }

    /// Throws away every action too old to take at `date`.
    ///
    /// - Returns: The actions thrown away, oldest first, for the log.
    @discardableResult
    mutating func discardExpired(at date: Date) -> [GlobalAction] {
        let expired = waiting.filter { !Self.isUsable($0, at: date) }
        waiting.removeAll { !Self.isUsable($0, at: date) }
        return expired.map(\.action)
    }

    /// Takes every waiting action, oldest first, leaving none. Call
    /// `discardExpired(at:)` first, so nothing too old is taken.
    mutating func takeAll() -> [GlobalAction] {
        defer { waiting.removeAll() }
        return actions
    }

    /// Whether `entry` may still be taken at `date`: no further than
    /// `lifetime` from when it began to wait, in either direction.
    private static func isUsable(_ entry: Entry, at date: Date) -> Bool {
        abs(date.timeIntervalSince(entry.queuedAt)) <= lifetime
    }
}

/// Who takes an app-wide action. Windows compare by identity, the equality
/// `NSObject` gives them.
enum GlobalActionHandler: Equatable {
    /// This registered Library window takes the action.
    case libraryWindow(PlatformWindow)
    /// This registered reader window opens the book's reader through the
    /// action it lent the router. Only for an action that opens a reader.
    case readerWindow(PlatformWindow)
    /// No open window can take the action: a Library window opens first,
    /// and takes the action once it has registered.
    case newLibraryWindow
}

/// One decision of the router: an app-wide action, and who took it.
struct GlobalActionDecision: Equatable {
    /// The action decided.
    let action: GlobalAction
    /// Who took it.
    let handler: GlobalActionHandler
}
