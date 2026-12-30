import SwiftUI
import UIKit
import TextMouthBase

/// The system handles these before the app even sees a press.
enum PhoneShortcutWording {
    /// Speak punctuation by name, even if the listener silences symbols.
    @MainActor static var helpKey: String {
        ShortcutsSettingsWording.labeled(SettingsWording.shortcutsTab, PhoneShortcuts.help.accessibleDisplayString)
    }

    /// Also read before recording, where an intercepted key would leave silence.
    static var reserved: String {
        // Translators: Hardware keyboard help. Keep VoiceOver and Apple's two keyboard navigation feature names.
        InterfaceText.line("phoneShortcut.reserved", "VoiceOver may use Control-Option or Caps Lock. Quick Nav may use arrows and letters. Full Keyboard Access may use Space. Command-Space and Command-Tab are reserved. If a key does nothing, try another shortcut.")
    }
}

/// The commands belonging to one screen. A nil handler means the corresponding
/// button is absent or disabled. Resolve it again even for a delayed press.
@MainActor
struct PhoneShortcuts {
    typealias Handler = @MainActor () -> Void
    /// A second press or a delayed single stays with its original book,
    /// row and selection. Reusing the same UIView does not imply identity.
    enum Target: Equatable {
        case screen
        case reader(ObjectIdentifier?)
        case library(PhoneRowID?, Set<UUID>?, Int)
    }

    let kind: ShortcutWindowKind
    let actions: Set<ShortcutAction>
    let available: () -> Bool
    var target: () -> Target = { .screen }
    var typeTitle: ((String) -> Bool)? = nil
    var endTyping: Handler? = nil
    var secondarySkip: ((Bool) -> Void)? = nil
    /// Read after dispatch. Most commands do not present a sheet, and
    /// their flags must never be available to a later presentation.
    var presentingSheet: () -> Bool = { false }
    /// The commands that a sheet over the screen takes for it (FU89), made at
    /// each press. It is told whether that sheet is the only one, so that a
    /// key can close it. Nil for a screen that gives its sheets none.
    var inSheet: ((_ isOnlySheet: Bool) -> PhoneShortcuts)? = nil
    /// What Settings' key does on this screen (FR123), or nil where it has
    /// none, as in a sheet.
    var openSettings: Handler? = nil
    /// UIKit's standard Paste, only on the Library list outside Edit Mode.
    var pasteAddress: Handler? = nil
    /// Cancel of the import or conversion card, or nil while neither shows work. Ask at the press, even if the card has
    /// scrolled away.
    var cancelProgress: (@MainActor () -> Handler?)? = nil
    let handler: (ShortcutAction) -> Handler?

    /// Finish any outstanding Library scroll before the sheet opens.
    /// A delayed focus change must never land on top of the list.
    func presentHelp(_ show: Handler?) {
        guard available(), let show else { return }
        endTyping?()
        show()
    }

    /// A Shift fallback is a second skip only if the primary command works.
    func run(_ trigger: ShortcutPressDispatcher.Trigger, for original: Target) {
        guard available(), original == target(), actions.contains(trigger.action), let run = handler(trigger.action) else { return }
        if trigger.shiftHeld, trigger.action == .skipForward || trigger.action == .skipBackward {
            secondarySkip?(trigger.action == .skipForward)
        } else {
            run()
        }
    }

    /// Holding Command belongs to the system, even during a long pause.
    static let help = KeyBinding(key: "/", command: true)
    /// Settings' key, the Mac's own, which no shortcut can take on either
    /// (`KeyBinding.systemCommands`).
    static let settings = KeyBinding(key: ",", command: true)
    /// Stop in Search Library and Cancel on the Library's import and conversion cards. Stop in New Recording has it by
    /// default. It comes as a command of the menu (`MagicTapWindow.menuCommands`).
    static let stopProgress = KeyBinding(key: ".", command: true)
    /// Save in Edit Details, also in a field being typed in. It comes as a command of the menu too.
    static let saveBookDetails = KeyBinding(key: "return", command: true)

