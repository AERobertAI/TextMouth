import Combine
import Foundation
import WebKit
import TextMouthBase
import TextMouthParsers

/// Runs the formatted Book content (FR78): it owns the locked-down web view,
/// writes and loads the chapter speech is in, and follows the reader's place
/// with two highlights and `aria-current`, by the rules of
/// `FormattedTextFollowPolicy`. Both apps use it; each platform's view only
/// hosts `webView` and tells the coordinator where keyboard focus is.
///
/// What it never does: move VoiceOver. While focus is in the view it neither
/// scrolls nor loads; it gives the view focus only when asked
/// (`focusSpokenBlock()`), and it has no live region and no timer.
@MainActor
final class FormattedTextCoordinator: NSObject, ObservableObject, WKNavigationDelegate {
    /// What the coordinator asks of the reader whose book it shows. A struct
    /// of closures, so a test drives the coordinator with made-up places and
    /// no reader that speaks.
    struct Reader {
        /// The book's chapter `index`, or nil when it has none there.
        var chapter: (_ index: Int) -> Chapter?
        /// Whether the book is paused or stopped: only then does activating
        /// a paragraph play from it.
        var isPaused: () -> Bool
        /// Moves the book to a place, keeping the old one for Go Back, and
        /// plays from it.
        var play: (_ place: ReaderSpokenPlace) -> Void
    }

    // MARK: State the views read

    /// What keeps the view from following speech: each is a bug, which is
    /// logged, and the platform's view says it under the web view.
    enum Problem: Equatable, Sendable {
        /// The page's text was not the reading text's length, so the
        /// highlights stopped rather than paint the wrong words
        /// (`BookContentWording.cannotFollow`).
        case cannotFollow
        /// No page could be shown: the content rules did not compile, or the
        /// load failed (`BookContentWording.cannotShow`).
        case cannotShow
    }

    /// What keeps the view from following speech in the page shown; nil
    /// while nothing does.
    @Published private(set) var problem: Problem?

    /// The web view, which each platform's view hosts.
    let webView: WKWebView

    /// The reader followed; nil shows nothing.
    var reader: Reader?

    /// Whether keyboard focus, and so VoiceOver's cursor, is in the web
    /// view. The platform's view answers; nothing has focus until it does.
    var focusIsInView: () -> Bool = { false }

    /// Gives the web view keyboard focus. The platform's view does it.
    var takeKeyboardFocus: () -> Void = {}

    /// The time, which a test sets.
    var now: () -> Date = { Date() }

    /// Writes a window of a chapter as its document: the writer, unless a
    /// test hands in a document whose map does not fit.
    var write: (_ chapter: Chapter, _ window: Range<Int>) -> FormattedChapter = {
        FormattedChapterWriter.write($0, range: $1)
    }

    /// The compiled content rules: the app's, unless a test hands in none.
    var ruleList: @MainActor () async -> WKContentRuleList? = { await FormattedTextLockdown.ruleList.value }

    /// Called once a loaded page's map has been checked, with whether it
    /// held, or once no page could be shown, with false: how a test waits
    /// for a page.
    var onSettled: ((_ follows: Bool) -> Void)?

    // MARK: State of the page

    /// What the view shows, set as its load begins.
    private(set) var shown: FormattedTextFollowPolicy.Shown?

    /// The document shown, with its blocks.
    private(set) var chapter: FormattedChapter?

    /// Whether the page shown has loaded and its map held.
    private(set) var isReady = false

    /// The block VoiceOver, or the keyboard, was last on in the page shown.
    private(set) var focusedBlock: Int?

    /// The latest place the reader gave.
    private var place: ReaderSpokenPlace?

    /// The ranges last sent to the page; nil when the next must be sent
    /// whatever it is (after a load, and when focus leaves the view).
    private var painted: FormattedTextFollowPolicy.Ranges?

    /// Whether the next paint scrolls whatever has focus: the first paint of
    /// a page, which loads scrolled to its top.
    private var scrollsOnNextPaint = false

    /// Whether the view takes focus on the spoken block once its page is
    /// ready (`focusSpokenBlock()` asked before then).
    private var focusesWhenReady = false

    /// When the person last scrolled the view.
    private(set) var lastScroll: Date?

    /// Counts the loads, so an answer to an earlier page's question is
    /// dropped.
    private var generation = 0

