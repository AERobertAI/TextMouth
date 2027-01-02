import UIKit
import WebKit
import XCTest
@testable import TextMouth

/// Formatted text on the iPhone's reader while its page isn't in (B389): with VoiceOver on, the plain text stands in for the
/// page, in the reader's own screen over a book held in memory. VoiceOver doesn't run here, so each test answers whether it
/// does; `FormattedTextVoiceOverUITests` has the real one.
@MainActor
final class PhoneFormattedTextStandInTests: XCTestCase {
    /// How long WebKit has to show a page, on a busy Mac too.
    private static let patience: TimeInterval = 60

    /// Shows a book's formatted text on the reader's screen until the test ends, for a listener whose VoiceOver runs as
    /// `voiceOverRuns` says. `text` gives what runs the web view, once the screen has made it.
    private func openBook(voiceOverRuns: Bool) throws -> (window: UIWindow, text: () -> FormattedTextCoordinator?) {
        let (saved, savedPlace) = (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isOnElement)
        VoiceOverLanding.voiceOverRuns = { voiceOverRuns }
        let reader = makeLongBookReader(parts: 1)
        // The book has no file. An alert would say so over the page, and VoiceOver would be on that.
        reader.dismissErrorAlert()
        reader.settingsViewModel.bookContentMode = .formatted
        let preferences = makeSandboxedPreferences("formatted-stand-in")
        let session = PhoneSession(
            library: reader.libraryViewModel, settings: reader.settingsViewModel,
            soundEffects: SoundEffectService(preferences: preferences, player: SilentSoundEffectPlayer()),
            notificationCenter: NotificationCenter(), preferences: preferences,
            config: makeConfigService(fileURL: try makeSandboxDirectory("Stand-in").appendingPathComponent("config.json")),
            makeReader: { _ in reader }
        )
        XCTAssertNotNil(session.open(reader.book))
        let window = try phoneWindow(showing: PhoneReaderView(session: session))
        addTeardownBlock { @MainActor in
            window.isHidden = true
            window.rootViewController = nil
            VoiceOverLanding.shared.listenerActed()
            VoiceOverLanding.voiceOverRuns = saved
            VoiceOverLanding.isOnElement = savedPlace
            reader.close()
        }
        return (window, { reader.formattedText })
    }

    /// The plain text in `window`, or nil while there is none.
    private func plainText(in window: UIWindow) -> UIView? {
        views(in: window) { $0 is PhoneBookTextView }.first
    }

    /// What a request for focus on Book content finds.
    private var bookContent: UIView? { PhoneFocusRegistry.shared.view(for: .bookContent) }

    /// Waits until the page of `text` has Book content's place in `window`, and returns its web view.
    private func waitForThePage(in window: UIWindow, of text: () -> FormattedTextCoordinator?) throws -> WKWebView {
        let isThere = eventually(within: Self.patience) { text()?.isReady == true && plainText(in: window) == nil }
        XCTAssertTrue(isThere, "ready: \(text()?.isReady == true), plain text: \(plainText(in: window) != nil)")
        let page = try XCTUnwrap(text()?.webView)
        XCTAssertFalse(page.accessibilityElementsHidden, "VoiceOver is kept from a page that is in")
        XCTAssertTrue(bookContent === page, "Book content is \(String(describing: bookContent))")
        return page
    }

    /// Ends the process of the `page` that `text` shows. It loads again only once the closure returned has been called.
    private func endProcess(of page: WKWebView, shownBy text: FormattedTextCoordinator) -> () -> Void {
        let rules = text.ruleList
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        text.ruleList = {
            for await _ in held {}
            return await rules()
        }
        text.webViewWebContentProcessDidTerminate(page)
        return { hold.finish() }
    }