    /// The keys that are no shortcut to change (FR123), as this screen's list
    /// names them: its own, and those of the screens its commands open, which
    /// have no list, each after that screen's name.
    var fixedKeys: [(name: String, key: KeyBinding)] {
        var keys: [(name: String, key: KeyBinding)] = []
        if openSettings != nil { keys.append((PhoneRowWording.settingsTitle, Self.settings)) }
        // UIKit owns this chord. Name it only where it opens Add from URL.
        if pasteAddress != nil { keys.append((AddFromURLWording.pasteAddress, KeyBinding(key: "v", command: true))) }
        if cancelProgress != nil {
            keys += [ImportProgressWording.cancelButtonLabel, OggConversionWording.cancelButtonLabel].map { ($0, Self.stopProgress) }
        }
        if actions.contains(.searchLibrary) {
            keys.append((ShortcutsSettingsWording.labeled(PhoneLibrarySearchVocabulary.title, CommonWording.stop), Self.stopProgress))
        }
        if actions.contains(.showBookInfo) {
            keys.append((ShortcutsSettingsWording.labeled(BookSettingsWording.editDetails, CommonWording.save), Self.saveBookDetails))
        }
        return keys
    }

    /// Leave Escape with the front sheet or UIKit. Even an unmatched
    /// key can make the dispatcher fire a pending single press early.
    static func admits(_ key: KeyBinding) -> Bool {
        key.key != "escape" && key.stroke != help && (key.key.count == 1 || KeyBinding.phoneNames.values.contains(key.key))
            && !(key.control && key.option)
            && !(key.command && ["space", "tab"].contains(key.key))
    }

    /// Only playback, navigation and spoken information may act on a
    /// bare key. In particular Delete, T, M and R in the editor must not
    /// cut, trim, add markers or record. F and B persist a book setting.
    static func needsCommandOrControl(_ action: ShortcutAction) -> Bool {
        switch action {
        case .togglePlayback, .skipBackward, .skipForward, .whereAmI, .whereAmIFull,
             .speakInfo, .speakFullInfo, .speakDownloadProgress, .speakImportProgress,
             .openSelectedBook, .nextHeading, .previousHeading, .goToCurrentHeading, .nextBookmark, .previousBookmark,
             .editorPlayPause, .editorStop, .editorSkipBack, .editorSkipForward,
             .editorSkipBackLong, .editorSkipForwardLong, .editorSkipBackShort, .editorSkipForwardShort,
             .editorGoToStart, .editorGoToEnd, .editorGoToTime, .editorPreviousChapter, .editorNextChapter,
             .editorPreviousPause, .editorNextPause, .editorWhereAmI, .editorSpeakSelection,
             .editorPlaySelection, .editorShowMarkers, .editorInfo, .editorClearSelection:
            return false
        default: return true
        }
    }

    /// Apply the same restrictions to shipped defaults, imported edits,
    /// recordings and double presses. Leave Tab and Escape to navigation.
    static func admits(_ key: KeyBinding, for action: ShortcutAction, scope: ShortcutScope) -> Bool {
        guard admits(key) else { return false }
        if key.key == "tab" { return action == .moveBetweenContentAndControls && KeyBinding.contentAndControlsKeys.contains(key) }
        if key.isLetterAlone && (scope == .library || !reader.contains(action) && library.contains(action)) { return false }
        return key.command || key.control || !needsCommandOrControl(action)
    }

    /// Check the final press count and destination as well as individual
    /// strokes. A rejected change must never erase the previous binding.
    static func recordingRefusal(_ key: KeyBinding, for action: ShortcutAction, scope: ShortcutScope) -> String? {
        guard !admits(key, for: action, scope: scope) else { return nil }
        if key.stroke == help { return PhoneShortcutWording.helpKey }
        if key.key == "tab", key.control, !key.command, !key.option {
            return ShortcutsSettingsWording.labeled(ShortcutAction.moveBetweenContentAndControls.title,
                                                   key.stroke.accessibleDisplayString)
        }
        if !admits(key) || key.key == "tab" { return PhoneShortcutWording.reserved }
        if key.isLetterAlone && scope == .library { return ShortcutsSettingsWording.letterNavigationNote }
        return needsCommandOrControl(action) ? ShortcutsSettingsWording.recordingKeyEquivalentLabel
            : ShortcutsSettingsWording.letterNavigationNote
    }

    /// A Mac edit can target a screen where the phone has no corresponding
    /// control. Offer a way back without requiring Reset or losing the key.
    static func repairScope(for action: ShortcutAction, current: ShortcutScope) -> ShortcutScope? {
        if current == .library, reader.contains(action), !library.contains(action) { return .reader }
        if current == .reader, library.contains(action), !reader.contains(action) { return .library }
        return nil
    }

