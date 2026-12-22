import AppKit
import SwiftUI

// MARK: - The Window in Front (FR12's Branch E)

/// The kind of window in front, which the menus act on: the main window's,
/// or the key window's while no window is main, as the menu bar's own
/// menus go by (`MenuVisibilityManager`); nil with no window at all. A menu
/// command working in one kind of window shows its key and acts only while
/// a window of that kind is in front (`menuCommandKey(_:shortcuts:frontKind:)`).
@MainActor
final class FrontWindowKind: ObservableObject {
    /// The app's one.
    static let shared = FrontWindowKind()

    /// The kind of window in front, or nil with none.
    @Published private(set) var kind: ShortcutWindowKind?

    /// `kind` while the keys pressed go to the window in front, or to a
    /// sheet over it; nil while another window has the keyboard, as an Open
    /// panel or an alert run on its own does over a window that stays main.
    /// The menus stay as they were then, but the shortcut manager leaves
    /// that window its keys, so a menu with a key would take it from there
    /// (`KeyboardShortcutManager.menuKeys(in:front:)`).
    @Published private(set) var kindWithKeyboard: ShortcutWindowKind?

    /// The window in front: AppKit's main window, or its key window while no
    /// window is main. A test gives one of its own, never shown, and calls
    /// `refresh()`, to read the menus as they are over that kind of window.
    var frontWindow: @MainActor () -> NSWindow? = { NSApp.mainWindow ?? NSApp.keyWindow }

    /// The window the keys pressed go to: AppKit's key window, which a test
    /// gives as it does `frontWindow`.
    var keyWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow }

    /// The notification observers, kept for the app's life.
    private var observers: [NSObjectProtocol] = []

    /// Follows the window in front from now on.
    private init() {
        refresh()
        let center = NotificationCenter.default
        // A window that becomes main or key is in front at once; one that
        // resigns, or the app going away or coming back, leaves the next
        // window to settle first, as the menu bar's own update does.
        for name in [NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        for name in [
            NSWindow.didResignMainNotification, NSWindow.didResignKeyNotification,
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.refresh() }
                }
            })
        }
    }

    /// Takes the kind of the window now in front, and whether it has the
    /// keyboard, each published when it changed.
    func refresh() {
        let window = frontWindow()
        let current = Self.kind(of: window)
        if current != kind {
            kind = current
        }
        let withKeyboard = hasKeyboard(window) ? current : nil
        if withKeyboard != kindWithKeyboard {
            kindWithKeyboard = withKeyboard
        }
    }

    /// Whether the keys pressed go to `window` or a sheet over it, as they do
    /// too while no window is key, between one key window and the next.
    private func hasKeyboard(_ window: NSWindow?) -> Bool {
        guard let window, let keyWindow = self.keyWindow() else { return true }
        return WindowCommandRouting.rootWindow(for: keyWindow) === WindowCommandRouting.rootWindow(for: window)
    }

    /// The kind of `window`, as the shortcut manager tells kinds of window
    /// apart, or nil for no window.
    ///
    /// The Search Library window is `.other`, as Settings is, though the
    /// manager matches no shortcut in it (`windowKind(ofKeyWindow:)` gives
    /// nil there, as it does for a sheet over an audio editor): a menu
    /// command working in one kind of window must not show its key or act
    /// there, while nil would read as no window in front, which admits every
    /// command.
    static func kind(of window: NSWindow?) -> ShortcutWindowKind? {
        guard let window else { return nil }
        if KeyboardShortcutManager.isLibrarySearchWindow(window) {
            return .other
        }
        return KeyboardShortcutManager.windowKind(ofKeyWindow: window)
    }
}
