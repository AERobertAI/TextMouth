import AppKit
import SwiftUI
import WebKit

/// The formatted Book content in a Mac reader window (FR78): the web view,
/// and under it, when the highlights cannot follow the speech in the chapter
/// shown or no page could be shown, the line that says so.
///
/// The coordinator lives as long as this view shows, so switching to Plain
/// Text ends the web view and its process.
struct FormattedTextArea: View {
    /// The reader whose book is shown.
    let viewModel: ReaderViewModel
    /// Whether the view takes keyboard focus, on the paragraph being spoken,
    /// as it appears: true when a switch came from a plain text that had
    /// VoiceOver on it.
    let takesFocus: Bool
    /// Runs the web view.
    @StateObject private var coordinator = FormattedTextCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            FormattedTextView(coordinator: coordinator)
            if let problem = coordinator.problem {
                Text(problem.line)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The question a pressed web link asks (FR78's phase 4).
        .formattedTextLinkQuestion(of: coordinator)
        // View > Show Text By (FR95): VoiceOver reads the menu's item, so
        // nothing more is said.
        .onReceive(NotificationCenter.default.publisher(for: .showBookContentBy)) { notification in
            guard viewModel.acceptsCommand(notification),
                  let name = notification.userInfo?[FormattedTextScope.userInfoKey] as? String,
                  let scope = FormattedTextScope(rawValue: name) else { return }
            viewModel.showFormattedText(by: scope)
        }
        .onAppear {
            coordinator.follow(viewModel)
            if takesFocus { coordinator.focusSpokenBlock() }
        }
    }
}

/// Moves keyboard focus, and VoiceOver, to a reader window's Play button:
/// where Control-Tab goes from the book's text, and where focus goes when
/// the text is hidden from under it (FR78).
@MainActor
enum ReaderControlsFocus {
    /// Puts focus on the Play button of the reader in `window`, the element
    /// its view marks for VoiceOver's focus (`voiceOverFocusID`,
    /// `PlaybackControlsView`).
    ///
    /// A formatted text gives up the keyboard first: SwiftUI draws Play
    /// itself, so Play may be no view to hand the keyboard to, and a web
    /// view left as first responder would go on counting as holding focus
    /// (`FormattedTextView.holdsFocus`) and never follow the speech again.
    /// The reader's keys still work: the app's key monitor takes them
    /// whatever the first responder is.
    ///
    /// A plain text never has the keyboard, and VoiceOver leaves it only
    /// while the text is hidden from it (B249): `hidesText` does that, and
    /// shows it again. Formatted text needs none.
    static func place(in window: NSWindow, hidesText: VoiceOverLanding.PlaceHider? = nil) {
        if let page = FormattedTextView.webView(holding: window.firstResponder) {
            window.makeFirstResponder(nil)
            // Until Play has the keyboard VoiceOver stays in the page. It landed there once more in 1 of 65 ways out.
            VoiceOverLanding.shared.voiceOverComes(into: page)
        }
        VoiceOverLanding.shared.moveToMarkedElement(in: window, leavesText: true, hidesText: hidesText)
    }
}

/// The Mac's web view of a formatted text. It tells when it gets the keyboard,
/// which WebKit gives it as VoiceOver comes back into the page from a control
/// that had it: 28 of 28 on GitHub's Mac. The page told of no focus then, and
/// in 16 of the 28 AppKit of no landing (B287).
///
/// It also keeps VoiceOver's question where the focus is from its page until
/// the page can answer (B290). AppKit tells VoiceOver of the keyboard as the
/// view becomes first responder. WebKit tells the page later, after the run
/// loop's turn (`WebPageProxy::scheduleActivityStateUpdate`), and its web
/// process answers the question only for a page that knows it is focused
/// (`WebProcess::accessibilityFocusedUIElement`). A question that came first
/// left VoiceOver on the page as a whole, "Book content, web content", in
/// 185 of 279 ways in on GitHub's Mac, and nothing told it of the paragraph
/// afterwards. So for a keyboard that the app hands over (`takeKeyboard()`)
/// the view names what had the keyboard before, where VoiceOver knows it to
/// be, until the page says that it has it (`pageHasKeyboard()`), and then
/// tells VoiceOver of the keyboard itself.
final class FormattedTextWebView: WKWebView {
    /// How long the view waits for the page's word at most, in seconds, before
    /// it lets VoiceOver's question through: for a page that never tells, as
    /// one whose script didn't load. A guess with room, not a measured need:
    /// the page's word that it lost the keyboard was back in the app within
    /// 0.055 seconds in 225 of 225 ways out.
    static let longestWaitForPage: TimeInterval = 0.25

