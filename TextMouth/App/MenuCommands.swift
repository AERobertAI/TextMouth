import SwiftUI
import TextMouthBase
import TextMouthExport

// MARK: - Menu Titles

/// The titles of the menu bar's own menus, in the interface language. Each
/// `CommandMenu` shows its title as a String, so the menu bar reads what this
/// says. `MenuVisibilityManager` hides a menu by its title, matching the
/// title in the interface language and in English (`titles(for:languages:)`),
/// so each member here is listed in its `readerMenuWording` or
/// `libraryMenuWording`; a test checks they agree.
enum MenuWording {
    /// The Edit menu's Find submenu, which holds Search Library.
    static var find: String {
        // Translators: Title of the Find submenu of the Edit menu, which holds the command that searches the whole library.
        InterfaceText.line("common.find", "Find")
    }

    /// The Playback menu, which only reader windows show.
    static var playback: String {
        // Translators: Title of the Playback menu in the menu bar, which holds the commands that play, pause, skip, and change the speed. Only a reader window shows it.
        InterfaceText.line("common.playback", "Playback")
    }

    /// The Navigate menu, which only reader windows show.
    static var navigate: String {
        // Translators: Title of the Navigate menu in the menu bar, which holds the commands that move around a book, such as Go to Library and Next Heading. Only a reader window shows it.
        InterfaceText.line("menu.navigate", "Navigate")
    }

    /// The Library menu, which only Library windows show.
    static var library: String {
        // Translators: Title of the Library menu in the menu bar, which holds the commands for the library's books and folders. Only a Library window shows it.
        InterfaceText.line("common.library", "Library")
    }

    /// The Bookmarks menu, which only reader windows show.
    static var bookmarks: String {
        // Translators: Title of the Bookmarks menu in the menu bar, which holds the commands that add and move between a book's bookmarks. Only a reader window shows it.
        InterfaceText.line("common.bookmarks", "Bookmarks")
    }

    /// The Book menu, which only reader windows show.
    static var book: String {
        // Translators: Title of the Book menu in the menu bar, which holds the commands about the open book, such as exporting or editing it. Only a reader window shows it.
        InterfaceText.line("common.book", "Book")
    }

    /// The Library menu's Move to Folder command, which asks for the folder.
    static var moveToFolder: String {
        // Translators: Menu command of the Library menu that moves the selected books into a folder, asking which one. The three periods say that a question follows.
        InterfaceText.line("common.moveToFolder", "Move to Folder...")
    }
}

// MARK: - Window Type Tracking

/// Identifies which type of window currently has focus. The AppKit-backed
/// MenuVisibilityManager uses the same cases to hide/show context menu titles
/// without depending on SwiftUI focused values for the menu contents.
enum ActiveWindowType {
    case library
    case reader
}

/// FocusedValue key for the active window type
struct ActiveWindowTypeKey: FocusedValueKey {
    typealias Value = ActiveWindowType
}

struct CanReleaseMediaControlsKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var activeWindowType: ActiveWindowType? {
        get { self[ActiveWindowTypeKey.self] }
        set { self[ActiveWindowTypeKey.self] = newValue }
    }

    var canReleaseMediaControls: Bool? {
        get { self[CanReleaseMediaControlsKey.self] }
        set { self[CanReleaseMediaControlsKey.self] = newValue }
    }
}

/// Whether the reader whose window is key reads its book from the reading
/// list (FR09), which Navigate > Next in Reading List and Previous in
/// Reading List need. The reader's window publishes it as a scene value
/// (`BookReaderWindowView`), so the commands stay available while
/// VoiceOver reads the window's text, which holds no keyboard focus.
struct ReadsFromReadingListKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var readsFromReadingList: Bool? {
        get { self[ReadsFromReadingListKey.self] }
        set { self[ReadsFromReadingListKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key has pages (PG02),
/// which Navigate > Go to Page… needs. The reader's window publishes it as a
/// scene value (`BookReaderWindowView`), so the command stays available while
/// VoiceOver reads the window's text, which holds no keyboard focus.
struct ReaderHasPagesKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var readerHasPages: Bool? {
        get { self[ReaderHasPagesKey.self] }
        set { self[ReaderHasPagesKey.self] = newValue }
    }
}

/// Whether the reader whose window is key shows a text book (FR78), whose
/// text View > Show Text As chooses the form of; an audiobook's text is
/// always plain. The reader's window publishes it as a scene value
/// (`BookReaderWindowView`), so the menu stays available while VoiceOver
/// reads the window's text, which holds no keyboard focus.
struct ReaderShowsBookTextKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var readerShowsBookText: Bool? {
        get { self[ReaderShowsBookTextKey.self] }
        set { self[ReaderShowsBookTextKey.self] = newValue }
    }
}

/// How much of the formatted text shows at once in the reader whose window is
/// key (FR95), which View > Show Text By checks; nil when its book has no
/// pages to show one at a time (`ReaderViewModel.formattedTextScope`). The
/// reader's window publishes it as a scene value (`BookReaderWindowView`), so
/// the menu stays available while VoiceOver reads the window's text, which
/// holds no keyboard focus.
struct ReaderTextScopeKey: FocusedValueKey {
    typealias Value = FormattedTextScope
}

extension FocusedValues {
    var readerTextScope: FormattedTextScope? {
        get { self[ReaderTextScopeKey.self] }
        set { self[ReaderTextScopeKey.self] = newValue }
    }
}

/// Whether the key window is a reader, which Navigate > Next in Folder and
/// Previous in Folder need (0.2.5). The reader's window publishes it as a
/// scene value (`BookReaderWindowView`), so the commands stay available while
/// VoiceOver reads the window's text, which holds no keyboard focus, and
/// after a window switches to another book, which takes the focused view
/// away. (`activeWindowType` is a plain focused value, which leaves a menu
/// command dimmed then.)
struct IsReaderWindowKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var isReaderWindow: Bool? {
        get { self[IsReaderWindowKey.self] }
        set { self[IsReaderWindowKey.self] = newValue }
    }
}

/// The key Library window's selection as the Library menu's Remove names
/// it: Delete Download for feed items alone (REV11 F2). Each Library window
/// publishes its own as a scene value (`LibraryView`), so the title follows
/// the selection while VoiceOver reads the list, which holds no keyboard
/// focus.
struct LibraryRemovalSelectionKey: FocusedValueKey {
    typealias Value = LibraryRemovalSelection
}

extension FocusedValues {
    var libraryRemovalSelection: LibraryRemovalSelection? {
        get { self[LibraryRemovalSelectionKey.self] }
        set { self[LibraryRemovalSelectionKey.self] = newValue }
    }
}

