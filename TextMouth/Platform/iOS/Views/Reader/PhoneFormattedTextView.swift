import Combine
import SwiftUI
import UIKit
import WebKit

/// The formatted Book content on the iPhone's reader (FR78): the web view the
/// Mac shows, run by the same coordinator, in Book content's place and at its
/// height, and under it, when the highlights cannot follow the speech or no
/// page could be shown, the line that says so.
///
/// VoiceOver reads it as it reads any web page: a web area named "Book
/// content", with headings on the rotor and one element to a paragraph.
/// Nothing here moves VoiceOver: the view follows the speech only while
/// VoiceOver is outside it (`PhoneFormattedFocusWatcher`).
///
/// The coordinator lives as long as this view shows, so Show text as, moved
/// on to Hidden or Plain text, ends the web view and its process.
///
/// Nothing here has run on an iPhone with VoiceOver. Unverified, and on the
/// hand-check list: where VoiceOver reports its focus inside web content,
/// what a double tap's click carries, whether the two-finger double tap
/// plays and pauses from inside the text, and the swipes from the text to
/// Play in a long chapter.
struct PhoneFormattedText: View {
    /// The reader's model, through which an activated paragraph plays.
    let model: PhoneReaderModel
    /// The reader whose book is shown.
    let reader: ReaderViewModel
    /// Runs the web view.
    @StateObject private var coordinator = FormattedTextCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            PhoneFormattedTextView(text: coordinator)
            if let problem = coordinator.problem {
                Text(problem.line)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
        }
        // The plain text's own look, so the two stand in the same box.
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        // The same reader keeps the same page; the next book's is a new one.
        .task(id: ObjectIdentifier(reader)) {
            // An activated paragraph plays by Listen from Here, which keeps
            // the old place for Return and counts the book as opened. The
            // model lives as long as the app does and never holds the
            // coordinator, so holding it here makes no cycle.
            coordinator.follow(reader) { place in
                model.listen(fromChapter: place.chapterIndex, offset: place.offset)
            }
        }
    }
}

/// Hosts the coordinator's web view, and has a watcher tell the coordinator
/// where VoiceOver is.
struct PhoneFormattedTextView: UIViewRepresentable {
    /// Runs the web view hosted.
    let text: FormattedTextCoordinator

    func makeCoordinator() -> PhoneFormattedFocusWatcher {
        PhoneFormattedFocusWatcher()
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = text.webView
        // The box behind shows through, in light and dark appearance.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.watch(webView, for: text)
        // Known as Book content, so a request for focus on the text finds it.
        PhoneFocusRegistry.shared.register(webView, as: .bookContent)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    /// Stops the watcher's observers as the view goes.
    static func dismantleUIView(_ webView: WKWebView, coordinator: PhoneFormattedFocusWatcher) {
        coordinator.stop()
    }
}

/// Tells a formatted text's coordinator where VoiceOver is, on the iPhone.
///
/// The iPhone's VoiceOver moves no keyboard focus, so the page's script
/// cannot say where it is, as it does on the Mac. The watcher hears each move
/// of VoiceOver's (`UIAccessibility.elementFocusedNotification`) and compares
/// the focused element's frame with the web view's, by the plain rule
/// `FormattedTextFollowPolicy.voiceOverPoint(focused:view:)`: inside, the
/// coordinator is given the point, which the page turns into a paragraph
/// (logged as `FORMATTED_FOCUS`, its number alone); outside, the coordinator
/// is told once that focus left, and catches up with the speech.
///
/// It also gives the coordinator the iPhone's ways: focus is asked of
/// VoiceOver by a layout change, and a paragraph is activated by any click
/// while VoiceOver runs, or by a double tap without it.
@MainActor
final class PhoneFormattedFocusWatcher {
    /// The web view watched.
    private weak var webView: WKWebView?
    /// Its coordinator.
    private weak var text: FormattedTextCoordinator?
    /// Whether VoiceOver's cursor is in the web view.
    private(set) var focusIsInView = false
    /// The observers of VoiceOver's moves and of its turning on and off.
    private var observers: [NSObjectProtocol] = []

    /// Watches VoiceOver for `text`, whose web view is `webView`.
    func watch(_ webView: WKWebView, for text: FormattedTextCoordinator) {
        self.webView = webView
        self.text = text
        text.focusIsInView = { [weak self] in self?.focusIsInView ?? false }
        // VoiceOver goes where a layout change points it; the page then
        // focuses the paragraph, which VoiceOver follows inside web content.
        text.takeKeyboardFocus = { [weak webView] in
            guard let webView else { return }
            UIAccessibility.post(notification: .layoutChanged, argument: webView)
        }
        text.voiceOverRuns = { UIAccessibility.isVoiceOverRunning }
        text.doubleTapSeconds = FormattedTextFollowPolicy.doubleTapSeconds
        guard observers.isEmpty else { return }
        // Each observer is told on the main queue, then claims the main
        // actor. Nothing of the notification crosses: the focused element is
        // asked of the system again there.
        for name in [UIAccessibility.elementFocusedNotification, UIAccessibility.voiceOverStatusDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.voiceOverMoved() }
            })
        }
    }

    /// Stops hearing VoiceOver.
    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    /// VoiceOver's cursor moved, or VoiceOver turned on or off: tell the
    /// coordinator where the cursor is now. With VoiceOver off there is no
    /// cursor, and the view follows the speech.
    private func voiceOverMoved() {
        guard let webView, let text else { return }
        let focused = UIAccessibility.isVoiceOverRunning
            ? (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject)?.accessibilityFrame
            : nil
        let view = UIAccessibility.convertToScreenCoordinates(webView.bounds, in: webView)
        let point = FormattedTextFollowPolicy.voiceOverPoint(focused: focused, view: view)
        let wasInView = focusIsInView
        focusIsInView = point != nil
        if let point {
            // From the screen to the web view, then to the page, which is
            // scaled by the scroll view's zoom (1, since the page fixes its
            // text's size).
            let zoom = max(webView.scrollView.zoomScale, 0.01)
            text.noteVoiceOverFocus(atViewPoint: CGPoint(x: (point.x - view.minX) / zoom, y: (point.y - view.minY) / zoom))
        } else if wasInView {
            text.noteVoiceOverFocus(atViewPoint: nil)
        }
    }
}

/// How the iPhone's reader shows its book's text (FR78), republished when
/// the choice changes and not when anything else of the settings does, so
/// the reader's screen draws itself again only then.
@MainActor
final class PhoneTextModeWatcher: ObservableObject {
    /// The choice of the reader being watched.
    @Published private(set) var watchedMode = BookContentMode.initial
    /// The subscription to the settings' choice.
    private var subscription: AnyCancellable?
    /// The reader being watched, by identity.
    private var watched: ObjectIdentifier?

    /// The choice in force for `reader`. Until the watch has moved to a
    /// reader that has just opened, its own settings are read at once, so no
    /// frame shows the text another way.
    func mode(of reader: ReaderViewModel) -> BookContentMode {
        watched == ObjectIdentifier(reader) ? watchedMode : reader.settingsViewModel.bookContentMode
    }

    /// Watches `reader`'s settings, or nothing.
    func watch(_ reader: ReaderViewModel?) {
        watched = reader.map(ObjectIdentifier.init)
        guard let settings = reader?.settingsViewModel else {
            subscription = nil
            return
        }
        watchedMode = settings.bookContentMode
        subscription = settings.$bookContentMode
            .removeDuplicates()
            .sink { [weak self] new in
                // `$bookContentMode` publishes just before the change, with the new value.
                MainActor.assumeIsolated { self?.watchedMode = new }
            }
    }
}
