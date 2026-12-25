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
    /// The window's text gives up the keyboard first: SwiftUI draws Play
    /// itself, so Play may be no view to hand the keyboard to, and a web
    /// view left as first responder would go on counting as holding focus
    /// (`FormattedTextView.holdsFocus`) and never follow the speech again.
    /// The reader's keys still work: the app's key monitor takes them
    /// whatever the first responder is.
    static func place(in window: NSWindow) {
        window.makeFirstResponder(nil)
        VoiceOverLanding.shared.moveToMarkedElement(in: window, leavesText: true)
    }
}

/// Hosts the coordinator's web view, and tells the coordinator where
/// keyboard focus is: in the view while the window's first responder is the
/// web view or a view inside it. By default VoiceOver's cursor and keyboard
/// focus move together, so that is where VoiceOver is too.
struct FormattedTextView: NSViewRepresentable {
    /// Runs the web view hosted.
    let coordinator: FormattedTextCoordinator

    /// What tells VoiceOver's landings in the text from those on a control
    /// (`VoiceOverLanding.isInside(_:in:)`).
    static let accessibilityID = "book-formatted-text" // l10n: no (an identifier)

    func makeNSView(context: Context) -> WKWebView {
        let webView = coordinator.webView
        webView.setAccessibilityIdentifier(Self.accessibilityID)
        // VoiceOver's own keys can take it to a control, such as Skip Forward,
        // and leave the keyboard here.
        coordinator.voiceOverIsElsewhere = { [weak webView] in
            guard let window = webView?.window, VoiceOverLanding.voiceOverRuns(), VoiceOverLanding.hearsLandings else { return false }
            return !VoiceOverLanding.shared.isInside(Self.accessibilityID, in: window)
        }
        coordinator.focusIsInView = { [weak webView] in Self.holdsFocus(webView) }
        coordinator.takeKeyboardFocus = { [weak webView] in
            guard let webView else { return }
            webView.window?.makeFirstResponder(webView)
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