/// The names of the views the key Library window's View pop-up offers to a
/// window showing none, in order (design section 6 of
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md): the Library menu's Go to View
/// submenu lists them, the first nine with Go to View 1 to Go to View 9's
/// keys. Each Library window publishes its own as a scene value
/// (`LibraryView`), so the submenu follows the window in front while
/// VoiceOver reads the list, which holds no keyboard focus.
struct LibraryOfferedViewNamesKey: FocusedValueKey {
    typealias Value = [String]
}

extension FocusedValues {
    var libraryOfferedViewNames: [String]? {
        get { self[LibraryOfferedViewNamesKey.self] }
        set { self[LibraryOfferedViewNamesKey.self] = newValue }
    }
}

// MARK: - A Window's Menu

/// A menu of the menu bar whose commands act on the window in front, a
/// Library window or a reader (`MenuVisibilityManager`). While an Open or
/// Save panel or an alert has the keyboard, every item is dimmed, and so has
/// no key: nothing acts on the window behind it (B170).
struct WindowMenu<Items: View>: Commands {
    /// The window in front, observed so the items follow it.
    @ObservedObject private var front = FrontWindowKind.shared
    /// The menu's title.
    private let title: String
    /// Makes the menu's items.
    private let items: () -> Items

    /// The menu named `title`, of `items`.
    init(_ title: String, @ViewBuilder items: @escaping () -> Items) {
        self.title = title
        self.items = items
    }

    var body: some Commands {
        CommandMenu(title) {
            items().disabled(front.kind == .panelOrAlert)
        }
    }
}

// MARK: - Menu Commands

/// The File menu's commands beside New Window (Command-N): Open Book…, New
/// from Text…, and New Recording…, each showing and answering its key in
/// force, which the Shortcuts tab and config.json can change (FR12's branch
/// D), or none while another action has its key; and each acting only where
/// its action works (FR12's branch E): New from Text… in Library windows,
/// so a reader's Shift-Command-T is Show Sleep Timer's.
struct FileCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// The shortcuts, observed so each item's key equivalent follows a
    /// change at once.
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so each item acts only where its
    /// command works.
    @ObservedObject private var front = FrontWindowKind.shared
    /// The library recordings are saved into.
    let library: LibraryViewModel

    /// The File menu's commands, their keys those of `shortcuts`, saving
    /// recordings into `library`.
    init(shortcuts: KeyboardShortcutManager, library: LibraryViewModel) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
        self.library = library
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(ShortcutAction.openBook.title) {
                NotificationCenter.default.post(name: .openBookFile, object: nil)
            }
            .menuCommandKey(.openBook, shortcuts: shortcuts, frontKind: front.kind)

            Button(ShortcutAction.newFromText.title) {
                NotificationCenter.default.post(name: .newFromText, object: nil)
            }
            .menuCommandKey(.newFromText, shortcuts: shortcuts, frontKind: front.kind)

            // Records from a microphone into a new audiobook (FR04).
            Button(ShortcutAction.newRecording.title) {
                RecordingWindowController.shared.show(library: library)
            }
            .menuCommandKey(.newRecording, shortcuts: shortcuts, frontKind: front.kind)
        }
    }
}

/// Edit > Find > Search Library…, which opens the Search Library window
/// (`LibrarySearchWindowController`) from any window, the Library's, a
/// reader's, and the Search Library window itself among them. Its key is the
/// menu item's key equivalent in force (`ShortcutAction.searchLibrary`,
/// Option-Command-F unless changed in the Shortcuts tab), shown while the
/// action's scope admits the window in front, which for the one scope it can
/// have, every window, is always.
///
/// The submenu follows the Edit menu's own items (`.textEditing`), so
/// VoiceOver reads Search Library… where it reads the other ways of finding.
struct EditCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// The shortcuts, observed so the item's key equivalent follows a change
    /// at once.
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so the item acts only where its command
    /// works, as every menu command's does.
    @ObservedObject private var front = FrontWindowKind.shared

    /// The Edit menu's Find submenu, its key that of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Menu(MenuWording.find) {
                // The window listens for this name once a Library window has
                // appeared (`LibrarySearchWindowController.attach`).
                Button(ShortcutAction.searchLibrary.title) {
                    NotificationCenter.default.post(name: .searchLibrary, object: nil)
                }
                .menuCommandKey(.searchLibrary, shortcuts: shortcuts, frontKind: front.kind)
            }
        }
    }
}

struct PlaybackCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    @FocusedValue(\.canReleaseMediaControls) var canReleaseMediaControls
    /// The shortcuts, observed so each item's key follows a change at once
    /// (FR12's branch D, FR22).
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so Copy Reading Position and Search in
    /// Book act only where they work (FR12's branch E), and every other item
    /// shows its key only while this menu does.
    @ObservedObject private var front = FrontWindowKind.shared

    /// The Playback menu, its keys in force those of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    var body: some Commands {
        let keys = shortcuts.menuKeys(in: .reader, front: front.kind)
        WindowMenu(MenuWording.playback) {
            ShortcutMenuItem(.togglePlayback, keys: keys)

            Divider()

            ShortcutMenuItem(.skipForward, keys: keys)

            ShortcutMenuItem(.skipBackward, keys: keys)

            Divider()

            ShortcutMenuItem(.cycleForwardNavigationUnit, keys: keys)

            ShortcutMenuItem(.cycleBackwardNavigationUnit, keys: keys)

            Divider()

            ShortcutMenuItem(.increaseSpeed, keys: keys)

            ShortcutMenuItem(.decreaseSpeed, keys: keys)

            Divider()

            ShortcutMenuItem(.whereAmI, keys: keys)

            // The full announcement (FR12, question 8), W twice unless
            // changed.
            ShortcutMenuItem(.whereAmIFull, keys: keys)

            if canReleaseMediaControls == true {
                Divider()

                ShortcutMenuItem(.releaseMediaControls, keys: keys)
            }

            Divider()

            Button(ShortcutAction.copyReadingPosition.title) {
                NotificationCenter.default.post(name: .copyReadingPosition, object: nil)
            }
            .menuCommandKey(.copyReadingPosition, shortcuts: shortcuts, frontKind: front.kind)

            Button(ShortcutAction.searchInBook.title) {
                NotificationCenter.default.post(name: .searchInBook, object: nil)
            }
            .menuCommandKey(.searchInBook, shortcuts: shortcuts, frontKind: front.kind)
        }
    }
}

