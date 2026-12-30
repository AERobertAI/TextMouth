#if os(macOS)
import AppKit
import ApplicationServices
#endif
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

#if os(macOS)
// MARK: - A Hosted Formatted Text

/// A coordinator and its web view in a window that never shows, fed with
/// made-up chapters and places: no reader, and nothing that speaks.
@MainActor
final class FormattedTextHost {
    /// The coordinator under test.
    let coordinator = FormattedTextCoordinator()
    /// The window holding its web view, never on screen.
    let window: NSWindow
    /// The book: the chapters the stand-in reader hands out.
    var chapters: [Chapter]
    /// Whether the stand-in reader is paused.
    var isPaused = true
    /// Whether the stand-in reader's book will play on by itself, as a book
    /// Where Am I? paused as it played does.
    var willPlayOn = false
    /// Whether the test says keyboard focus is in the view.
    var focusIsInView = false
    /// Whether the test says VoiceOver has gone elsewhere and left the
    /// keyboard in the view.
    var voiceOverIsElsewhere = false
    /// The view the test says holds the keyboard outside the text, or nil.
    var keyboardHolderElsewhere: ObjectIdentifier?
    /// Whether the test says the view's window is the one the person works in.
    var windowIsActive = true
    /// The book's pages while the test has them shown one at a time; nil
    /// shows a chapter.
    var pages: BookPages?
    /// How the test says the person has the text follow the speech.
    var following = FormattedTextFollowPolicy.Following()
    /// Each place the coordinator asked the reader to play from.
    private(set) var played: [ReaderSpokenPlace] = []
    /// How each loaded page settled: whether its map held.
    private(set) var settled: [Bool] = []
    /// How many times the coordinator asked for the web view to take
    /// keyboard focus. The window never becomes key, so the request is
    /// counted and not carried out.
    private(set) var focusRequests = 0
    /// Whether the test says Ask before opening web links is on.
    var asksBeforeOpeningLinks = true
    /// Each address the coordinator asked to have opened outside TextMouth.
    /// The host records them and opens nothing: no test opens a browser or
    /// a mail app.
    private(set) var opened: [URL] = []

    /// A host of `chapters` in a window of `size`.
    init(chapters: [Chapter], size: NSSize = NSSize(width: 700, height: 500)) {
        self.chapters = chapters
        window = OffscreenTestWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Formatted text test"
        coordinator.webView.frame = NSRect(origin: .zero, size: size)
        window.contentView = coordinator.webView
        coordinator.reader = FormattedTextCoordinator.Reader(
            chapter: { [weak self] index in
                guard let self, self.chapters.indices.contains(index) else { return nil }
                return self.chapters[index]
            },
            isPaused: { [weak self] in self?.isPaused ?? false },
            willPlayOn: { [weak self] in self?.willPlayOn ?? false },
            play: { [weak self] place in self?.played.append(place) },
            pages: { [weak self] in self?.pages },
            following: { [weak self] in self?.following ?? FormattedTextFollowPolicy.Following() }
        )
        coordinator.focusIsInView = { [weak self] in self?.focusIsInView ?? false }
        coordinator.keyboardHolderElsewhere = { [weak self] in self?.keyboardHolderElsewhere }
        coordinator.voiceOverIsElsewhere = { [weak self] in self?.voiceOverIsElsewhere ?? false }
        coordinator.windowIsActive = { [weak self] in self?.windowIsActive ?? false }
        coordinator.onSettled = { [weak self] follows in self?.settled.append(follows) }
        coordinator.takeKeyboardFocus = { [weak self] in self?.focusRequests += 1 }
        // The seam of every way out of the view: a recorder.
        coordinator.links = FormattedTextCoordinator.Links(
            asksFirst: { [weak self] in self?.asksBeforeOpeningLinks ?? true },
            open: { [weak self] url in self?.opened.append(url) }
        )
    }

