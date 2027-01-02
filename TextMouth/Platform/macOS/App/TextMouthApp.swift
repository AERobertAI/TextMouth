import SwiftUI
import MachO
import TextMouthBase
import TextMouthSearch

/// The app and its Terminal link share one executable. Keep the ordinary
/// launch synchronous, on the main thread, without constructing an App here.
@main
enum TextMouthEntry {
    /// Inspect only argv[0]. A file named tmouth among the documents the
    /// Finder opens must never send the app down the command path.
    @MainActor static func main() {
        guard let name = CommandLine.unsafeArgv.pointee, isCommand(name) else {
            TextMouthApp.main()
            return
        }
        let command = TMouth()
        do {
            var size: UInt32 = 0
            _ = _NSGetExecutablePath(nil, &size)
            var path = [CChar](repeating: 0, count: Int(size))
            guard _NSGetExecutablePath(&path, &size) == 0 else { throw TMouth.Failure.failed }
            if let executable = try restartPath(path) {
                // Bundle.main takes the link's folder on first launch. Keep
                // argv[0] so the second launch still takes this branch.
                execv(executable, CommandLine.unsafeArgv)
                throw TMouth.Failure.failed
            }
        } catch {
            exit(command.report(error)) // quit-ok: the tmouth command's own status, no app runs
        }
        LaunchSeams.installReaders()
        let status = command.run(Array(CommandLine.arguments.dropFirst()))
        // A loop in the shell ends only if Control-C ended its command.
        if status == TMouth.interrupted { raise(SIGINT) }
        exit(status) // quit-ok: the tmouth command's own status, no app runs
    }

    /// Match the last path component byte for byte, without decoding argv.
    static func isCommand(_ path: UnsafePointer<CChar>) -> Bool {
        let name = strrchr(path, 47).map { UnsafePointer($0.advanced(by: 1)) } ?? path
        return strcmp(name, "tmouth") == 0
    }

    /// A path already resolved by execv needs no further restart.
    static func restartPath(_ path: UnsafePointer<CChar>) throws -> String? {
        guard let resolved = realpath(path, nil) else { throw TMouth.Failure.failed }
        defer { free(resolved) }
        guard let name = String(validatingCString: resolved) else { throw TMouth.Failure.failed }
        return strcmp(path, resolved) == 0 ? nil : name
    }
}