/// View > Show Text As (FR78): a submenu of Formatted Text, Plain Text, and
/// Hidden, the one in force checked, in the View menu's own group. It is
/// available in a text book's reader window; the choice is one for every
/// book (`SettingsViewModel.bookContentMode`).
///
/// View > Show Text By (FR95): a submenu of Chapter and Page after it, how
/// much of the formatted text shows at once. It is available while the reader
/// shows formatted text of a book with pages; the choice is that book's own.
struct ViewCommands: Commands {
    /// The interface language, observed so the menu's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// The settings, observed so the checked item follows the choice in
    /// force, however it was made (Option-Command-R changes it too).
    @ObservedObject private var settings: SettingsViewModel
    /// Whether the key reader shows a text book.
    @FocusedValue(\.readerShowsBookText) var readerShowsBookText
    /// How much of the key reader's formatted text shows at once; nil when
    /// its book offers no choice.
    @FocusedValue(\.readerTextScope) var readerTextScope
    /// The window in front, observed so the menu is dimmed while a panel or
    /// an alert over the reader has the keyboard (B170).
    @ObservedObject private var front = FrontWindowKind.shared

    /// The View menu's commands, for the choice `settings` keeps.
    init(settings: SettingsViewModel) {
        self.settings = settings
    }

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Picker(BookContentWording.showTextAsMenu, selection: Self.choice(in: settings)) {
                ForEach(BookContentMode.menuOrder, id: \.self) { mode in
                    Text(BookContentWording.menuTitle(for: mode)).tag(mode)
                }
            }
            .disabled(readerShowsBookText != true || front.kind == .panelOrAlert)
            Picker(BookContentWording.showTextByMenu, selection: Self.scopeChoice(readerTextScope ?? .chapter)) {
                ForEach(FormattedTextScope.allCases, id: \.self) { scope in
                    Text(BookContentWording.name(of: scope)).tag(scope)
                }
            }
            .disabled(readerTextScope == nil || settings.bookContentMode != .formatted || front.kind == .panelOrAlert)
        }
    }

    /// The menu's choice. It reads the choice in force from `settings`; a
    /// new one is not written there but posted on `center`
    /// (`Notification.Name.showBookContentAs`), so the key reader makes the
    /// change itself and looks after VoiceOver's focus as it does
    /// (`ReaderBookContent`).
    @MainActor
    static func choice(in settings: SettingsViewModel, center: NotificationCenter = .default) -> Binding<BookContentMode> {
        Binding(
            get: { settings.bookContentMode },
            set: { mode in
                center.post(name: .showBookContentAs, object: nil, userInfo: [BookContentMode.userInfoKey: mode.rawValue])
            }
        )
    }

    /// Show Text By's choice, `current` being the one in force. A new one is
    /// posted on `center` (`Notification.Name.showBookContentBy`), as Show
    /// Text As's is, so the key reader keeps it with its book.
    @MainActor
    static func scopeChoice(_ current: FormattedTextScope, center: NotificationCenter = .default) -> Binding<FormattedTextScope> {
        Binding(
            get: { current },
            set: { scope in
                center.post(name: .showBookContentBy, object: nil, userInfo: [FormattedTextScope.userInfoKey: scope.rawValue])
            }
        )
    }
}

struct NavigationCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// Whether the key reader reads its book from the reading list (FR09).
    @FocusedValue(\.readsFromReadingList) var readsFromReadingList
    /// Whether the key reader's book has pages (PG02), which Go to Page…
    /// needs.
    @FocusedValue(\.readerHasPages) var readerHasPages
    /// Whether the key window is a reader, so Next in Folder and Previous in
    /// Folder are offered in a reader window alone.
    @FocusedValue(\.isReaderWindow) var isReaderWindow
    /// The shortcuts, observed so each item's key follows a change at once
    /// (FR22).
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so the items show their keys only while
    /// this menu shows.
    @ObservedObject private var front = FrontWindowKind.shared

    /// The Navigate menu, its keys in force those of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    var body: some Commands {
        let keys = shortcuts.menuKeys(in: .reader, front: front.kind)
        WindowMenu(MenuWording.navigate) {
            ShortcutMenuItem(.goToLibrary, keys: keys)

            ShortcutMenuItem(.goBack, keys: keys)

            ShortcutMenuItem(.goForward, keys: keys)

            Divider()

            ShortcutMenuItem(.nextHeading, keys: keys)

            ShortcutMenuItem(.previousHeading, keys: keys)

            // Go to Page… (PG03): available while the key reader's book has
            // more than one page. Its key works in any other book too, where
            // it says why it opens nothing. Moving from page to page is the
            // Page navigation unit's (PG02).
            ShortcutMenuItem(.goToPage, keys: keys)
                .disabled(readerHasPages != true)

            // Go to Spoken Passage (FR78): in a reader showing formatted
            // text it moves focus to the paragraph being spoken, and in any
            // other it says where it works.
            ShortcutMenuItem(.goToSpokenPassage, keys: keys)
                .disabled(isReaderWindow != true)

            Divider()

            // The book below or above this one in the reading list (FR09),
            // available while the key reader reads its book from the list.
            ShortcutMenuItem(.nextInReadingList, keys: keys)
                .disabled(readsFromReadingList != true)

            ShortcutMenuItem(.previousInReadingList, keys: keys)
                .disabled(readsFromReadingList != true)

            // The item below or above this book in its folder or feed
            // (0.2.5), available in a reader window.
            ShortcutMenuItem(.nextInFolder, keys: keys)
                .disabled(isReaderWindow != true)

            ShortcutMenuItem(.previousInFolder, keys: keys)
                .disabled(isReaderWindow != true)

            Divider()

            ShortcutMenuItem(.showHeadingList, keys: keys)

            ShortcutMenuItem(.showSleepTimer, keys: keys)

            Divider()

            ShortcutMenuItem(.showBookInfo, keys: keys)
        }
    }
}

