import Combine
import GameController
import TextMouthBase
import UIKit

/// The app's one window, and the home of VoiceOver's magic tap, the two-finger
/// double-tap: it plays and pauses the current book from any screen.
///
/// VoiceOver sends the magic tap up the responder chain from the element in
/// focus, and the window is in every chain, sheets included. A delegate behind
/// SwiftUI's adaptor is reported not to hear it, by two shipping audio apps.
/// The spec lists this first among what a person must check on a real iPhone:
/// that it does not take dictation from a text field, or answering a call.
final class MagicTapWindow: UIWindow {
    /// The session that owns the open book's reader. No initializer is declared
    /// here, so the window keeps `UIWindow(windowScene:)`, and the scene
    /// delegate sets this as it makes the window.
    var session: PhoneSession?

    let shortcutHosts = NSHashTable<PhoneShortcutHost>.weakObjects()

    /// The same key window receives a hardware press and any later
    /// answer from the pasteboard.
    static var current: MagicTapWindow? {
        UIApplication.shared.connectedScenes.firstResult { ($0 as? UIWindowScene)?.keyWindow as? MagicTapWindow }
    }

    /// A root sheet can cover the navigation stack without changing its
    /// path, including while a provider is still reading a dropped URL.
    var rootIsInFront: Bool {
        guard isKeyWindow, windowScene?.activationState == .foregroundActive, let rootViewController else { return false }
        return rootViewController === frontController
    }