    /// The navigation of the latest load, once it has reached WebKit; nil
    /// from the moment a load begins until then.
    private(set) var navigation: WKNavigation?

    /// Whether the page shown was loaded again after its web content process
    /// ended. A page is loaded again once: one whose process ends after
    /// every load would otherwise load forever.
    private var reloadedAfterEnd = false

    /// Whether the content rules are in the view.
    private var hasRules = false

    /// The reading text of the chapter shown, kept to tell whether a
    /// replaced book text changed it. It shares the chapter's storage, so it
    /// costs no memory, and comparing it with the same text again is instant.
    private var shownText = ""

    /// Serves the page.
    private let schemeHandler: FormattedTextSchemeHandler

    /// The view's content controller, which takes the rules once compiled.
    private let contentController: WKUserContentController

    /// What the coordinator follows of a reader (`follow(_:)`).
    var subscriptions: Set<AnyCancellable> = []

    override init() {
        let relay = FormattedTextMessageRelay()
        let schemeHandler = FormattedTextSchemeHandler()
        let configuration = FormattedTextLockdown.configuration(schemeHandler: schemeHandler, messageHandler: relay)
        self.schemeHandler = schemeHandler
        contentController = configuration.userContentController
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        #if os(macOS)
        webView.allowsMagnification = false
        #endif
        relay.receive = { [weak self] type, block in self?.receive(type, block: block) }
    }

    // MARK: - What the Reader Tells It

    /// The reader's place is `place`: load its chapter, paint it, or hold
    /// still, as the follow rules say.
    func show(_ place: ReaderSpokenPlace) {
        self.place = place
        follow()
    }

    /// The reader's book content was replaced. When the chapter shown reads
    /// differently now (its edited text was shown), the page is of the old
    /// text and its map is wrong, so it loads again whatever has focus; a
    /// replacement that left the chapter's text alone changes nothing.
    func contentChanged() {
        guard let shown, reader?.chapter(shown.chapterIndex)?.text != shownText else { return }
        self.shown = nil
        follow()
    }

    /// Puts keyboard focus, which VoiceOver's cursor follows, on the block
    /// being spoken; asked while a page loads, it waits for the page. On a
    /// page that cannot follow speech, or one that does not hold the place,
    /// or when no page could be shown, the view itself takes focus, so focus
    /// is never left on the text that has gone. Only a command of the
    /// person's calls it: the switch from Plain Text made with focus on the
    /// text.
    func focusSpokenBlock() {
        guard isReady || problem != nil else {
            focusesWhenReady = true
            return
        }
        focusesWhenReady = false
        takeKeyboardFocus()
        guard isReady, let chapter, let place, shown?.chapterIndex == place.chapterIndex,
              let block = chapter.blockIndex(at: place.offset) else { return }
        call("return textmouth.focusBlock(block)", ["block": block]) // l10n: no (script)
    }

    // MARK: - Following

    /// Acts on the latest place by the follow rules.
    private func follow() {
        guard let place, let chapter = reader?.chapter(place.chapterIndex) else { return }
        let mayMove = FormattedTextFollowPolicy.mayMove(
            focusIsInView: focusIsInView(),
            secondsSinceScroll: lastScroll.map { now().timeIntervalSince($0) }
        )
        switch FormattedTextFollowPolicy.step(for: place, in: chapter.text, shown: shown, mayMove: mayMove) {
        case .load(let window):
            load(chapter, index: place.chapterIndex, window: window)
        case .paint(let scrolls):
            // The block of the page shown that holds the place bounds its
            // sentence.
            let block = self.chapter.flatMap { shown in shown.blockIndex(at: place.offset).map { shown.blocks[$0].range } }
            paint(
                FormattedTextFollowPolicy.ranges(in: chapter.text, at: place.offset, cached: painted, block: block),
                scrolls: scrolls
            )
        case .clear:
            paint(.none, scrolls: false)
        }
    }

    /// Sends `ranges` to the page, unless they are the ones it has. A page
    /// with a problem is never ready.
    private func paint(_ ranges: FormattedTextFollowPolicy.Ranges, scrolls: Bool) {
        guard isReady, ranges != painted else { return }
        painted = ranges
        let scrolls = scrolls || scrollsOnNextPaint
        scrollsOnNextPaint = false
        call("return textmouth.show(s0, s1, w0, w1, scroll)", [ // l10n: no (script)
            "s0": ranges.sentence.lowerBound, "s1": ranges.sentence.upperBound,
            "w0": ranges.word.lowerBound, "w1": ranges.word.upperBound,
            "scroll": scrolls,
        ])
    }