    /// What had the keyboard before the app handed it to this view, while the
    /// page hasn't said that it has it: the view's answer to the question
    /// where the focus is.
    private var keyboardsOldPlace: Any?
    /// Counts the times the keyboard was handed over, so that a wait which
    /// has run out ends only its own.
    private var handovers = 0

    /// WebKit's commands for the context menu that do nothing here, by the names it gives them in every language (FU145). The
    /// view goes nowhere (`FormattedTextCoordinator.webView(_:decidePolicyFor:)`). It has no UI delegate, which WebKit asks for
    /// a new window, nor anyone to say where a download is to be saved, without which WebKit drops it.
    static let refusedCommands: Set<NSUserInterfaceItemIdentifier> = [
        NSUserInterfaceItemIdentifier("WKMenuItemIdentifierReload"),
        NSUserInterfaceItemIdentifier("WKMenuItemIdentifierGoBack"),
        NSUserInterfaceItemIdentifier("WKMenuItemIdentifierGoForward"),
        NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenImageInNewWindow"),
        NSUserInterfaceItemIdentifier("WKMenuItemIdentifierDownloadImage"),
    ]

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        VoiceOverLanding.shared.pageTookFocus(self)
        return true
    }

    /// Takes the commands that do nothing here out of the menu about to open. Beside the words WebKit offers no others, and an
    /// empty menu doesn't open, once AppKit may not put its Services into it.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menu.items.removeAll { $0.identifier.map(Self.refusedCommands.contains) ?? false }
        if menu.items.allSatisfy(\.isSeparatorItem) {
            menu.removeAllItems()
            menu.allowsContextMenuPlugIns = false
        }
    }

    /// The view gives the keyboard away: whoever gets it answers from now on.
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        keyboardsOldPlace = nil
        return true
    }

    /// Where the keyboard is: its old place until the page has it, then what
    /// WebKit names, the page's own element. AppKit asks on the main thread,
    /// but doesn't declare it.
    nonisolated override var accessibilityFocusedUIElement: Any? {
        MainActor.assumeIsolated { MainThreadBound(value: keyboardsOldPlace ?? super.accessibilityFocusedUIElement) }.value
    }

    /// Takes the keyboard in the view's window, for a command of the
    /// listener's. In the front window, coming from an element outside the
    /// view, it names that element as the keyboard's place until the page has
    /// the keyboard, or `longestWaitForPage` is over. A view that has the
    /// keyboard already has a page that knows, or waits for its word, and a
    /// window behind another gets no question.
    func takeKeyboard() {
        guard let window else { return }
        guard !FormattedTextView.holdsFocus(self) else {
            // From a view of WebKit's inside this one, as before.
            if window.firstResponder !== self { window.makeFirstResponder(self) }
            return
        }
        let oldPlace = VoiceOverLanding.isFront(window) ? window.accessibilityFocusedUIElement : nil
        handovers += 1
        // Set before the keyboard moves: nothing may be asked in between.
        keyboardsOldPlace = oldPlace
        guard window.makeFirstResponder(self), oldPlace != nil else {
            keyboardsOldPlace = nil
            return
        }
        let handover = handovers
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestWaitForPage) { [weak self] in
            if let self, handover == self.handovers { self.pageHasKeyboard() }
        }
    }

    /// The page says that it has the keyboard: from here on its web process
    /// answers VoiceOver. If the view answered in its place until now, it
    /// tells VoiceOver of the keyboard, as AppKit did too early. Any other
    /// time this changes nothing, such as when the window comes back to the
    /// front.
    func pageHasKeyboard() {
        guard keyboardsOldPlace != nil else { return }
        keyboardsOldPlace = nil
        VoiceOverLanding.keyboardTeller(self)
    }
}

/// Hosts the coordinator's web view, and tells the coordinator where
/// keyboard focus is: in the view while the window's first responder is the
/// web view or a view inside it. By default VoiceOver's cursor and keyboard
/// focus move together, so that is where VoiceOver is too.
struct FormattedTextView: NSViewRepresentable {
    /// Runs the web view hosted.
    let coordinator: FormattedTextCoordinator

