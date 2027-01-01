import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The lockdown of the formatted Book content's web view (FR78): the
/// configuration's settings, the navigations it allows, the content rules,
/// a page whose own script never runs and that loads nothing else, and the
/// scheme handler, which answers no task WebKit has stopped.
@MainActor
final class FormattedTextLockdownTests: XCTestCase {

    // MARK: - The Configuration

    /// The page's scripts are off, nothing is kept, TextMouth's two scripts
    /// are added for its own world alone, and the page's scheme has the
    /// handler.
    func testTheConfigurationIsShut() throws {
        let handler = FormattedTextSchemeHandler()
        let configuration = FormattedTextLockdown.configuration(schemeHandler: handler, messageHandler: FormattedTextMessageRelay())

        XCTAssertFalse(configuration.defaultWebpagePreferences.allowsContentJavaScript)
        XCTAssertFalse(configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        XCTAssertFalse(configuration.preferences.tabFocusesLinks)
        XCTAssertEqual(configuration.mediaTypesRequiringUserActionForPlayback, .all)
        XCTAssertTrue(configuration.urlSchemeHandler(forURLScheme: FormattedTextLockdown.scheme) === handler)

        // The wait script first, as a document starts to load (it keeps a
        // book's own document out of sight until its words line up: FR78's
        // phase 5), then the script itself, as the document ends; both in
        // the main frame alone.
        let scripts = configuration.userContentController.userScripts
        XCTAssertEqual(scripts.map(\.source), [FormattedTextScript.waitSource, FormattedTextScript.source])
        XCTAssertEqual(scripts.map(\.injectionTime), [.atDocumentStart, .atDocumentEnd])
        XCTAssertEqual(scripts.map(\.isForMainFrameOnly), [true, true])
        XCTAssertNotEqual(FormattedTextLockdown.world, WKContentWorld.page)
        XCTAssertNotEqual(FormattedTextLockdown.world, WKContentWorld.defaultClient)

        // What the scripts' source says about itself stays out of the apps (FU154).
        let comments = scripts.flatMap { $0.source.split(separator: "\n") }.filter { $0.drop { $0 == " " }.hasPrefix("//") }
        XCTAssertEqual(comments, [], "a comment of a script is written \\#(/* … */)\\#")
    }

    /// The view makes one navigation: its own load of its own page. A link,
    /// a web address, a file, and another page of its own scheme are refused.
    func testOnlyTheViewsOwnLoadOfItsOwnPageIsAllowed() throws {
        let page = try XCTUnwrap(FormattedTextLockdown.pageURL)
        XCTAssertEqual(page.scheme, FormattedTextLockdown.scheme)
        XCTAssertTrue(FormattedTextLockdown.allowsNavigation(to: page, isOwnLoad: true))
        XCTAssertFalse(FormattedTextLockdown.allowsNavigation(to: page, isOwnLoad: false), "a link to the page itself")
        XCTAssertFalse(FormattedTextLockdown.allowsNavigation(to: nil, isOwnLoad: true))
        for address in ["https://example.com/", "http://example.com/", "file:///etc/hosts", "mailto:someone@example.com",
                        "textmouth-page://book/other", "textmouth-page://elsewhere/chapter", "about:blank"] {
            XCTAssertFalse(FormattedTextLockdown.allowsNavigation(to: URL(string: address), isOwnLoad: true), address)
        }
    }

    /// The rules block every address and then let the page's scheme through,
    /// in that order, and WebKit compiles them.
    func testTheRulesBlockEverythingButThePagesScheme() async throws {
        let parsed = try JSONSerialization.jsonObject(with: Data(FormattedTextLockdown.rules.utf8))
        let rules = try XCTUnwrap(parsed as? [[String: [String: String]]])
        XCTAssertEqual(rules, [
            ["trigger": ["url-filter": ".*"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^textmouth-page:"], "action": ["type": "ignore-previous-rules"]],
        ])
        XCTAssertTrue(FormattedTextLockdown.contentSecurityPolicy.hasPrefix("default-src 'none'"))
        let compiled = await FormattedTextLockdown.ruleList.value
        XCTAssertNotNil(compiled, "WebKit did not compile the content rules")
    }

    /// The rules are fixed text, so rules that did not compile are a bug:
    /// no page loads without them, the view says the text cannot be shown,
    /// and the focus a switch asks for still reaches the view.
    func testNoPageLoadsWithoutItsContentRules() async throws {
        let host = FormattedTextHost(chapters: [Chapter(title: "One", text: "Words to read.")])
        defer { host.takeDown() }
        host.coordinator.ruleList = { nil }

        host.coordinator.show(ReaderSpokenPlace(chapterIndex: 0, offset: 0))
        host.coordinator.focusSpokenBlock()
        let settled = await host.wait { !host.settled.isEmpty }
        XCTAssertTrue(settled, "the view never settled")
        XCTAssertEqual(host.settled, [false])
        XCTAssertEqual(host.coordinator.problem, .cannotShow)
        XCTAssertNil(host.coordinator.navigation, "a page was loaded without the content rules")
        XCTAssertNil(host.coordinator.webView.url)
        XCTAssertEqual(host.focusRequests, 1, "the switch's focus did not reach the view")
    }

    // MARK: - A Hostile Page

    /// A page that holds scripts of its own and asks for a picture and a
    /// script from another scheme and from the web: its scripts never run,
    /// nothing is asked of the other scheme, and TextMouth's script still
    /// runs in its own world.
    func testThePagesOwnScriptNeverRunsAndNothingElseLoads() async throws {
        let page = FormattedTextPage(rules: await FormattedTextLockdown.ruleList.value)
        defer { page.takeDown() }
        let other = FormattedTextPage.otherScheme
        let html = "<!DOCTYPE html><html><head><title>Before</title><script>document.title = 'RAN';</script></head>"
            + "<body onload=\"document.title = 'RAN'\"><p id=\"b0\" tabindex=\"-1\" dir=\"auto\">Words</p>"
            + "<img src=\"\(other)://elsewhere/picture.png\" onerror=\"document.title = 'RAN'\">"
            + "<img src=\"https://textmouth.invalid/picture.png\">"
            + "<script src=\"\(other)://elsewhere/script.js\"></script>"
            + "<link rel=\"stylesheet\" href=\"\(other)://elsewhere/style.css\"></body></html>"
        let loaded = await page.load(html)
        XCTAssertTrue(loaded, "WebKit did not load the page in this test host")
        guard loaded else { return }
        // Time for anything the page would ask for.
        try await Task.sleep(nanoseconds: 500_000_000)

        let title = await page.script("return document.title") as? String
        XCTAssertEqual(title, "Before", "a script of the page's ran")
        XCTAssertEqual(page.otherRequests, 0, "the page loaded from another scheme")
        let ownScript = await page.script("return typeof textmouth.setup") as? String
        XCTAssertEqual(ownScript, "function", "TextMouth's script did not run in its world")
        let setup = await page.script("return textmouth.setup(map)", ["map": [0, 5]]) as? [String: Any]
        XCTAssertEqual(setup?["ok"] as? Bool, true)
    }

    /// Each layer under the policy holds alone. A page given to the view
    /// itself, with no response and so no policy, asks another scheme for
    /// nothing, where the same page in a view without the content rules
    /// asks it for its picture and its style sheet; and its own script
    /// never runs, since the view runs none. Every page TextMouth serves
    /// also has its policy, which blocks the same loads and scripts first,
    /// so this is the one test that fails when the rules let a load
    /// through or the view runs a page's script.
    func testWithoutItsPolicyAPageStillAsksNothingAndRunsNothing() async throws {
        let other = FormattedTextPage.otherScheme
        let html = "<!DOCTYPE html><html><head><title>Before</title></head><body><p>Words</p>"
            + "<img src=\"\(other)://elsewhere/picture.png\">"
            + "<link rel=\"stylesheet\" href=\"\(other)://elsewhere/style.css\">"
            + "<script>document.title = 'RAN';</script></body></html>"
        let rules = await FormattedTextLockdown.ruleList.value
        XCTAssertNotNil(rules, "WebKit did not compile the content rules")
        var requests: [Int] = []
        for list in [rules, nil] {
            let page = FormattedTextPage(rules: list)
            defer { page.takeDown() }
            let loaded = await page.loadWithoutPolicy(html)
            XCTAssertTrue(loaded, "WebKit did not load the page in this test host")
            guard loaded else { return }
            // Time for anything the page would ask for.
            try await Task.sleep(nanoseconds: 500_000_000)
            requests.append(page.otherRequests)
            let title = await page.script("return document.title") as? String
            XCTAssertEqual(title, "Before", "the page's own script ran")
        }
        XCTAssertEqual(requests.first, 0, "the content rules let the page ask another scheme")
        XCTAssertGreaterThan(requests.last ?? 0, 0, "the page asked nothing even without the rules: the test sees no load")
    }

    // MARK: - The Scheme Handler

    /// What a scheme task was told, in order.
    private final class RecordingTask: NSObject, WKURLSchemeTask {
        let request: URLRequest
        /// "response", "data", "finish", and "fail", as each came.
        var events: [String] = []
        /// The response and the bytes received.
        var response: URLResponse?
        var data = Data()
        /// Told of each event as well, for a test that lets the task go and
        /// must still know what it heard.
        var onEvent: ((String) -> Void)?

        init(_ address: String) {
            request = URLRequest(url: URL(string: address) ?? URL(fileURLWithPath: "/"))
        }

        /// Keeps `event` and tells `onEvent`.
        private func record(_ event: String) {
            events.append(event)
            onEvent?(event)
        }

        func didReceive(_ response: URLResponse) {
            record("response")
            self.response = response
        }

        func didReceive(_ data: Data) {
            record("data")
            self.data.append(data)
        }

        func didFinish() {
            record("finish")
        }

        func didFailWithError(_ error: Error) {
            record("fail")
        }
    }

    /// The page's address is answered once with the document as HTML under
    /// the page's policy; any other address of the scheme fails.
    func testTheHandlerServesThePageAndNothingElse() throws {
        let handler = FormattedTextSchemeHandler()
        handler.document = Data("<p>Words</p>".utf8)
        let webView = WKWebView(frame: .zero)

        let page = RecordingTask(FormattedTextLockdown.pageAddress)
        handler.webView(webView, start: page)
        XCTAssertEqual(page.events, ["response", "data", "finish"])
        XCTAssertEqual(page.data, handler.document)
        let response = try XCTUnwrap(page.response as? HTTPURLResponse)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), "text/html; charset=utf-8")
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Security-Policy"), FormattedTextLockdown.contentSecurityPolicy)

        let other = RecordingTask("textmouth-page://book/secrets")
        handler.webView(webView, start: other)
        XCTAssertEqual(other.events, ["fail"])
    }

    /// WebKit raises an exception when a task it stopped is answered, so the
    /// handler answers only a task it still holds: not one stopped, and not
    /// one already answered or failed. (A recording task stands in for
    /// WebKit's, so nothing here can raise.)
    func testAStoppedOrAnsweredTaskIsNeverAnsweredAgain() throws {
        let handler = FormattedTextSchemeHandler()
        let webView = WKWebView(frame: .zero)
        let url = try XCTUnwrap(FormattedTextLockdown.pageURL)

        // Never started: nothing to answer.
        let stranger = RecordingTask(FormattedTextLockdown.pageAddress)
        handler.answer(stranger, at: url, with: Data())
        handler.fail(stranger, with: URLError(.cancelled))
        XCTAssertEqual(stranger.events, [])

        // Answered at its start: no second answer, and no failure after it.
        let answered = RecordingTask(FormattedTextLockdown.pageAddress)
        handler.webView(webView, start: answered)
        handler.answer(answered, at: url, with: Data())
        handler.fail(answered, with: URLError(.cancelled))
        XCTAssertEqual(answered.events, ["response", "data", "finish"])

        // Stopped by WebKit after its start: silent from then on.
        handler.webView(webView, stop: answered)
        handler.answer(answered, at: url, with: Data())
        XCTAssertEqual(answered.events, ["response", "data", "finish"])
    }

    /// A file of a book's own document is read off the main actor (FR78's
    /// phase 5), and WebKit may stop its task meanwhile. The stopped task
    /// stays held by its read until the read ends, so no task WebKit starts
    /// meanwhile can take its identity, which keys the tasks the handler
    /// holds, and be answered with this file. It is never answered, and is
    /// let go once the read ends; a task left running gets the file.
    func testABooksFileReadHoldsItsStoppedTaskUntilTheReadEnds() async throws {
        let epub = try FormattedOwnBookFixtures.makeEPUB(in: makeSandboxDirectory("HeldTask"))
        let handler = FormattedTextSchemeHandler()
        handler.files = FormattedBookFiles(
            source: FormattedBookSource(kind: .epub, fileURL: epub),
            maps: FormattedDocumentMapCache(folder: try makeSandboxDirectory("HeldTaskMaps"))
        )
        let webView = WKWebView(frame: .zero)
        let address = "textmouth-page://book/own/OEBPS/css/book.css"

        // Started and stopped before its read can run (the main actor is
        // this test's until it waits), then let go by the test.
        var heard: [String] = []
        weak var stopped: RecordingTask?
        do {
            let task = RecordingTask(address)
            task.onEvent = { heard.append($0) }
            stopped = task
            handler.webView(webView, start: task)
            handler.webView(webView, stop: task)
        }
        XCTAssertNotNil(stopped, "the stopped task was let go while its read was on its way, so another task could take its identity")

        let running = RecordingTask(address)
        handler.webView(webView, start: running)
        let end = Date().addingTimeInterval(TestMachine.allowed(10))
        while (stopped != nil || running.events.isEmpty) && Date() < end {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNil(stopped, "the read never ended, or kept the stopped task after it")
        XCTAssertEqual(heard, [], "the stopped task was answered")
        XCTAssertEqual(running.events, ["response", "data", "finish"])
        XCTAssertEqual(running.data, Data(FormattedOwnBookFixtures.styleSheet.utf8))
    }
}