    /// Only offer a scope choice when the command has a button on both
    /// screens. A Library-only action must not be assigned to the reader.
    static func scopes(for action: ShortcutAction) -> [ShortcutScope] {
        guard reader.contains(action), library.contains(action) else { return [] }
        return action.availableScopes
    }

    /// Keep both press counts in the list and in the dispatch index.
    func entries(_ manager: KeyboardShortcutManager) -> [(ShortcutAction, KeyBinding)] {
        entries(bindings: manager.bindings, scopes: manager.edits.scopesInForce)
    }

    /// Let UIKit arbitrate conflicts with text and focus navigation. Library
    /// letters belong to title typing even when an app-wide edit uses one.
    func entries(bindings: [ShortcutAction: [KeyBinding]], scopes: [ShortcutAction: ShortcutScope] = [:]) -> [(ShortcutAction, KeyBinding)] {
        ShortcutAction.allCases.filter {
            actions.contains($0) && (scopes[$0] ?? $0.defaultScope).windowKinds(of: $0).contains(kind)
        }.flatMap { action in
            (bindings[action] ?? []).compactMap { key -> (ShortcutAction, KeyBinding)? in
                guard kind != .library || !key.isLetterAlone,
                      Self.admits(key, for: action, scope: scopes[action] ?? action.defaultScope) else { return nil }
                return (action, key)
            }
        }
    }

    /// `entries(_:)` by action, each action's keys in their own order.
    func keys(_ manager: KeyboardShortcutManager) -> [ShortcutAction: [KeyBinding]] {
        entries(manager).grouped(by: \.0).mapValues { $0.map(\.1) }
    }

    /// Preserve the Mac's category and action order, including both press counts.
    static func groups(_ actions: [ShortcutAction]) -> [String] {
        var seen = Set<String>()
        return actions.map(\.category).filter { seen.insert($0).inserted }
    }
}

/// A non-focusable witness in the owning screen. A pushed view can remain
/// alive, so attaching alone is insufficient to enable its commands.
///
/// The screen's own commands act while it is in front. While nothing but
/// sheets covers it, the sheet in front takes some of them, as the Mac's
/// sheets do (`PhoneShortcuts.inSheet`, FU89).
@MainActor
final class PhoneShortcutHost: UIView {
    static let manager = KeyboardShortcutManager()
    var shortcuts: PhoneShortcuts? {
        didSet {
            // A sheet or alert may open and close inside the double-press interval.
            // Until a press creates a dispatcher there is nothing to cancel.
            // Asking on every view update reads the Library's search focus during layout.
            if dispatcher != nil, let made, commands(isCovered: made.isCovered)?.available() != true { dispatcher = nil }
        }
    }
    var showingList: () -> Bool = { false }
    var showList: PhoneShortcuts.Handler?
    private var dispatcher: ShortcutPressDispatcher?
    /// What the dispatcher was made for. Another edit, book, row or a sheet
    /// come or gone since asks for a new one.
    private var made: Circumstances?
    /// The commands of the last press, which know whether it opened a sheet.
    private var pressed: PhoneShortcuts?
    /// When Command-Period last pressed Cancel on a card of the Library.
    private var lastCancel: TimeInterval = -.infinity

    /// All that decides which command a key is.
    private struct Circumstances: Equatable {
        let edits: ShortcutEdits
        let target: PhoneShortcuts.Target
        let isCovered: Bool
    }