struct LibraryCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// The removal preferences, observed so the Remove command's title
    /// always says what choosing it will do (TODO A08).
    @ObservedObject private var removal = RemovalPreferencesModel.shared
    /// The key Library window's selection, which the Remove command's title
    /// names as Delete Download for feed items alone (REV11 F2).
    @FocusedValue(\.libraryRemovalSelection) private var removalSelection
    /// The names of the views the key Library window offers, which the Go
    /// to View submenu lists; nil while no Library window is in front.
    @FocusedValue(\.libraryOfferedViewNames) private var offeredViewNames
    /// The shortcuts, observed so each item's key follows a change at once
    /// (FR12's branch D, FR22).
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so Import Folder, Add Feed, and Sync
    /// Now act only where they work (FR12's branch E), and every other item
    /// shows its key only while this menu does.
    @ObservedObject private var front = FrontWindowKind.shared
    /// Whether sync is on, observed so Sync Now is in the menu only then (FR43, R1).
    @ObservedObject private var sync = SyncCenter.shared

    /// The Library menu, its keys in force those of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    /// Whether a Library window can take a command this menu posts: one is
    /// in front, or no window is open at all, as a menu's items must act
    /// then (`ShortcutScope.admitsMenuCommand(in:)`).
    private var libraryWindowCanTakeCommands: Bool {
        ShortcutScope.library.admitsMenuCommand(in: front.kind)
    }

    var body: some Commands {
        let keys = shortcuts.menuKeys(in: .library, front: front.kind)
        WindowMenu(MenuWording.library) {
            // Chooses DAISY books kept as loose files by their folders, in a
            // folder-only panel the Library window presents (TODO I02). The
            // Open Book… panel stays file-only, so Return on a folder there
            // keeps opening it.
            Button(ShortcutAction.importDAISYFolder.title) {
                NotificationCenter.default.post(name: .importDAISYFolder, object: nil)
            }
            .menuCommandKey(.importDAISYFolder, shortcuts: shortcuts, frontKind: front.kind)

            // VoiceOver speaks how the imports under way have got (FR10).
            ShortcutMenuItem(.speakImportProgress, keys: keys)

            // VoiceOver speaks how the feed downloads under way have got,
            // as the Library window's feed downloads section says it, or that
            // none is under way, with those waiting for a network or for room
            // (FR10's feed half).
            ShortcutMenuItem(.speakDownloadProgress, keys: keys)

            // Records from a microphone into a new audiobook (FR04). Named
            // by its action, as File > New Recording… is, whose item answers
            // the key, so this one says it in words.
            Button(ShortcutAction.newRecording.title) {
                RecordingWindowController.shared.show()
            }
            .menuKey(.newRecording, in: keys)

            Divider()

            // Subscribes to a podcast or article feed (FR03): the key
            // Library window opens the Add Feed sheet. Its key,
            // Shift-Command-F unless changed, is no other default's.
            Button(ShortcutAction.addFeed.title) {
                NotificationCenter.default.post(name: .addFeed, object: nil)
            }
            .menuCommandKey(.addFeed, shortcuts: shortcuts, frontKind: front.kind)

            // Adds a book or a web page from its web address (FR67): the
            // key Library window opens the Add from URL sheet.
            ShortcutMenuItem(.addFromURL, keys: keys)

            // Checks every feed now; the key Library window says what came.
            Button(FeedWording.refreshAllCommand) {
                NotificationCenter.default.post(name: .refreshAllFeeds, object: nil)
            }

            // Subscriptions in OPML, the format feed readers exchange them
            // in: the key Library window asks for the file, or says there
            // is no subscription to export. The menu never reads the feed
            // engine itself, which starts with the library.
            Button(FeedWording.importCommand) {
                NotificationCenter.default.post(name: .importOPML, object: nil)
            }

            Button(FeedWording.exportCommand) {
                NotificationCenter.default.post(name: .exportOPML, object: nil)
            }

            Divider()

            // Speaks the selected book's, folder's, or feed's information
            // with the app's own voice, as Where Am I? speaks a position
            // in a reader. Book Info (Command-I) is the Navigate menu's, and
            // from a feed's row it opens Feed Info.
            ShortcutMenuItem(.speakInfo, keys: keys)

            // The selected row's full summary (FR12, question 8),
            // Shift-Command-I twice unless changed.
            ShortcutMenuItem(.speakFullInfo, keys: keys)

            Divider()

            ShortcutMenuItem(.toggleEditMode, keys: keys)

            Divider()

            ShortcutMenuItem(.newFolder, keys: keys)

            ShortcutMenuItem(.moveToFolder, titled: MenuWording.moveToFolder, keys: keys)

            // Syncs the library with the iPhone now, and says what came of
            // it (FR43). Not in the menu until a sync folder is set up.
            if sync.status.isOn {
                Button(ShortcutAction.syncNow.title) {
                    SyncCenter.shared.syncNow()
                }
                .menuCommandKey(.syncNow, shortcuts: shortcuts, frontKind: front.kind)
            }

            Divider()

            // Only a Library window takes these two, and says what it did or
            // why it could not, so they are dimmed in any other window,
            // where nothing would answer.
            ShortcutMenuItem(.moveBookUp, keys: keys)
                .disabled(!libraryWindowCanTakeCommands)

            ShortcutMenuItem(.moveBookDown, keys: keys)
                .disabled(!libraryWindowCanTakeCommands)

            Divider()

            // Adds the selected books to the end of the reading list, or
            // takes them off it (FR09): the key Library window acts on its
            // selection and says what it did, or why nothing changed.
            ShortcutMenuItem(.addToReadingList, keys: keys)

            ShortcutMenuItem(.removeFromReadingList, keys: keys)

            // Opens the settings of the folder the Library window shows
            // (FR19), the toolbar button's command.
            ShortcutMenuItem(.folderOrFeedSettings, keys: keys)

            // Shows one of the views the key Library window offers (design
            // section 6), each item titled by its view's name, the first
            // nine with Go to View 1 to Go to View 9's keys; while no
            // Library window is in front, one dimmed item says so.
            Menu(LibraryViewPickerWording.goToViewMenuTitle) {
                goToViewItems(keys: keys)
            }

            Divider()

            // Keeps the selected books downloaded on this Mac, or stops, in
            // a library in the cloud (Keep on This Mac). The key Library
            // window acts on its selection, and says why when nothing changes.
            Button(LibraryCloudWording.keepName) {
                NotificationCenter.default.post(name: .keepOnThisMac, object: nil)
            }

            Button(LibraryCloudWording.stopKeepingName) {
                NotificationCenter.default.post(name: .stopKeepingOnThisMac, object: nil)
            }

            // Keeps the selected books on every device that syncs, or stops
            // (FR43, section 16). Not in the menu until a sync folder is set
            // up; it has no key, and the key Library window acts on its
            // selection.
            if sync.status.isOn {
                Button(SyncWording.keepTitle) {
                    NotificationCenter.default.post(name: .keepOnAllDevices, object: nil)
                }

                Button(SyncWording.stopKeepingTitle) {
                    NotificationCenter.default.post(name: .stopKeepingOnAllDevices, object: nil)
                }

                // Frees the selected books' space on this device while they stay in iCloud Drive (FR46).
                Button(LibraryCloudWording.removeDownloadTitle(count: 1, forSelection: false)) {
                    NotificationCenter.default.post(name: .removeDownload, object: nil)
                }
            }

            Divider()

            // "Remove from Library..." when it asks first; with confirmation
            // off it deletes at once, so it says "Move to Trash" or
            // "Delete Permanently"; with feed items alone selected, it is
            // their Delete Download, and says so (REV11 F2).
            let removeTitle = LibraryRemoveCommandWording.menuBarTitle(preferences: removal.preferences, selection: removalSelection)
            ShortcutMenuItem(.removeFromLibrary, titled: removeTitle, keys: keys)
        }
    }

    /// The Go to View submenu's items (design section 6): one for each view
    /// the key Library window offers, titled by its name, asking the window
    /// for the view by its number (`ShortcutAction.goToViewUserInfo(number:)`),
    /// the first nine showing Go to View 1 to Go to View 9's keys of `keys`;
    /// or, while no Library window is in front, one dimmed item saying so.
    @ViewBuilder
    private func goToViewItems(keys: ShortcutKeys) -> some View {
        if let names = offeredViewNames {
            ForEach(Array(names.enumerated()), id: \.offset) { index, viewName in
                Button(viewName) {
                    NotificationCenter.default.post(name: .goToLibraryView, object: nil, userInfo: ShortcutAction.goToViewUserInfo(number: index + 1))
                }
                .menuKey(ShortcutAction.goToView(number: index + 1), in: keys)
            }
        } else {
            Button(LibraryViewPickerWording.noLibraryWindow) {
                // Dimmed: there is no Library window whose view to change.
            }
            .disabled(true)
        }
    }
}

