import AppKit
import SwiftUI

// MARK: - The Window in Front (FR12's Branch E)

/// The kind of window in front, which the menus' commands act on: the one
/// with the keyboard, where a command's key is pressed and which takes a
/// command chosen from a menu (`WindowCommandRouting`), or the main window
/// while none has it; nil with no window at all. A menu command working in
/// one kind of window shows its key and acts only while a window of that kind
/// is in front (`menuCommandKey(_:shortcuts:frontKind:)`).
///
/// The menu bar has the main window's menus (`MenuVisibilityManager`), which
/// stay while a panel or an alert has the keyboard and the window behind it
/// stays main. Then it is the panel's kind that counts here, so no command
/// takes a key from it (B170).
@MainActor
final class FrontWindowKind: ObservableObject {
    /// The app's one.
    static let shared = FrontWindowKind()

    /// The kind of window in front, or nil with none.
    @Published private(set) var kind: ShortcutWindowKind?

    /// The window in front: AppKit's key window, or its main window while
    /// none is key. A test gives one of its own, never shown, and calls
    /// `refresh()`, to read the menus as they are over that kind of window.
    var frontWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow ?? NSApp.mainWindow }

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

    /// Takes the kind of the window now in front, published when it changed.
    ///
    /// The menus' items give their keys up to a panel or an alert at once, and
    /// have them back once it has gone, though SwiftUI leaves an item as it is
    /// until its menu is asked. The event monitor asks at a key press
    /// (`KeyboardShortcutManager.handleKeyEvent(_:before:)`), but an Open or
    /// Save panel runs in a process of its own, whose keys may come to the
    /// menus without passing the monitor.
    func refresh() {
        let before = kind
        let current = Self.kind(of: frontWindow())
        guard current != before else { return }
        kind = current
        if [before, current].contains(.panelOrAlert) {
            bringMenusUpToDate()
        }
    }

    /// Brings the menus' items up to date with the kind just published, once
    /// the run loop has done its work and is about to wait. SwiftUI had
    /// always taken the change by then, in the mode an alert run on its own
    /// runs in too, while the main queue's next turn often came too early
    /// (measured on macOS 27.2).
    private func bringMenusUpToDate() {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, .max) { _, _ in
            MainActor.assumeIsolated { MenuVisibilityManager.bringItemsUpToDate(in: NSApp.mainMenu) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// The kind of `window`, as the shortcut manager tells kinds of window
    /// apart, or nil for no window.
    ///
    /// The Search Library window is `.other`, as Settings is, and so is a
    /// sheet over an audio editor, though the manager matches no shortcut in
    /// either (`windowKind(ofKeyWindow:)` gives nil): a menu command working
    /// in one kind of window must not show its key or act there, while nil
    /// would read as no window in front, which admits every command.
    static func kind(of window: NSWindow?) -> ShortcutWindowKind? {
        guard let window else { return nil }
        return KeyboardShortcutManager.windowKind(ofKeyWindow: window) ?? .other
    }
}