    /// Keep only weak references in the window. Dismissal releases all handlers.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        dispatcher = nil
        (window as? MagicTapWindow)?.shortcutHosts.add(self)
    }

    /// The screen's own commands or, while it is covered, those that the
    /// sheet in front takes for it.
    private func commands(isCovered: Bool) -> PhoneShortcuts? {
        guard isCovered else { return shortcuts }
        return shortcuts?.inSheet?((window as? MagicTapWindow)?.hasOneSheet == true)
    }

    /// The commands that a key runs now. An alert, a picker, a screen that is
    /// no sheet, and a field being typed in leave none.
    private var commandsInForce: PhoneShortcuts? {
        guard let window = window as? MagicTapWindow else { return nil }
        let isCovered = !belongsToFrontScreen
        guard isCovered ? window.sheetInFront != nil : !showingList(),
              let commands = self.commands(isCovered: isCovered), commands.available(), !window.editingText else { return nil }
        return commands
    }

    /// Whether a key can run a command of the screen now.
    var acceptsKeys: Bool {
        commandsInForce != nil
    }

    /// Whether the buttons of a sheet in front keep Return, Space and the rest, as on the Mac.
    private var sheetKeepsItsKeys: Bool {
        !belongsToFrontScreen || shortcuts?.kind.isReaderSheet == true
    }

    /// What Command-Period does on this screen now, as the title of its button, or nil while it does nothing. The key
    /// comes as a command of the menu, for which the window asks each screen (`MagicTapWindow.menuCommands`).
    ///
    /// It is an action that has the key, as Stop in New Recording does, or Cancel on a card of the Library. Most screens
    /// have neither, and end before anything reads their focus (B140).
    var stopTitle: String? {
        guard let shortcuts else { return nil }
        let action = shortcuts.entries(Self.manager).first { $0.1.stroke == PhoneShortcuts.stopProgress }?.0
        guard action != nil || shortcuts.cancelProgress?() != nil, !sheetKeepsItsKeys, acceptsKeys else { return nil }
        guard let action else { return CommonWording.cancel }
        return shortcuts.handler(action) == nil ? nil : action.title
    }

    /// Help is presented by the shortcut bridge itself on every screen.
    var openedSheet: Bool {
        showingList() || pressed?.presentingSheet() == true
    }

    /// Build the index once per screen and edit, without installing a Mac
    /// event monitor or sending commands to other screens via notifications.
    @discardableResult
    func press(_ key: KeyBinding, latin: String? = nil, at time: TimeInterval) -> Bool {
        pressed = commandsInForce
        guard let commands = pressed else { return false }
        let isCovered = !belongsToFrontScreen
        /// Whether the press is `fixed`, a key that is no shortcut to change.
        func isPress(of fixed: KeyBinding) -> Bool { key == fixed || key.inLatin(latin) == fixed }
        if isPress(of: PhoneShortcuts.help) {
            // A covered screen can't present its list.
            guard !isCovered else { return false }
            dispatcher = nil
            commands.presentHelp(showList)
            return true
        }
        if isPress(of: PhoneShortcuts.settings) {
            guard let open = commands.openSettings else { return false }
            dispatcher = nil
            open()
            return true
        }
        guard PhoneShortcuts.admits(key), !(sheetKeepsItsKeys && KeyBinding.dialogKeys.contains(key)) else { return false }
        // Letter navigation changes the target at every press. Skip the
        // shortcut index and abandon any timer aimed at the previous row.
        if commands.kind == .library && key.isLetterAlone {
            dispatcher = nil
            return false
        }
        // A space joining words in a title wins over the Library's Play.
        if key == .space, commands.typeTitle?(" ") == true { return true }
        let manager = Self.manager
        let now = Circumstances(edits: manager.edits, target: commands.target(), isCovered: isCovered)
        if dispatcher == nil || made != now {
            made = now
            dispatcher = ShortcutPressDispatcher(
                bindings: commands.keys(manager),
                scopes: manager.edits.scopesInForce, doublePressTime: { manager.doublePressTime }
            ) { [weak self] trigger in
                guard let self, let commands = commandsInForce, manager.edits == now.edits,
                      belongsToFrontScreen != now.isCovered else { return }
                commands.run(trigger, for: now.target)
            }
        }
        guard let dispatcher else { return false }
        let key = dispatcher.index.stroke(matching: key, latin: { latin }, in: commands.kind)
        if dispatcher.index.isKeyEquivalent(key, in: commands.kind) {
            guard let entry = commands.entries(manager).first(where: { $0.1 == key && $0.0.isKeyEquivalent }),
                  let run = commands.handler(entry.0) else { return false }
            // A menu action can immediately present a different screen.
            self.dispatcher = nil
            run()
            return true
        }
        // These cards can appear on their own. As on the Mac, a shortcut the listener assigned wins (B143).
        // A sheet keeps Command-Period and a compact menu may still be in the Library's controller.
        if !isCovered, isPress(of: PhoneShortcuts.stopProgress),
           dispatcher.index.actions(for: key, in: commands.kind) == nil,
           (window as? MagicTapWindow)?.menuInFront == false, let cancel = commands.cancelProgress?() {
            self.dispatcher = nil
            // A command can come again while its key is held, and the next book in line may have begun by then.
            if time - lastCancel > 1 { cancel() }
            lastCancel = time
            return true
        }
        return dispatcher.handle(.init(stroke: key, time: time,
                                       window: window, kind: commands.kind, textInputIsFocused: false, isRepeat: false))
    }
}