    /// Puts VoiceOver on the plain text or elsewhere, and tells the app that it has landed. The app can read no element here, as
    /// between any two landings, which counts as in the page unless another screen covers the reader.
    private func landVoiceOver(onThePlainText isOnIt: Bool) {
        VoiceOverLanding.isOnElement = { isOnIt && $0 is PhoneBookTextView }
        NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil)
    }

    /// A book that opens: VoiceOver finds the plain text, and that alone, until the page is in.
    func testThePlainTextStandsInUntilThePageIsIn() throws {
        let (window, text) = try openBook(voiceOverRuns: true)
        XCTAssertTrue(eventually(within: Self.patience) { text() != nil })
        let plain = try XCTUnwrap(plainText(in: window) as? PhoneBookTextView, "Nothing stood in for the page")
        XCTAssertTrue(plain.text.contains("Page 1 of part 1"), plain.text)
        XCTAssertEqual(text()?.webView.accessibilityElementsHidden, true, "VoiceOver would find the text twice")
        XCTAssertTrue(bookContent === plain, """
        Book content is \(String(describing: bookContent)), in a window \(bookContent?.window != nil), in this one \(bookContent?.window === window); \
        this window has \(views(in: window) { $0 is PhoneBookTextView || $0 is WKWebView })
        """)
        _ = try waitForThePage(in: window, of: text)
    }

    /// A page whose process has ended is stood in for as well. A listener on the plain text reads on there, though the page is
    /// in again, and finds the page once they have been elsewhere.
    func testAListenerReadsOnInThePlainTextUntilTheyLeaveIt() throws {
        let (window, text) = try openBook(voiceOverRuns: true)
        let page = try waitForThePage(in: window, of: text)
        let formatted = try XCTUnwrap(text())
        let loadAgain = endProcess(of: page, shownBy: formatted)
        XCTAssertTrue(eventually { plainText(in: window) != nil }, "Nothing stood in for a page that went")
        XCTAssertTrue(page.accessibilityElementsHidden)
        XCTAssertTrue(bookContent === plainText(in: window))

        landVoiceOver(onThePlainText: true)
        XCTAssertTrue(formatted.focusIsInView(), "VoiceOver counts as elsewhere")
        loadAgain()
        XCTAssertTrue(eventually(within: Self.patience) { formatted.isReady })
        letTheMainQueueRun(for: 0.5)
        XCTAssertNotNil(plainText(in: window), "The text went from under VoiceOver")
        XCTAssertTrue(page.accessibilityElementsHidden)

        window.rootViewController?.present(UIViewController(), animated: false)
        landVoiceOver(onThePlainText: false)
        XCTAssertTrue(try waitForThePage(in: window, of: text) === page)
    }

    /// The last that the app was told of VoiceOver can be a landing on nothing it could read. VoiceOver isn't on the plain text by
    /// then, so a page that comes in takes its place all the same.
    func testAPageThatComesInAfterALandingOnNothingTakesItsPlace() throws {
        let (window, text) = try openBook(voiceOverRuns: true)
        let page = try waitForThePage(in: window, of: text)
        let formatted = try XCTUnwrap(text())
        let loadAgain = endProcess(of: page, shownBy: formatted)
        XCTAssertTrue(eventually { plainText(in: window) != nil }, "Nothing stood in for a page that went")
        landVoiceOver(onThePlainText: false)
        XCTAssertFalse(formatted.focusIsInView(), "A command would take VoiceOver into the text")
        loadAgain()
        XCTAssertTrue(try waitForThePage(in: window, of: text) === page)
        XCTAssertFalse(formatted.focusIsInView(), "The text would hold still while the book plays")
    }

    /// One screen can still be closing as the next one opens. What it makes last goes with it, and a request for focus on Book
    /// content finds the next one's text.
    func testAScreenThatClosesLeavesBookContentToTheNext() throws {
        let (closing, text) = try openBook(voiceOverRuns: true)
        let page = try waitForThePage(in: closing, of: text)
        let (next, nextText) = try openBook(voiceOverRuns: true)
        let nextPage = try waitForThePage(in: next, of: nextText)

        let loadAgain = endProcess(of: page, shownBy: try XCTUnwrap(text()))
        defer { loadAgain() }
        XCTAssertTrue(eventually { plainText(in: closing) != nil }, "Nothing stood in for a page that went")
        closing.isHidden = true
        closing.rootViewController = nil
        XCTAssertTrue(bookContent === nextPage, "Book content is \(String(describing: bookContent))")
    }

    /// Without VoiceOver nobody sees the plain text in the page's place.
    func testNothingStandsInWithoutVoiceOver() throws {
        let (window, text) = try openBook(voiceOverRuns: false)
        XCTAssertTrue(eventually(within: Self.patience) { text() != nil })
        XCTAssertNil(plainText(in: window))
        XCTAssertEqual(text()?.webView.accessibilityElementsHidden, false)
        _ = try waitForThePage(in: window, of: text)
    }

    /// VoiceOver that is switched on after the page came in finds that page, and keeps its place in it when the reader's screen is
    /// drawn again.
    func testVoiceOverSwitchedOnLaterFindsThePageThatIsIn() throws {
        let (window, text) = try openBook(voiceOverRuns: false)
        let page = try waitForThePage(in: window, of: text)
        VoiceOverLanding.voiceOverRuns = { true }
        NotificationCenter.default.post(name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        // A change that draws the reader's screen again.
        window.traitOverrides.preferredContentSizeCategory = .extraLarge
        letTheMainQueueRun(for: 0.5)
        XCTAssertNil(plainText(in: window), "The plain text took the place of a page that is in")
        XCTAssertFalse(page.accessibilityElementsHidden, "VoiceOver was thrown out of the page")
        XCTAssertTrue(bookContent === page, "Book content is \(String(describing: bookContent))")
    }
}
