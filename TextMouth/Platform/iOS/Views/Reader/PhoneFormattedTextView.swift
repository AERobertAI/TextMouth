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
/// While VoiceOver runs, the plain text stands in for the page until that is
/// in (`PhoneTextModeWatcher.plainTextStandsIn(for:)`).
///
/// The coordinator lives as long as this view shows, so Show text as, moved
/// on to Hidden or Plain text, ends the web view and its process. The reader's
/// screen gives each reader a view of its own (`.id`), so a book that takes
/// the screen's place, loaded already (the book behind, come forward), never
/// gets the last book's page and the state kept for it.
///
/// GitHub's iPhone simulator runs it under VoiceOver, by hand
/// (`FormattedTextVoiceOverUITests`, `FormattedTextPagesVoiceOverUITests`).
/// Still for a hand to check: a double tap on a paragraph, the two-finger
/// double tap from inside the text, and the swipes from the text to Play in a
/// long chapter (docs/architecture/formatted-text-focus.md).
struct PhoneFormattedText: View {
    /// The reader's model, through which an activated paragraph plays.
    let model: PhoneReaderModel
    /// The reader whose book is shown.
    let reader: ReaderViewModel
    /// Whether the plain text stands in for the page now.
    let isStoodInFor: Bool
    /// Told whether the page of the formatted text given is in.
    let pageIsIn: @MainActor (FormattedTextCoordinator, Bool) -> Void
    /// Runs the web view.
    @StateObject private var coordinator = FormattedTextCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            PhoneFormattedTextView(
                text: coordinator, noteReading: { model.noteReading() },
                isStoodInFor: isStoodInFor, pageIsIn: { pageIsIn(coordinator, $0) }
            )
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
        // The question a pressed web link asks (FR78's phase 4).
        .formattedTextLinkQuestion(of: coordinator)
        // Once for the view's one reader: the screen makes a new view, with a
        // new page, for the next.
        .task {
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
/// where VoiceOver is: the reader's Book content, or a sheet's notes
/// (`FormattedNotesArea`, FR78's phase 4), which a watcher serves as well,
/// so a focus waiting for the notes' page is dropped once VoiceOver has
/// gone elsewhere (B57).
struct PhoneFormattedTextView: UIViewRepresentable {
    /// Runs the web view hosted; observed, so the view learns when a page
    /// in the book's own colors comes in (`showsBookColors`).
    @ObservedObject var text: FormattedTextCoordinator
    /// Counts the book as read, as VoiceOver comes into the text
    /// (`PhoneReaderModel.noteReading()`); a sheet's notes count nothing.
    var noteReading: @MainActor () -> Void = {}
    /// Whether the text is the reader's Book content, which a request for
    /// focus on the text finds (`PhoneFocusRegistry`). A sheet's notes are
    /// not, and VoiceOver is pointed at them on arrival, as at the
    /// sheet's text area before them.
    var isBookContent = true
    /// Whether the plain text stands in for the page, which VoiceOver is kept
    /// from meanwhile, or it would find the text twice (B389).
    var isStoodInFor = false
    /// Told whether the page is in: true once it can take its place from the
    /// plain text, false when it has gone with its process.
    var pageIsIn: @MainActor (Bool) -> Void = { _ in }

    func makeCoordinator() -> PhoneFormattedFocusWatcher {
        PhoneFormattedFocusWatcher()
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = text.webView
        // The box behind shows through, in light and dark appearance, but
        // for a page in the book's own colors.
        webView.isOpaque = text.showsBookColors
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.watch(webView, for: text, noteReading: noteReading, pageIsIn: pageIsIn)
        if isBookContent {
            // Known as Book content, so a request for focus on the text finds
            // it; until the page is in, the plain text is.
            if !isStoodInFor { PhoneFocusRegistry.shared.register(webView, as: .bookContent) }
        } else {
            text.takeKeyboardFocus = { [weak webView] in
                guard let webView, webView.window != nil else { return }
                VoiceOverLanding.shared.arrive(at: .view { [weak webView] in webView })
            }
        }
        return webView
    }

    /// A book's own document in its own style is set on the page's own
    /// background, which WebKit paints only in an opaque view: its colors
    /// are the book's, and a book that names none has dark text, which the
    /// box behind, dark in Dark Mode, would leave unreadable. Every other
    /// page names both schemes, so its colors follow the box's.
    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.isOpaque != text.showsBookColors { webView.isOpaque = text.showsBookColors }
        context.coordinator.plainText(standsIn: isStoodInFor)
    }

    /// Stops the watcher's observers, and its hold on the screen's sleep, as
    /// the view goes.
    static func dismantleUIView(_ webView: WKWebView, coordinator: PhoneFormattedFocusWatcher) {
        coordinator.stop()
    }
}

/// Tells a formatted text's coordinator where VoiceOver is, on the iPhone.
///
/// The iPhone's VoiceOver moves no keyboard focus, so the app learns where it
/// is from two kinds of news (`FormattedTextFollowPolicy.VoiceOverPresence`):
/// - each move of VoiceOver's that the app hears
///   (`UIAccessibility.elementFocusedNotification`), read by the focused
///   element's frame against the web view's
///   (`FormattedTextFollowPolicy.voiceOverLanding`): inside, the coordinator
///   is told that it moved, though not to which paragraph, which the iPhone
///   tells no app; outside, or under a sheet, the coordinator is told once
///   that VoiceOver left, and catches up with the speech; where the app can
///   read no element, the view holds still;
/// - each focus the page reports, which comes with a landing the app asked
///   for and with one on a button of the page, and with a swipe to other
///   words only while Play from VoiceOver's place is on
///   (`FormattedTextCoordinator.tellOfSwipes()`).
///
/// While VoiceOver is in the text, it does what the plain text does with
/// VoiceOver on it (`PhoneBookTextView`): the screen stays awake, since a
/// person reading by braille may not touch the phone for minutes, and the
/// book counts as opened, as reading it has.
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
    /// Whether VoiceOver is in the web view, as far as the app can tell.
    private var presence = FormattedTextFollowPolicy.VoiceOverPresence()
    /// The observers of VoiceOver's moves and of its turning on and off.
    private var observers: [NSObjectProtocol] = []
    /// Counts the book as read (`PhoneReaderModel.noteReading()`).
    private var noteReading: @MainActor () -> Void = {}
    /// Whether the plain text stands in for the page (B389).
    private var isStoodInFor = false
    /// Begins and ends that (`PhoneFormattedTextView.pageIsIn`).
    private var pageIsIn: @MainActor (Bool) -> Void = { _ in }
    /// Lets the screen sleep again: the hold taken while VoiceOver is in the
    /// text, or nil.
    private var endScreenHold: (@MainActor () -> Void)?

