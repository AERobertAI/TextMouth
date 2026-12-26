import SwiftUI
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Hardware key translation, dispatch and availability in the iPhone bundle.
@MainActor
final class PhoneShortcutTests: XCTestCase {
    /// Returning an unclaimed bare Escape to UIKit can close a full-screen
    /// editor without its question. Keep protected keys and repeats out
    /// of that default dismissal, even after a question has gone away.
    func testRefusedEscapeDoesNotFallThroughToSystemDismissal() {
        var keys = PhoneKeyPresses()
        let sheet = UUID()
        keys.observe(.keyboardLeftControl, phase: .began, flags: .control, at: 1)
        keys.observe(.keyboardLeftAlt, phase: .began, flags: [.control, .alternate], at: 1.1)
        keys.observe(.keyboardLeftAlt, phase: .ended, flags: .control, at: 2)
        keys.observe(.keyboardLeftControl, phase: .ended, flags: [], at: 2.01)
        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 2.02)
        XCTAssertTrue(keys.routesEscape(to: sheet, flags: []))
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: [], at: 2.02), .ignore)
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: [], at: 3), .ignore)
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 4)

        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 5)
        XCTAssertFalse(keys.routesEscape(to: nil, flags: []))
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: [], at: 5), .ignore)
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 6)
        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 7)
        XCTAssertTrue(keys.routesEscape(to: sheet, flags: []))
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: [], at: 7), .answer)
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: [], at: 8), .ignore)
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 9)

        // UIKit still owns a front question, and its own modified keys.
        XCTAssertEqual(keys.windowEscape(over: nil, flags: [], at: 10), .forward)
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 11)
        XCTAssertEqual(keys.windowEscape(over: sheet, flags: .control, at: 12), .forward)
    }

    /// A button can have a compact menu without a menu on screen.
    /// Such a button must not deprive an editor of its discard question.
    func testMenuMustBeVisibleToKeepEscape() {
        let screen = UIView()
        let button = UIButton()
        screen.addSubview(button)
        let delegate = MenuDelegate()
        let menu = CompactMenu(delegate: delegate)
        button.addInteraction(menu)
        XCTAssertFalse(screen.hasActiveContextMenu)
        menu.isShowing = true
        XCTAssertTrue(screen.hasActiveContextMenu)
        menu.isShowing = false
        XCTAssertFalse(screen.hasActiveContextMenu)
    }

    /// No real menu or interaction with the test host is needed.
    private final class MenuDelegate: NSObject, UIContextMenuInteractionDelegate {
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint)
            -> UIContextMenuConfiguration? { nil }
    }

    /// The interaction supplies a menu to the update block only while
    /// one is visible. Its appearance alone cannot establish that.
    private final class CompactMenu: UIContextMenuInteraction {
        var isShowing = false
        override var menuAppearance: UIContextMenuInteraction.appearance { .compact }

        /// Reading the menu must leave it unchanged.
        override func updateVisibleMenu(_ block: (UIMenu) -> UIMenu) {
            guard isShowing else { return }
            let visible = UIMenu(children: [])
            XCTAssertTrue(block(visible) === visible)
        }
    }

    /// UIKit can remove a question or a child before the press reaches
    /// the window. A repeat must keep the same destination until key-up.
    func testEscapeCannotTransferToTheSheetBehindAQuestionOrChild() {
        var keys = PhoneKeyPresses()
        let parent = UUID()
        let child = UUID()
        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 1)
        XCTAssertFalse(keys.routesEscape(to: nil, flags: []), "The question belongs to UIKit")
        XCTAssertFalse(keys.routesEscape(to: parent, flags: []), "The question went away during dispatch")
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 2)
        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 3)
        XCTAssertTrue(keys.routesEscape(to: child, flags: []))
        keys.sheetDisappeared(child)
        XCTAssertFalse(keys.routesEscape(to: parent, flags: []))
        keys.observe(.keyboardEscape, phase: .cancelled, flags: [], at: 4)
        keys.observe(.keyboardEscape, phase: .began, flags: [], at: 5)
        XCTAssertTrue(keys.routesEscape(to: parent, flags: []))
    }

    /// Both callbacks see the keyboard report from the physical down,
    /// even if a modifier comes up during UIKit's delivery.
    func testWindowDoesNotReconsiderAModifiedEscape() {
        let handler = UUID()
        var keys = PhoneKeyPresses()
        let sheet = UIViewController()
        keys.observe(.keyboardF, phase: .began, flags: .command, at: 1)
        keys.handledShortcut(.keyboardF, flags: .command, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 2)
        keys.observe(.keyboardEscape, phase: .began, flags: .command, at: 3)
        XCTAssertFalse(keys.routesEscape(to: handler, flags: .command, directlyPresented: sheet, modifierDown: true))
        XCTAssertFalse(keys.routesEscape(to: handler, flags: .command, directlyPresented: sheet, modifierDown: false))
        XCTAssertFalse(keys.routesEscape(to: handler, flags: []))
    }

    /// A phone call can interrupt a press without changing the scene's
    /// key window. The next Escape and the next shortcut must both work.
    func testInterruptedSceneDoesNotNeedTheMissingKeyUps() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let delegate = TextMouthSceneDelegate()
        let window = MagicTapWindow(windowScene: scene)
        delegate.window = window
        // Keep this simulated interruption out of the host's announcement queue.
        let results = VoiceOverAnnouncer.results
        VoiceOverAnnouncer.results = AnnouncementResults()
        defer { VoiceOverAnnouncer.results = results }

        XCTAssertTrue(window.permits(.keyboardT, flags: [.command, .shift], at: 1))
        XCTAssertTrue(window.permits(.keyboardEscape, flags: [], at: 2))
        XCTAssertFalse(window.permits(.keyboardEscape, flags: [], at: 3))
        delegate.sceneWillResignActive(scene)
        XCTAssertTrue(window.permits(.keyboardEscape, flags: [], at: 4))
        XCTAssertTrue(window.permits(.keyboardT, flags: [.command, .shift], at: 5))
    }

    /// Command-Slash opens its list while the key is still down, and the
    /// list can keep the release from the window. The key then stayed
    /// taken, and the next Command-Slash counted as a repeat and did
    /// nothing (B168). The application shows the window each release
    /// before UIKit delivers it, which must be enough to free the key.
    func testAReleaseThatOnlyTheApplicationSeesFreesTheKey() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = MagicTapWindow(windowScene: scene)
        let first = CommandSlash(.began, at: 1)
        _ = window.beforeKeyDispatch(first.event)
        XCTAssertTrue(window.permits(first))
        let second = CommandSlash(.began, at: 4)
        XCTAssertFalse(window.permits(second), "No release was seen, and yet the key is free")

        // The release reaches the application alone. Nothing calls the window's pressesEnded.
        _ = window.beforeKeyDispatch(CommandSlash(.ended, at: 1.1).event)
        _ = window.beforeKeyDispatch(second.event)
        XCTAssertTrue(window.permits(second), "The second press still counts as a repeat of the first")
    }

    /// One stage of a hardware press of Command-Slash, as the application
    /// gets it from UIKit, which has not given it a window yet.
    private final class CommandSlash: UIPress {
        /// The key, held with Command.
        private final class Slash: UIKey {
            override var keyCode: UIKeyboardHIDUsage { .keyboardSlash }
            override var modifierFlags: UIKeyModifierFlags { .command }
            override var characters: String { "/" }
            override var charactersIgnoringModifiers: String { "/" }
        }

        /// The event that brings this one press.
        private final class Event: UIPressesEvent {
            private let press: UIPress
            override var allPresses: Set<UIPress> { [press] }

            /// Holds `press`, as UIKit's event holds its presses.
            init(_ press: UIPress) {
                self.press = press
                super.init()
            }
        }

        private let stage: UIPress.Phase
        private let time: TimeInterval
        private let slash: UIKey
        override var phase: UIPress.Phase { stage }
        override var timestamp: TimeInterval { time }
        override var key: UIKey? { slash }

        /// The key going down or coming up at `time`, in seconds.
        @MainActor init(_ stage: UIPress.Phase, at time: TimeInterval) {
            self.stage = stage
            self.time = time
            slash = Slash()
            super.init()
        }

        /// What `PhoneApplication.sendEvent` would be given for it.
        @MainActor var event: UIPressesEvent { Event(self) }
    }

    /// UIKit can omit the flags on a key even when the app saw the
    /// modifier go down. Wait for its release before treating Escape as bare.
    func testObservedModifiersBlockEscapeEvenWithEmptyFlags() {
        for modifier: UIKeyboardHIDUsage in [.keyboardLeftGUI, .keyboardRightGUI, .keyboardLeftShift, .keyboardRightShift,
                                             .keyboardLeftControl, .keyboardRightControl, .keyboardLeftAlt, .keyboardRightAlt,
                                             .keyboardCapsLock] {
            var keys = PhoneKeyPresses()
            keys.observe(modifier, phase: .began, flags: [], at: 1)
            XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: []), "Still holding \(modifier)")
            keys.observe(modifier, phase: .ended, flags: [], at: 2)
            XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: []))
            XCTAssertTrue(keys.take(.keyboardEscape, flags: [], at: 3))
        }
    }

    /// Only a new, unmodified Escape may reach a sheet. A repeat can
    /// never remove its parent, even if the first press closed the child.
    func testSheetEscapeLeavesOtherKeysAndModifiersAlone() {
        var keys = PhoneKeyPresses()
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: []))
        XCTAssertFalse(keys.isSheetEscape(.keyboardReturnOrEnter, flags: []))
        for flag: UIKeyModifierFlags in [.alphaShift, .control, .alternate, .command, .shift, [.command, .shift], [.control, .alternate]] {
            XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flag))
        }
        XCTAssertTrue(keys.take(.keyboardEscape, flags: [], at: 1))
        XCTAssertFalse(keys.take(.keyboardEscape, flags: [], at: 2))
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 3)
        XCTAssertTrue(keys.take(.keyboardEscape, flags: [], at: 4))
    }

    /// Replay run 50818926545. The system released Shift and Command,
    /// but UIKit sent their flags again on Escape, with no modifier
    /// presses in the app. Only the new sheet can use this one press.
    func testEscapeAfterCommandShiftTWhenUIKitRepeatsBothFlags() {
        let sheet = UIViewController()
        var keys = PhoneKeyPresses()
        let flags: UIKeyModifierFlags = [.command, .shift]
        keys.observe(.keyboardT, phase: .began, flags: flags, at: 1)
        XCTAssertTrue(keys.take(.keyboardT, flags: flags, at: 1))
        keys.handledShortcut(.keyboardT, flags: flags, openingSheet: true)
        keys.sheetAppeared(sheet)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false), "T is still down")
        keys.observe(.keyboardT, phase: .ended, flags: flags, at: 1.8)
        keys.observe(.keyboardEscape, phase: .began, flags: flags, at: 5.7)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags), "The original screen cannot use this")
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: false))
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: true))
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
        XCTAssertTrue(keys.take(.keyboardEscape, flags: flags, at: 5.7))
        XCTAssertFalse(keys.take(.keyboardEscape, flags: flags, at: 5.7))
        keys.observe(.keyboardEscape, phase: .ended, flags: flags, at: 5.8)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
    }

    /// Command-F can open Search. A keystroke in a field or an unused
    /// Command-F has no right to change the meaning of Command-Escape.
    func testOnlyAHandledCommandCanLeaveItsFlagsOnTheNextEscape() {
        let sheet = UIViewController()
        var keys = PhoneKeyPresses()
        keys.observe(.keyboardF, phase: .began, flags: .command, at: 1)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 2)
        keys.sheetAppeared(sheet)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: false))
        keys.observe(.keyboardF, phase: .began, flags: .command, at: 3)
        keys.handledShortcut(.keyboardF, flags: .command, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 4)
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: false))
    }

    /// A scrub need not send the window a touch. The same presenter
    /// showing a different sheet cannot lend it the previous shortcut.
    func testShortcutBelongsOnlyToTheSheetItOpened() {
        var keys = PhoneKeyPresses()
        let first = UIViewController()
        let next = UIViewController()
        keys.observe(.keyboardF, phase: .began, flags: .command, at: 1)
        keys.handledShortcut(.keyboardF, flags: .command, openingSheet: true)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 2)
        keys.sheetAppeared(first)
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: first, modifierDown: false))
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: next, modifierDown: false))
        keys.sheetAppeared(next)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: next, modifierDown: false))
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: first, modifierDown: false))
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: []))
    }

    /// Releasing the original sheet cannot turn its weak reference
    /// back into a request to use the next one.
    func testReleasedSheetCannotLendItsShortcutToAnotherPresentation() {
        var keys = PhoneKeyPresses()
        keys.handledShortcut(.keyboardF, flags: .command, openingSheet: true)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 1)
        weak var original: UIViewController?
        autoreleasepool {
            let sheet = UIViewController()
            original = sheet
            keys.sheetAppeared(sheet)
        }
        XCTAssertNil(original, "An opening shortcut kept its sheet alive")
        let later = UIViewController()
        keys.sheetAppeared(later)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: later, modifierDown: false))
    }

    /// Command-I first shows Loading and then the book's fields. Both
    /// have their own Cancel action in the same presented controller.
    func testReplacingLoadingWithBookInformationKeepsTheOriginalShortcut() {
        var keys = PhoneKeyPresses()
        let sheet = UIViewController()
        let loading = UUID()
        let fields = UUID()
        keys.observe(.keyboardI, phase: .began, flags: .command, at: 1)
        keys.handledShortcut(.keyboardI, flags: .command, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardI, phase: .ended, flags: .command, at: 2)
        keys.sheetDisappeared(loading)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardEscape, phase: .began, flags: .command, at: 3)
        XCTAssertTrue(keys.routesEscape(to: fields, flags: .command, directlyPresented: sheet, modifierDown: false))
        XCTAssertFalse(keys.targets(loading))
    }

    /// A command that did something else must not arm a future sheet.
    func testHandledCommandWithoutASheetLeavesNoFlags() {
        var keys = PhoneKeyPresses()
        keys.observe(.keyboardB, phase: .began, flags: .command, at: 1)
        keys.handledShortcut(.keyboardB, flags: .command, openingSheet: false)
        keys.observe(.keyboardB, phase: .ended, flags: .command, at: 2)
        let sheet = UIViewController()
        keys.sheetAppeared(sheet)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: false))
    }

    /// Only a modifier the keyboard reports down keeps the carried flags;
    /// with no report, the other evidence decides. Query hardware only when
    /// all the other evidence points to stale flags.
    func testOnlyAReportedModifierKeepsTheCarriedFlags() {
        XCTAssertNil(MagicTapWindow.modifierDown { _ in nil })
        XCTAssertNil(MagicTapWindow.modifierDown { $0 == .rightGUI ? nil : false })
        XCTAssertEqual(MagicTapWindow.modifierDown { $0 == .rightShift }, true)
        XCTAssertEqual(MagicTapWindow.modifierDown { $0 == .rightShift ? true : nil }, true,
                       "A key reported down counts even when another one can't be read")
        XCTAssertEqual(MagicTapWindow.modifierDown { _ in false }, false)

        var keys = PhoneKeyPresses()
        let sheet = UIViewController()
        keys.observe(.keyboardF, phase: .began, flags: .command, at: 1)
        keys.handledShortcut(.keyboardF, flags: .command, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardF, phase: .ended, flags: .command, at: 2)
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet),
                      "With no keyboard report, the released shortcut's own sheet takes Escape")
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: true),
                       "A modifier the keyboard reports down keeps the flags")

        // Count the lazy reads without connecting to a keyboard.
        var reads = 0
        func released() -> Bool {
            reads += 1
            return false
        }
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: [], onNewSheet: sheet, modifierDown: released()))
        XCTAssertFalse(keys.isSheetEscape(.keyboardT, flags: .command, onNewSheet: sheet, modifierDown: released()))
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .shift, onNewSheet: sheet, modifierDown: released()))
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: UIViewController(), modifierDown: released()))
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: .command, onNewSheet: sheet, modifierDown: released()))
        XCTAssertEqual(reads, 1)
    }

    /// An actual modifier, an intervening press or a cancelled shortcut
    /// cannot turn a modified Escape into a dismissal. VoiceOver's flags
    /// are never candidates, even when the system reports no physical key.
    func testHeldAndUnrelatedModifiersNeverCountAsReleased() {
        let sheet = UIViewController()
        let flags: UIKeyModifierFlags = [.command, .shift]
        var keys = PhoneKeyPresses()
        keys.observe(.keyboardLeftShift, phase: .began, flags: .shift, at: 1)
        keys.observe(.keyboardH, phase: .began, flags: flags, at: 2)
        keys.handledShortcut(.keyboardH, flags: flags, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardH, phase: .ended, flags: flags, at: 3)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
        keys.observe(.keyboardLeftShift, phase: .ended, flags: [], at: 4)
        XCTAssertTrue(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
        keys.observe(.keyboardB, phase: .began, flags: [], at: 5)
        keys.observe(.keyboardB, phase: .ended, flags: [], at: 6)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
        keys.observe(.keyboardT, phase: .began, flags: flags, at: 7)
        keys.handledShortcut(.keyboardT, flags: flags, openingSheet: true)
        keys.sheetAppeared(sheet)
        keys.observe(.keyboardT, phase: .cancelled, flags: flags, at: 8)
        XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: flags, onNewSheet: sheet, modifierDown: false))
        for other: UIKeyModifierFlags in [.alphaShift, .control, .alternate, [.control, .alternate], [.command, .control]] {
            keys.observe(.keyboardT, phase: .began, flags: other, at: 9)
            keys.handledShortcut(.keyboardT, flags: other, openingSheet: true)
            keys.sheetAppeared(sheet)
            keys.observe(.keyboardT, phase: .ended, flags: other, at: 10)
            XCTAssertFalse(keys.isSheetEscape(.keyboardEscape, flags: other, onNewSheet: sheet, modifierDown: false))
        }
    }

    /// UIKit can send a bare Escape just after releasing Control and
    /// Option. Even if a field keeps the down, the fallback must refuse
    /// it for 150 ms and must never answer a repeat of that same press.
    func testEscapeAfterVoiceOverReleasesBothModifiers() {
        var keys = PhoneKeyPresses()
        keys.observe(.keyboardLeftControl, phase: .began, flags: .control, at: 1)
        keys.observe(.keyboardRightAlt, phase: .began, flags: [.control, .alternate], at: 1.1)
        keys.observe(.keyboardRightAlt, phase: .ended, flags: .control, at: 2)
        keys.observe(.keyboardLeftControl, phase: .ended, flags: [], at: 2.01)
        XCTAssertFalse(keys.take(.keyboardEscape, flags: [], at: 2.149))
        XCTAssertFalse(keys.take(.keyboardEscape, flags: [], at: 2.3))
        keys.observe(.keyboardEscape, phase: .ended, flags: [], at: 2.4)
        XCTAssertTrue(keys.take(.keyboardEscape, flags: [], at: 2.5))
        XCTAssertFalse(keys.take(.keyboardEscape, flags: [], at: 2.5), "The fallback repeated the window's action")
    }

    /// A SwiftUI button must not take the same Escape a second time.
    /// Command-Period stays available. During a rename it belongs only
    /// to Cancel, so it cannot also close the marker list.
    func testCancelButtonsLeaveEscapeToTheWindow() {
        let alternate = KeyboardShortcut(".", modifiers: .command)
        XCTAssertEqual(KeyboardShortcut.phoneCancelButton, alternate)
        XCTAssertNotEqual(KeyboardShortcut.phoneCancelButton, .cancelAction)
        XCTAssertNil(AudioEditorMarkersSheet.closeShortcut(whileRenaming: true))
        XCTAssertEqual(AudioEditorMarkersSheet.closeShortcut(whileRenaming: false), alternate)
    }

    /// The Mac's Clear Selection must not advertise or record the
    /// iPhone editor's Close key. Other bindings remain available.
    func testEscapeIsReservedEvenInTheAudioEditor() {
        let action = ShortcutAction.editorClearSelection
        // A modified or system-owned Escape must not even enter the
        // dispatcher's waiting state and trigger a previous single press.
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "escape")))
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "escape", command: true)))
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "escape"), for: action, scope: action.defaultScope))
        XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "k", command: true), for: action, scope: action.defaultScope))
    }

    /// Help has a dedicated chord that cannot be stolen by a recorded key.
    func testHelpRequiresExplicitCommand() {
        XCTAssertEqual(PhoneShortcuts.help, KeyBinding(key: "/", command: true))
        XCTAssertFalse(PhoneShortcuts.admits(PhoneShortcuts.help))
        XCTAssertFalse(PhoneShortcuts.admits(PhoneShortcuts.help.asDoublePress(true)))
        XCTAssertNil(KeyBinding.phoneKey(.keyboardLeftGUI, characters: "", flags: [.command]))
    }

    /// Neither editing nor a persisted change can ride a stray bare key.
    /// Reset and relaunch must apply the same rule as the recorder.
    func testChangingDataRequiresAChord() {
        for action: ShortcutAction in [.removeFromLibrary, .removeFromReadingList, .addBookmark,
                                      .cycleForwardNavigationUnit, .editorTrimToSelection,
                                      .editorPunchIn, .editorCut, .editorAddMarker, .editorSave] {
            XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "t"), for: action, scope: action.defaultScope))
            XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "t", command: true), for: action, scope: action.defaultScope))
        }
        let store = makeSandboxedPreferences("PhoneSafeKeys")
        let manager = KeyboardShortcutManager(userDefaults: store)
        XCTAssertEqual(manager.bindingsFor(.editorCut), [KeyBinding(key: "x", command: true)])
        XCTAssertTrue(manager.bindingsFor(.editorPunchIn).isEmpty)
        let chord = KeyBinding(key: "r", control: true)
        XCTAssertNil(manager.addBinding(chord, to: .editorPunchIn))
        XCTAssertEqual(KeyboardShortcutManager(userDefaults: store).bindingsFor(.editorPunchIn), [chord])
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "j"), for: .speakInfo, scope: .library))
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "tab"), for: .skipForward, scope: .reader))
    }

    /// Test the editor through the same registration as the window. Its
    /// button groups define the commands, and edits take effect while open.
    func testEditorUsesCurrentKeys() {
        let screen = PhoneShortcuts(kind: .audioEditor, actions: PhoneShortcuts.editor,
                                    available: { true }, handler: { _ in nil })
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("EditorKeys"))
        let offered = Set(PhoneAudioEditorButtons.commandLists.flatMap(\.actions))
        XCTAssertEqual(screen.actions, offered)
        let original = screen.entries(manager)
        XCTAssertTrue(original.contains { $0.0 == .editorPlayPause && $0.1.key == "space" })
        XCTAssertFalse(original.contains { $0.0 == .editorPunchIn })
        let twice = KeyBinding(key: "j", isDoublePress: true)
        XCTAssertNil(manager.addBinding(twice, to: .editorSkipBackLong))
        XCTAssertTrue(screen.entries(manager).contains { $0.0 == .editorSkipBackLong && $0.1 == twice })
    }

    /// A Pause scheduled just before Stop must never start a new take.
    func testRecordingKeysAfterStop() {
        let ready = PhoneShortcuts.recording.filter {
            PhoneRecordSheet.enabled($0, onScreen: true, canRecord: true, canPause: false, canStop: false, canMark: false)
        }
        XCTAssertEqual(ready, [.recordingRecord])
        XCTAssertFalse(PhoneRecordSheet.enabled(.recordingRecord, onScreen: false, canRecord: true,
                                                canPause: false, canStop: false, canMark: false))
        let taking = PhoneShortcuts.recording.filter {
            PhoneRecordSheet.enabled($0, onScreen: true, canRecord: false, canPause: true, canStop: true, canMark: false)
        }
        XCTAssertEqual(taking, [.recordingPauseOrResume, .recordingStop])
    }

    /// Folder Settings addresses the open folder even while reading a
    /// child row. A feed book can be moved from either of its two screens.
    func testShownFolderAndReaderMenu() {
        XCTAssertTrue(PhoneShortcuts.library.contains(.folderOrFeedSettings))
        XCTAssertNil(PhoneShortcuts.rowActions[.folderOrFeedSettings])
        let id = UUID()
        XCTAssertEqual(PhoneShortcuts.rowChoice(.showBookInfo, on: .folder(id)) { _ in nil }, .spokenInfo(.full))
        XCTAssertEqual(PhoneShortcuts.rowChoice(.showBookInfo, on: .folder(id)) { _ in id }, .folderSettings)
        XCTAssertEqual(PhoneShortcuts.rowChoice(.showBookInfo, on: .feed(id)) { _ in nil }, .feed(.feedInfo))
        XCTAssertEqual(PhoneShortcuts.bookCommands[.moveToLibrary], .moveToLibrary)
        XCTAssertTrue(PhoneShortcuts.reader.contains(.moveToLibrary))
        XCTAssertTrue(PhoneShortcuts.library.contains(.moveToLibrary))
    }

    /// A missed continuation disarms the earlier match. A leading
    /// article may still continue, and a bare Space needs no index.
    func testLargeListAndFailedContinuation() {
        var nav = PhoneTitleNavigation()
        let french = PhoneRowID.book(UUID())
        let other = PhoneRowID.book(UUID())
        var books = (1...1998).map { TypedRow(id: PhoneRowID.book(UUID()), name: "Book \($0)") }
        books.append(TypedRow(id: french, title: "The Étude", language: nil))
        books.append(TypedRow(id: other, name: "東京"))
        var builds = 0
        // Reuse the list through several separate searches.
        func type(_ text: String, _ time: Double) -> Bool {
            nav.type(text, at: time, revision: 1, selection: nil, articles: .ignoredWhenTyping) {
                builds += 1
                return books
            }
        }
        XCTAssertFalse(type(" ", 0))
        XCTAssertEqual(builds, 0)
        XCTAssertTrue(type("the", 1))
        XCTAssertFalse(nav.shouldSayNoMatch)
        XCTAssertTrue(type(" ", 1.2))
        XCTAssertTrue(type("e", 1.4))
        XCTAssertEqual(nav.reached, french)
        XCTAssertTrue(type("x", 1.5))
        XCTAssertNil(nav.reached)
        XCTAssertTrue(nav.missed)
        XCTAssertTrue(nav.shouldSayNoMatch)
        XCTAssertTrue(type("東", 4))
        XCTAssertEqual(nav.reached, other)
        XCTAssertEqual(builds, 1)
    }

    /// Building the first screen must not read either focus value. Once
    /// typing starts, even a miss must notice a later move to another row.
    func testTitleTypingObservesFocusOnlyAfterAKey() {
        var navigation = PhoneTitleNavigation()
        var reads = 0
        let row = PhoneRowID.book(UUID())
        // Count reads without involving SwiftUI or a live accessibility service.
        func readFocus() -> PhoneTitleNavigation.Focus {
            reads += 1
            return .init(inSearchField: false, target: .row(row))
        }
        XCTAssertNil(navigation.observedFocus(readFocus))
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(navigation.type("z", at: 1, revision: 1, selection: row, articles: .partOfTitle) {
            [TypedRow(id: row, name: "Book")]
        })
        XCTAssertTrue(navigation.missed)
        let initial = navigation.observedFocus(readFocus)
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(navigation.shouldEnd(from: nil, to: initial, scrolling: false))
        let moved = PhoneTitleNavigation.Focus(inSearchField: false, target: .sort)
        XCTAssertTrue(navigation.shouldEnd(from: initial, to: moved, scrolling: false))
        navigation = PhoneTitleNavigation()
        XCTAssertNil(navigation.observedFocus(readFocus))
        XCTAssertEqual(reads, 1)
    }

    /// Let VoiceOver leave the old row and land on the match. Moving on
    /// from that row or entering the search field ends title navigation.
    func testTitleTypingSurvivesItsOwnScroll() {
        var navigation = PhoneTitleNavigation()
        let row = PhoneRowID.book(UUID())
        XCTAssertTrue(navigation.type("b", at: 1, revision: 1, selection: nil, articles: .partOfTitle) {
            [TypedRow(id: row, name: "Book")]
        })
        let before = PhoneTitleNavigation.Focus(inSearchField: false, target: .continueRow)
        let between = PhoneTitleNavigation.Focus(inSearchField: false, target: nil)
        let match = PhoneTitleNavigation.Focus(inSearchField: false, target: .row(row))
        let field = PhoneTitleNavigation.Focus(inSearchField: true, target: .row(row))
        XCTAssertFalse(navigation.shouldEnd(from: nil, to: before, scrolling: true))
        XCTAssertFalse(navigation.shouldEnd(from: before, to: between, scrolling: true))
        XCTAssertFalse(navigation.shouldEnd(from: between, to: match, scrolling: false))
        XCTAssertTrue(navigation.shouldEnd(from: match, to: between, scrolling: false))
        XCTAssertTrue(navigation.shouldEnd(from: match, to: before, scrolling: false))
        XCTAssertTrue(navigation.shouldEnd(from: match, to: field, scrolling: true))
    }

    /// After a return the focus state can name the row left last while
    /// VoiceOver stands on Back, the title or a heading (B104). No key may
    /// act on that row: Command-Delete would ask about a book the listener
    /// isn't on, or delete it without asking.
    func testNoKeyActsOnARowThatVoiceOverIsNotOn() {
        let left = PhoneRowID.book(UUID())
        let typed = PhoneRowID.book(UUID())
        let bar = UINavigationBar()
        let list = UIView()
        // An accessibility element doesn't keep its container alive.
        defer { withExtendedLifetime((bar, list)) {} }
        let back = UIAccessibilityElement(accessibilityContainer: bar)
        let heading = UIAccessibilityElement(accessibilityContainer: list)
        heading.accessibilityTraits = .header
        let row = UIAccessibilityElement(accessibilityContainer: list)
        var navigation = PhoneTitleNavigation()
        XCTAssertEqual(navigation.row(focus: .row(left), voiceOverOn: row), left)
        XCTAssertEqual(navigation.row(focus: .row(left), voiceOverOn: nil), left, "UIKit names no element, so the focus state decides")
        XCTAssertNil(navigation.row(focus: .row(left), voiceOverOn: back), "VoiceOver is on Back")
        XCTAssertNil(navigation.row(focus: .row(left), voiceOverOn: heading), "VoiceOver is on a heading")
        XCTAssertNil(navigation.row(focus: .continueRow, voiceOverOn: row))

        // A title just typed has its row at once, before VoiceOver has followed the scroll. A miss has none.
        func type(_ character: String) -> Bool {
            navigation.type(character, at: 1, revision: 1, selection: nil, articles: .partOfTitle) { [TypedRow(id: typed, name: "Book")] }
        }
        XCTAssertTrue(type("b"))
        XCTAssertEqual(navigation.row(focus: .row(left), voiceOverOn: back), typed)
        XCTAssertTrue(type("z"))
        XCTAssertNil(navigation.row(focus: .row(left), voiceOverOn: row), "“bz” begins no title")
    }

    /// Installing and refreshing the bridge before a key press must leave
    /// the Library's focus alone, even if checking availability would read it.
    func testIdleShortcutHostSkipsAvailabilityCheck() {
        let host = PhoneShortcutHost()
        var checks = 0
        let shortcuts = PhoneShortcuts(kind: .library, actions: [], available: {
            checks += 1
            return true
        }, handler: { _ in nil })
        host.shortcuts = shortcuts
        host.shortcuts = shortcuts
        XCTAssertEqual(checks, 0)
    }

    /// A waiting action cannot transfer to another row, replacement
    /// list or batch of checked books, even within a single window.
    func testDelayedCommandKeepsOriginalTarget() {
        let row = PhoneRowID.book(UUID())
        var target = PhoneShortcuts.Target.library(row, nil, 1)
        let original = target
        var count = 0
        let screen = PhoneShortcuts(kind: .library, actions: [.showBookInfo], available: { true },
                                    target: { target }, handler: { _ in { count += 1 } })
        let trigger = ShortcutPressDispatcher.Trigger(action: .showBookInfo, binding: KeyBinding(key: "i", command: true),
                                                      shiftHeld: false, window: nil)
        screen.run(trigger, for: original)
        XCTAssertEqual(count, 1)
        target = .library(.book(UUID()), nil, 1)
        screen.run(trigger, for: original)
        target = .library(row, [UUID()], 1)
        screen.run(trigger, for: original)
        target = .library(row, nil, 2)
        screen.run(trigger, for: original)
        XCTAssertEqual(count, 1)
    }

    /// A keyboard-opened sheet remembers the actual opener once. No
    /// accessibility service or live window participates in this test.
    func testKeyboardSheetReturn() {
        let element = NSObject()
        let request = PhoneShortcutReturn(element)
        XCTAssertTrue(request.destination(current: nil) === element)
        XCTAssertNil(request.destination(current: nil))
        XCTAssertNil(PhoneShortcutReturn(element).destination(current: element))
        XCTAssertNil(PhoneShortcutReturn(nil).destination(current: element))
        let detached = UIView()
        XCTAssertNil(PhoneShortcutReturn(detached).destination(current: nil))
    }

    /// Recording finishes with a press count. Neither a second Tab
    /// nor a scope change may silently remove the assigned shortcut.
    func testRefuseUnusableEdits() {
        let tab = KeyBinding(key: "tab", control: true)
        let move = ShortcutAction.moveBetweenContentAndControls
        XCTAssertNil(PhoneShortcuts.recordingRefusal(tab, for: move, scope: .reader))
        XCTAssertTrue(PhoneShortcuts.recordingRefusal(tab.asDoublePress(true), for: move,
                                                       scope: .reader)?.contains(move.title) == true)
        XCTAssertEqual(PhoneShortcuts.recordingRefusal(KeyBinding(key: "j"), for: .speakInfo, scope: .library),
                       ShortcutsSettingsWording.letterNavigationNote)
        XCTAssertEqual(PhoneShortcuts.recordingRefusal(PhoneShortcuts.help, for: move, scope: .reader),
                       PhoneShortcutWording.helpKey)
    }

    /// A scrolling Library must release its pending focus before help
    /// appears. A covered list is left entirely alone.
    func testHelpEndsPendingTitleFocus() {
        var active = true
        var cancelled = false
        var presentations = 0
        let screen = PhoneShortcuts(kind: .library, actions: [], available: { active },
                                    endTyping: { cancelled = true }, handler: { _ in nil })
        screen.presentHelp {
            XCTAssertTrue(cancelled)
            presentations += 1
        }
        active = false
        cancelled = false
        screen.presentHelp { presentations += 1 }
        XCTAssertFalse(cancelled)
        XCTAssertEqual(presentations, 1)
    }

    /// In a layout of another script, a key no shortcut has is tried as the
    /// Latin key at its place, and one of the listener's own goes first (B242).
    func testAKeyOfAnotherScriptIsTriedAsTheLatinKeyAtItsPlace() throws {
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboardA), "a")
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboardJ), "j")
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboardZ), "z")
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboard1), "1")
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboard0), "0")
        XCTAssertEqual(KeyBinding.latinKey(at: .keyboardComma), ",")
        XCTAssertNil(KeyBinding.latinKey(at: .keyboardF1))

        let russian = try XCTUnwrap(KeyBinding.phoneKey(.keyboardJ, characters: "о", flags: []))
        var bindings = ShortcutAction.defaultBindings
        let index = ShortcutPressDispatcher.Index(bindings)
        XCTAssertEqual(index.stroke(matching: russian, latin: { "j" }, in: .reader), KeyBinding(key: "j"))
        XCTAssertEqual(index.stroke(matching: KeyBinding(key: "h"), latin: { "j" }, in: .reader), KeyBinding(key: "h"))
        bindings[.nextBookmark] = [russian]
        XCTAssertEqual(ShortcutPressDispatcher.Index(bindings).stroke(matching: russian, latin: { "j" }, in: .reader), russian)
    }

    /// The shifted character, not the physical US key position, gives
    /// Command-Plus its meaning. Shift alone must not invent a plus.
    func testShiftedPlusUsesReaderSpeedBinding() throws {
        let plus = try XCTUnwrap(KeyBinding.phoneKey(.keyboardEqualSign, characters: "=", flags: [.command, .shift],
                                                      modified: "+"))
        XCTAssertEqual(plus, KeyBinding(key: "+", command: true, shift: true))
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardEqualSign, characters: "=", flags: [.command, .shift],
                                           modified: "*")?.key, "=")
        var actions: [ShortcutAction] = []
        let dispatcher = ShortcutPressDispatcher(bindings: ShortcutAction.defaultBindings, doublePressTime: { 0.5 }) {
            actions.append($0.action)
        }
        dispatcher.handle(.init(stroke: plus, time: 1, window: nil, kind: .reader,
                                textInputIsFocused: false, isRepeat: false))
        XCTAssertEqual(actions, [.increaseSpeed])
    }

    /// With Command held, iOS 27.2 names the shifted key "=" as well, and it is Plus all the same (B335). The key of the
    /// Czech layout that has "%" above its "=" is not, nor is "=" without Shift. A shortcut that an older version recorded
    /// under the wrong name keeps its key.
    func testShiftedEqualsIsPlusWhileCommandHidesIt() throws {
        for modified in ["=", ""] {
            let plus = try XCTUnwrap(KeyBinding.phoneKey(.keyboardEqualSign, characters: "=", flags: [.command, .shift], modified: modified))
            XCTAssertEqual(plus, KeyBinding(key: "+", command: true, shift: true))
            XCTAssertEqual(plus.olderPhoneRecording, KeyBinding(key: "=", command: true, shift: true))
        }
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardHyphen, characters: "=", flags: [.command, .shift], modified: "=")?.key, "=")
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardEqualSign, characters: "=", flags: .command, modified: "=")?.key, "=")
        XCTAssertNil(KeyBinding(key: "+", command: true).olderPhoneRecording)
        XCTAssertNil(KeyBinding(key: "k", command: true, shift: true).olderPhoneRecording)
    }

    /// Every Works in choice survives a read from the shortcut store.
    func testWorksInChoicesAreSaved() {
        let store = makeSandboxedPreferences("PhoneWorksIn")
        let manager = KeyboardShortcutManager(userDefaults: store)
        let scopes = PhoneShortcuts.scopes(for: .speakInfo)
        XCTAssertEqual(scopes.map(\.title), ["Every window", "Library windows", "Reader windows"])
        for scope in scopes.reversed() {
            manager.setScope(scope, for: .speakInfo)
            XCTAssertEqual(KeyboardShortcutManager.editsPreference.read(from: store).scope(of: .speakInfo), scope)
        }
    }

    /// A Mac-only choice of screen cannot leave a working-looking key
    /// that the listener must delete to recover.
    func testImportedScopeRepair() throws {
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("PhoneScopeRepair"))
        let key = KeyBinding(key: "q")
        XCTAssertNil(manager.updateBindings(for: .whereAmI, to: [key]))
        manager.setScope(.library, for: .whereAmI)
        XCTAssertTrue(manager.bindingsFor(.whereAmI).isEmpty)
        let repair = try XCTUnwrap(PhoneShortcuts.repairScope(for: .whereAmI, current: manager.scope(of: .whereAmI)))
        XCTAssertEqual(repair, .reader)
        manager.setScope(repair, for: .whereAmI)
        XCTAssertEqual(manager.bindingsFor(.whereAmI), [key])
        XCTAssertNil(PhoneShortcuts.repairScope(for: .speakInfo, current: .library))
        XCTAssertEqual(PhoneShortcuts.repairScope(for: .newFromText, current: .reader), .library)
    }

    /// A sheet over the reader takes the commands the Mac's sheets take
    /// (FU89): none that plays the book, moves in it or leaves it for
    /// another, whatever key the listener gives it. A sheet over the Library
    /// takes the app's own commands alone.
    func testASheetTakesTheMacsKeys() {
        let sheet = PhoneShortcuts(kind: .readerSheet, actions: PhoneShortcuts.reader, available: { true }, handler: { _ in nil })
        XCTAssertEqual(Set(sheet.entries(bindings: ShortcutAction.defaultBindings).map(\.0)), [
            .increaseSpeed, .decreaseSpeed, .addBookmark, .whereAmI, .whereAmIFull, .speakInfo, .speakFullInfo,
            .showBookmarkList, .showHeadingList, .showSleepTimer, .searchInBook, .showBookInfo,
            .restartSleepTimer, .copyReadingPosition, .goToLibrary, .syncNow
        ])
        let chosen = [KeyBinding(key: "9", command: true)]
        for action in PhoneShortcuts.reader {
            XCTAssertEqual(sheet.entries(bindings: [action: chosen]).isEmpty, action.needsTheOpenBook, action.rawValue)
        }
        XCTAssertTrue(PhoneShortcuts.appWide.isDisjoint(with: ShortcutAction.allCases.filter(\.needsTheOpenBook)))
        XCTAssertTrue(PhoneShortcuts.appWide.isSubset(of: PhoneShortcuts.library))
    }

    /// Space presses what VoiceOver is on in any sheet: in its bar too, which
    /// may lie outside the sheet's own view, and over an editor that fills
    /// the screen, where the reader's keys have no place. It never reaches
    /// what the sheet covers, nor sends what a field holds, and an alert keeps
    /// the key.
    func testSpacePressesOnlyWhatIsInTheSheetInFront() throws {
        let screen = UIViewController(), editor = UIViewController(), sheet = UIViewController()
        let window = try keyWindow(showing: screen)
        var presses = 0
        /// A button in `view` that counts its presses.
        func button(in view: UIView?) -> UIButton {
            let button = UIButton(primaryAction: UIAction(title: "Done") { _ in presses += 1 })
            view?.addSubview(button)
            return button
        }
        /// Shows `next` over `last` in the way `style`, and waits for it.
        func show(_ next: UIViewController, over last: UIViewController, as style: UIModalPresentationStyle) {
            next.modalPresentationStyle = style
            next.view.addSubview(PhoneSheetEscapeHost())
            last.present(next, animated: false)
            XCTAssertTrue(runMainLoop(for: 10) { next.view.belongsToFrontScreen }, "Nothing came up")
        }

        XCTAssertFalse(window.pressVoiceOversElement(button(in: screen.view)), "Space is Play's in the reader")
        show(editor, over: screen, as: .fullScreen)
        show(sheet, over: editor, as: .pageSheet)
        XCTAssertNil(window.sheetInFront, "The screen under the editor lends its keys to the editor's sheet")
        XCTAssertTrue(window.pressVoiceOversElement(button(in: editor.view)))
        XCTAssertEqual(presses, 0, "Space pressed what the sheet covers")
        let inSheet = button(in: sheet.view)
        XCTAssertTrue(window.pressVoiceOversElement(inSheet))
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(window.pressVoiceOversElement(button(in: sheet.presentationController?.containerView)))
        XCTAssertEqual(presses, 2, "Space did nothing on a button in the sheet's bar")
        let field = UITextField(frame: .zero, primaryAction: UIAction { _ in presses += 1 })
        sheet.view.addSubview(field)
        XCTAssertTrue(window.pressVoiceOversElement(field))
        XCTAssertEqual(presses, 2, "Space was Return in a field that isn't being typed in")

        let alert = UIAlertController(title: "Discard?", message: nil, preferredStyle: .alert)
        sheet.present(alert, animated: false)
        XCTAssertTrue(runMainLoop(for: 10) { alert.view.belongsToFrontScreen }, "No alert came up")
        XCTAssertFalse(window.pressVoiceOversElement(inSheet), "The alert lost its Space")
        XCTAssertEqual(presses, 2)
    }

    /// Keep the reader's sheets on their own controls and the Library's
    /// selection commands on the row's rotor. Never dispatch through both.
    func testScreensAndControls() {
        XCTAssertEqual(PhoneShortcuts.controls[.addBookmark], .addBookmark)
        XCTAssertEqual(PhoneShortcuts.controls[.showHeadingList], .headings)
        // Go Back is the reader's Return button, and in the Library it leaves a folder (FR122).
        XCTAssertEqual(PhoneShortcuts.controls[.goBack], .returnToPlace)
        XCTAssertEqual(PhoneShortcuts.scopes(for: .goBack), [.app, .library, .reader])
        XCTAssertEqual(PhoneShortcuts.rowActions[.removeFromLibrary], .remove)
        XCTAssertTrue(PhoneShortcuts.recording.isDisjoint(with: PhoneShortcuts.reader))
        XCTAssertFalse(PhoneShortcuts.library.contains(.showSleepTimer))
        // Headings has one key of its own, which can be changed but works nowhere else (FR119).
        XCTAssertEqual(PhoneShortcuts.headings, [.goToCurrentHeading])
        XCTAssertFalse(PhoneShortcuts.reader.union(PhoneShortcuts.library).contains(.goToCurrentHeading))
        XCTAssertTrue(PhoneShortcutSettings.actions.contains(.goToCurrentHeading))
        XCTAssertTrue(PhoneShortcuts.scopes(for: .goToCurrentHeading).isEmpty)
        XCTAssertEqual(PhoneShortcuts.scopes(for: .speakInfo), [.app, .library, .reader])
        XCTAssertTrue(PhoneShortcuts.scopes(for: .newFolder).isEmpty)
        XCTAssertTrue(PhoneShortcuts.library.isSuperset(of: [.goForward, .toggleEditMode, .goBack]))
        XCTAssertEqual(PhoneShortcuts.groups([.showBookInfo, .skipForward, .showBookInfo]),
                       [ShortcutAction.showBookInfo.category, ShortcutAction.skipForward.category])
    }

    /// The Mac's Clear Selection key belongs to navigation on the phone.
    /// Every shipped chord, including that one, survives config storage.
    func testUIKitInputs() {
        for action in PhoneShortcutSettings.actions {
            for key in ShortcutAction.defaultBindings[action] ?? [] {
                let reserved = action == .editorClearSelection && key == KeyBinding(key: "escape")
                XCTAssertEqual(PhoneShortcuts.admits(key), !reserved, action.rawValue)
                XCTAssertEqual(KeyBinding(configText: key.stroke.configText), key.stroke)
            }
        }
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardRightArrow, characters: "", flags: [])?.key, "rightArrow")
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardDeleteOrBackspace, characters: "", flags: [])?.key, "delete")
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "unsupported")))
        // Control-C's character is a control character. The letter beside it names the key: Current Heading's (FR120).
        let controlC = KeyBinding.phoneKey(.keyboardC, characters: "c", flags: .control, modified: "\u{3}")
        XCTAssertEqual(controlC.map { [$0] }, ShortcutAction.defaultBindings[.goToCurrentHeading])
    }

    /// A duplicate callback, held key and VoiceOver modifier release never
    /// become fresh presses, even across a change of first responder.
    func testPhysicalPressGate() {
        var keys = PhoneKeyPresses()
        XCTAssertTrue(keys.take(.keyboardW, flags: [], at: 1))
        XCTAssertFalse(keys.take(.keyboardW, flags: [], at: 1))
        XCTAssertFalse(keys.take(.keyboardW, flags: [], at: 2))
        keys.observe(.keyboardW, phase: .ended, flags: [], at: 2.1)
        XCTAssertTrue(keys.take(.keyboardW, flags: [], at: 2.2))
        XCTAssertFalse(keys.take(.keyboardL, flags: .alphaShift, at: 3))
        keys.observe(.keyboardCapsLock, phase: .began, flags: [], at: 4)
        var refusals = 0
        XCTAssertFalse(keys.take(.keyboardK, flags: [], at: 5) { refusals += 1 })
        XCTAssertFalse(keys.take(.keyboardK, flags: [], at: 5.1) { refusals += 1 })
        XCTAssertEqual(refusals, 1)
        keys.observe(.keyboardCapsLock, phase: .cancelled, flags: [], at: 6)
        XCTAssertFalse(keys.take(.keyboardJ, flags: [], at: 6.01))
        keys.observe(.keyboardLeftControl, phase: .began, flags: [], at: 7)
        keys.observe(.keyboardRightAlt, phase: .began, flags: [], at: 7.1)
        XCTAssertFalse(keys.take(.keyboardB, flags: [], at: 8))
        keys.observe(.keyboardRightAlt, phase: .ended, flags: [], at: 9)
        XCTAssertFalse(keys.take(.keyboardF, flags: .control, at: 9.01))
        XCTAssertTrue(keys.take(.keyboardTab, flags: .control, at: 10))
    }

    /// Holding Control or Option alone must still work. The VoiceOver
    /// modifier and the system Search combination cannot become app keys.
    func testSystemChords() {
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "f", option: true, control: true)))
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "space", command: true)))
        XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "f", command: true, option: true)))
        XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "f", control: true)))
        XCTAssertTrue(PhoneShortcutWording.reserved.contains("Caps Lock"))
        XCTAssertTrue(PhoneShortcutWording.reserved.contains("Command-Tab"))
        XCTAssertTrue(PhoneShortcutWording.helpKey.contains(PhoneShortcuts.help.accessibleDisplayString))
    }

    /// Feed real W presses through the shared dispatcher. A disabled button
    /// and a screen covered between presses must both stay silent.
    func testReaderPressCountsAndGates() {
        var heard: [ShortcutAction] = []
        var visible = true
        var enabled = true
        var skips: [Bool] = []
        let screen = PhoneShortcuts(kind: .reader, actions: PhoneShortcuts.reader, available: { visible },
                                    secondarySkip: { skips.append($0) }) { action in
            guard enabled else { return nil }
            return { heard.append(action) }
        }
        let entries = screen.entries(bindings: ShortcutAction.defaultBindings)
        XCTAssertEqual(entries.filter { $0.1.key == "w" }.map(\.0), [.whereAmI, .whereAmIFull])
        let dispatcher = ShortcutPressDispatcher(
            bindings: Dictionary(grouping: entries, by: \.0).mapValues { $0.map(\.1) },
            doublePressTime: { 0.5 }, perform: { screen.run($0, for: .screen) }
        )
        // The time and window are synthetic. Neither press starts playback.
        func press(_ key: KeyBinding, _ time: Double) {
            dispatcher.handle(.init(stroke: key, time: time, window: nil, kind: .reader, textInputIsFocused: false, isRepeat: false))
        }
        press(KeyBinding(key: "w"), 1)
        press(KeyBinding(key: "w"), 1.2)
        press(KeyBinding(key: "j", shift: true), 2)
        XCTAssertEqual(skips, [false])
        XCTAssertEqual(heard, [.whereAmI, .whereAmIFull])
        enabled = false
        press(KeyBinding(key: "l"), 3)
        enabled = true
        visible = false
        press(KeyBinding(key: "l"), 4)
        XCTAssertEqual(heard.count, 2)
        visible = true
        press(KeyBinding(key: "l"), 5)
        XCTAssertEqual(heard.last, .skipForward)
    }

    /// A continuing search stays on its row, a fresh one starts after it,
    /// a space must continue some title, and rebuilding invalidates the cache.
    func testArticleSpaceTimeoutAndWrap() {
        let first = PhoneRowID.book(UUID())
        let second = PhoneRowID.book(UUID())
        let books = [TypedRow(id: first, title: "The Grand Hotel", language: nil),
                     TypedRow(id: second, title: "Grand Tour", language: nil)]
        var navigation = PhoneTitleNavigation()
        var builds = 0
        // All presses share the same folded rows until the list changes.
        func type(_ text: String, _ time: Double, after selected: PhoneRowID? = nil) -> Bool {
            navigation.type(text, at: time, revision: 1, selection: selected, articles: .ignoredWhenTyping) {
                builds += 1
                return books
            }
        }
        XCTAssertFalse(type(" ", 0))
        XCTAssertTrue(type("grand", 1))
        XCTAssertEqual(navigation.reached, first)
        XCTAssertTrue(type(" ", 1.2))
        XCTAssertTrue(type("t", 1.4))
        XCTAssertEqual(navigation.reached, second)
        XCTAssertFalse(type(" ", 1.5))
        XCTAssertTrue(type("g", 4, after: second))
        XCTAssertEqual(navigation.reached, first)
        XCTAssertEqual(builds, 1)
        XCTAssertTrue(navigation.type("g", at: 4.2, revision: 2, selection: nil, articles: .partOfTitle) {
            [TypedRow(id: first, name: "The Grand Hotel"), TypedRow(id: second, name: "Grand Tour")]
        })
        XCTAssertEqual(navigation.reached, second)
    }

    /// A Library key remains typeable even after importing reader edits.
    /// The nine view keys share the Mac's numbering, independent of locale.
    func testLibraryKeys() {
        let screen = PhoneShortcuts(kind: .library, actions: PhoneShortcuts.library, available: { true }, handler: { _ in nil })
        var keys = ShortcutAction.defaultBindings
        keys[.showBookInfo] = [KeyBinding(key: "h")]
        let entries = screen.entries(bindings: keys)
        XCTAssertFalse(entries.contains { $0.1.isLetterAlone })
        XCTAssertEqual(entries.compactMap { $0.0.goToViewNumber }, Array(1...9))
        XCTAssertTrue(entries.contains { $0.0 == .toggleEditMode && $0.1 == KeyBinding(key: "e", command: true) })
        XCTAssertTrue(entries.contains { $0.0 == .goForward && $0.1 == KeyBinding(key: "]", command: true) })
    }

    /// A physical arrow or space can produce no text. A modifier alone
    /// cannot complete recording. A held key cannot become a double press.
    func testRecordingAndTrial() {
        let space = KeyBinding.phoneKey(.keyboardSpacebar, characters: "", flags: [])
        XCTAssertEqual(space, KeyBinding(key: "space"))
        XCTAssertNil(KeyBinding.phoneKey(.keyboardLeftShift, characters: "", flags: [.shift]))
        XCTAssertEqual(KeyBinding.phoneKey(.keyboardLeftArrow, characters: "", flags: [.command]),
                       KeyBinding(key: "leftArrow", command: true))
        let letter = KeyBinding.phoneKey(.keyboardB, characters: "B", flags: [.shift, .command])
        XCTAssertEqual(letter, KeyBinding(key: "b", command: true, shift: true))
        var outcomes: [ShortcutRecording.Outcome] = []
        let recorder = ShortcutRecording(doublePressTime: 0.5, clock: { 1 }) { outcomes.append($0) }
        recorder.take(space, at: 1, isRepeat: false, isEscape: false)
        recorder.take(space, at: 1.1, isRepeat: true, isEscape: false)
        XCTAssertTrue(outcomes.isEmpty)
        recorder.take(space, at: 1.2, isRepeat: false, isEscape: false)
        XCTAssertEqual(outcomes, [.recorded(KeyBinding(key: "space", isDoublePress: true))])
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("PhoneTrial"))
        manager.tryDoublePress { _ in XCTFail("A cancelled trial must not speak.") }
        manager.tryPhoneKey(KeyBinding(key: "escape"), at: 2)
        XCTAssertFalse(manager.isTryingDoublePress)
        manager.tryDoublePress { outcome in XCTAssertEqual(outcome, .doublePress) }
        manager.tryPhoneKey(KeyBinding(key: "l"), at: 3)
        manager.tryPhoneKey(KeyBinding(key: "l"), at: 3.1)
        XCTAssertEqual(manager.lastDoublePressTrialOutcome, .doublePress)
    }

    /// A claimed key is taken immediately, restored on reset and never
    /// offered by an absent command. Reset All preserves Mac-only edits.
    func testConflictAndReset() {
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("PhoneShortcutEdits"))
        let key = KeyBinding(key: "l")
        let actions = PhoneShortcutSettings.actions
        XCTAssertTrue(actions.contains(.releaseMediaControls))
        XCTAssertTrue(actions.contains(.moveBetweenContentAndControls))
        XCTAssertTrue(PhoneShortcuts.common.isSuperset(of: [.speakImportProgress, .speakDownloadProgress]))
        XCTAssertTrue(actions.contains(.editorPlayPause))
        XCTAssertTrue(actions.contains(.recordingAddMarker))
        XCTAssertNotNil(manager.updateBindings(for: .openBook, to: [key]))
        let before = manager.bindings
        XCTAssertNil(manager.addBinding(key, to: .whereAmI))
        XCTAssertEqual(manager.actions(thatLostKeysSince: before, besides: .whereAmI), [.skipForward])
        XCTAssertFalse(manager.bindingsFor(.skipForward).contains(key))
        manager.resetToDefault(.whereAmI)
        XCTAssertTrue(manager.bindingsFor(.skipForward).contains(key))
        manager.addBinding(key, to: .whereAmI)
        manager.addBinding(KeyBinding(key: "z", command: true, option: true), to: .releaseMediaControls)
        // Simulate a device with one fewer command.
        manager.resetPhoneShortcuts(actions.filter { $0 != .releaseMediaControls })
        XCTAssertFalse(manager.isEdited(.whereAmI))
        XCTAssertTrue(manager.isEdited(.releaseMediaControls))
        XCTAssertEqual(manager.bindingsFor(.releaseMediaControls), [KeyBinding(key: "z", command: true, option: true)])
        XCTAssertTrue(manager.bindingsFor(.skipForward).contains(key))
    }

    /// A nested text field keeps the keyboard even with no software keyboard
    /// showing. The read-only book view must not silence reader shortcuts.
    func testEditingGuard() {
        final class Field: UITextField {
            override var isFirstResponder: Bool { true }
        }
        final class Text: UITextView {
            override var isFirstResponder: Bool { true }
        }
        let host = UIView()
        let body = Text()
        body.isEditable = false
        host.addSubview(body)
        XCTAssertFalse(host.editingText)
        body.isEditable = true
        XCTAssertTrue(host.editingText)
        body.isEditable = false
        host.addSubview(Field())
        XCTAssertTrue(host.editingText)
    }
}
