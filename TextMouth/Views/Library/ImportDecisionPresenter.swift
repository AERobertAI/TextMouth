#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import TextMouthBase

// MARK: - Which Window Asks

extension ImportOrigin {
    /// The origin naming `window`; nil while the window is not known yet, or
    /// has never been shown and so has no number. Main actor only, as
    /// windows are.
    @MainActor
    init?(window: PlatformWindow?) {
        #if os(macOS)
        guard let window, window.windowNumber > 0 else { return nil }
        self.init(windowNumber: window.windowNumber)
        #else
        // Phase 0 iOS body: a UIKit window has no window number, so no
        // window is named yet (phase 1 names the scene's window).
        return nil
        #endif
    }
}

/// Where the listener is, which says whether the words of an import are
/// heard, and whether an alert or a question would cut them off (B85).
enum ListenerPlace {
    /// Not in TextMouth or, on the Mac, in no window of it: VoiceOver speaks
    /// nothing that it announces.
    case away
    /// Where the library's alert and the import questions come up: anywhere
    /// on the iPhone; on the Mac, in a Library window or the sheet over it.
    case library
    /// In another window of the Mac's, such as a reader's, where the alerts
    /// and questions of the Library window are not heard.
    case elsewhere

    /// Where the listener is now. A process hosting tests has no window in
    /// front, so there it is the library.
    @MainActor static var current: ListenerPlace {
        guard !TextMouthRuntime.current.hostsTestBundle else { return .library }
        guard PlatformApplication.isActive else { return .away }
        #if os(macOS)
        guard (PlatformApplication.keyWindow ?? PlatformApplication.mainWindow) != nil else { return .away }
        let libraryWindows = LibraryWindowRouter.shared.registeredLibraryWindows
        return libraryWindows.contains { ImportDecisionPresenter.userIsIn($0) } ? .library : .elsewhere
        #else
        return .library
        #endif
    }

    /// Whether something is presented over the iPhone's screen, such as a
    /// sheet, an editor, or another alert. Never on the Mac, where the
    /// library's alert is a sheet of its own window, nor in a process hosting
    /// tests, whose screen is not the listener's.
    @MainActor static var isLibraryCovered: Bool {
        #if os(macOS)
        return false
        #else
        guard !TextMouthRuntime.current.hostsTestBundle else { return false }
        // A hidden window or a suspended scene may keep a controller
        // indefinitely. With no visible root yet, hold the presentation
        // for launch or reactivation instead of losing the request.
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
            where scene.activationState == .foregroundActive {
            for window in scene.windows where !window.isHidden && window.windowLevel == .normal {
                if let root = window.rootViewController, root.viewIfLoaded?.window != nil {
                    return root.presentedViewController != nil
                }
            }
        }
        return true
        #endif
    }

    /// Posted as the listener comes back to TextMouth or, on the Mac, goes to
    /// another of its windows. The key window becomes key anew each time the
    /// Mac's app comes to the front, so its one notification is both.
    static var arrivalNotification: Notification.Name {
        #if os(macOS)
        NSWindow.didBecomeKeyNotification
        #else
        PlatformApplication.didBecomeActiveNotification
        #endif
    }
}

// MARK: - The Sheets of a Library Window

/// Shows the sheets of a Library window that can be asked for while another
/// of them is up: the import questions (TODO I01), the passwords of protected
/// books, and New from Text.
///
/// SwiftUI shows one sheet in a window. Of two that are asked for, it shows
/// the one attached nearer to the content, and takes the other down if that
/// is up already (measured on macOS 27, Q30). Someone typing a password would
/// answer, with the next key, a question they never heard. So each sheet here
/// waits for those attached after it, unless it is up itself: the one that is
/// up stays until it closes.
struct LibraryWindowSheets: ViewModifier {
    @ObservedObject var library: LibraryViewModel
    /// The window's own New from Text.
    @ObservedObject var texts: NewFromTextHub
    /// The Library window; nil until it is known.
    let window: PlatformWindow?
    /// Knows which Library windows are open, and in which order.
    let router: LibraryWindowRouter