    /// Watches VoiceOver for `text`, whose web view is `webView`; VoiceOver's
    /// coming into the text counts the book as read by `noteReading`, and
    /// `pageIsIn` ends the plain text's standing in for the page.
    func watch(
        _ webView: WKWebView, for text: FormattedTextCoordinator,
        noteReading: @escaping @MainActor () -> Void, pageIsIn: @escaping @MainActor (Bool) -> Void
    ) {
        self.webView = webView
        self.text = text
        self.noteReading = noteReading
        self.pageIsIn = pageIsIn
        text.focusIsInView = { [weak self] in self?.isInText ?? false }
        // VoiceOver goes where a layout change points it; the page then
        // focuses the paragraph, which VoiceOver follows inside web content.
        text.takeKeyboardFocus = { [weak self, weak webView] in
            guard let webView, webView.window != nil else { return }
            self?.pageTakesPlace()
            // This is a direct navigation command. For Book Actions the menu wait has already ended.
            VoiceOverLanding.shared.arrive(at: .view { [weak webView] in webView }, immediately: true)
        }
        text.landingsAreTold = true
        text.voiceOverRuns = { VoiceOverLanding.voiceOverRuns() }
        // The AirPods skip with the iPhone locked, too.
        text.voiceOverIsElsewhere = { UIApplication.shared.applicationState != .active }
        text.doubleTapSeconds = FormattedTextFollowPolicy.doubleTapSeconds
        text.pageTookFocus = { [weak self] in self?.pageTookFocus() }
        // VoiceOver keeps the elements it found as the screen opened, before
        // the page was there, and WebKit doesn't tell it of a loaded page: a
        // swipe passed over the whole text (B357).
        text.pageCameIn = { [weak self] in self?.pageCameIn() }
        text.pageWent = { [weak self] in self?.pageIsIn(false) }
        // In the background the system suspends the page's process and may
        // end it; a page whose process ended there loads once the app is
        // active again.
        text.mayLoad = { UIApplication.shared.applicationState != .background }
        guard observers.isEmpty else { return }
        // Each observer is told on the main queue, then claims the main
        // actor. Nothing of the notification crosses: the focused element is
        // asked of the system again there.
        for name in [UIAccessibility.elementFocusedNotification, UIAccessibility.voiceOverStatusDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.voiceOverMoved() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.text?.appBecameActive() }
        })
    }

    /// Stops hearing VoiceOver and the app's return to the foreground, and
    /// lets the screen sleep again.
    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        allowScreenSleep()
    }

    /// Whether VoiceOver is in the text, as far as the app can tell.
    ///
    /// Between any two elements VoiceOver is on nothing that the app can read, which counts as in the page (`presence`). On the
    /// plain text that stands in for the page it can be read, so there the system is asked where it is now (B389).
    private var isInText: Bool {
        guard isStoodInFor else { return presence.isInText }
        return PhoneFocusRegistry.shared.view(for: .bookContent).map(VoiceOverLanding.isOnElement) ?? false
    }

    /// A page has come in while VoiceOver is outside the text: it takes its place, and VoiceOver is told of it.
    private func pageCameIn() {
        // The last landing told can count as in the text still.
        if isStoodInFor { apply(presence.land(.outside)) }
        // Without VoiceOver as well, or the plain text would stand in for this page once VoiceOver comes on.
        pageTakesPlace()
        // The plain text's going tells VoiceOver too, once it has gone.
        if !isStoodInFor { Self.tellOfNewElements() }
    }

    /// Has VoiceOver list the elements around its place anew. The notice has
    /// no sound and names no element, so VoiceOver stays where it is.
    private static func tellOfNewElements() {
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The plain text stands in for the page from this update of the screen
    /// on, or has gone with it (B389), and the page is Book content again.
    /// VoiceOver is told once the update is done.
    func plainText(standsIn: Bool) {
        guard standsIn != isStoodInFor, let webView else { return }
        isStoodInFor = standsIn
        webView.accessibilityElementsHidden = standsIn
        if !standsIn { PhoneFocusRegistry.shared.register(webView, as: .bookContent) }
        DispatchQueue.main.async { Self.tellOfNewElements() }
    }

    /// Gives a page that is in its place. Not called while VoiceOver is on the
    /// plain text that stands in for it, which a listener reads on until they
    /// leave it, unless a command takes them into the page.
    private func pageTakesPlace() {
        guard let webView, let text, text.isReady || text.problem == .cannotFollow else { return }
        // At once, for a command's request for focus.
        webView.accessibilityElementsHidden = false
        pageIsIn(true)
    }

    /// VoiceOver's cursor moved, or VoiceOver turned on or off: tell the
    /// coordinator where the cursor is now. With VoiceOver off there is no
    /// cursor, and the view follows the speech.
    private func voiceOverMoved() {
        guard let webView, let text else { return }
        guard VoiceOverLanding.voiceOverRuns() else {
            pageTakesPlace()
            apply(presence.land(nil))
            return
        }
        let view = UIAccessibility.convertToScreenCoordinates(webView.bounds, in: webView)
        let landing = FormattedTextFollowPolicy.voiceOverLanding(
            focused: (UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject)?.accessibilityFrame,
            view: view,
            viewIsCovered: Self.isCovered(webView)
        )
        let change = presence.land(landing)
        switch landing {
        case .outside:
            // A listener who went to another control isn't brought back by a
            // focus still waiting for a loading page (B57). The coordinator
            // logs the landings in the text.
            voiceOverFocusLog("FORMATTED_FOCUS outside")
            text.voiceOverLandedOutside()
            pageTakesPlace()
        case .inText:
            // The plain text standing in for the page is no paragraph of it.
            if !isStoodInFor { text.voiceOverMovedInText() }
        case .unknown:
            voiceOverFocusLog("FORMATTED_FOCUS unplaced")
        }
        apply(change)
    }

    /// The page reported focus on one of its elements: while VoiceOver runs,
    /// VoiceOver moved inside the text.
    private func pageTookFocus() {
        apply(presence.pageFocused(voiceOverRuns: VoiceOverLanding.voiceOverRuns()))
    }

    /// Acts on a change of VoiceOver's place. Coming into the text, it keeps
    /// the screen awake and counts the book as read; once VoiceOver has left
    /// it, the screen may sleep, and the view catches up with the speech.
    private func apply(_ change: FormattedTextFollowPolicy.VoiceOverPresence.Change?) {
        switch change {
        case .entered?:
            if endScreenHold == nil { endScreenHold = PhoneScreenSleep.hold() }
            noteReading()
        case .left?:
            allowScreenSleep()
            text?.voiceOverLeftText()
        case nil:
            break
        }
    }

    /// Lets go of this watcher's hold on the screen's sleep, if it has one;
    /// another owner's hold stays.
    private func allowScreenSleep() {
        endScreenHold?()
        endScreenHold = nil
    }

    /// Whether VoiceOver cannot be in `view`: it is in no window (its screen
    /// has been left), or a screen is presented over the one that holds it
    /// (a sheet or an alert), which keeps VoiceOver to itself: the topmost
    /// screen presented in its window does not hold it.
    static func isCovered(_ view: UIView) -> Bool {
        guard let window = view.window else { return true }
        guard let top = window.frontController else { return false }
        return !view.isDescendant(of: top.view)
    }
}