    /// The three keys that need a command in the app's menu
    /// (`TextMouthAppDelegate.buildMenu(with:)`): Command-Comma (FR123);
    /// Command-Period, whose press iOS names as Escape without Command, so
    /// that `KeyBinding.phoneKey` can't tell it (B332); and Command-Return,
    /// to keep it from the field being typed in (B358). UIKit runs the
    /// command once `pressesBegan` has passed the press on. It asks the
    /// window whether it can do it now, and what it is called.
    static var menuCommands: [UIKeyCommand] {
        [
            priorityCommand(PhoneShortcuts.settings, title: PhoneRowWording.settingsTitle,
                            action: #selector(MagicTapWindow.openLibrarySettings(_:))),
            priorityCommand(PhoneShortcuts.stopProgress, title: CommonWording.stop,
                            action: #selector(MagicTapWindow.pressStopKey(_:))),
            priorityCommand(PhoneShortcuts.saveBookDetails, title: CommonWording.save,
                            action: #selector(MagicTapWindow.pressSaveKey(_:))),
        ]
    }

    /// A command that UIKit must deliver even when a system command or the
    /// field being edited would otherwise take its key (FR123).
    private static func priorityCommand(_ binding: KeyBinding, title: String, action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: binding.key == "return" ? "\r" : binding.key, modifierFlags: .command, action: action)
        command.title = title
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// UIKit may dispatch the menu command instead of an ordinary press.
    /// Consume it even over a sheet, where no Library can answer.
    @objc func openLibrarySettings(_ command: UIKeyCommand) {
        guard !menuInFront else { return }
        let host = answeringHosts.first { $0.belongsToFrontScreen && $0.shortcuts?.openSettings != nil }
        host?.press(PhoneShortcuts.settings, at: ProcessInfo.processInfo.systemUptime)
    }

    /// Does what the button of `stopInFront` does. UIKit can hold on to the
    /// command a moment too long, so the screen decides anew.
    @objc func pressStopKey(_ command: UIKeyCommand) {
        stopInFront?.run()
    }

    /// Does what Save of the sheet in front does.
    @objc func pressSaveKey(_ command: UIKeyCommand) {
        saveOnce()
    }

    /// Whether the last key that went down has saved a sheet.
    private var hasSaved = false

    /// Saves the sheet in front, once for each press: UIKit's command and the
    /// application's fallback can both come (`saveAfterDispatch(of:)`), and
    /// the sheet is still there while it closes.
    private func saveOnce() {
        guard !hasSaved, let save = saveInFront else { return }
        hasSaved = true
        save()
    }

    /// What to do once UIKit has delivered `press`, if that is Command-Return
    /// over a sheet with a Save; else nil.
    ///
    /// UIKit doesn't always run a command for the key. A title being typed in
    /// took it for its own Return, which only ends the typing, once in 106
    /// presses with SwiftUI's shortcut and once in 88 with the menu's command
    /// (iOS 27.2, B358). The application heard of the key each time.
    private func saveAfterDispatch(of press: UIPress) -> (@MainActor () -> Void)? {
        guard let key = press.key, KeyBinding.phoneKey(key) == PhoneShortcuts.saveBookDetails, saveInFront != nil else { return nil }
        // Asked of a copy: the window still has to decide about the press itself.
        var strokes = strokes
        guard strokes.take(key.keyCode, flags: key.modifierFlags, at: press.timestamp) else { return nil }
        return { [weak self, weak sheet = frontSheet] in
            guard let self, let sheet, self.frontSheet === sheet else { return }
            self.saveOnce()
        }
    }

    /// Command-Period is the window's only while the screen in front does
    /// something at it. Any other time a sheet's own Cancel has the key.
    /// Command-Return is its own while a sheet with a Save is in front.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(paste(_:)): pasteInFront != nil
        case #selector(pressStopKey(_:)): stopInFront != nil
        case #selector(pressSaveKey(_:)): saveInFront != nil
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    /// Use the responder chain on iOS 26 too. Only the actual Paste
    /// command may read the clipboard, never a question about availability.
    override func paste(_ sender: Any?) {
        pasteInFront?()
    }

    /// Leave Paste to any field, editor, menu or sheet over the Library.
    private var pasteInFront: PhoneShortcuts.Handler? {
        guard !menuInFront else { return nil }
        return answeringHosts.firstResult { host in
            host.belongsToFrontScreen ? host.shortcuts?.pasteAddress : nil
        }
    }

    /// Names the command as its button is named, in the list that iOS shows
    /// while Command is held down.
    override func validate(_ command: UICommand) {
        super.validate(command)
        if command.action == #selector(pressStopKey(_:)), let title = stopInFront?.title { command.title = title }
    }

    /// What Command-Period does now, with its button's title, or nil. In
    /// Search Library that is Stop, which is Cancel while texts download
    /// (FR44). The other screens say what theirs is
    /// (`PhoneShortcutHost.stopTitle`). The button itself can scroll out of
    /// its list. A sheet keeps its own use of the key (FR123).
    private var stopInFront: (title: String, run: @MainActor () -> Void)? {
        if let search = frontSearch, search.status.isSearching { return (search.stopTitle, { search.stopSearch() }) }
        guard !menuInFront else { return nil }
        for host in shortcutHosts.allObjects {
            guard let title = host.stopTitle else { continue }
            return (title, { host.press(PhoneShortcuts.stopProgress, at: ProcessInfo.processInfo.systemUptime) })
        }
        return nil
    }

    /// Save of the sheet in front, or nil: most sheets have none, and a
    /// question, a menu or another sheet keeps the key from the one it covers.
    /// While Save is dimmed the key is still the sheet's and does nothing, so
    /// that no answer UIKit holds on to from then can lose the next press.
    private var saveInFront: (@MainActor () -> Void)? {
        menuInFront ? nil : frontSheet?.save
    }

    /// Search is pushed on the app's one stack. A sheet or menu covers it
    /// without changing the path, and a book pushed over it changes the path.
    private var frontSearch: LibrarySearchModel? {
        guard session != nil, rootIsInFront, !menuInFront,
              TextMouthAppDelegate.model.path.last == .librarySearch else { return nil }
        return TextMouthAppDelegate.model.librarySearch
    }

    /// Escape can answer a sheet that has no other shortcuts. A text
    /// field need not resign first, and the window keeps no sheet alive.
    private let escapeHosts = NSHashTable<PhoneSheetEscapeHost>.weakObjects()

    /// SwiftUI can present the sheet after its shortcut has returned.
    /// Remember the presented controller even during the transition.
    func registerSheet(_ sheet: PhoneSheetEscapeHost) {
        escapeHosts.add(sheet)
        hasSaved = false
        if let presented = shortcutPresenter?.presentedViewController {
            strokes.sheetAppeared(presented)
        }
    }

    /// A swipe or scrub can dismiss a sheet without a key or even a
    /// touch reaching the window. Do not wait for the view to deallocate.
    func unregisterSheet(_ sheet: PhoneSheetEscapeHost) {
        escapeHosts.remove(sheet)
        strokes.sheetDisappeared(sheet.escapeID)
    }

    /// Who answers a key: the screen in front, then the screen that only
    /// sheets cover, for the keys a sheet takes (FU89). Pushed screens and
    /// screens under anything else cannot answer.
    private var answeringHosts: [PhoneShortcutHost] {
        let hosts = shortcutHosts.allObjects.filter(\.acceptsKeys)
        return hosts.filter(\.belongsToFrontScreen) + hosts.filter { !$0.belongsToFrontScreen }
    }

    /// The recorder, the active screen and the application fallback
    /// share one decision about each physical down.
    private var strokes = PhoneKeyPresses()

    /// Hears the last keyboard go (`forgetKeysWithTheKeyboard(center:)`).
    private var keyboardWatch: AnyCancellable?

    /// Only a sheet presented directly over the screen that handled a
    /// shortcut can inherit the shortcut's modifier flags.
    private weak var shortcutPresenter: UIViewController?

    /// The registered sheet in the front controller. Remember it even
    /// while its own menu takes the key, to prevent default dismissal.
    private var frontSheet: PhoneSheetEscapeHost? {
        escapeHosts.allObjects.first { $0.window === self && $0.belongsToFrontScreen }
    }

    /// The sheet in front, while nothing but sheets covers the app's screen,
    /// as a sheet over a Mac window. Nil over the audio editor and the file
    /// editor, which fill the screen, and over New Recording: they have
    /// windows of their own on the Mac, and keep every key.
    var sheetInFront: UIViewController? {
        guard frontSheet != nil, !menuInFront else { return nil }
        let recorders = shortcutHosts.allObjects.filter { $0.shortcuts?.kind == .recording }
        var front: UIViewController?
        while let sheet = (front ?? rootViewController)?.presentedViewController {
            guard ![.fullScreen, .overFullScreen].contains(sheet.modalPresentationStyle),
                  !recorders.contains(where: { $0.isDescendant(of: sheet.view) }) else { return nil }
            front = sheet
        }
        return front
    }

    /// Whether the sheet in front lies on the screen itself, not on another
    /// sheet, whose work closing both would lose.
    var hasOneSheet: Bool {
        sheetInFront.map { $0 === rootViewController?.presentedViewController } ?? false
    }

    /// A menu in the Library under an editor must never keep the
    /// editor from asking what to do with the listener's changes.
    var menuInFront: Bool {
        frontController?.viewIfLoaded?.hasActiveContextMenu == true
    }

    /// UIKit may deliver the shortcut's letter without the separate
    /// modifier presses. A connected keyboard can still tell us if the
    /// listener is holding a modifier. Query it only for a suspected
    /// carryover, never on the normal path for a key or a scrub.
    private var hardwareModifierDown: Bool? {
        let input = GCKeyboard.coalesced?.keyboardInput
        return Self.modifierDown { input?.button(forKeyCode: $0)?.isPressed }
    }

    /// What the connected keyboard says of the modifiers: true when it
    /// reports any of them down, even if it can't tell for another one;
    /// false when it reports every one up; nil when it reports none down
    /// but can't tell for some (no keyboard it sees, or a profile without
    /// that key).
    static func modifierDown(_ pressed: (GCKeyCode) -> Bool?) -> Bool? {
        let modifiers: [GCKeyCode] = [.leftGUI, .rightGUI, .leftShift, .rightShift,
                                      .leftControl, .rightControl, .leftAlt, .rightAlt, .capsLock]
        var unknown = false
        for modifier in modifiers {
            switch pressed(modifier) {
            case true?: return true
            case nil: unknown = true
            case false?: continue
            }
        }
        return unknown ? nil : false
    }

    /// Both the responder chain and the fallback use this decision.
    /// An alert, the opener itself and a second presentation are excluded.
    private func sheetForEscape(_ key: UIKey, on sheet: PhoneSheetEscapeHost?) -> PhoneSheetEscapeHost? {
        let available = sheet != nil && !menuInFront ? sheet : nil
        let presented = shortcutPresenter?.presentedViewController
        guard strokes.routesEscape(to: available?.escapeID, flags: key.modifierFlags,
                                   directlyPresented: presented === frontController ? presented : nil,
                                   modifierDown: hardwareModifierDown) else { return nil }
        return available
    }

    /// Remember the sheet before UIKit delivers a key. Some first responders
    /// keep the down or the release, so the window alone cannot see both.
    /// Only a bare Escape and Save's key have a fallback. All other keys stay
    /// with UIKit.
    func beforeKeyDispatch(_ event: UIPressesEvent) -> (@MainActor () -> Void)? {
        // UIKit can fill in a press's window during dispatch. In the meantime
        // only our key window may watch it. Leave another window's keys alone.
        let presses = event.allPresses.filter { $0.window == nil || $0.window === self }
        observePresses(presses)
        let downs = presses.filter { $0.phase == .began }
        if !downs.isEmpty { hasSaved = false }
        if let save = downs.firstResult(saveAfterDispatch) { return save }
        guard let press = downs.first(where: { $0.key?.keyCode == .keyboardEscape }), let key = press.key else { return nil }

        // UIKit owns the press. Check the window it assigned during
        // delivery but never keep the press alive or reread the key.
        let sheet = sheetForEscape(key, on: frontSheet)
        let time = press.timestamp
        let flags = key.modifierFlags
        return { [weak self, weak sheet, weak press] in
            guard let self else { return }
            guard let press, press.window == nil || press.window === self else {
                // Its release will go elsewhere. Clear this tentative down.
                self.strokes.observe(.keyboardEscape, phase: .cancelled, flags: flags, at: time)
                return
            }
            // Never dismiss the sheet underneath a question that just went
            // away, or send one press to both a child and its parent.
            guard let sheet, self.frontSheet === sheet, !self.menuInFront, self.strokes.targets(sheet.escapeID),
                  self.permits(.keyboardEscape, flags: flags, at: time) else { return }
            self.answerEscape(in: sheet, flags: flags, afterDispatch: true)
        }
    }

    /// A double dismissal of the same sheet can look like a single one
    /// in the interface tree. Let the simulator test count actual calls.
    private func answerEscape(in sheet: PhoneSheetEscapeHost, flags: UIKeyModifierFlags, afterDispatch: Bool) {
        guard let action = sheet.action else { return }
        action()
        #if DEBUG && targetEnvironment(simulator)
        PhoneLaunchRequest.recordSheetEscape(afterDispatch: afterDispatch, carriedFlags: !flags.isEmpty,
                                             in: ProcessInfo.processInfo.environment)
        #endif
    }

    /// The same gate protects the recorder even if a sheet opens mid-press.
    func permits(_ press: UIPress, onProtected: () -> Void = {}) -> Bool {
        guard let key = press.key, press.phase == .began, press.window == nil || press.window === self else { return false }
        return permits(key.keyCode, flags: key.modifierFlags, at: press.timestamp, onProtected: onProtected)
    }

    /// The application fallback has only the values copied before dispatch.
    /// Its press and a responder's press spend the very same key down.
    func permits(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags, at time: TimeInterval,
                 onProtected: () -> Void = {}) -> Bool {
        strokes.take(code, flags: flags, at: time, onProtected: onProtected)
    }

    /// Configurable shortcuts have no second UIKeyCommand selector to repeat
    /// a held key or reinterpret a cached command on a new screen.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let remaining = presses.filter { press in
            guard let key = press.key else { return true }
            if key.keyCode == .keyboardEscape {
                guard press.phase == .began, press.window == nil || press.window === self else { return true }
                let front = frontSheet
                let target = sheetForEscape(key, on: front)
                switch strokes.windowEscape(over: front?.escapeID, flags: key.modifierFlags, at: press.timestamp) {
                case .answer:
                    if let target { answerEscape(in: target, flags: key.modifierFlags, afterDispatch: false) }
                    return false
                case .ignore: return false
                case .forward: return true
                }
            }
            guard permits(press) else { return true }
            let hosts = answeringHosts
            if let binding = KeyBinding.phoneKey(key) {
                for name in [binding, binding.olderPhoneRecording].compactMap({ $0 })
                    where hosts.contains(where: { run(name, of: key, at: press.timestamp, in: $0) }) { return false }
                if binding == .space, pressVoiceOversElement() { return false }
            }
            guard key.modifierFlags.intersection([.command, .control]).isEmpty,
                  key.characters != " ", LibraryTitleTyping.isTyping(key.characters, modifiers: []),
                  let host = hosts.first, host.belongsToFrontScreen,
                  let type = host.shortcuts?.typeTitle else { return true }
            return !type(key.characters)
        }
        if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
    }

    /// Runs the shortcut `binding` of `host`'s screen, if it has one, and
    /// remembers which sheet the next Escape may find with the shortcut's
    /// modifiers still on it: the one the shortcut opened, or the one it was
    /// pressed in and that stays.
    private func run(_ binding: KeyBinding, of key: UIKey, at time: TimeInterval, in host: PhoneShortcutHost) -> Bool {
        // The shortcut can present a different controller synchronously.
        let presenter = frontController
        let sheet = sheetInFront
        let isCovered = !host.belongsToFrontScreen
        guard host.press(binding, latin: KeyBinding.latinKey(at: key.keyCode), at: time) else { return false }
        let opened = host.openedSheet
        // A covered screen's new sheet takes the place of the one in front.
        let replaces = opened && isCovered
        shortcutPresenter = replaces || (sheet != nil && !opened) ? sheet?.presentingViewController : presenter
        strokes.handledShortcut(key.keyCode, flags: key.modifierFlags, openingSheet: opened || sheet != nil)
        // A synchronous presentation may already have registered.
        if !replaces, let presented = shortcutPresenter?.presentedViewController { strokes.sheetAppeared(presented) }
        return true
    }

    /// Space alone in a sheet presses `element`, what VoiceOver is on, as in
    /// the Mac's sheets (B229), and does nothing on what can't be pressed. A
    /// sheet over an editor is one too, and in any screen that opens over the
    /// app's own, its own use of Space comes first (`run(_:of:at:in:)`).
    ///
    /// - Returns: False without VoiceOver, in a field being typed in, and
    ///   where no such screen, or an alert or a menu, is in front: the key
    ///   then stays UIKit's.
    func pressVoiceOversElement(_ element: NSObject? = VoiceOverLanding.current) -> Bool {
        guard frontSheet != nil, !menuInFront, !editingText, let element else { return false }
        // VoiceOver may still be on its way from the screen the sheet covers.
        let view = VoiceOverLanding.containingView(of: element)
        guard view == nil || VoiceOverLanding.Place.onTop().holds(element) else { return true }
        // VoiceOver isn't asked to another element after it.
        VoiceOverLanding.shared.listenerActed()
        // A UIKit control answers false, and leaves the press to VoiceOver's own tap. A field's primary action is its
        // Return, which could run what the sheet is for.
        if !element.accessibilityActivate(),
           let control = view.flatMap({ sequence(first: $0, next: \.superview).first { $0 is UIControl } }) as? UIControl,
           control.isEnabled, !(control is UITextField) {
            control.performPrimaryAction()
        }
        return true
    }

    /// Keep the responder chain's release too. The window's own sendEvent
    /// did not see the keys on iOS 27.2 (run 50669744005). Missing a
    /// release left a shortcut unusable until another window took focus.
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        observePresses(presses)
        super.pressesEnded(presses, with: event)
    }