    /// Writes `window` of `chapter` and loads it, once the content rules are
    /// compiled.
    private func load(_ chapter: Chapter, index: Int, window: Range<Int>) {
        let formatted = write(chapter, window)
        self.chapter = formatted
        shownText = chapter.text
        shown = FormattedTextFollowPolicy.Shown(
            chapterIndex: index, window: formatted.range, textLength: chapter.text.utf16Length
        )
        isReady = false
        problem = nil
        painted = nil
        scrollsOnNextPaint = true
        focusedBlock = nil
        reloadedAfterEnd = false
        // The page this load replaces may still be loading, and WebKit's word
        // that it finished or failed may come before this load reaches
        // WebKit: that word is the old page's, not this one's, and the map
        // set up against it would be this page's.
        navigation = nil
        schemeHandler.document = Data(formatted.html.utf8)
        generation += 1
        let generation = generation
        let ruleList = ruleList
        Task { [weak self] in
            let rules = await ruleList()
            guard let self, generation == self.generation else { return }
            // The rules are fixed text, so a list that did not compile is a
            // bug, logged where it is compiled: no page loads without them.
            guard let rules, let url = FormattedTextLockdown.pageURL else {
                self.cannotShow()
                return
            }
            if !self.hasRules {
                self.contentController.add(rules)
                self.hasRules = true
            }
            self.navigation = self.webView.load(URLRequest(url: url))
        }
    }

    /// Gives the loaded page its map, and starts following once the page
    /// says every block's length is the map's.
    private func setUp() {
        guard let chapter else { return }
        let generation = generation
        call("return textmouth.setup(map)", ["map": chapter.scriptMap]) { [weak self] result in // l10n: no (script)
            guard let self, generation == self.generation else { return }
            let answer = (try? result.get()) as? [String: Any]
            if answer?["ok"] as? Bool == true { // l10n: no (the script's answer)
                self.isReady = true
                self.follow()
            } else {
                // A bug of the writer's or the script's: say so, and paint
                // nothing rather than paint the wrong words.
                self.problem = .cannotFollow
                let block = answer?["block"] as? Int ?? -1 // l10n: no (the script's answer)
                let expected = answer?["expected"] as? Int ?? -1 // l10n: no (the script's answer)
                let found = answer?["found"] as? Int ?? -1 // l10n: no (the script's answer)
                DiagnosticLog.event(
                    .playback,
                    "FORMATTED_MAP_MISMATCH: block=\(block) expected=\(expected) found=\(found) blocks=\(chapter.blocks.count) answered=\(answer != nil)"
                )
            }
            self.settled()
        }
    }

    /// Ends a load, ready or with a problem: gives the view the focus a
    /// switch asked for while the page loaded, and tells a waiting test.
    private func settled() {
        if focusesWhenReady { focusSpokenBlock() }
        onSettled?(isReady)
    }

    /// Gives up on the page: no load or answer still on its way is taken for
    /// it, and the view says the text cannot be shown.
    private func cannotShow() {
        navigation = nil
        generation += 1
        isReady = false
        problem = .cannotShow
        settled()
    }

    // MARK: - The Script