struct TextMouthApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var libraryViewModel = LibraryViewModel()
    @StateObject private var settingsViewModel = SettingsViewModel()
    @StateObject private var shortcutManager = KeyboardShortcutManager()
    @StateObject private var soundEffectService = SoundEffectService()
    @StateObject private var libraryWindowRouter = LibraryWindowRouter.shared

    /// Installs the lower modules' seams (FR76) and the real cloud services
    /// (FR02) before anything else runs.
    /// The app's initializer is the earliest point: SwiftUI creates the
    /// library model above before `applicationWillFinishLaunching`, and the
    /// library's launch checks use the services.
    init() {
        // The lower modules' seams (FR76), the diagnostic log's files first, before anything logs.
        LaunchSeams.install()
        // The interface-text engine's problems (a missing or damaged pack, an unknown ID) go to the debug log.
        InterfaceText.reportProblemsToDiagnosticLog()
        CloudServices.installSystemServices()
        // A book another device has and this Mac has not fetched answers as a
        // cloud book: In Cloud, Download Now (FR43).
        CloudServices.bookStorage = StoreBookStorage(wrapping: CloudServices.bookStorage)
        // Search Library reaches books' files as maintenance does, never
        // downloading one (FR02).
        LibrarySearchFiles.install(MaintenanceFileAccess.live)
    }

    var body: some Scene {
        // Library window — only one opens on launch; Cmd+N can still create additional ones.
        WindowGroup(id: LibraryWindowView.windowID) {
            LibraryWindowView()
                .environmentObject(libraryViewModel)
                .environmentObject(settingsViewModel)
                .environmentObject(shortcutManager)
                .environmentObject(soundEffectService)
                .environmentObject(libraryWindowRouter)
                // Its context menus and VoiceOver actions name their keys (FR22).
                .namesShortcutKeys(of: shortcutManager, in: .library)
                // The window follows the interface language: formatters, and layout direction (FR39).
                .followsInterfaceLanguage()
                .onAppear {
                    // Lists the installed voices once the first window shows,
                    // off the main thread, rather than before it (TODO PERF07).
                    VoiceCatalog.shared.loadIfNeeded()
                    // Recordings are saved into this library, whichever menu
                    // opens the Record window (FR04).
                    RecordingWindowController.shared.attach(libraryViewModel)
                    // A book removed from this library closes its windows.
                    BookWindows.shared.attach(to: libraryViewModel)
                    // Commands in Terminal reach this library (FR132).
                    AppChannelListener.attach(to: libraryViewModel)
                    // An idle Mac stays awake while this library imports.
                    LibraryWorkPower.shared.attach(to: libraryViewModel)
                    // Search Library… searches this library, whichever window
                    // its menu command is chosen in.
                    LibrarySearchWindowController.shared.attach(libraryViewModel)
                }
                .keepsWindowFrame()
        }
        .withoutRestoredWindows()
        .commands {
            let menu = MenuShortcuts(shortcuts: shortcutManager)
            // Open Book…, New from Text…, and New Recording… beside the
            // standard New Window (Command-N), each with its key in force.
            FileCommands(menu: menu, library: libraryViewModel)
            // Edit > Find > Search Library…, with its key in force.
            EditCommands(menu: menu)
            PlaybackCommands(menu: menu)
            // View > Show Text As (FR78).
            ViewCommands(settings: settingsViewModel)
            NavigationCommands(menu: menu)
            LibraryCommands(menu: menu)
            BookmarkCommands(menu: menu)
            BookCommands(menu: menu)
            TMouthMenu()
        }

        // Book reader windows — opened programmatically via openWindow(id:value:)
        WindowGroup(SceneWording.bookReaderTitle, id: BookReaderWindowView.windowID, for: UUID.self) { $bookID in
            // Each window keeps its own sleep timer above the book it shows,
            // so the timer stays with the window when listening goes on to
            // another book in it (0.2.5, November 13, 2026).
            ReaderWindowContent(
                bookID: $bookID,
                libraryViewModel: libraryViewModel,
                settingsViewModel: settingsViewModel
            )
            .environmentObject(libraryViewModel)
            .environmentObject(settingsViewModel)
            .environmentObject(shortcutManager)
            .environmentObject(soundEffectService)
            .namesShortcutKeys(of: shortcutManager, in: .reader)
            .followsInterfaceLanguage()
            .keepsWindowFrame()
        }
        .withoutRestoredWindows()
        // Without this, SwiftUI adds File > New > New Book Reader Window,
        // which opens a reader with no book: an empty window whose Playback
        // and Navigate menus can do nothing (TODO A05). A reader opens only
        // for a book, from the Library or through the router.
        .commandsRemoved()

        Settings {
            SettingsView()
                .environmentObject(libraryViewModel)
                .environmentObject(settingsViewModel)
                .environmentObject(shortcutManager)
                .environmentObject(soundEffectService)
                .followsInterfaceLanguage()
                .keepsWindowFrame()
        }
        .withoutRestoredWindows()
    }
}

private extension Scene {
    /// This scene, whose windows don't come back at a launch. After TextMouth was ended by force, macOS opens them again
    /// whatever `AppDelegate.disableWindowRestoration` set (B384); macOS 14 lets no scene say that it shouldn't.
    /// SwiftUI forgets the size and place of such windows, which `keepsWindowFrame()` makes up for.
    func withoutRestoredWindows() -> some Scene {
        if #available(macOS 15.0, *) { return restorationBehavior(.disabled) }
        return self
    }
}

/// The titles of the app's scenes, in the interface language.
enum SceneWording {
    /// The title of a book reader's window group, before the window names its
    /// own book.
    static var bookReaderTitle: String {
        // Translators: Default book reader window title before a book loads; also window group name.
        InterfaceText.line("scene.bookReaderTitle", "Book Reader")
    }
}