    /// A cancelled press gives its key back as a release does.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        observePresses(presses)
        super.pressesCancelled(presses, with: event)
    }

    /// Seeing a down or release again in the window is harmless. Only
    /// the first call to `take` can use the key before it is released.
    private func observePresses(_ presses: Set<UIPress>) {
        for press in presses {
            guard let key = press.key else { continue }
            strokes.observe(key.keyCode, phase: press.phase, flags: key.modifierFlags, at: press.timestamp)
        }
    }

    /// An interrupted scene may keep its key window but lose the release.
    /// No held key or opening shortcut belongs to the next active interval.
    func resetHardwareKeys() {
        strokes = PhoneKeyPresses()
        shortcutPresenter = nil
    }

    /// Resets the keys from now on whenever GameController tells `center`
    /// that the last keyboard has gone. One switched off, or whose battery
    /// ends, with a key down may never send the release. VoiceOver's two
    /// keys would then count as down and refuse every shortcut of the next
    /// keyboard, until they were pressed and released again.
    func forgetKeysWithTheKeyboard(center: NotificationCenter = .default) {
        keyboardWatch = center.publisher(for: .GCKeyboardDidDisconnect)
            // Which thread it tells on is not documented.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.resetHardwareKeys() }
    }

    /// Switching windows can also take a release away from this window.
    override func resignKey() {
        resetHardwareKeys()
        VoiceOverLanding.shared.listenerActed()
        super.resignKey()
    }

    /// Let a feed alert wait for an interaction to end. Forward every
    /// event to UIKit unchanged, including system accessibility gestures.
    override func sendEvent(_ event: UIEvent) {
        // Cancel before delivery. The same event may start a new arrival, which its release
        // must leave alone. VoiceOver may consume a gesture without sending UIKit a touch.
        if event.type == .scroll {
            shortcutPresenter = nil
            VoiceOverLanding.shared.listenerActed()
        } else if event.type == .touches {
            if event.allTouches?.contains(where: { $0.phase == .began }) == true {
                shortcutPresenter = nil
                VoiceOverLanding.shared.listenerActed()
            }
            let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            PhoneFeedsHub.shared.listenerMoved(fingersDown: down)
        } else if event.type == .presses {
            // Observe releases even when the first responder changed or
            // the system consumed a VoiceOver modifier before dispatch.
            // Presses may never come this way: none did on GitHub's
            // simulator, so `pressesEnded(_:with:)` watches releases too.
            if let event = event as? UIPressesEvent {
                if event.allPresses.contains(where: { $0.phase == .began }) {
                    VoiceOverLanding.shared.listenerActed()
                }
                observePresses(event.allPresses)
            }
            PhoneFeedsHub.shared.listenerMoved()
        }
        super.sendEvent(event)
    }

    /// Makes the window follow the interface language (FR39): now, and after every switch of it.
    ///
    /// The scene delegate calls it as it makes the window. The window's own settings are what UIKit's bars read and what
    /// VoiceOver speaks in; SwiftUI's views follow through the root modifier (`followsInterfaceLanguage`).
    func followInterfaceLanguage() {
        applyInterfaceLanguage()
        // The window lives as long as the app; the observer holds it weakly and is never removed.
        NotificationCenter.default.addObserver(forName: InterfaceLanguage.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyInterfaceLanguage() }
        }
    }

    /// Sets the window's reading direction for UIKit's bars and VoiceOver's language from the person's choice.
    ///
    /// Under System both stay unset, which is how the app behaved before the picker: the system's own language and
    /// direction apply. A chosen language sets both, since the interface is then in it whatever the system speaks: the
    /// views' direction (`semanticContentAttribute`, which UIKit's bars follow) and the language VoiceOver reads in
    /// (`accessibilityLanguage`), so a switch is spoken in the new language's voice.
    func applyInterfaceLanguage() {
        switch InterfaceLanguageStore().choice() {
        case .system:
            semanticContentAttribute = .unspecified
            accessibilityLanguage = nil
        case .language:
            let state = InterfaceLanguage.current
            semanticContentAttribute = state.isRightToLeft ? .forceRightToLeft : .forceLeftToRight
            accessibilityLanguage = state.language
        }
    }

    /// Plays or pauses, saying nothing: the book starting or stopping is the
    /// feedback. While the New Recording screen shows, the tap is its Record,
    /// Pause, or Resume instead (FR53): no book plays into a recording. While
    /// the audio editor shows, the tap is the editor's Play/Pause: no book
    /// plays over the editor, and the book being edited is never opened in a
    /// reader under it (`PhoneAudioEditorHub.performMagicTap()`). A copy that
    /// is heard from Kept Copies stops.
    ///
    /// - Returns: Apple's documentation has it mean "the magic tap action
    ///   succeeds"; false when no book has ever been opened, so that the
    ///   system's own fallback runs.
    override func accessibilityPerformMagicTap() -> Bool {
        if RecordingWindowController.shared.performMagicTap() { return true }
        if PhoneAudioEditorHub.shared.performMagicTap() { return true }
        if KeptCopiesModel.stopWhatIsHeard() { return true }
        return session?.performMagicTap() ?? false
    }

    /// A shake ended: within a minute after the open book's sleep timer ended,
    /// it starts the timer again and says so once, then plays the book
    /// (FR55, `PhoneShakeRestart`).
    ///
    /// Apple's documentation for `motionEnded(_:with:)`: "Motion events are
    /// delivered initially to the first responder and are forwarded up the
    /// responder chain", and the window is in every chain, as for the magic
    /// tap. UIKit tells only the app in front, so a shake with the screen
    /// locked does nothing. Any other motion, or a shake that restarts
    /// nothing, goes on up the chain as UIKit's own implementation sends it.
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        guard motion == .motionShake, let session, session.reader != nil else {
            super.motionEnded(motion, with: event)
            return
        }
        let model = PhoneReaderModel.attached(to: session)
        guard let words = model.restartSleepTimerAfterShake() else {
            super.motionEnded(motion, with: event)
            return
        }
        // The words first, then the book, as the Sleep Timer sheet starts it.
        PhoneSheetFarewell.say([words], thenRun: { model.playBookAfterShake() })
    }
}