extension UIView {
    /// Compact menus need not present a controller. Appearance alone
    /// is too broad a veto (run 50848367391 missed even the editors).
    /// UIKit calls this nonescaping block only for a visible menu.
    /// Give that exact menu back without changing any of its commands.
    var hasActiveContextMenu: Bool {
        guard !isHidden, alpha > 0 else { return false }
        for case let menu as UIContextMenuInteraction in interactions where menu.menuAppearance != .unknown {
            var visible = false
            menu.updateVisibleMenu { current in
                visible = true
                return current
            }
            if visible { return true }
        }
        return subviews.contains { $0.hasActiveContextMenu }
    }

    /// A pending modal presentation or dismissal takes the old screen
    /// out of the responder chain before SwiftUI removes its views.
    var belongsToFrontScreen: Bool {
        guard let window = window as? MagicTapWindow, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              let top = window.frontController else { return false }
        return !top.isBeingPresented && !top.isBeingDismissed && top.transitionCoordinator == nil
            && isDescendant(of: top.view)
    }

    /// A hardware keyboard can leave the software keyboard entirely hidden.
    /// Look for the actual first responder, including SwiftUI's text fields.
    var editingText: Bool {
        if isFirstResponder, self is UIKeyInput {
            if let text = self as? UITextView { return text.isEditable }
            return true
        }
        return subviews.contains { $0.editingText }
    }
}

/// Refresh the closures with SwiftUI's current state, without taking focus.
private struct PhoneShortcutBridge: UIViewRepresentable {
    let shortcuts: PhoneShortcuts
    @Binding var showing: Bool
    let show: PhoneShortcuts.Handler

    /// The witness has neither content nor interaction.
    func makeUIView(context: Context) -> PhoneShortcutHost {
        let host = PhoneShortcutHost()
        host.isUserInteractionEnabled = false
        return host
    }

    /// A new search, question or selection changes what a press may do.
    func updateUIView(_ host: PhoneShortcutHost, context: Context) {
        host.shortcuts = shortcuts
        host.showingList = { showing }
        host.showList = show
    }
}