    /// Calls `body`, a function body, in the script's world, with
    /// `arguments` as its variables. A call that fails is logged, since
    /// nothing else would show it.
    private func call(
        _ body: String,
        _ arguments: [String: Any],
        then completion: ((Result<Any, Error>) -> Void)? = nil
    ) {
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: FormattedTextLockdown.world) { result in
            if case .failure(let error) = result {
                DiagnosticLog.event(.playback, "FORMATTED_SCRIPT_FAILED: \(ErrorLogDescription.logDescription(of: error))")
            }
            completion?(result)
        }
    }

    /// What the page holds (`state(full)` of the script), for tests and
    /// diagnosis.
    func scriptState(full: Bool = false) async -> [String: Any] {
        let answer = try? await webView.callAsyncJavaScript(
            "return textmouth.state(full)", // l10n: no (script)
            arguments: ["full": full], // l10n: no (script)
            in: nil,
            contentWorld: FormattedTextLockdown.world
        )
        return (answer as? [String: Any]) ?? [:]
    }

    /// Takes a message of the script's.
    private func receive(_ type: String, block: Int) {
        switch type {
        case "activate": // l10n: no (a message's type)
            // Pressed through accessibility, or double-clicked: while the
            // book is paused, play from the block's start.
            guard let reader, reader.isPaused(), let shown, let chapter,
                  chapter.blocks.indices.contains(block) else { return }
            reader.play(ReaderSpokenPlace(chapterIndex: shown.chapterIndex, offset: chapter.blocks[block].range.lowerBound))
        case "focus": // l10n: no (a message's type)
            focusedBlock = block >= 0 ? block : nil
            // The block's number alone, never its text: the hand tests read
            // these lines to see whether VoiceOver's moves reach the app.
            DiagnosticLog.event(.focus, "FORMATTED_FOCUS block=\(block)")
        case "blur": // l10n: no (a message's type)
            // Focus left the view: catch up with speech.
            painted = nil
            follow()
        case "scroll": // l10n: no (a message's type)
            lastScroll = now()
        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let isOwnLoad = navigationAction.navigationType == .other && navigationAction.targetFrame?.isMainFrame == true
        return FormattedTextLockdown.allowsNavigation(to: navigationAction.request.url, isOwnLoad: isOwnLoad) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Only the latest load's page is set up: an earlier one's map is gone.
        guard isLatest(navigation) else { return }
        setUp()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        noteFailedLoad(navigation, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        noteFailedLoad(navigation, error)
    }

    /// Logs the failure of the latest load, a bug since the page is served
    /// from memory, and says the text cannot be shown; a load a later load
    /// replaced was cancelled by it and is nothing to report.
    private func noteFailedLoad(_ navigation: WKNavigation?, _ error: Error) {
        guard isLatest(navigation) else { return }
        DiagnosticLog.event(.playback, "FORMATTED_LOAD_FAILED: \(ErrorLogDescription.logDescription(of: error))")
        cannotShow()
    }

    /// The page's web content process ended: WebKit ends one that takes too
    /// much memory, and the system may end one under pressure. The view is
    /// left blank, and each paint's call would fail and be logged, so the
    /// page is loaded again, once; a page whose process ends again cannot be
    /// shown.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let shown else { return }
        DiagnosticLog.event(.playback, "FORMATTED_LOAD_FAILED: the page's web content process ended")
        guard !reloadedAfterEnd, let chapter = reader?.chapter(shown.chapterIndex) else {
            cannotShow()
            return
        }
        load(chapter, index: shown.chapterIndex, window: shown.window)
        // Set after load(), which clears it for each new page.
        reloadedAfterEnd = true
    }

    /// Whether `navigation` is the latest load's: not one a later load
    /// replaced, and not a nil one WebKit sends while no load has reached it
    /// (`===` holds for two nils).
    private func isLatest(_ navigation: WKNavigation?) -> Bool {
        navigation != nil && navigation === self.navigation
    }
}

// MARK: - Following a Reader

extension FormattedTextCoordinator {
    /// Follows `viewModel`: shows its place now and at each refresh of it,
    /// loads again when its text is replaced, and plays from an activated
    /// paragraph through it.
    func follow(_ viewModel: ReaderViewModel) {
        reader = Reader(
            chapter: { [weak viewModel] index in
                guard let chapters = viewModel?.content?.chapters, chapters.indices.contains(index) else { return nil }
                return chapters[index]
            },
            isPaused: { [weak viewModel] in viewModel.map { !$0.isPlaybackUnderWay } ?? false },
            play: { [weak viewModel] place in
                guard let viewModel, viewModel.navigatePreservingReturnPosition(
                    chapterIndex: place.chapterIndex, characterOffset: place.offset
                ) else { return }
                viewModel.playUnlessUnderWay()
            }
        )
        subscriptions = [
            viewModel.spokenPlace.sink { [weak self] place in self?.show(place) },
            // Published before the change: act on the main queue's next
            // turn, when the reader holds the new text.
            viewModel.$content.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.contentChanged() }
            },
        ]
        viewModel.formattedText = self
        show(ReaderSpokenPlace(chapterIndex: viewModel.displayChapterIndex, offset: viewModel.displayCharacterOffset))
    }
}