/// Keep hardware identity through modifier changes. A VoiceOver chord can
/// release one modifier before the other, or deliver its letter just after
/// both releases. Give that trailing event a short grace period.
struct PhoneKeyPresses {
    private var held = Set<UIKeyboardHIDUsage>()
    private var taken = Set<UIKeyboardHIDUsage>()
    private var protectedUntil: TimeInterval = -.infinity

    /// UIKit may remove its own alert, menu or picker while dispatching
    /// Escape. Remember that first decision even when there was no sheet.
    private enum EscapeTarget {
        case system
        case sheet(UUID)
    }
    private var escapeTarget: EscapeTarget?

    /// A missing flag on Escape cannot cancel a modifier down we saw.
    /// Do not block an ordinary Escape just because a letter is still held.
    private static let modifiers: Set<UIKeyboardHIDUsage> = [
        .keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift,
        .keyboardLeftControl, .keyboardRightControl, .keyboardLeftAlt, .keyboardRightAlt, .keyboardCapsLock
    ]

    /// In run 50818926545 the system released Command and Shift, but
    /// UIKit repeated the flags from T on the next physical Escape.
    /// Keep only a shortcut the app used, never Control, Option or Caps Lock.
    private struct OpeningShortcut {
        let code: UIKeyboardHIDUsage
        let flags: UIKeyModifierFlags
        var released = false
        // A deallocated controller must not put us back in the waiting state.
        var waiting = true
        weak var sheet: UIViewController?
    }
    private var shortcut: OpeningShortcut?