/// How the iPhone's reader shows its book's text (FR78), republished when
/// the choice changes and not when anything else of the settings does, so
/// the reader's screen draws itself again only then, and once as formatted
/// text takes its place.
@MainActor
final class PhoneTextModeWatcher: ObservableObject {
    /// The choice of the reader being watched.
    @Published private(set) var watchedMode = BookContentMode.initial
    /// The subscription to the settings' choice.
    private var subscription: AnyCancellable?
    /// The reader being watched, by identity.
    private var watched: ObjectIdentifier?
    /// The formatted text whose page is in and has its place. Held weakly, so
    /// it is forgotten with its view: one shown anew has no page yet.
    private weak var textInPlace: FormattedTextCoordinator?

    /// Whether the plain text stands in for `reader`'s formatted text (B389):
    /// until that has its place, while VoiceOver runs. The first page can take
    /// WebKit seconds after a cold start, or once its process has ended, and
    /// VoiceOver passed over the empty view as if the book had no text.
    func plainTextStandsIn(for reader: ReaderViewModel) -> Bool {
        VoiceOverLanding.voiceOverRuns() && (textInPlace == nil || textInPlace !== reader.formattedText)
    }

    /// The page of `text` is in and has its place, or has gone.
    func page(of text: FormattedTextCoordinator, isIn: Bool) {
        let new = isIn ? text : nil
        guard textInPlace !== new else { return }
        objectWillChange.send()
        textInPlace = new
    }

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