    /// Shows `text`, a text of its own with no reader (a feed's notes),
    /// named `name` for VoiceOver, and waits for its page to settle, as
    /// `load(_:)` does for a book's place.
    @discardableResult
    func showText(
        _ text: Chapter,
        structure: MarkdownStructure?,
        name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> Bool {
        let before = settled.count
        coordinator.showText(text, structure: structure, name: name)
        return await settles(after: before, file: file, line: line)
    }

    /// Waits for a page to settle after the `before` that had, failing the
    /// test, and returning false, when none settles (WebKit did not load in
    /// this test host) or none could be shown (the content rules did not
    /// compile, or WebKit failed the load).
    private func settles(after before: Int, file: StaticString, line: UInt) async -> Bool {
        let loaded = await wait { self.settled.count > before }
        XCTAssertTrue(loaded, "No formatted page settled: WebKit did not load in this test host", file: file, line: line)
        let shown = coordinator.problem != .cannotShow
        XCTAssertTrue(
            shown,
            "No formatted page could be shown: the content rules did not compile, or WebKit failed the load",
            file: file, line: line
        )
        return loaded && shown
    }

    /// Waits, up to `seconds` (scaled for the machine), until `condition`
    /// holds; returns whether it came to hold.
    func wait(_ seconds: TimeInterval = 20, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(TestMachine.allowed(seconds))
        while !condition() {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    /// Shows `place`, which the test expects to load a page, and waits for
    /// the page to settle. Fails the test, and returns false, when no page
    /// settles (WebKit did not load in this test host) or none could be
    /// shown (the content rules did not compile, or WebKit failed the load),
    /// so that the test stops at the cause rather than at the page's state.
    @discardableResult
    func load(_ place: ReaderSpokenPlace, file: StaticString = #filePath, line: UInt = #line) async -> Bool {
        let before = settled.count
        coordinator.show(place)
        return await settles(after: before, file: file, line: line)
    }

    /// Tells the coordinator of the listener's skips to `places`, one right
    /// after the other, and waits until VoiceOver has landed, or was left
    /// where it is, and any page that this loads is ready.
    func skip(to places: ReaderSpokenPlace...) async {
        for place in places { coordinator.commandMoved(to: place) }
        let ended = await wait { self.coordinator.landing == nil && (self.coordinator.isReady || self.coordinator.problem != nil) }
        XCTAssertTrue(ended, "the landing after a skip never came")
    }

    /// Runs `body`, a function body, in the script's world of the page, as
    /// the coordinator calls the script; nil when the call fails.
    @discardableResult
    func script(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        try? await coordinator.webView.callAsyncJavaScript(
            body, arguments: arguments, in: nil, contentWorld: FormattedTextLockdown.world
        )
    }

    /// WebKit's names for what the context menu of the page's `place` offers after a right click, or nil when none opens within
    /// `seconds` (scaled for the machine). The menu opens on screen, so only a test on GitHub's runner asks.
    func menuCommands(at place: NSPoint, within seconds: TimeInterval) async throws -> [NSUserInterfaceItemIdentifier]? {
        var names: [NSUserInterfaceItemIdentifier]?
        let session = ClientMenuSession { menu in names = menu.items.compactMap(\.identifier) }
        let center = NotificationCenter.default, opens = NSMenu.didBeginTrackingNotification
        center.addObserver(session, selector: #selector(ClientMenuSession.menuBeganTracking(_:)), name: opens, object: nil)
        defer {
            center.removeObserver(session)
            session.end()
        }
        coordinator.webView.rightMouseDown(with: try Self.rightClick(at: place, in: coordinator.webView))
        _ = await wait(seconds) { session.isDone }
        return names
    }

    /// A right click at `place` of `view`.
    static func rightClick(at place: NSPoint, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: view.convert(place, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// Takes the web view out of its window and closes the window.
    func takeDown() {
        window.contentView = NSView()
        window.close()
    }
}

// MARK: - The Paragraph Marked as Current

extension FormattedTextCoordinator {
    /// The blocks the page marks as the current ones (`aria-current`),
    /// asked every 20 ms until they are `blocks`, for at most `seconds`
    /// (scaled for the machine): the page answers a paint on a later turn
    /// of its own, and the mark follows a change of the reader's state on
    /// a later turn of the main queue's.
    func currentBlocks(becoming blocks: [String], within seconds: TimeInterval = 10) async -> [String] {
        let limit = Date().addingTimeInterval(TestMachine.allowed(seconds))
        var current = (await scriptState())["currentBlocks"] as? [String] ?? []
        while current != blocks, Date() < limit {
            try? await Task.sleep(nanoseconds: 20_000_000)
            current = (await scriptState())["currentBlocks"] as? [String] ?? []
        }
        return current
    }
}

// MARK: - A Client WebKit Answers

extension XCTestCase {
    /// Skips the running test where this test host is not a trusted
    /// accessibility client, since WebKit then gives it none of the
    /// formatted text's accessibility tree; where it is trusted, a tree that
    /// never appears is the test's own failure.
    ///
    /// WebKit builds the tree at the first request of any client, but a
    /// page's web content process answers a client only when the app says
    /// that client holds the Accessibility permission (WebKit's
    /// `WebProcessProxy::requestAXAuthenticationDecision`, a check of the
    /// privacy database since 2020). The tests' client is the test host
    /// itself: one that xcodebuild started was not trusted on this Mac (TL33)
    /// and saw no web area on GitHub's runner (train 1207-1453), and an
    /// XCTest run started from a shell whose app holds the permission saw
    /// the whole tree (FR78's builder, `FORMATTED_AX elements=31`).
    /// `AXIsProcessTrusted()` asks the same database about this process,
    /// and never shows the permission's dialog. FU42 is to test the tree
    /// where its client is trusted: a Mac UI test on GitHub.
    func skipUnlessTrustedAccessibilityClient() throws {
        guard AXIsProcessTrusted() else {
            throw XCTSkip(
                "This test host lacks the Accessibility permission, and WebKit gives the formatted text's accessibility tree "
                    + "only to a client that holds it; FU42 is to read the tree in a Mac UI test on GitHub, through XCUIElement"
            )
        }
    }
}

#endif

// MARK: - A Locked Page

/// A web view with the formatted text's lockdown and scheme handler but no
/// coordinator, for the tests that serve a document of their own: the
/// lockdown's, and the measurements'.
@MainActor
final class FormattedTextPage: NSObject, WKNavigationDelegate {
    /// The scheme of the second handler, which counts what the page asks of
    /// it and answers nothing.
    static let otherScheme = "textmouth-other"

    /// Serves the document at the page's address.
    let handler: FormattedTextSchemeHandler
    /// The web view, shut as the app's is.
    let webView: WKWebView
    #if os(macOS)
    /// The window holding it, never on screen.
    let window: NSWindow
    #endif
    /// How many loads the page asked of `otherScheme`.
    private(set) var otherRequests = 0
    /// Each message of the script's, as "type:block".
    private(set) var messages: [String] = []
    /// How many loads have finished, and how many failed.
    private(set) var finished = 0
    private(set) var failed = 0

    /// A page of `size` with the content rules `rules`, when given.
    /// Only the Mac's layout tests need a window.
    init(rules: WKContentRuleList?, size: CGSize = CGSize(width: 700, height: 500)) {
        let relay = FormattedTextMessageRelay()
        let handler = FormattedTextSchemeHandler()
        let configuration = FormattedTextLockdown.configuration(schemeHandler: handler, messageHandler: relay)
        if let rules { configuration.userContentController.add(rules) }
        // The second scheme's handler, registered before the web view is
        // made, as WebKit requires.
        let counter = RequestCounter()
        configuration.setURLSchemeHandler(counter, forURLScheme: Self.otherScheme)
        self.handler = handler
        self.counter = counter
        webView = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        #if os(macOS)
        window = OffscreenTestWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false
        )
        #endif
        super.init()
        #if os(macOS)
        window.isReleasedWhenClosed = false
        window.title = "Formatted page test"
        window.contentView = webView
        #endif
        webView.navigationDelegate = self
        relay.receive = { [weak self] type, block in self?.messages.append("\(type):\(block)") }
        counter.onRequest = { [weak self] in self?.otherRequests += 1 }
    }

    /// Counts the other scheme's requests.
    private let counter: RequestCounter

    /// Answers every request of the other scheme by failing it, after
    /// telling the page that one came.
    private final class RequestCounter: NSObject, WKURLSchemeHandler {
        /// Called at each request.
        var onRequest: (() -> Void)?

        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            onRequest?()
            urlSchemeTask.didFailWithError(URLError(.resourceUnavailable))
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished += 1
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed += 1
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed += 1
    }

    /// Serves `html` at the page's address, loads it, and waits up to
    /// `seconds` (scaled for the machine) for the load to finish; returns
    /// whether it did. Only this load's end counts: the counts are the
    /// page's whole life's, and the measurement test loads one page after
    /// another into the same view.
    func load(_ html: String, seconds: TimeInterval = 30) async -> Bool {
        guard let url = FormattedTextLockdown.pageURL else { return false }
        handler.document = Data(html.utf8)
        return await load(at: url, seconds: seconds)
    }

    /// Loads `url`, an address of the page's own scheme (the page's own, or
    /// a file of the book the handler serves), and waits up to `seconds`
    /// (scaled for the machine) for the load to finish; returns whether it
    /// did.
    func load(at url: URL, seconds: TimeInterval = 30) async -> Bool {
        await waitForLoad(seconds: seconds) { _ = webView.load(URLRequest(url: url)) }
    }

    /// Gives the view `html` itself, at the page's address: no response
    /// comes with it, and so no policy, which leaves the content rules
    /// alone between the page and what it asks for. Waits as
    /// `load(at:)` does.
    func loadWithoutPolicy(_ html: String, seconds: TimeInterval = 30) async -> Bool {
        await waitForLoad(seconds: seconds) { _ = webView.loadHTMLString(html, baseURL: FormattedTextLockdown.pageURL) }
    }

    /// Starts a load by `start` and waits up to `seconds` (scaled for the
    /// machine) for it to end; returns whether it finished.
    private func waitForLoad(seconds: TimeInterval, _ start: () -> Void) async -> Bool {
        let finishedBefore = finished
        let before = finished + failed
        start()
        let end = Date().addingTimeInterval(TestMachine.allowed(seconds))
        while finished + failed == before {
            if Date() > end { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return finished > finishedBefore
    }

    /// Runs `body`, a function body, in TextMouth's world, as the
    /// coordinator calls the script; nil when the call fails.
    func script(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        try? await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: FormattedTextLockdown.world)
    }

    /// Stop any unfinished load and close the Mac's window.
    func takeDown() {
        webView.stopLoading()
        #if os(macOS)
        window.contentView = NSView()
        window.close()
        #endif
    }
}