    /// Remember the opening key until its matching release and the next down.
    mutating func handledShortcut(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags, openingSheet: Bool) {
        shortcut = nil
        guard openingSheet, flags == .command || flags == [.command, .shift] else { return }
        shortcut = OpeningShortcut(code: code, flags: flags)
    }

    /// Only the first presentation may inherit the flags. Book Settings
    /// replaces its loading view while keeping that same controller.
    mutating func sheetAppeared(_ controller: UIViewController) {
        guard let opening = shortcut else { return }
        if opening.waiting {
            shortcut?.waiting = false
            shortcut?.sheet = controller
        } else if opening.sheet !== controller {
            shortcut = nil
        }
    }

    /// One press, unlike an opening shortcut, belongs to one handler.
    mutating func sheetDisappeared(_ id: UUID) {
        if targets(id) { escapeTarget = .system }
    }

    /// Decide once per physical down, including the modifier check.
    /// A responder cannot pick a different target after UIKit has run.
    mutating func routesEscape(to sheet: UUID?, flags: UIKeyModifierFlags, directlyPresented: UIViewController? = nil,
                               modifierDown: @autoclosure () -> Bool? = nil) -> Bool {
        if escapeTarget == nil {
            if let sheet, isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: directlyPresented,
                                        modifierDown: modifierDown()) {
                escapeTarget = .sheet(sheet)
            } else {
                escapeTarget = .system
            }
        }
        return targets(sheet)
    }

    /// Both delivery routes must still have the original sheet.
    func targets(_ sheet: UUID?) -> Bool {
        guard case let .sheet(original) = escapeTarget else { return false }
        return original == sheet
    }

    /// A refused bare Escape is different from a key owed to UIKit.
    enum WindowEscape { case answer, ignore, forward }

    /// UIKit can dismiss an editor itself if the window forwards a bare
    /// Escape. That would skip the editor's question on a protected down,
    /// a repeat, or a press that started over a menu or another sheet.
    mutating func windowEscape(over sheet: UUID?, flags: UIKeyModifierFlags, at time: TimeInterval) -> WindowEscape {
        let permitted = take(.keyboardEscape, flags: flags, at: time)
        if targets(sheet) { return permitted ? .answer : .ignore }
        return sheet != nil && flags.isEmpty ? .ignore : .forward
    }

    /// Accept the previous flags only for the very next Escape on a new
    /// sheet, after the key came up and with no other key still held.
    /// Every accepted press still goes through the VoiceOver guard in take.
    func isSheetEscape(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags,
                       onNewSheet: UIViewController? = nil, modifierDown: @autoclosure () -> Bool? = nil) -> Bool {
        guard code == .keyboardEscape else { return false }
        if flags.isEmpty { return held.isDisjoint(with: Self.modifiers) }
        guard let onNewSheet, let shortcut, shortcut.sheet === onNewSheet, shortcut.released, shortcut.flags == flags,
              held.isSubset(of: [.keyboardEscape]) else { return false }
        // Only a keyboard that reports a modifier down keeps the flags.
        // Without its report (the simulator, or a keyboard GameController
        // doesn't see) the evidence above decides: this very shortcut came
        // up, its flags match, its sheet is in front, and no other key is
        // held. Refusing there would leave Escape doing nothing on a sheet
        // a shortcut opened; a wrong yes only does what the sheet's own
        // Cancel, Close or Done does, with its questions.
        return modifierDown() != true
    }

    /// Recognize both VoiceOver modifiers even when UIKit reports no flags
    /// on the letter. A plain Control or Option remains usable by itself.
    private var voiceOverChord: Bool {
        held.contains(.keyboardCapsLock) ||
            (!held.isDisjoint(with: [.keyboardLeftControl, .keyboardRightControl]) &&
             !held.isDisjoint(with: [.keyboardLeftAlt, .keyboardRightAlt]))
    }

    /// Watch each event without intercepting it from UIKit.
    mutating func observe(_ code: UIKeyboardHIDUsage, phase: UIPress.Phase, flags: UIKeyModifierFlags, at time: TimeInterval) {
        let wasChord = voiceOverChord
        switch phase {
        case .began:
            if code != .keyboardEscape { shortcut = nil }
            held.insert(code)
        case .ended, .cancelled:
            // No later Escape can inherit a cancelled or spent shortcut.
            if code == .keyboardEscape { escapeTarget = nil }
            if phase == .cancelled || code == .keyboardEscape { shortcut = nil }
            if shortcut?.code == code { shortcut?.released = true }
            held.remove(code)
            taken.remove(code)
        default: return
        }
        if wasChord || voiceOverChord || flags.contains([.control, .alternate]) || flags.contains(.alphaShift) {
            protectedUntil = time + 0.15
        }
    }

    /// A blocked down also counts until release, so a repeat cannot escape
    /// a modifier or turn a recording into a double press.
    mutating func take(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags, at time: TimeInterval,
                       onProtected: () -> Void = {}) -> Bool {
        guard taken.insert(code).inserted else { return false }
        guard !voiceOverChord && time > protectedUntil && !flags.contains(.alphaShift)
                && !flags.contains([.control, .alternate]) else {
            onProtected()
            return false
        }
        return true
    }
}

