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
                Text(problem == .cannotFollow ? BookContentWording.cannotFollow : BookContentWording.cannotShow)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            coordinator.follow(viewModel)
            if takesFocus { coordinator.focusSpokenBlock() }
        }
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
        coordinator.focusIsInView = { [weak webView] in Self.holdsFocus(webView) }
        coordinator.takeKeyboardFocus = { [weak webView] in
            guard let webView else { return }
            webView.window?.makeFirstResponder(webView)
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    /// Whether `view`'s window has its first responder in `view`: the view
    /// itself, or one of its descendants, as WebKit's own inner views are.
    static func holdsFocus(_ view: NSView?) -> Bool {
        guard let view, let responder = view.window?.firstResponder as? NSView else { return false }
        return responder === view || responder.isDescendant(of: view)
    }
}
