import SwiftUI
import UIKit
import WebKit

/// Hosts the web view of a feed's notes shown as formatted text on the
/// iPhone (`FormattedNotesArea`, FR78's phase 4), in a sheet.
///
/// Unlike the reader's (`PhoneFormattedTextView`) it watches nothing: the
/// notes have no place to follow, so where VoiceOver is changes nothing the
/// view does. It only tells the coordinator how focus is given on the
/// iPhone: VoiceOver is pointed at the web view by a screen change, as the
/// sheet's text area was, and the page then focuses its first paragraph,
/// which VoiceOver follows inside web content.
struct PhoneFormattedNotesView: UIViewRepresentable {
    /// Runs the web view hosted.
    let coordinator: FormattedTextCoordinator

    func makeUIView(context: Context) -> WKWebView {
        let webView = coordinator.webView
        // The sheet's own background shows through, light or dark.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        coordinator.takeKeyboardFocus = { [weak webView] in
            guard let webView, webView.window != nil else { return }
            UIAccessibility.post(notification: .screenChanged, argument: webView)
        }
        // In the background the system suspends the page's process and may
        // end it: such a page loads again once the app is active, which
        // `FormattedNotesArea` tells the coordinator.
        coordinator.mayLoad = { UIApplication.shared.applicationState != .background }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