#if DEBUG && targetEnvironment(simulator)
extension MagicTapWindow {
    /// Notes what a key going down meets, for an interface test whose key
    /// did nothing (`PhoneLaunchRequest.keysVariable`, B168). `window` is the
    /// app's window that has the keyboard, if one does. Call it before UIKit
    /// delivers the key, and what it returns afterward, when a key that was
    /// used has changed a screen. A release or a modifier alone has no note.
    static func noteKey(_ event: UIPressesEvent, to window: MagicTapWindow?) -> (@MainActor () -> Void)? {
        guard let folder = PhoneLaunchRequest.noteFolder(PhoneLaunchRequest.keysVariable, ProcessInfo.processInfo.environment),
              let press = event.allPresses.first(where: { $0.phase == .began }),
              let key = press.key, let name = KeyBinding.phoneKey(key)?.accessibleDisplayString else { return nil }
        guard let window else {
            return { PhoneLaunchRequest.note("\(name): no MagicTapWindow had the keyboard", in: folder) } // l10n: no (test diagnostic)
        }
        // Asked of a copy, which leaves the press itself unspent.
        var strokes = window.strokes
        let isFree = strokes.take(key.keyCode, flags: key.modifierFlags, at: press.timestamp)
        let before = window.screensWithShortcuts
        return {
            PhoneLaunchRequest.note("\(name): free \(isFree), before \(before), after \(window.screensWithShortcuts)", in: folder) // l10n: no (test diagnostic)
        }
    }

    /// Each screen that takes shortcuts, with all that decides whether it
    /// takes one now (`PhoneShortcutHost.acceptsKeys`).
    private var screensWithShortcuts: [String] {
        shortcutHosts.allObjects.map { host in
            let isAvailable = host.shortcuts?.available() == true
            return "in front \(host.belongsToFrontScreen), list open \(host.showingList()), available \(isAvailable), typing \(editingText)" // l10n: no (test diagnostic)
        }
    }
}
#endif

extension UIWindow {
    /// The controller presented last, or else the window's own. Key dispatch,
    /// the views that register shortcuts and Escape, and whatever follows
    /// VoiceOver must agree about which controller is in front.
    var frontController: UIViewController? {
        var controller = rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller
    }
}
