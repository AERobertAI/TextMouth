import Combine
import GameController
import SwiftUI
import TextMouthBase

// The keys the iPhone's menus, VoiceOver actions, and hints name with their
// commands (FR22, FR111), as the Mac's do (`ShortcutKeys`), in the words of
// the phone's own list of shortcuts. They are named only while a hardware
// keyboard is connected: an iPhone has none of its own, and VoiceOver would
// otherwise say after the names on the Actions rotor a key there is nothing
// to press.

// MARK: - Whether a Keyboard Is Connected

/// Whether a hardware keyboard is connected to the iPhone, as GameController
/// tells it. It takes every connected keyboard for one, so it tells when the
/// first has come and when the last has gone.
@MainActor
final class PhoneHardwareKeyboard: ObservableObject {
    /// The app's one. Under a test there is none, unless a UI test's launch
    /// asks for one (`PhoneLaunchRequest.keyboardVariable`), whatever the
    /// simulator tells.
    static let shared: PhoneHardwareKeyboard = {
        #if DEBUG
        if TextMouthRuntime.current.isHostedTest {
            let asked = PhoneLaunchRequest.hasAKeyboard(ProcessInfo.processInfo.environment)
            return PhoneHardwareKeyboard(isConnected: asked, center: NotificationCenter())
        }
        #endif
        let keyboard = PhoneHardwareKeyboard(isConnected: false)
        // The app's first screen makes this as it is drawn, and the first
        // question starts GameController, so it is asked a turn later.
        Task { @MainActor in if GCKeyboard.coalesced != nil { keyboard.isConnected = true } }
        return keyboard
    }()

    /// Whether one is connected now.
    @Published private(set) var isConnected: Bool

    /// A keyboard connected or not as `isConnected` says, and as
    /// GameController tells `center` from then on.
    init(isConnected: Bool, center: NotificationCenter = .default) {
        self.isConnected = isConnected
        center.publisher(for: .GCKeyboardDidConnect)
            .merge(with: center.publisher(for: .GCKeyboardDidDisconnect))
            // Which thread it tells on is not documented.
            .receive(on: DispatchQueue.main)
            .map { $0.name == .GCKeyboardDidConnect }
            .assign(to: &$isConnected)
    }
}

// MARK: - The Keys of a Screen

extension PhoneShortcuts {
    /// The keys the screen's commands are named with: those it takes
    /// (`keys(_:)`) while `keyboard` is connected, and none otherwise.
    func namedKeys(of manager: KeyboardShortcutManager = PhoneShortcutHost.manager, on keyboard: PhoneHardwareKeyboard = .shared) -> ShortcutKeys {
        keyboard.isConnected ? ShortcutKeys(keys(manager)) : ShortcutKeys()
    }

    /// The action whose key, of `keys`, runs `command` on the Library's row
    /// `id`, or nil when none does: the command's own, or Book Settings', which
    /// opens Feed Settings on a feed and speaks another folder's information in
    /// full. It reads the tables the keys themselves act by (`rowActions`,
    /// `rowChoice`, `keyed`), so no name promises a key that does something
    /// else.
    /// `feedInFolder` gives the feed a folder is the folder of.
    static func shortcut(
        for command: PhoneLibraryOffer.Action, on id: PhoneRowID, in keys: ShortcutKeys, feedInFolder: (UUID) -> UUID?
    ) -> ShortcutAction? {
        // Return opens the row, which an item's row offers as a command too.
        if command == .feedItem(.open) { return .openSelectedBook }
        let run = keyed(command, on: id)
        if let own = rowActions.first(where: { $0.value == run })?.key, keys.words(for: own) != nil { return own }
        return rowChoice(.showBookInfo, on: id, feedInFolder: feedInFolder) == command ? .showBookInfo : nil
    }

    /// The action whose key does what the reader's `control` does, or nil.
    static func shortcut(for control: PhoneReaderControl) -> ShortcutAction? {
        controls.first { $0.value == control }?.key
    }

    /// The action whose key runs `command` of the reader's Book Actions, or
    /// nil.
    static func shortcut(for command: PhoneBookActionCommand) -> ShortcutAction? {
        bookCommands.first { $0.value == command }?.key
    }
}

/// Gives a screen's views the keys its commands are named with, and new ones
/// as soon as a shortcut changes or a keyboard comes or goes.
private struct PhoneScreenShortcutKeys: ViewModifier {
    /// The screen's commands.
    let shortcuts: PhoneShortcuts
    /// The shortcuts, and whether a keyboard is connected, both observed so
    /// that a change reaches the screen at once.
    @ObservedObject var manager: KeyboardShortcutManager
    @ObservedObject var keyboard: PhoneHardwareKeyboard

    func body(content: Content) -> some View {
        content.environment(\.shortcutKeys, shortcuts.namedKeys(of: manager, on: keyboard))
    }
}

extension View {
    /// Lets the menus, VoiceOver actions, and hints of the screen that
    /// `shortcuts` are the commands of name their keys (FR22, FR111), as
    /// `View.phoneShortcuts(_:)` does for each screen that has some.
    func namesShortcutKeys(
        of shortcuts: PhoneShortcuts, from manager: KeyboardShortcutManager = PhoneShortcutHost.manager,
        on keyboard: PhoneHardwareKeyboard = .shared
    ) -> some View {
        modifier(PhoneScreenShortcutKeys(shortcuts: shortcuts, manager: manager, keyboard: keyboard))
    }
}

// MARK: - A Menu's Item

/// A menu's item for a command: its name and, as the item's second line, the
/// keys that run it on this screen, which VoiceOver reads after the name. A
/// dimmed item, whose command does nothing now, names none. The keys are read
/// as the item is drawn, so the menu follows a changed key though what opens
/// it is not drawn again.
struct PhoneMenuItem: View {
    /// The command's name.
    let title: String
    /// What VoiceOver says for the name, where the two differ.
    let spoken: String?
    /// The action whose keys run the command here, or nil for none.
    let shortcut: ShortcutAction?
    /// What kind of command it is: a destructive one, or nil.
    var role: ButtonRole?
    /// Does the command.
    let perform: () -> Void
    /// The screen's keys (`View.phoneShortcuts(_:)`).
    @Environment(\.shortcutKeys) private var screenKeys
    /// Whether the item can be chosen now.
    @Environment(\.isEnabled) private var isEnabled

    /// The keys the item names its own from.
    private var keys: ShortcutKeys {
        isEnabled ? screenKeys : ShortcutKeys()
    }

    /// The item named `title`, for the command `shortcut`'s keys run;
    /// VoiceOver says `spoken` in place of the name when it is given.
    init(
        _ title: String, spoken: String? = nil, shortcut: ShortcutAction?, role: ButtonRole? = nil, perform: @escaping () -> Void
    ) {
        self.title = title
        self.spoken = spoken
        self.shortcut = shortcut
        self.role = role
        self.perform = perform
    }

    var body: some View {
        if let spoken {
            item.accessibilityLabel(keys.title(spoken, naming: shortcut))
        } else {
            item
        }
    }

    /// The item, read by what it shows.
    private var item: some View {
        Button(role: role, action: perform) {
            // A menu shows a button's first text as its title and the second
            // as its subtitle (Apple's documentation of `Menu`).
            Text(title)
            if let words = keys.words(for: shortcut) {
                Text(words)
            }
        }
    }
}