/// The explicit help command leaves playback and accessibility focus to
/// the system. On dismissal the modifier can restore a surviving opener.
private struct PhoneShortcutList: View {
    let shortcuts: PhoneShortcuts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let byAction = shortcuts.keys(PhoneShortcutHost.manager)
        NavigationStack {
            List {
                Text(PhoneShortcutWording.reserved)
                ForEach(shortcuts.fixedKeys, id: \.name) { row($0.name, keys: [$0.key]) }
                ForEach(PhoneShortcuts.groups(ShortcutAction.allCases.filter { byAction[$0] != nil }), id: \.self) { group in
                    Section(ShortcutAction.title(ofCategory: group)) {
                        ForEach(ShortcutAction.allCases.filter { $0.category == group }, id: \.self) { action in
                            if let keys = byAction[action] { row(action.title, keys: keys) }
                        }
                    }
                }
            }
            .navigationTitle(SettingsWording.shortcutsTab)
            .toolbar {
                PhoneSheetButton(title: CommonWording.close) { dismiss() }
            }
            .phoneSheetEscape { dismiss() }
        }
    }

    /// One command and its keys, a single element for VoiceOver.
    private func row(_ title: String, keys: [KeyBinding]) -> some View {
        VStack(alignment: .leading) {
            Text(title)
            Text(KeyBinding.accessibleDisplayString(for: keys))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A keyboard command did not activate a toolbar button. Return to the
/// actual element if it survived the sheet, without retaining its screen.
@MainActor
final class PhoneShortcutReturn {
    private weak var opener: NSObject?

    /// Remember the exact control, including SwiftUI accessibility elements.
    init(_ opener: NSObject? = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject) {
        self.opener = opener
    }

    /// Never substitute a guessed control, post twice, or request a return
    /// that VoiceOver already made on its own.
    func destination(current: NSObject?) -> NSObject? {
        defer { opener = nil }
        guard let opener, opener !== current else { return nil }
        if let view = opener as? UIView, view.window == nil { return nil }
        return opener
    }

    /// The dismissal callback runs after the sheet has left the screen.
    func restore() {
        guard let element = destination(current: UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject) else { return }
        VoiceOverLanding.shared.arrive(at: .element { [weak element] in element }, waitForLanding: true, patience: PhoneListFocus.settleDelay)
    }
}

/// Own the list in its screen so a sheet never opens from behind another.
private struct PhoneShortcutModifier: ViewModifier {
    let shortcuts: PhoneShortcuts
    @State private var showing = false
    @State private var opener: PhoneShortcutReturn?

    /// Background registration leaves the screen's accessibility order alone.
    func body(content: Content) -> some View {
        content.namesShortcutKeys(of: shortcuts).background(PhoneShortcutBridge(shortcuts: shortcuts, showing: $showing) {
            guard !showing else { return }
            opener = PhoneShortcutReturn()
            showing = true
        })
        .sheet(isPresented: $showing, onDismiss: {
            if shortcuts.available() { opener?.restore() }
            opener = nil
        }) { PhoneShortcutList(shortcuts: shortcuts) }
    }
}

extension View {
    /// Install the commands of the visible screen, whose menus and
    /// VoiceOver actions then name their keys.
    func phoneShortcuts(_ shortcuts: PhoneShortcuts) -> some View {
        modifier(PhoneShortcutModifier(shortcuts: shortcuts))
    }
}

extension PhoneShortcuts {
    /// Reuse the control's action, including its confirmation for a note.
    static let controls: [ShortcutAction: PhoneReaderControl] = [
        .togglePlayback: .play, .skipBackward: .skipBackward, .skipForward: .skipForward,
        .searchInBook: .searchInBook, .goToPage: .goTo, .goBack: .returnToPlace, .addBookmark: .addBookmark,
        .showBookmarkList: .bookmarks, .showHeadingList: .headings, .showSleepTimer: .sleepTimer,
        .switchBookContent: .showTextAs, .whereAmI: .whereAmI, .showBookInfo: .bookInfo,
        .previousInFolder: .previousInFolder, .nextInFolder: .nextInFolder,
        .previousInReadingList: .previousInReadingList, .nextInReadingList: .nextInReadingList
    ]
    /// Reader menu commands that have no sheet button in the grid.
    static let bookCommands: [ShortcutAction: PhoneBookActionCommand] = [
        .moveToLibrary: .moveToLibrary, .goToSpokenPassage: .goToSpokenPassage, .reloadFromWeb: .reloadFromWeb
    ]

    /// The Headings sheet's own command (FR119).
    static let headings: Set<ShortcutAction> = [.goToCurrentHeading]

    /// The commands of the app itself, which need neither a book nor a row in
    /// front: the only ones a sheet over the Library takes, as on the Mac.
    static let appWide: Set<ShortcutAction> = [.speakImportProgress, .speakDownloadProgress, .syncNow]

    /// Shared commands that work both over the Library and in a book.
    static let common = appWide.union([.togglePlayback])

    /// The commands a sheet over the Library takes (FU89).
    static func overLibrary(_ library: LibraryViewModel, available: @escaping () -> Bool) -> PhoneShortcuts {
        PhoneShortcuts(kind: .library, actions: appWide, available: available) { commonHandler($0, library: library) }
    }

    /// Use the visible import card's summary while copying precedes import.
    /// The shared model already has the words for an idle operation.
    static func commonHandler(_ action: ShortcutAction, library: LibraryViewModel) -> Handler? {
        switch action {
        case .speakImportProgress:
            return {
                let copier = PhoneImportCopier.shared, progress = library.importProgress
                if copier.isUnderWay {
                    PhoneAnnouncer.say(PhoneImportWording.cardSummary(copying: copier.copyStatus, state: progress.state, at: progress.now()))
                } else {
                    library.speakImportProgress()
                }
            }
        case .speakDownloadProgress: return { library.speakDownloadProgress() }
        case .syncNow:
            return {
                let center = SyncCenter.shared
                // The key is on every list of keys. With sync off, its silence would pass for a sync.
                guard PhoneSyncSettingsModel.offersSyncNowOnSummary(center.status) else { return PhoneAnnouncer.say(SyncWording.statusOff) }
                PhoneSyncSettingsModel.syncNow(in: library) { center.syncNow() }
            }
        default: return nil
        }
    }

    static let reader = Set(controls.keys).union(bookCommands.keys).union(common).union([
        .releaseMediaControls, .moveBetweenContentAndControls, .searchLibrary,
        .increaseSpeed, .decreaseSpeed, .nextHeading, .previousHeading, .nextBookmark, .previousBookmark,
        .cycleForwardNavigationUnit, .cycleBackwardNavigationUnit, .whereAmIFull,
        .restartSleepTimer, .copyReadingPosition, .speakInfo, .speakFullInfo, .goToLibrary
    ])
    static let editor = Set(PhoneAudioEditorButtons.commandLists.flatMap(\.actions))
    static let recording: Set<ShortcutAction> = Set(ShortcutAction.allCases.filter { $0.defaultScope == .recording })
}

extension PhoneShortcuts {
    /// An action must also be present on this particular row's Actions rotor.
    static let rowActions: [ShortcutAction: PhoneLibraryOffer.Action] = [
        .showBookInfo: .bookInfo, .speakInfo: .spokenInfo(.brief), .speakFullInfo: .spokenInfo(.full),
        .moveBookUp: .moveUp, .moveBookDown: .moveDown, .removeFromLibrary: .remove,
        .moveToFolder: .moveToFolder, .moveToLibrary: .feedItem(.moveToLibrary), .reloadFromWeb: .reloadFromWeb,
        .addToReadingList: .addToReadingList, .removeFromReadingList: .removeFromReadingList
    ]
    /// Command-I follows the Mac's row policy. A feed folder opens
    /// Feed Settings, and rows without a sheet speak in full.
    static func rowChoice(_ action: ShortcutAction, on id: PhoneRowID, feedInFolder: (UUID) -> UUID?) -> PhoneLibraryOffer.Action? {
        guard action == .showBookInfo else { return rowActions[action] }
        switch id {
        case .feed: return .feed(.feedInfo)
        case .folder(let folder): return feedInFolder(folder) == nil ? .spokenInfo(.full) : .folderSettings
        case .feedItem: return .spokenInfo(.full)
        case .note: return nil
        case .book: return .bookInfo
        }
    }

    /// What a key runs for `command`, one the row `id` offers: the command
    /// itself. But a downloaded episode's or article's row offers Delete
    /// Download in place of the library's removal, and there the removal's
    /// key asks first, as on the Mac (B162). An item's own row stands for no
    /// book, and has no such key.
    static func keyed(_ command: PhoneLibraryOffer.Action, on id: PhoneRowID) -> PhoneLibraryOffer.Action {
        if case .book = id, command == .feedItem(.deleteDownload) { return .remove }
        return command
    }

    /// The command `action`'s key runs on `row`, or nil while the row offers
    /// nothing for it.
    static func rowCommand(
        _ action: ShortcutAction, on row: PhoneRowValue, editing: Bool, feedInFolder: (UUID) -> UUID?
    ) -> PhoneLibraryOffer.Action? {
        guard let choice = rowChoice(action, on: row.id, feedInFolder: feedInFolder),
              PhoneLibraryOffer.actions(on: row, editing: editing).contains(where: { keyed($0.action, on: row.id) == choice })
        else { return nil }
        return choice
    }

    static let imports: Set<ShortcutAction> = [.openBook, .importDAISYFolder, .newRecording, .newFromText, .addFeed, .addFromURL]
    static let library = Set(rowActions.keys).union(common).union(imports).union(ShortcutAction.goToViewActions).union([
        .openSelectedBook, .folderOrFeedSettings,
        .toggleEditMode, .goBack, .goForward, .navigateUpLevel, .newFolder, .selectAll, .searchLibrary
    ])
}

/// A list's search cursor is independent of the checks in Edit Mode.
/// Cache the folded titles only after typing and only for one list revision.
struct PhoneTitleNavigation {
    private var search = TitleTypingSearch()
    private var revision: Int?
    private var articlePolicy: LeadingArticles?

    /// A miss still needs watching until the listener moves away.
    var hasQuery: Bool { !search.typed.isEmpty }

    /// A failed continuation must never leave a prior row armed for
    /// Return or Command-Delete while the old VoiceOver focus remains.
    var missed: Bool { hasQuery && reached == nil }

    /// The row a key acts on, or nil. A title just typed gives its own row
    /// while VoiceOver catches up to the scroll. Otherwise it is the row that
    /// `focus` names, but not while VoiceOver stands on `element` and that is
    /// no row. On a return VoiceOver can stay on Back or the title while the
    /// state names the row left last (B104), and Command-Delete would delete
    /// a book the listener isn't on.
    @MainActor
    func row(focus: @autoclosure () -> PhoneLibraryFocus?, voiceOverOn element: @autoclosure () -> NSObject?) -> PhoneRowID? {
        guard !missed else { return nil }
        if let reached { return reached }
        guard case .row(let id) = focus(), !VoiceOverLanding.isOffTheRows(element()) else { return nil }
        return id
    }

    /// The two kinds of focus that can end title typing. A nil target
    /// can occur between rows while the list scrolls to the match.
    struct Focus: Equatable {
        let inSearchField: Bool
        let target: PhoneLibraryFocus?
    }

    /// Reading either value makes the Library depend on the focus of
    /// its own rows and toolbar as SwiftUI lays them out at launch (B140).
    /// Defer both reads until there is a typed title to clear.
    func observedFocus(_ read: () -> Focus) -> Focus? {
        hasQuery ? read() : nil
    }

    /// The first observation after a key can still be the row we left.
    /// Wait for a move, allowing focus to drop during the requested scroll.
    func shouldEnd(from old: Focus?, to new: Focus?, scrolling: Bool) -> Bool {
        guard let new else { return false }
        if new.inSearchField { return true }
        guard let old, old.target != new.target else { return false }
        if scrolling && new.target == nil { return false }
        return missed || new.target != reached.map(PhoneLibraryFocus.row)
    }

    /// Do not call a leading article alone a miss while it can continue.
    var shouldSayNoMatch: Bool {
        guard missed else { return false }
        let query = TypedQuery(search.typed)
        return !list.contains {
            $0.forms.begins(with: query, showingInverted: articlePolicy?.sortsWithoutArticles == true, articleAloneCounts: true)
        }
    }
    private var list: [TypedRow<PhoneRowID>] = []
    private(set) var reached: PhoneRowID?

    /// Take printable keys after UIKit has declined them. A space belongs to
    /// a title only while some title continues with that space.
    @MainActor
    mutating func type(_ characters: String, at time: TimeInterval, revision: Int, selection: PhoneRowID?,
                       articles: LeadingArticles, rows: () -> [TypedRow<PhoneRowID>]) -> Bool {
        let interval = LibraryTitleTyping.interval
        // Space without a search is playback. Avoid building every title.
        if characters == " ", !search.isUnderWay(at: time, interval: interval) { return false }
        if self.revision != revision || articlePolicy != articles {
            articlePolicy = articles
            self.revision = revision
            list = rows()
            search = TitleTypingSearch()
            reached = nil
        }
        let inverted = articles.sortsWithoutArticles
        if characters == " " {
            guard search.isUnderWay(at: time, interval: interval),
                  TitleTyping.spaceGoesOn(after: search.typed, in: list, showingInverted: inverted) else { return false }
        }
        let fresh = search.add(characters, at: time, interval: interval)
        let current = fresh ? selection : reached ?? selection
        reached = TitleTyping.firstRow(reachedBy: search.typed, in: list,
                                       selection: current.map { [$0] } ?? [], isNewSearch: fresh, showingInverted: inverted)
        return true
    }

    /// Reconstruct the original spelling of inverted titles. Folder names
    /// and titles filed literally never lose their first word.
    @MainActor
    static func rows(in sections: [PhoneLibrarySection], library: LibraryViewModel, articles: LeadingArticles) -> [TypedRow<PhoneRowID>] {
        sections.flatMap { section in
            section.rows.compactMap { row -> TypedRow<PhoneRowID>? in
                let title: String
                var language: String?
                switch row.id {
                case .note: return nil
                case .folder: return TypedRow(id: row.id, name: row.title)
                case .feed(let id): title = library.feeds.store.record(of: id)?.feed.title ?? row.title
                case .feedItem: title = row.title
                case .book(let id):
                    guard let book = library.bookByID(id) else { return nil }
                    title = book.title
                    language = book.epubLanguage
                }
                return articles.typesWithoutArticles
                    ? TypedRow(id: row.id, title: title, language: language)
                    : TypedRow(id: row.id, name: title)
            }
        }
    }
}