    func body(content: Content) -> some View {
        content
            .modifier(ImportDecisionPresenter(
                libraryViewModel: library, window: window, router: router,
                waits: library.needsPasswordSheet || texts.model != nil
            ))
            .importPasswordSheet(for: library, waits: texts.model != nil)
            .modifier(TextDraftPresentation(library: library, hub: texts, window: window))
    }
}

extension View {
    /// Shows `sheet` while there is a `question`, the ID of what it asks.
    /// While `waits`, a question that isn't up yet stays back.
    func questionSheet(_ question: UUID?, waits: Bool, @ViewBuilder sheet: @escaping () -> some View) -> some View {
        modifier(QuestionSheet(question: question, waits: waits, sheet: sheet))
    }
}

/// `questionSheet`'s sheet, which remembers the question that is up.
private struct QuestionSheet<Sheet: View>: ViewModifier {
    let question: UUID?
    let waits: Bool
    let sheet: () -> Sheet
    /// The question that is up.
    @State private var shown: UUID?

    /// The question to show now, if any.
    private var asked: UUID? { waits && question != shown ? nil : question }

    func body(content: Content) -> some View {
        content
            // Only an answer settles a question, so the sheet's own dismissal,
            // which no control asks for, changes nothing.
            .sheet(isPresented: .constant(asked != nil), content: sheet)
            .onChange(of: asked, initial: true) { shown = $1 }
    }
}

// MARK: - The Import Questions

/// Shows a Library window's import questions (TODO I01).
///
/// Every Library window watches the one queue of questions, and exactly one
/// asks the question at its front: the window its import started in while
/// that window is open, or else the first open Library window
/// (`ImportDecisionQueue.askingWindow(for:among:)`). While that is this
/// window, it shows the question sheet. Answering a question shows the next
/// one in the same sheet, or closes the sheet when the next is asked
/// elsewhere or none is left.
struct ImportDecisionPresenter: ViewModifier {
    @ObservedObject var libraryViewModel: LibraryViewModel
    /// The Library window this modifier's view is in; nil until it is known.
    let window: PlatformWindow?
    /// Knows which Library windows are open, and in which order.
    let router: LibraryWindowRouter
    /// Whether another sheet of the window goes first (`LibraryWindowSheets`).
    let waits: Bool

    func body(content: Content) -> some View {
        content.questionSheet(questionHere, waits: waits) {
            if let decision = libraryViewModel.importDecisions.current,
               let wording = libraryViewModel.currentImportDecisionWording {
                ImportDecisionSheet(
                    decision: decision,
                    wording: wording,
                    voiceOverDelay: ImportDecisionSheet.voiceOverFocusDelay(
                        position: libraryViewModel.importDecisions.position
                    ),
                    takesFocus: Self.userIsIn(window),
                    onAnswer: { answer in
                        // Off the main actor where the answer takes long.
                        await libraryViewModel.answerImportDecisionOffMain(decision.id, with: answer)
                    }
                )
                // Each question is a sheet's content of its own: its folder
                // name, failure, focus, and announcement start afresh.
                .id(decision.id)
            }
        }
    }

    /// The current question, when this window is the one to ask it.
    private var questionHere: ImportDecision.ID? {
        guard let decision = libraryViewModel.importDecisions.current,
              let thisWindow = ImportOrigin(window: window) else { return nil }
        let openWindows = router.registeredLibraryWindows.compactMap { ImportOrigin(window: $0) }
        return ImportDecisionQueue.askingWindow(for: decision.request.origin, among: openWindows) == thisWindow ? decision.id : nil
    }

    /// Whether the user is in `window`, a Library window, or in the sheet
    /// it shows: TextMouth is the active app and one of them is key. A
    /// question that appears while the user is elsewhere, such as listening
    /// in a reader window when a background import finishes, waits in its
    /// sheet without taking focus or speaking over the reader.
    static func userIsIn(_ window: PlatformWindow?) -> Bool {
        #if os(macOS)
        guard PlatformApplication.isActive, let window else { return false }
        return window.isKeyWindow || window.attachedSheet?.isKeyWindow == true
        #else
        // Phase 0 iOS body: a UIKit window has no attached sheets to ask.
        return PlatformApplication.isActive && window?.isKeyWindow == true
        #endif
    }
}
