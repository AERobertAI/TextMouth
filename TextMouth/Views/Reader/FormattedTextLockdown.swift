import Foundation
import WebKit
import TextMouthBase

// MARK: - The Lockdown (FR78)

/// How the formatted Book content's web view is shut: what it may load, what
/// may run in it, and what it keeps.
///
/// - The page's own scripts never run (`allowsContentJavaScript` is off).
///   TextMouth's script runs in a content world of its own, and its messages
///   come through a handler added for that world alone.
/// - The page is served from memory under a scheme of its own,
///   `textmouth-page:`, by `FormattedTextSchemeHandler`; no file URL and no
///   network address is ever loaded.
/// - A content rule list blocks every load but that scheme's, and the page's
///   own policy (`contentSecurityPolicy`) allows nothing but its inline style.
/// - The data store keeps nothing: no cookies, no storage, no cache.
@MainActor
enum FormattedTextLockdown {
    /// The scheme the page is served under.
    nonisolated static let scheme = "textmouth-page" // l10n: no (a URL scheme)

    /// The one address the view loads: the chapter shown.
    nonisolated static let pageAddress = "textmouth-page://book/chapter" // l10n: no (a URL)

    /// `pageAddress` as a URL; nil only if Foundation stopped reading it,
    /// which a test would show.
    nonisolated static var pageURL: URL? {
        URL(string: pageAddress)
    }

    /// The world TextMouth's script runs in, apart from the page's own.
    static let world = WKContentWorld.world(name: "TextMouthFormattedText") // l10n: no (a content world's name)

    /// The content rules: block everything, then let the page's own scheme
    /// through. Rules apply in order, and a later rule can undo an earlier
    /// one for the addresses it matches.
    nonisolated static let rules = """
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},\
    {"trigger":{"url-filter":"^textmouth-page:"},"action":{"type":"ignore-previous-rules"}}]
    """ // l10n: no (content rules)

    /// The policy the page is served with: nothing loads but the style sheet
    /// written into the page. TextMouth's script is the app's own and is not
    /// the page's to forbid.
    nonisolated static let contentSecurityPolicy = "default-src 'none'; style-src 'unsafe-inline'" // l10n: no (an HTTP header)

    /// The rules compiled, once for the app's life: nil when WebKit could not
    /// compile or keep them, which is logged. The view then loads no page and
    /// says the text cannot be shown
    /// (`FormattedTextCoordinator.Problem.cannotShow`): the rules are fixed
    /// text, so a failure is a bug, which a page loaded without them would
    /// hide.
    static let ruleList: Task<WKContentRuleList?, Never> = Task { @MainActor in
        do {
            let list = try await WKContentRuleListStore.default()?.compileContentRuleList(
                forIdentifier: "TextMouthFormattedText", // l10n: no (the rule list's identifier)
                encodedContentRuleList: rules
            )
            if list == nil { DiagnosticLog.event(.app, "FORMATTED_RULES_FAILED: WebKit gave no list") }
            return list
        } catch {
            DiagnosticLog.event(.app, "FORMATTED_RULES_FAILED: \(ErrorLogDescription.logDescription(of: error))")
            return nil
        }
    }

    /// A configuration shut as the type's comment says, serving
    /// `textmouth-page:` from `schemeHandler` and handing the script's
    /// messages to `messageHandler`.
    static func configuration(
        schemeHandler: WKURLSchemeHandler,
        messageHandler: WKScriptMessageHandler
    ) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Nothing in the page plays by itself, on either platform.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        #if os(macOS)
        // Tab passes the page's links, so it never traps the keyboard.
        configuration.preferences.tabFocusesLinks = false
        #endif
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: scheme)

        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(
            source: FormattedTextScript.source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: world
        ))
        controller.add(messageHandler, contentWorld: world, name: FormattedTextScript.name)
        return configuration
    }

    /// Whether the view may make the navigation to `url`: only its own load
    /// of its own page. A link, a form, a redirect, and a new window are all
    /// refused. A pressed web link is refused like the rest: the view goes
    /// nowhere, and the link is asked about and opened outside TextMouth
    /// (`FormattedTextCoordinator.linkPressed`, FR78's phase 4).
    nonisolated static func allowsNavigation(to url: URL?, isOwnLoad: Bool) -> Bool {
        isOwnLoad && url != nil && url == pageURL
    }
}

// MARK: - Serving the Page

/// Serves the formatted chapter under `textmouth-page:` from memory.
///
/// WebKit raises an exception when a handler answers a task it has stopped,
/// so the handler answers only tasks it still holds: one is held from its
/// start until it is answered or WebKit stops it.
@MainActor
final class FormattedTextSchemeHandler: NSObject, WKURLSchemeHandler {
    /// The document served at `FormattedTextLockdown.pageURL`.
    var document = Data()

    /// The tasks started and neither answered nor stopped.
    private var liveTasks: Set<ObjectIdentifier> = []

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        liveTasks.insert(ObjectIdentifier(urlSchemeTask))
        guard let url = urlSchemeTask.request.url, url == FormattedTextLockdown.pageURL else {
            fail(urlSchemeTask, with: URLError(.fileDoesNotExist))
            return
        }
        answer(urlSchemeTask, at: url, with: document)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        liveTasks.remove(ObjectIdentifier(urlSchemeTask))
    }

    /// Answers `task` with `data` as an HTML page, unless WebKit has stopped
    /// it or it was already answered.
    func answer(_ task: any WKURLSchemeTask, at url: URL, with data: Data) {
        guard liveTasks.remove(ObjectIdentifier(task)) != nil else { return }
        let headers = [
            "Content-Type": "text/html; charset=utf-8", // l10n: no (an HTTP header)
            "Content-Length": String(data.count), // l10n: no (an HTTP header)
            "Content-Security-Policy": FormattedTextLockdown.contentSecurityPolicy, // l10n: no (an HTTP header)
            "Cache-Control": "no-store", // l10n: no (an HTTP header)
        ]
        let response: URLResponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)
            ?? URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8") // l10n: no (a MIME type)
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    /// Fails `task` with `error`, unless WebKit has stopped it or it was
    /// already answered.
    func fail(_ task: any WKURLSchemeTask, with error: Error) {
        guard liveTasks.remove(ObjectIdentifier(task)) != nil else { return }
        task.didFailWithError(error)
    }
}

// MARK: - The Script's Messages

/// Hands the script's messages to their receiver without keeping it alive: a
/// user content controller holds its message handlers strongly, and the
/// receiver owns the web view that owns the controller.
@MainActor
final class FormattedTextMessageRelay: NSObject, WKScriptMessageHandler {
    /// What a message is handed to: its type and its block.
    var receive: ((_ type: String, _ block: Int) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only TextMouth's script, in the page itself, is heard.
        guard message.world == FormattedTextLockdown.world, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let type = body["type"] as? String, // l10n: no (a message's field)
              let block = body["block"] as? Int else { return } // l10n: no (a message's field)
        receive?(type, block)
    }
}