/// The Bookmarks menu. Each item is titled from its action's name, the one
/// the Shortcuts tab, config.json, and every message use, so the menu and
/// the Shortcuts tab cannot drift apart again (#1937).
struct BookmarkCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    /// The shortcuts, observed so each item's key follows a change at once
    /// (FR22).
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so the items show their keys only while
    /// this menu shows.
    @ObservedObject private var front = FrontWindowKind.shared

    /// The Bookmarks menu, its keys in force those of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    var body: some Commands {
        let keys = shortcuts.menuKeys(in: .reader, front: front.kind)
        WindowMenu(MenuWording.bookmarks) {
            ShortcutMenuItem(.addBookmark, keys: keys)

            ShortcutMenuItem(.showBookmarkList, keys: keys)

            Divider()

            ShortcutMenuItem(.nextBookmark, keys: keys)

            ShortcutMenuItem(.previousBookmark, keys: keys)
        }
    }
}

/// Whether the book of the reader whose window is key has text that Edit
/// Text can open (FR05): a text book's, or a transcribed audiobook's. The
/// reader publishes it as a scene value (`ReaderBookCommandsSupport`).
struct CanEditBookTextKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canEditBookText: Bool? {
        get { self[CanEditBookTextKey.self] }
        set { self[CanEditBookTextKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is an audiobook of
/// tracks whose manifest Edit Manifest can open (FR17). The reader
/// publishes it as a scene value (`ReaderBookCommandsSupport`).
struct CanEditBookManifestKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canEditBookManifest: Bool? {
        get { self[CanEditBookManifestKey.self] }
        set { self[CanEditBookManifestKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is one whose
/// pictures Describe Pictures… can describe
/// (`LibraryViewModel.canDescribePictures(of:)`). The reader publishes it
/// as a scene value (`ReaderBookCommandsSupport`).
struct CanDescribeBookPicturesKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canDescribeBookPictures: Bool? {
        get { self[CanDescribeBookPicturesKey.self] }
        set { self[CanDescribeBookPicturesKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is an audiobook that
/// Transcribe Audio… can transcribe (FR05). The reader publishes it as a
/// scene value (`ReaderBookCommandsSupport`).
struct CanTranscribeBookAudioKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canTranscribeBookAudio: Bool? {
        get { self[CanTranscribeBookAudioKey.self] }
        set { self[CanTranscribeBookAudioKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is an audiobook that
/// Attach Transcript… can give a transcript from a file (FMT23): one in a
/// package of its own that no transcript is being attached to already
/// (`TranscriptAttachments.canAttach`). The reader publishes it as a scene
/// value (`ReaderBookCommandsSupport`).
struct CanAttachBookTranscriptKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canAttachBookTranscript: Bool? {
        get { self[CanAttachBookTranscriptKey.self] }
        set { self[CanAttachBookTranscriptKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is a transcribed
/// audiobook whose transcript Delete Transcript… can delete (FR05). The
/// reader publishes it as a scene value (`ReaderBookCommandsSupport`).
struct CanDeleteBookTranscriptKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canDeleteBookTranscript: Bool? {
        get { self[CanDeleteBookTranscriptKey.self] }
        set { self[CanDeleteBookTranscriptKey.self] = newValue }
    }
}

/// The commands that act on a book as a whole, wherever it was chosen
/// (FR05). File > Export… exports the book of the reader that is key, or
/// the books selected in the Library window that is key, which each
/// decides for itself through `WindowCommandRouting`. The reader's Book
/// menu opens its book's text in the user's own editor, and transcribes an
/// audiobook's audio (Retranscribe Audio… once it has a transcript),
/// attaches a transcript file instead (Attach
/// Transcript…, FMT23), cleans up its transcript, or deletes it, and Edit
/// Audio… opens an audiobook in the audio editor (FR04);
/// MenuVisibilityManager shows it only while a reader is in front. Edit
/// Text is unavailable for an audiobook without a transcript, Edit Manifest
/// for any book but an audiobook of tracks (FR17), Transcribe
/// Audio… and Edit Audio… for a text book, Attach Transcript… for a text
/// book and while a transcript is being attached to the book, and Clean Up
/// Transcript (Experimental)… and Delete Transcript… for a book without a
/// transcript.
/// Move to Library… moves an episode or article out of its feed into a
/// folder of the library (FR11, branch D), and is unavailable for any other
/// book.
struct BookCommands: Commands {
    /// The interface language, observed so the menu bar's titles are read again after a switch (FR39).
    @ObservedObject private var language = InterfaceLanguage.observer
    @FocusedValue(\.canEditBookText) var canEditBookText
    @FocusedValue(\.canEditBookManifest) var canEditBookManifest
    @FocusedValue(\.canTranscribeBookAudio) var canTranscribeBookAudio
    @FocusedValue(\.canAttachBookTranscript) var canAttachBookTranscript
    @FocusedValue(\.canCleanUpBookTranscript) var canCleanUpBookTranscript
    @FocusedValue(\.canDeleteBookTranscript) var canDeleteBookTranscript
    @FocusedValue(\.canEditBookAudio) var canEditBookAudio
    @FocusedValue(\.canMoveBookToLibrary) var canMoveBookToLibrary
    @FocusedValue(\.canDescribeBookPictures) var canDescribeBookPictures
    @FocusedValue(\.canReloadBookFromWeb) var canReloadBookFromWeb
    @FocusedValue(\.canRemoveBookPassword) var canRemoveBookPassword
    /// The shortcuts, observed so an item's key follows a change at once
    /// (FR22).
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window in front, observed so the Book menu's items show their
    /// keys only while the menu shows.
    @ObservedObject private var front = FrontWindowKind.shared

    /// Export… and the Book menu, its keys in force those of `shortcuts`.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    var body: some Commands {
        let keys = shortcuts.menuKeys(in: .reader, front: front.kind)
        CommandGroup(after: .importExport) {
            Button(BookExportWording.commandTitle) {
                // The window in front exports, or VoiceOver hears why
                // nothing can be exported, as when only Settings is open.
                ExportCommandRouting.exportFromWindowInFront()
            }
            .disabled(front.kind == .panelOrAlert)
        }

        WindowMenu(MenuWording.book) {
            Button(BookTextEditWording.editTitle) {
                NotificationCenter.default.post(name: .editBookText, object: nil)
            }
            .disabled(canEditBookText != true)

            Button(BookTextEditWording.editWithTitle) {
                NotificationCenter.default.post(name: .editBookTextWith, object: nil)
            }
            .disabled(canEditBookText != true)

            // An audiobook of tracks' manifest.json in the user's own
            // editor (FR17).
            Button(BookManifestEditWording.editTitle) {
                NotificationCenter.default.post(name: .editBookManifest, object: nil)
            }
            .disabled(canEditBookManifest != true)

            Button(BookManifestEditWording.editWithTitle) {
                NotificationCenter.default.post(name: .editBookManifestWith, object: nil)
            }
            .disabled(canEditBookManifest != true)

            Divider()

            // Delete Transcript… is available exactly while the key reader's
            // book has a transcript (`ReaderBookCommandsSupport.hasTranscript`),
            // so that is when the command retranscribes.
            Button(TranscriptionWording.transcribeCommandTitle(hasTranscript: canDeleteBookTranscript == true)) {
                NotificationCenter.default.post(name: .transcribeBookAudio, object: nil)
            }
            .disabled(canTranscribeBookAudio != true)

            // A file as the audiobook's transcript, in
            // place of transcribing it (FMT23); dimmed while one is being
            // attached to the book.
            Button(TranscriptionWording.attachCommandTitle) {
                NotificationCenter.default.post(name: .attachBookTranscript, object: nil)
            }
            .disabled(canAttachBookTranscript != true)

            Button(TranscriptCleanupWording.commandTitle) {
                NotificationCenter.default.post(name: .cleanUpBookTranscript, object: nil)
            }
            .disabled(canCleanUpBookTranscript != true)

            Button(TranscriptionWording.deleteCommandTitle) {
                NotificationCenter.default.post(name: .deleteBookTranscript, object: nil)
            }
            .disabled(canDeleteBookTranscript != true)

            Divider()

            // The book's pictures that have no description, described on
            // this device; unavailable for a book whose pictures TextMouth
            // cannot find yet (any but an EPUB).
            Button(PictureWording.describeCommand) {
                NotificationCenter.default.post(name: .describeBookPictures, object: nil)
            }
            .disabled(canDescribeBookPictures != true)

            Divider()

            // The audiobook's audio in the audio editor (FR04).
            Button(AudioEditorWording.editAudioCommand) {
                NotificationCenter.default.post(name: .editBookAudio, object: nil)
            }
            .disabled(canEditBookAudio != true)

            Divider()

            // An episode or article out of its feed into a folder of the
            // library, as a book of its own (FR11, branch D).
            ShortcutMenuItem(.moveToLibrary, keys: keys)
                .disabled(canMoveBookToLibrary != true)

            Divider()

            // A book added from a web address, reloaded from it (FR69): the
            // key reader's book, or the key Library window's selected book.
            ShortcutMenuItem(.reloadFromWeb, keys: keys)
                .disabled(canReloadBookFromWeb != true)

            Divider()

            // The password off the key reader's book, once it is unlocked
            // (FU09): a remembered password opens a book without the panel
            // that offers it.
            Button(ProtectionWording.removeCommandTitle) {
                NotificationCenter.default.post(name: .removeBookPassword, object: nil)
            }
            .disabled(canRemoveBookPassword != true)
            .help(ProtectionWording.removePasswordHint)
        }
    }
}

/// Whether the book of the reader whose window is key has a password and is
/// unlocked, so the Book menu's Remove Password can take it off (FU09). The
/// reader publishes it as a scene value (`ReaderBookCommandsSupport`).
struct CanRemoveBookPasswordKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canRemoveBookPassword: Bool? {
        get { self[CanRemoveBookPasswordKey.self] }
        set { self[CanRemoveBookPasswordKey.self] = newValue }
    }
}

extension Notification.Name {
    /// The Book menu's Remove Password (FU09).
    static let removeBookPassword = Notification.Name("removeBookPassword") // l10n: no (a notification's name)
}

/// Whether Reload from Web is offered for the book of the reader whose
/// window is key, or for the one book selected in the key Library window
/// (`Book.offersWebReload`, FR69). The reader publishes it as a scene value
/// (`ReaderBookCommandsSupport`), and so does the Library window
/// (`LibraryWebReloadSupport`).
struct CanReloadBookFromWebKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canReloadBookFromWeb: Bool? {
        get { self[CanReloadBookFromWebKey.self] }
        set { self[CanReloadBookFromWebKey.self] = newValue }
    }
}

/// Whether the book of the reader whose window is key is an episode or
/// article downloaded in its feed, which Move to Library… can move into the
/// library (FR11, branch D). The reader publishes it as a scene value
/// (`ReaderBookCommandsSupport`).
struct CanMoveBookToLibraryKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var canMoveBookToLibrary: Bool? {
        get { self[CanMoveBookToLibraryKey.self] }
        set { self[CanMoveBookToLibraryKey.self] = newValue }
    }
}

extension View {
    /// A menu item for `action`, whose key the user may change (FR12's
    /// branches D and E): it shows `action`'s key in force and acts while
    /// `action` works where the window in front is (`frontKind`,
    /// `ShortcutScope.admitsMenuCommand(in:)`); elsewhere it has no key, so
    /// the key goes on to the window's own action, and is dimmed, doing
    /// nothing there. The menu observes `shortcuts` and the front window, so
    /// the item follows each.
    func menuCommandKey(_ action: ShortcutAction, shortcuts: KeyboardShortcutManager, frontKind: ShortcutWindowKind?) -> some View {
        let acts = shortcuts.scope(of: action).admitsMenuCommand(in: frontKind)
        return keyboardShortcut(acts ? shortcuts.keyboardShortcut(for: action) : nil)
            .disabled(!acts)
    }
}

// MARK: - Key Equivalents in Force (FR12's Branch D)

extension KeyboardShortcutManager {
    /// `action`'s key in force as its menu item or button takes it: its key
    /// equivalent (`keyEquivalent(for:)`), or nil for none, so the item
    /// shows no key rather than one that does something else.
    func keyboardShortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        keyEquivalent(for: action)?.keyboardShortcut
    }

    /// The keys the items of a menu show that the menu bar has only while a
    /// window of `kind` is in front: those in force there while one is
    /// (`front`, `FrontWindowKind.kind`), those in force in a sheet over it
    /// while one covers it, and none otherwise. The items of a
    /// hidden menu still answer their key equivalents, as a shown menu's do
    /// from an alert or a panel, so a key kept on one would act, or beep, in
    /// a window that uses the key for something else or for nothing.
    func menuKeys(in kind: ShortcutWindowKind, front: ShortcutWindowKind?) -> ShortcutKeys {
        front?.ofItsMenus == kind ? keys(in: front) : ShortcutKeys()
    }
}

extension KeyBinding {
    /// The binding as SwiftUI's key equivalent, for a menu item or a button:
    /// its key with its modifiers; nil for a binding that cannot be a key
    /// equivalent (`canBeKeyEquivalent`), a double press among them.
    ///
    /// The key is the one the binding names on every keyboard and in every
    /// language (`.custom`). Left to itself, macOS shows, and answers,
    /// another key for one the keyboard cannot type, and mirrors Command-[
    /// as Command-] in a right-to-left language, where Go Back would then
    /// name Go Forward's key.
    var keyboardShortcut: KeyboardShortcut? {
        guard canBeKeyEquivalent, let key = keyEquivalent else { return nil }
        var modifiers: EventModifiers = []
        if command { modifiers.insert(.command) }
        if option { modifiers.insert(.option) }
        if shift { modifiers.insert(.shift) }
        if control { modifiers.insert(.control) }
        return KeyboardShortcut(key, modifiers: modifiers, localization: .custom)
    }

    /// The key as SwiftUI names it: Space, Tab, Return, and Escape by name,
    /// and any other key by the one character a binding holds for it, the
    /// character AppKit gives a function key included, which a menu item
    /// takes as that key. The arrows and Delete never come here: a text field
    /// edits with them, so no key equivalent may have them.
    private var keyEquivalent: KeyEquivalent? {
        switch key {
        case "space": return .space
        case "tab": return .tab
        case "return": return .return
        case "escape": return .escape
        default: return key.count == 1 ? KeyEquivalent(Character(key)) : nil
        }
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let refreshContextMenus = Notification.Name("refreshContextMenus")
    static let togglePlayback = Notification.Name("togglePlayback")
    static let releaseMediaControls = Notification.Name("releaseMediaControls")
    static let skipForward = Notification.Name("skipForward")
    static let skipBackward = Notification.Name("skipBackward")
    static let cycleForwardNavigationUnit = Notification.Name("cycleForwardNavigationUnit")
    static let cycleBackwardNavigationUnit = Notification.Name("cycleBackwardNavigationUnit")
    static let increaseSpeed = Notification.Name("increaseSpeed")
    static let decreaseSpeed = Notification.Name("decreaseSpeed")
    static let nextHeading = Notification.Name("nextHeading")
    static let previousHeading = Notification.Name("previousHeading")
    /// Posted by Navigate > Go to Page…, and by its key (PG03): the key
    /// reader opens its page field.
    static let goToPage = Notification.Name("goToPage")
    /// Posted by Navigate > Next in Reading List, and by its key when the
    /// user gave it one (FR09): the key reader, reading its book from the
    /// reading list, opens the book below it there.
    static let nextInReadingList = Notification.Name("nextInReadingList")
    /// Posted by Navigate > Previous in Reading List, and by its key when
    /// the user gave it one (FR09): the key reader, reading its book from
    /// the reading list, opens the book above it there.
    static let previousInReadingList = Notification.Name("previousInReadingList")
    static let nextInFolder = Notification.Name("nextInFolder")
    static let previousInFolder = Notification.Name("previousInFolder")
    static let addBookmark = Notification.Name("addBookmark")
    static let nextBookmark = Notification.Name("nextBookmark")
    static let previousBookmark = Notification.Name("previousBookmark")
    static let goToLibrary = Notification.Name("goToLibrary")
    static let goBack = Notification.Name("goBack")
    static let goForward = Notification.Name("goForward")
    static let navigateUpLevel = Notification.Name("navigateUpLevel")
    static let whereAmI = Notification.Name("whereAmI")
    /// Posted by Playback > Where Am I? Full Summary and its key, W twice
    /// unless the user changed it (FR12): the key reader speaks its full
    /// Where Am I? announcement.
    static let whereAmIFull = Notification.Name("whereAmIFull")
    static let openBookFile = Notification.Name("openBookFile")
    /// Posted by Library > Import Folder…. One Library window
    /// presents the folder-only panel and imports the folders chosen.
    static let importDAISYFolder = Notification.Name("importDAISYFolder")
    static let showBookInfo = Notification.Name("showBookInfo")
    /// Posted by Library > Speak Info and its key, Shift-Command-I: the
    /// Library window that takes the command speaks its selected row's
    /// information with the app's own voice (`LibraryInfoSpeaker`), and the
    /// reader window it is pressed in speaks its book's information, in the
    /// same words (`ReaderViewModel.speakInfo(_:now:)`).
    static let speakInfo = Notification.Name("speakInfo")
    /// Posted by Library > Speak Full Info and its key, Shift-Command-I
    /// twice unless the user changed it (FR12): the Library window that
    /// takes the command speaks its selected row's full summary
    /// (`LibraryInfoSpeaker`).
    static let speakFullInfo = Notification.Name("speakFullInfo")
    /// Posted by Library > Speak Import Progress and its key, when the user
    /// gave it one: the library model has VoiceOver speak how the imports
    /// under way have got (FR10).
    static let speakImportProgress = Notification.Name("speakImportProgress")
    /// Posted by Library > Speak Download Progress and its key, when the
    /// user gave it one: the library model has VoiceOver speak how the feed
    /// downloads under way have got (FR10's feed half).
    static let speakDownloadProgress = Notification.Name("speakDownloadProgress")
    static let openSelectedBook = Notification.Name("openSelectedBook")
    static let copyReadingPosition = Notification.Name("copyReadingPosition")
    static let searchInBook = Notification.Name("searchInBook")
    static let newFromText = Notification.Name("newFromText")
    /// Posted by a reader whose book finished with Continue to Next Book,
    /// once it has left the next book a request to start playing
    /// (`ReaderAutoplayRequests`). `userInfo` names the next book and the
    /// finished one (`Notification.ContinueToNextBookKey`). The app opens
    /// the next book's reader window, or brings it forward when it is
    /// already open, and that reader claims the request and plays.
    static let continueToNextBook = Notification.Name("continueToNextBook")
    static let removeFromLibrary = Notification.Name("removeFromLibrary")
    static let newFolder = Notification.Name("newFolder")
    static let moveToFolder = Notification.Name("moveToFolder")
    /// Posted by Book > Move to Library…, and by its key when the user gave
    /// it one (FR11, branch D): the key reader, or the Library window that
    /// takes it, asks which folder to move its episode or article, or its
    /// selected ones, into as books of the library's own.
    static let moveToLibrary = Notification.Name("moveToLibrary")
    static let selectAll = Notification.Name("selectAll")
    static let toggleEditMode = Notification.Name("toggleEditMode")
    static let moveBookUp = Notification.Name("moveBookUp")
    static let moveBookDown = Notification.Name("moveBookDown")
    /// Posted by Library > Add to Reading List, and by its key when the
    /// user gave it one (FR09): the Library window that takes it adds its
    /// selected books to the reading list.
    static let addToReadingList = Notification.Name("addToReadingList")
    /// Posted by Library > Remove from Reading List, and by its key when
    /// the user gave it one (FR09): the Library window that takes it takes
    /// its selected books off the reading list.
    static let removeFromReadingList = Notification.Name("removeFromReadingList")
    /// Posted by Library > Folder or Feed Settings, and by its key when the
    /// user gave it one (FR19): the Library window that takes it opens the
    /// settings of the folder it shows, or says there is none.
    static let showFolderOrFeedSettings = Notification.Name("showFolderOrFeedSettings")
    /// Posted by Library > Keep on This Mac: the key Library window keeps
    /// its selected books downloaded on this Mac.
    static let keepOnThisMac = Notification.Name("keepOnThisMac")
    /// Posted by Library > Stop Keeping on This Mac: the key Library window
    /// stops keeping its selected books on this Mac.
    static let stopKeepingOnThisMac = Notification.Name("stopKeepingOnThisMac")
    /// Posted by Library > Keep on All Devices: the key Library window keeps
    /// its selected books on every device that syncs (FR43).
    static let keepOnAllDevices = Notification.Name("keepOnAllDevices")
    /// Posted by Library > Stop Keeping on All Devices: the key Library
    /// window stops keeping its selected books on all devices (FR43).
    static let stopKeepingOnAllDevices = Notification.Name("stopKeepingOnAllDevices")
    /// Posted by Library > Remove Download, with sync on: the key Library
    /// window removes its selected books' downloads from this Mac (FR46).
    static let removeDownload = Notification.Name("removeDownload")
    static let showHeadingList = Notification.Name("showHeadingList")
    /// Posted by Headings' Current Heading shortcut (FR119): the sheet over the
    /// reader that takes it brings its list to the heading being read.
    static let goToCurrentHeading = Notification.Name("goToCurrentHeading")
    static let showBookmarkList = Notification.Name("showBookmarkList")
    static let showSleepTimer = Notification.Name("showSleepTimer")
    /// Posted by either the Restart Sleep Timer keyboard shortcut or
    /// the experimental media-gesture detector. ReaderViewModel
    /// listens and either restarts a running timer or re-arms a new
    /// one with the previous duration.
    static let restartSleepTimer = Notification.Name("restartSleepTimer")
    /// Posted by the Switch Formatted and Plain Text shortcut (FR78): the
    /// reader that takes it shows its book's text the other way.
    static let switchBookContent = Notification.Name("switchBookContent")
    /// Posted by View > Show Text As (FR78), with the chosen
    /// `BookContentMode`'s raw value under `BookContentMode.userInfoKey`:
    /// the reader that takes it shows its book's text that way.
    static let showBookContentAs = Notification.Name("showBookContentAs")
    /// Posted by View > Show Text By (FR95), with the chosen
    /// `FormattedTextScope`'s raw value under `FormattedTextScope.userInfoKey`:
    /// the formatted text of the reader that takes it shows that much at once.
    static let showBookContentBy = Notification.Name("showBookContentBy")
    /// Posted by the Move Between Book Content and Playback Controls
    /// shortcut (FR78), Control-Tab: the reader that takes it moves keyboard
    /// focus, and VoiceOver, from its text to Play or back.
    static let moveBetweenContentAndControls = Notification.Name("moveBetweenContentAndControls")
    /// Posted by Navigate > Go to Spoken Passage and its shortcut (FR78):
    /// the reader that takes it puts focus on the paragraph being spoken,
    /// or says that the command works in formatted text.
    static let goToSpokenPassage = Notification.Name("goToSpokenPassage")
    /// Posted by File > Export… (FR05): the key reader opens the Export
    /// dialog for its book, or the key Library window for its selection.
    static let exportBooks = Notification.Name("exportBooks")
    /// Posted by Book > Edit Text in Default Editor (FR05): the key reader
    /// opens its book's text in the default app for Markdown.
    static let editBookText = Notification.Name("editBookText")
    /// Posted by Book > Edit Text With… (FR05): the key reader asks which
    /// app to open its book's text in.
    static let editBookTextWith = Notification.Name("editBookTextWith")
    /// Posted by Book > Edit Manifest in Default Editor (FR17): the key
    /// reader opens its audiobook's manifest.json in the default app for JSON.
    static let editBookManifest = Notification.Name("editBookManifest")
    /// Posted by Book > Edit Manifest With… (FR17): the key reader asks
    /// which app to open its audiobook's manifest.json in.
    static let editBookManifestWith = Notification.Name("editBookManifestWith")
    /// Posted by Book > Describe Pictures…: the key reader describes its
    /// book's pictures that have no description.
    static let describeBookPictures = Notification.Name("describeBookPictures")
    /// Posted by Book > Transcribe Audio… (FR05): the key reader opens the
    /// Transcribe Audio sheet for its audiobook.
    static let transcribeBookAudio = Notification.Name("transcribeBookAudio")
    /// Posted by Book > Attach Transcript… (FMT23): the key reader asks for
    /// a file to make its audiobook's transcript.
    static let attachBookTranscript = Notification.Name("attachBookTranscript")
    /// Posted by Book > Delete Transcript… (FR05): the key reader asks to
    /// delete its audiobook's transcript.
    static let deleteBookTranscript = Notification.Name("deleteBookTranscript")
}