    func makeNSView(context: Context) -> WKWebView {
        let webView = coordinator.webView
        coordinator.voiceOverIsElsewhere = { [weak webView] in Self.voiceOverIsOutside(webView) }
        coordinator.voiceOverIsInView = { [weak webView] in Self.holdsVoiceOver(webView) }
        coordinator.focusIsInView = { [weak webView] in Self.holdsFocus(webView) }
        coordinator.takeKeyboardFocus = { [weak webView] in
            guard let webView else { return }
            if let page = webView as? FormattedTextWebView {
                page.takeKeyboard()
            } else {
                webView.window?.makeFirstResponder(webView)
            }
            VoiceOverLanding.shared.voiceOverComes(into: webView)
        }
        coordinator.pageHasKeyboard = { [weak webView] in (webView as? FormattedTextWebView)?.pageHasKeyboard() }
        coordinator.pageTookFocus = { [weak webView] in
            if let webView { VoiceOverLanding.shared.pageTookFocus(webView) }
        }
        // How the coordinator tells that the person moved elsewhere while a
        // focus waited for its page (B57).
        coordinator.keyboardHolderElsewhere = { [weak webView] in Self.keyboardHolder(outside: webView) }
        coordinator.windowIsActive = { [weak webView] in webView?.window?.isKeyWindow ?? false }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    /// Whether `view`'s window has its first responder in `view`: the view
    /// itself, or one of its descendants, as WebKit's own inner views are.
    static func holdsFocus(_ view: NSView?) -> Bool {
        guard let view, let responder = view.window?.firstResponder as? NSView else { return false }
        return responder === view || responder.isDescendant(of: view)
    }

    /// Whether VoiceOver is on something of `view`'s window outside `view`,
    /// such as Skip Forward: its own keys take it there, and can leave the
    /// keyboard in `view`.
    ///
    /// Only an element of this window says so. AppKit knows none of a page's
    /// own elements, and as VoiceOver lands on one it names another of the
    /// app's, which `VoiceOverLanding` tells by the page's focus
    /// (`VoiceOverPageLandings`). On a chapter's heading VoiceOver may land
    /// without that focus. So a landing in another window, or on a view that
    /// holds `view`, doesn't show either that VoiceOver has left the page;
    /// the keyboard says where it is then.
    static func voiceOverIsOutside(_ view: NSView?) -> Bool {
        guard let view, let window = view.window, let landed = VoiceOverLanding.shared.element(in: window) else { return false }
        guard let landed = landed as? NSView else { return true }
        return !landed.isDescendant(of: view) && !view.isDescendant(of: landed)
    }

    /// Whether VoiceOver is in `view`, wherever the keyboard is: it has
    /// landed in the window, and not outside (`voiceOverIsOutside(_:)`).
    static func holdsVoiceOver(_ view: NSView?) -> Bool {
        guard let window = view?.window, VoiceOverLanding.shared.element(in: window) != nil else { return false }
        return !voiceOverIsOutside(view)
    }

    /// The view that holds the keyboard in `view`'s window, when it is a
    /// view outside `view`; nil when the window itself holds it, or `view`,
    /// or a view inside `view` (`holdsFocus`).
    static func keyboardHolder(outside view: NSView?) -> ObjectIdentifier? {
        guard !holdsFocus(view), let responder = view?.window?.firstResponder as? NSView else { return nil }
        return ObjectIdentifier(responder)
    }

    /// Whether a Return pressed while `responder` has the keyboard is the
    /// formatted text's: `responder` is a formatted text's web view, or one
    /// of WebKit's views inside it, and the page's focus is on Previous part,
    /// Next part (or Previous page, Next page), or a web link, which WebKit
    /// presses with Return
    /// (`FormattedTextCoordinator.pageTakesReturn`). The app's key monitor
    /// then leaves Return to the page (`KeyboardShortcutManager`), though
    /// Open Selected Book has it in every other place.
    static func takesReturn(_ responder: NSResponder?) -> Bool {
        (webView(holding: responder)?.navigationDelegate as? FormattedTextCoordinator)?.pageTakesReturn == true
    }

    /// The web view that `responder` is, or is inside of; nil when it is
    /// anything else, or nothing.
    static func webView(holding responder: NSResponder?) -> WKWebView? {
        var view = responder as? NSView
        while let inner = view, !(inner is WKWebView) {
            view = inner.superview
        }
        return view as? WKWebView
    }
}
