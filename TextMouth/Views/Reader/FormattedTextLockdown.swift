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
/// - The page is served under a scheme of its own, `textmouth-page:`, by
///   `FormattedTextSchemeHandler`: from memory, or, for a book's own
///   document (phase 5), from the book's package or archive, by a path
///   that cannot leave the book (`FormattedBookSource.bookPath(of:)`). No
///   file URL and no network address is ever loaded.
/// - A content rule list blocks every load but that scheme's. The policy of
///   a page TextMouth wrote (`contentSecurityPolicy`) allows nothing but
///   its inline style; a book's own document's
///   (`ownContentSecurityPolicy(usesBookStyle:)`) also allows the book's
///   own pictures, style sheets, and fonts, from that scheme alone.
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

    /// The policy a book's own document is served with (phase 5): its
    /// pictures load from the book (or from the document itself, as `data:`
    /// addresses), and, with the book's style on, so do its style sheets
    /// and fonts. Nothing else loads, from anywhere: no script, no sound or
    /// video, no frame. With the book's style off no style sheet loads at
    /// all; the inline allowance stays for TextMouth's own, and the script
    /// takes the book's inline style out.
    nonisolated static func ownContentSecurityPolicy(usesBookStyle: Bool) -> String {
        let pictures = "default-src 'none'; img-src textmouth-page: data:; " // l10n: no (an HTTP header)
        return pictures + (usesBookStyle
            ? "style-src 'unsafe-inline' textmouth-page:; font-src textmouth-page: data:" // l10n: no (an HTTP header)
            : "style-src 'unsafe-inline'") // l10n: no (an HTTP header)
    }

    /// The most bytes a book's own document may hold and still be shown:
    /// two megabytes (an estimate: about ten times the 200,000 characters a
    /// page of TextMouth's own shows, for the markup around them). A larger
    /// one is refused, and its chapter is shown as TextMouth writes it.
    nonisolated static let maximumDocumentBytes = 2_000_000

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
        // A book's own document stays out of sight until its words are
        // lined up (phase 5); a page TextMouth wrote is left alone.
        controller.addUserScript(WKUserScript(
            source: FormattedTextScript.waitSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: world
        ))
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
    /// of its own page (`isOwnLoad`: one the coordinator asked for and is
    /// still waiting on, in the main frame). A link, a form, a redirect, a
    /// document's own refresh, and a new window are all refused. A pressed
    /// web link is refused like the rest: the view goes nowhere, and the
    /// link is asked about and opened outside TextMouth
    /// (`FormattedTextCoordinator.linkPressed`, FR78's phase 4).
    ///
    /// With `ownDocument`, the path inside the book of the document the
    /// view is loading (phase 5), the view's own load of that document is
    /// allowed too, and of nothing else of the book's: a link within the
    /// book is cancelled like any other, and the coordinator moves the
    /// view itself (`FormattedTextCoordinator.bookLinkPressed`).
    nonisolated static func allowsNavigation(to url: URL?, isOwnLoad: Bool, ownDocument: String? = nil) -> Bool {
        guard isOwnLoad, let url else { return false }
        if url == pageURL { return true }
        guard let ownDocument, url.fragment == nil else { return false }
        return FormattedBookSource.bookPath(of: url) == ownDocument
    }
}

// MARK: - Serving the Page

/// Serves the formatted chapter under `textmouth-page:`: the page TextMouth
/// wrote from memory, and a book's own documents and files (phase 5) from
/// the book, through `files`.
///
/// A file of the book is asked for by `textmouth-page://book/own/<path>`.
/// The path is read by the one rule (`FormattedBookSource.bookPath(of:)`),
/// which refuses any that would leave the book, and the file is read off
/// the main actor, under the limits every reader of an archive keeps
/// (`ArchiveEntryLimits`).
///
/// WebKit raises an exception when a handler answers a task it has stopped,
/// so the handler answers only tasks it still holds: one is held from its
/// start until it is answered or WebKit stops it.
@MainActor
final class FormattedTextSchemeHandler: NSObject, WKURLSchemeHandler {
    /// The document served at `FormattedTextLockdown.pageURL`.
    var document = Data()

    /// The book whose own files are served; nil serves none.
    var files: FormattedBookFiles?

    /// The path inside the book of the document the view shows, which is
    /// held to `FormattedTextLockdown.maximumDocumentBytes`.
    var documentPath: String?

    /// Whether the book's own style sheets and fonts may load
    /// (`FormattedTextLockdown.ownContentSecurityPolicy`).
    var usesBookStyle = true

    /// The tasks started and neither answered nor stopped.
    private var liveTasks: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask)
        liveTasks[id] = urlSchemeTask
        guard let url = urlSchemeTask.request.url else {
            fail(urlSchemeTask, with: URLError(.fileDoesNotExist))
            return
        }
        if url == FormattedTextLockdown.pageURL {
            answer(urlSchemeTask, at: url, with: document)
            return
        }
        guard let files, let path = FormattedBookSource.bookPath(of: url) else {
            fail(urlSchemeTask, with: URLError(.fileDoesNotExist))
            return
        }
        let limit = path == documentPath ? FormattedTextLockdown.maximumDocumentBytes : Int.max
        let policy = FormattedTextLockdown.ownContentSecurityPolicy(usesBookStyle: usesBookStyle)
        // The file is read off the main actor, and WebKit may stop the task
        // meanwhile. The read holds the task until it ends: a task WebKit
        // stopped and let go could otherwise be freed, and a task it starts
        // next could take its identity (the key of `liveTasks`) and be
        // answered with this file. It answers only this task, while held.
        Task { [weak self] in
            let resource = try? await files.resource(at: path)
            guard let self, let live = self.liveTasks[id], live === urlSchemeTask else { return }
            if let resource, resource.data.count <= limit {
                self.answer(urlSchemeTask, at: url, with: resource.data, contentType: resource.contentType, policy: policy)
            } else {
                self.fail(urlSchemeTask, with: URLError(resource == nil ? .fileDoesNotExist : .dataLengthExceedsMaximum))
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        liveTasks[ObjectIdentifier(urlSchemeTask)] = nil
    }

    /// Answers `task` with `data`, unless WebKit has stopped it or it was
    /// already answered: as an HTML page under the policy of a page
    /// TextMouth wrote, unless a content type and a policy are given.
    func answer(
        _ task: any WKURLSchemeTask,
        at url: URL,
        with data: Data,
        contentType: String = "text/html; charset=utf-8", // l10n: no (an HTTP header)
        policy: String = FormattedTextLockdown.contentSecurityPolicy
    ) {
        guard liveTasks.removeValue(forKey: ObjectIdentifier(task)) != nil else { return }
        let headers = [
            "Content-Type": contentType, // l10n: no (an HTTP header)
            "Content-Length": String(data.count), // l10n: no (an HTTP header)
            "Content-Security-Policy": policy, // l10n: no (an HTTP header)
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
        guard liveTasks.removeValue(forKey: ObjectIdentifier(task)) != nil else { return }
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
