import CryptoKit
import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - The Feed Engine's Connections (FR03)

/// The only network connections TextMouth makes (FR03): one session for
/// feeds and the web pages that name them, and one for the episodes and
/// articles they list.
///
/// Both are ephemeral: nothing they load is cached on disk, no cookie is
/// kept or sent, and each request carries TextMouth's own User-Agent. A
/// feed request gives up after 30 seconds without an answer, or two minutes
/// in all; a download, after 30 seconds without data, or a day in all.
/// Whether this Mac is online is asked of `NetworkReachability` before
/// anything is fetched, so a refresh asked for offline fails at once.
///
/// In a process hosting tests, the app's own sessions refuse every request
/// (`FeedNetworkRefusal`): only a test's stubbed network
/// (`stubbed(protocolClasses:reachability:)`) answers, so no test reaches
/// the network.
package struct FeedNetwork: Sendable {
    /// Fetches feeds and web pages into memory.
    package let feedSession: URLSession
    /// Downloads episodes and articles' pages, and fetches Add from URL's
    /// and Reload's files (FR67, `session(for:)`).
    package let downloadSession: URLSession
    /// Whether this Mac can reach the network now.
    package let reachability: NetworkReachability
    /// The User-Agent every request names.
    package let userAgent: String
    /// The servers that asked to be left alone for a while (429 with a
    /// Retry-After, FU19), which every request of this network honours.
    package let hostWaits = FeedHostWaits()

    /// How long a request may go without an answer.
    package static let requestTimeout: TimeInterval = 30
    /// How long a feed's whole fetch may take.
    package static let feedResourceTimeout: TimeInterval = 120
    /// How long a download's whole transfer may take.
    package static let downloadResourceTimeout: TimeInterval = 24 * 3_600

    /// A network whose requests `protocolClasses` answer, as a test's stub
    /// server does.
    package static func stubbed(protocolClasses: [AnyClass], reachability: NetworkReachability = .online) -> FeedNetwork {
        FeedNetwork(protocolClasses: protocolClasses, reachability: reachability)
    }

    /// Sessions configured as the type describes, with `protocolClasses`
    /// tried before the system's own. The app's own network (`app`, which
    /// the app declares, since the iPhone's debug build adds a type of its
    /// own) and a test's stub server (`stubbed(protocolClasses:reachability:)`)
    /// are both made here.
    package init(protocolClasses: [AnyClass], reachability: NetworkReachability) {
        feedSession = URLSession(configuration: Self.configuration(
            resourceTimeout: Self.feedResourceTimeout,
            protocolClasses: protocolClasses
        ))
        downloadSession = URLSession(configuration: Self.configuration(
            resourceTimeout: Self.downloadResourceTimeout,
            protocolClasses: protocolClasses
        ))
        self.reachability = reachability
        userAgent = Self.makeUserAgent()
    }

    /// An ephemeral configuration that caches nothing, keeps no cookies,
    /// fails at once without a connection, and gives up after
    /// `resourceTimeout` seconds in all.
    private static func configuration(resourceTimeout: TimeInterval, protocolClasses: [AnyClass]) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        if !protocolClasses.isEmpty {
            configuration.protocolClasses = protocolClasses + (configuration.protocolClasses ?? [])
        }
        return configuration
    }

    /// "TextMouth/<version>", naming the app, and the device it runs on, to
    /// the servers it asks: "iPhone" when `isPhone`, else "Macintosh"
    /// (FU19: the iPhone app said Macintosh). An honest name, never a
    /// browser's.
    package static func makeUserAgent(isPhone: Bool = ThisDevice.isPhone) -> String {
        let device = isPhone ? "iPhone" : "Macintosh" // l10n: no (the HTTP user agent, which servers read)
        return "TextMouth/\(BuildIdentity.current.version) (\(device); podcast and article reader)" // l10n: no (the HTTP user agent, which servers read)
    }

    /// A GET request for `url` as this network sends it: TextMouth's
    /// User-Agent, and, for work the listener did not ask for, no expensive
    /// or constrained network (Low Data Mode, a phone's hotspot), as Apple
    /// advises for discretionary work.
    package func request(for url: URL, discretionary: Bool) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.allowsExpensiveNetworkAccess = !discretionary
        request.allowsConstrainedNetworkAccess = !discretionary
        return request
    }
}

// MARK: - Refusing Requests in Tests

/// Refuses every request the app's own sessions make in a process hosting
/// tests, as if this Mac were offline, so a test that reaches the app's
/// network by mistake fails rather than reaching the network.
package final class FeedNetworkRefusal: URLProtocol {
    /// Answers every request.
    package override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    /// The request as it is.
    package override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    /// Fails at once.
    package override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    /// Nothing to stop.
    package override func stopLoading() {}
}

// MARK: - Why a Fetch Failed

/// What a fetch was for, which words its failure (`FeedFetchError.message(for:isPhone:)`,
/// FU19): the sentences that name what could not be fetched name it by this.
package enum FeedFetchSubject: Equatable, Sendable {
    /// A feed, named by its title or its host.
    case feed(name: String)
    /// A feed item's file, named by the item's title.
    case file(title: String)
    /// An address the listener gave to Add from URL…, or a book reloaded
    /// from one (FR67), named by the book's title or the address's host.
    case address(name: String)
}

/// Why a feed or page could not be fetched (FR03), in sentences a listener
/// reads, naming the server by its host and never by the whole address,
/// which can carry a private feed's token.
package enum FeedFetchError: Error, Equatable, Sendable, SelfDescribingCase {
    /// This Mac is offline.
    case offline
    /// No server answers at the host.
    case hostNotFound(host: String)
    /// The server did not answer in time.
    case timedOut(host: String)
    /// Nothing is at the address (404).
    case notFound
    /// The server asks for a password (401).
    case needsPassword
    /// The server refused the request (403): for a web page, usually a
    /// site that blocks apps (FU19).
    case forbidden(host: String)
    /// The server says it gets too many requests (429), and, when it sent
    /// a Retry-After TextMouth honours, when to ask again (FU19,
    /// `FeedHostWaits`).
    case tooManyRequests(host: String, retryAfter: Date?)
    /// The publisher removed the feed for good (410).
    case gone
    /// The server answered with another error status.
    case serverError(status: Int, host: String)
    /// The document is larger than TextMouth reads.
    case tooLarge(host: String)
    /// The connection failed for another reason, in the system's words.
    case connectionFailed(host: String, reason: String)
    /// The address or a redirect led somewhere other than an http or https
    /// address.
    case notAWebAddress
    /// A refresh the listener did not ask for was refused on an expensive or
    /// constrained network, and waits for its next turn.
    case constrainedNetwork
    /// The fetch was cancelled.
    case cancelled

    /// The sentence the library shows and VoiceOver speaks about a feed
    /// named `name` (its title, or its host): `message(for:isPhone:)` for
    /// a feed.
    package func message(about name: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        message(for: .feed(name: name), isPhone: isPhone)
    }

    /// The sentence about a download of the item titled `title` that failed
    /// this way: `message(for:isPhone:)` for a file.
    package func downloadMessage(about title: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        message(for: .file(title: title), isPhone: isPhone)
    }

    /// The one wording of this failure (FU19), for whatever was being
    /// fetched: a feed, a feed item's file, or an address the listener gave
    /// (`FeedFetchSubject`). The server is named by its host alone, and the
    /// device it runs on, where a sentence names one, is "this iPhone" when
    /// `isPhone`, else "this Mac". A sentence that names nothing of its
    /// subject (a timeout, a refusal, a failed connection) is the same for
    /// all three; an address the listener gave is worded as a file is,
    /// except where the address itself is what is wrong.
    package func message(for subject: FeedFetchSubject, isPhone: Bool = ThisDevice.isPhone) -> String {
        switch self {
        case .offline:
            return Self.offlineMessage(for: subject, isPhone: isPhone)
        case .hostNotFound(let host):
            if case .file = subject {
                // Translators: Why a feed item's download failed: no server answers at its address. %@ is the server's host name.
                return InterfaceText.line("feedFetchError.downloadMessage.hostNotFound", "The server \(host) couldn't be found.")
            }
            // Translators: Why a feed could not be fetched: no server answers at its address. %@ is the server's host name, such as example.com.
            return InterfaceText.line("feedFetchError.message.hostNotFound", "The server \(host) couldn't be found. Check the address.")
        case .timedOut(let host):
            // Translators: Why a feed could not be fetched: the server took too long. The first %@ is the server's host name; %lld is the number of seconds waited.
            return InterfaceText.line("feedFetchError.didntAnswerSeconds", "\(host) didn't answer for \(number: Int(FeedNetwork.requestTimeout)) seconds.")
        case .notFound:
            switch subject {
            case .feed:
                // Translators: Why a feed could not be fetched: the address answers that nothing is there (error 404).
                return InterfaceText.line("feedFetchError.message.notFound", "There's no feed at that address any more.")
            case .file:
                // Translators: Why a feed item's download failed: the server says nothing is at the address (error 404).
                return InterfaceText.line("feedFetchError.downloadMessage.notFound", "The server says the file is gone.")
            case .address:
                // Translators: Why a web address could not be added or reloaded: the server says nothing is there (error 404).
                return InterfaceText.line("feedFetchError.addressMessage.notFound", "The server says nothing is at that address (error 404).")
            }
        case .needsPassword:
            if case .feed = subject {
                // Translators: Why a feed could not be fetched: the server asks for a password.
                return InterfaceText.line("feedFetchError.message.needsPassword", "This feed needs a password, which TextMouth can't send yet.")
            }
            // Translators: Why a feed item's download failed: the server asks for a password.
            return InterfaceText.line("feedFetchError.downloadMessage.needsPassword", "This file needs a password, which TextMouth can't send yet.")
        case .forbidden(let host):
            // Translators: Why a feed, a file, or a web page could not be fetched: the server refused (error 403), which for a web page usually means the site blocks apps. %@ is the server's host name.
            return InterfaceText.line("feedFetchError.forbidden", "\(host) refused the request (error 403). Some sites block apps like TextMouth.")
        case .tooManyRequests(let host, let retryAfter):
            if let retryAfter {
                let time = retryAfter.formatted(
                    Date.FormatStyle(date: .omitted, time: .shortened).locale(InterfaceLanguage.current.locale)
                )
                // Translators: Why a feed, a file, or a web page could not be fetched: the server says it gets too many requests (error 429) and when to try again. The first %@ is the server's host name; the second is a time of day, such as 3:45 PM.
                return InterfaceText.line("feedFetchError.tooManyRequestsUntil", "\(host) is getting too many requests (error 429). Try again after \(time).")
            }
            // Translators: Why a feed, a file, or a web page could not be fetched: the server says it gets too many requests (error 429). %@ is the server's host name.
            return InterfaceText.line("feedFetchError.tooManyRequests", "\(host) is getting too many requests (error 429). Try again later.")
        case .gone:
            if case .feed = subject {
                // Translators: Why a feed could not be fetched: the server says the publisher removed it for good (error 410).
                return InterfaceText.line("feedFetchError.message.gone", "The publisher has removed this feed.")
            }
            // Translators: Why a feed item's download failed: the server says the publisher removed the file for good (error 410).
            return InterfaceText.line("feedFetchError.downloadMessage.gone", "The publisher has removed this file.")
        case .serverError(let status, let host):
            if case .feed = subject {
                // Translators: Why a feed could not be fetched: the server answered with an error. The first %@ is the server's host name; the second is the error's number, an identifier written without digit grouping, such as 503.
                return InterfaceText.line("feedFetchError.message.serverError", "\(host) couldn't send the feed (error \(String(status))). Try again later.")
            }
            // Translators: Why a feed item's download failed: the server answered with an error. The first %@ is the server's host name; the second is the error's number, an identifier written without digit grouping, such as 503.
            return InterfaceText.line("feedFetchError.downloadMessage.serverError", "\(host) couldn't send the file (error \(String(status))). Try again later.")
        case .tooLarge(let host):
            if case .feed = subject {
                let megabytes = FeedParser.maximumBytes / 1_048_576
                // Translators: Why a feed could not be read: it is too large. %@ is the server's host name; %lld is the size limit in megabytes.
                return InterfaceText.line("feedFetchError.message.tooLarge", "The feed at \(host) is larger than the \(number: megabytes) MB TextMouth reads.")
            }
            // Translators: Why a feed article's download failed: the web page is too large. %@ is the server's host name.
            return InterfaceText.line("feedFetchError.downloadMessage.tooLarge", "The page at \(host) is larger than TextMouth reads.")
        case .connectionFailed(let host, let reason):
            // Translators: Why a feed could not be fetched: the connection failed. The first %@ is the server's host name; the second is the reason, a phrase from the system or from TextMouth, such as "the server sent no answer".
            return InterfaceText.line("feedFetchError.couldntReached", "\(host) couldn't be reached: \(reason)")
        case .notAWebAddress:
            if case .file = subject {
                // Translators: Why a feed item's download failed: its address is not an http or https address.
                return InterfaceText.line("feedFetchError.downloadMessage.notAWebAddress", "The file's address isn't a web address TextMouth can open.")
            }
            // Translators: Why a feed could not be fetched: its address is not an http or https address.
            return InterfaceText.line("feedFetchError.message.notAWebAddress", "That address isn't a web address TextMouth can open.")
        case .constrainedNetwork:
            return Self.constrainedNetworkMessage(for: subject, isPhone: isPhone)
        case .cancelled:
            if case .feed(let name) = subject {
                // Translators: Why a feed's refresh ended: it was stopped. %@ is the feed's title or server.
                return InterfaceText.line("feedFetchError.message.cancelled", "The refresh of \(name) was stopped.")
            }
            // Translators: Why a feed item's download ended: it was stopped.
            return InterfaceText.line("feedFetchError.downloadMessage.cancelled", "The download was stopped.")
        }
    }

    /// The sentence for a device that is offline, which names the device
    /// and what could not be fetched.
    private static func offlineMessage(for subject: FeedFetchSubject, isPhone: Bool) -> String {
        switch subject {
        case .feed(let name):
            if isPhone {
                // Translators: Why a feed could not be refreshed on an iPhone: the iPhone has no internet. %@ is the feed's title or server.
                return InterfaceText.line("feedFetchError.message.offlinePhone", "This iPhone is offline, so \(name) can't be refreshed. Connect to the internet and try again.")
            }
            // Translators: Why a feed could not be refreshed: this Mac has no internet. %@ is the feed's title or server.
            return InterfaceText.line("feedFetchError.message.offline", "This Mac is offline, so \(name) can't be refreshed. Connect to the internet and try again.")
        case .file(let title), .address(let title):
            if isPhone {
                // Translators: Why a feed item's download failed on an iPhone: the iPhone has no internet. %@ is the item's title.
                return InterfaceText.line("feedFetchError.downloadMessage.offlinePhone", "This iPhone is offline, so “\(title)” can't be downloaded. Connect to the internet and try again.")
            }
            // Translators: Why a feed item's download failed: this Mac has no internet. %@ is the item's title.
            return InterfaceText.line("feedFetchError.downloadMessage.offline", "This Mac is offline, so “\(title)” can't be downloaded. Connect to the internet and try again.")
        }
    }

    /// The sentence for work the listener did not ask for that waits for a
    /// network without data limits.
    private static func constrainedNetworkMessage(for subject: FeedFetchSubject, isPhone: Bool) -> String {
        switch subject {
        case .feed(let name):
            // Translators: Why a feed's automatic refresh did not run now: the network has data limits. %@ is the feed's title or server.
            return InterfaceText.line("feedFetchError.message.constrainedNetwork", "\(name) waits for a network without data limits to refresh by itself.")
        case .file(let title), .address(let title):
            if isPhone {
                // Translators: Why a feed item's download did not run now on an iPhone: the network has data limits. Says the same as the row's wait reason. %@ is the item's title.
                return InterfaceText.line("feedFetchError.download.constrainedNetworkPhone", "“\(title)” downloads once this iPhone is on a network without data limits.")
            }
            // Translators: Why a feed item's download did not run now: the network has data limits. Says the same as the row's wait reason. %@ is the item's title.
            return InterfaceText.line("feedFetchError.download.constrainedNetwork", "“\(title)” downloads once this Mac is on a network without data limits.")
        }
    }

    /// The error in English, for the debug log, which stays English whatever
    /// the interface language is: a short tag, with the host and no feed
    /// title.
    package var logName: String {
        switch self {
        case .offline: return "offline" // l10n: no (debug log text)
        case .hostNotFound(let host): return "server \(host) not found" // l10n: no (debug log text)
        case .timedOut(let host): return "\(host) timed out" // l10n: no (debug log text)
        case .notFound: return "no feed at that address" // l10n: no (debug log text)
        case .needsPassword: return "needs a password" // l10n: no (debug log text)
        case .forbidden(let host): return "\(host) refused the request (403)" // l10n: no (debug log text)
        case .tooManyRequests(let host, let retryAfter):
            let wait = retryAfter.map { ", asked to wait \(Int($0.timeIntervalSinceNow.rounded(.up))) s" } ?? "" // l10n: no (debug log text)
            return "\(host) gets too many requests (429)\(wait)" // l10n: no (debug log text)
        case .gone: return "removed by the publisher" // l10n: no (debug log text)
        case .serverError(let status, let host): return "\(host) answered with error \(status)" // l10n: no (debug log text)
        case .tooLarge(let host): return "\(host): the feed is too large" // l10n: no (debug log text)
        case .connectionFailed(let host, let reason): return "\(host) could not be reached: \(reason)" // l10n: no (debug log text)
        case .notAWebAddress: return "not a web address" // l10n: no (debug log text)
        case .constrainedNetwork: return "waits for a network without data limits" // l10n: no (debug log text)
        case .cancelled: return "stopped" // l10n: no (debug log text)
        }
    }

    /// The error for a failure `URLSession` reported while reaching `host`.
    package static func from(_ error: Error, host: String) -> FeedFetchError {
        if let fetchError = error as? FeedFetchError {
            return fetchError
        }
        if error is CancellationError {
            return .cancelled
        }
        guard let urlError = error as? URLError else {
            return .connectionFailed(host: host, reason: error.localizedDescription)
        }
        if urlError.networkUnavailableReason != nil {
            return .constrainedNetwork
        }
        switch urlError.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .cannotFindHost, .dnsLookupFailed:
            return .hostNotFound(host: host)
        case .timedOut:
            return .timedOut(host: host)
        case .cancelled:
            return .cancelled
        case .unsupportedURL, .badURL:
            return .notAWebAddress
        default:
            return .connectionFailed(host: host, reason: urlError.localizedDescription)
        }
    }

    /// Why a fetch ended when a server beyond the listener's own network
    /// redirected it to an address on that network, which TextMouth never
    /// follows (FR67): the reason of a `connectionFailed`, after
    /// "<server> couldn't be reached:".
    package static var redirectedToLocalNetworkReason: String {
        // Translators: The reason a connection to a server failed: the server on the internet redirected TextMouth to an address on the listener's own home or office network, such as 192.168.1.1, which TextMouth refuses to follow. Follows "<server> couldn't be reached:". Lower case, without a full stop.
        InterfaceText.line("feedNetwork.redirectedToLocalNetwork", "it redirected to an address on your own network, which TextMouth doesn't follow")
    }

    /// Why a download ended when its task reported no failure and left no
    /// file: the reason of a `connectionFailed`, after "<server> couldn't be
    /// reached:". A download in the app's own session and one in the
    /// iPhone's background session (FR53, phase F3) both say it.
    package static var endedWithoutAFileReason: String {
        // Translators: The reason a download from a feed's server failed: it ended and left no file. Follows "<server> couldn't be reached:". Lower case, without a full stop.
        InterfaceText.line("feedDownloadTaskDelegate.urlSession", "the download ended without a file")
    }

    /// Why a redirect of a request first sent to `start` is not followed, when
    /// it is from an address beyond the listener's own network to `target`, an
    /// address on it (`WebAddressKind.isLocal`), naming the server that
    /// redirected (`response`); nil for any other redirect, which is followed.
    /// A server on the internet has no business sending TextMouth to the
    /// devices of a home or office; an address on that network may redirect
    /// anywhere. Every fetch and download asks it (FR67).
    package static func refusingRedirect(from start: URL?, by response: HTTPURLResponse, to target: URL) -> FeedFetchError? {
        guard let start, !WebAddressKind.isLocal(start), WebAddressKind.isLocal(target) else { return nil }
        return .connectionFailed(host: FeedHost.of(response.url ?? start), reason: redirectedToLocalNetworkReason)
    }

    /// The error a final HTTP status means, or nil for a success.
    /// `retryAfter` is when a 429's Retry-After says to ask again, if it
    /// said (`FeedHostWaits.date(ofRetryAfter:now:)`).
    package static func from(status: Int, host: String, retryAfter: Date? = nil) -> FeedFetchError? {
        switch status {
        case 200...299: return nil
        case 401: return .needsPassword
        case 403: return .forbidden(host: host)
        case 429: return .tooManyRequests(host: host, retryAfter: retryAfter)
        case 404: return .notFound
        case 410: return .gone
        default: return .serverError(status: status, host: host)
        }
    }
}

// MARK: - Fetching

/// What fetching an address found.
package enum FeedFetchResult: Sendable {
    /// The server says the document has not changed since the validators
    /// sent (304 Not Modified), at the address every redirect led to when
    /// all were permanent.
    case notModified(permanentURL: URL?)
    /// The document, with what the server said about it.
    case body(FeedFetchedBody)
}

/// A document fetched, with what the server said about it.
package struct FeedFetchedBody: Sendable {
    /// The document's bytes.
    package var data: Data
    /// The address it came from, after any redirects.
    package var finalURL: URL
    /// The address to keep from now on, when every redirect on the way was
    /// permanent (301 or 308), which lets a client replace the address it
    /// had; nil when there was none, or any was temporary.
    package var permanentURL: URL?
    /// The ETag the server sent.
    package var etag: String?
    /// The Last-Modified date the server sent, as it wrote it.
    package var lastModified: String?
    /// The MIME type the server gave the document.
    package var mimeType: String?
    /// The text encoding the server named for it.
    package var textEncodingName: String?

    /// The SHA-256 digest of the document, in hexadecimal.
    package var digest: String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The document as text, in the encoding the server named, or UTF-8,
    /// with any byte that is not text replaced: for reading a web page.
    package var text: String {
        if let name = textEncodingName {
            let named = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if named != kCFStringEncodingInvalidId,
               let decoded = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(named))) {
                return decoded
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A file fetched to disk, with what the server said about it (FR67).
package struct FeedFetchedFile: Sendable {
    /// Where the body was written.
    package var file: URL
    /// How many bytes it holds.
    package var byteCount: Int64
    /// The address it came from, after any redirects.
    package var finalURL: URL
    /// The address to keep from now on, when every redirect on the way was
    /// permanent (301 or 308); nil when there was none, or any was temporary.
    package var permanentURL: URL?
    /// The ETag the server sent.
    package var etag: String?
    /// The Last-Modified date the server sent, as it wrote it.
    package var lastModified: String?
    /// The MIME type the server gave the file.
    package var mimeType: String?
    /// The file name the server suggested for it (Content-Disposition, or
    /// else the last part of its address), as the URL loading system reads it.
    package var suggestedFilename: String?
    /// The Content-Disposition header as the server wrote it.
    package var contentDisposition: String?
}

/// What fetching an address to a file found.
package enum FeedFileFetchResult: Sendable {
    /// The server says the file has not changed since the validators sent
    /// (304 Not Modified), at the address every redirect led to when all
    /// were permanent.
    case notModified(permanentURL: URL?)
    /// The file, with what the server said about it.
    case file(FeedFetchedFile)
}

/// Where a fetch's body goes as it arrives.
package enum FeedBodySink: Sendable {
    /// Kept in memory, up to `limit` bytes: a feed, or a page of feeds.
    case memory(limit: Int)
    /// Written to the file at this address once `admit` has admitted the
    /// successful answer by its headers, up to the limit it set and never
    /// more than `limit` bytes: the place to refuse a type TextMouth does
    /// not read, or a disk too full, and to hold a web page to a page's
    /// size, before any of the body is downloaded and while it comes. The
    /// body of an answer that is no success is never downloaded.
    case file(URL, limit: Int64, admit: @Sendable (HTTPURLResponse) -> FeedFileAdmission)
}

/// What a file sink's `admit` makes of a successful answer by its headers,
/// before any of its body comes (FR67).
package enum FeedFileAdmission: Sendable {
    /// The body may come, up to `limit` bytes. Past it the fetch fails with
    /// `overLimit`, or as too large (`FeedFetchError.tooLarge`) when that is
    /// nil, whether the answer declared the size or the body grew past it.
    case admit(limit: Int64, overLimit: (any Error & Sendable)? = nil)
    /// The answer is refused, and `reason` is thrown as it is.
    case refuse(any Error & Sendable)
}

/// What a sink's `admit` refused, carried out of the data task unchanged, so
/// the caller of `fetchFile` catches its own error and not a connection's.
private struct FeedFetchRefused: Error {
    /// Why the answer was refused.
    let reason: any Error & Sendable
}

// MARK: - Honouring Retry-After (FU19)

/// The servers that asked TextMouth to wait (429 Too Many Requests with a
/// Retry-After), each until when: no request goes to such a server before
/// then, from a refresh, a download, or Add from URL… alike; the request
/// fails at once with the same sentence, which says when to try again.
///
/// Kept in memory, for one network (`FeedNetwork.hostWaits`): quitting
/// forgets them. A wait is never longer than `longestWait`, whatever the
/// server asks, so a mistaken or hostile header cannot shut a site out for
/// a day.
package final class FeedHostWaits: Sendable {
    /// The longest a server can make TextMouth wait.
    package static let longestWait: TimeInterval = 3_600

    /// Until when each host asked to be left alone, by host in lower case.
    private let waits = OSAllocatedUnfairLock<[String: Date]>(initialState: [:])

    /// No server has asked yet.
    package init() {}

    /// Until when the server of `url` asked to be left alone, when that is
    /// still ahead of `now`; nil when it asked for nothing, or the wait is over.
    package func wait(for url: URL, now: Date = Date()) -> Date? {
        guard let host = url.host?.lowercased() else { return nil }
        return waits.withLock { waits in
            guard let until = waits[host] else { return nil }
            if until <= now {
                waits[host] = nil
                return nil
            }
            return until
        }
    }

    /// Notes what `response` asks: for a 429 that says when to ask again,
    /// that time, which is returned and kept for its host; nil for any
    /// other answer, and for a 429 that says nothing TextMouth can read.
    @discardableResult
    package func note(_ response: HTTPURLResponse, now: Date = Date()) -> Date? {
        guard response.statusCode == 429,
              let until = Self.date(ofRetryAfter: response.value(forHTTPHeaderField: "Retry-After"), now: now),
              let host = response.url?.host?.lowercased() else { return nil }
        waits.withLock { $0[host] = until }
        return until
    }

    /// When a Retry-After header's `value` says to ask again: so many
    /// seconds after `now`, or the HTTP date it names (RFC 9110, 10.2.3),
    /// never later than `longestWait` from `now`. Nil for no header, one
    /// that is neither, and a time that is not after `now`.
    package static func date(ofRetryAfter value: String?, now: Date) -> Date? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        let latest = now.addingTimeInterval(longestWait)
        let asked: Date?
        if let seconds = Int(value) {
            asked = seconds > 0 ? now.addingTimeInterval(TimeInterval(min(seconds, Int(longestWait)))) : nil
        } else {
            asked = FeedDates.rfc822Date(from: value)
        }
        guard let asked, asked > now else { return nil }
        return min(asked, latest)
    }
}

extension FeedNetwork {
    /// Fetches the document at `url` with `feedSession`, sending the
    /// validators given, so an unchanged document comes back as
    /// `.notModified`. The body is read up to `limit` bytes; redirects are
    /// followed to http and https addresses only. Cancelling the task that
    /// awaits this stops the fetch, even before it begins.
    /// - Throws: `FeedFetchError`.
    package func fetch(
        _ url: URL,
        etag: String? = nil,
        lastModified: String? = nil,
        discretionary: Bool,
        limit: Int = FeedParser.maximumBytes
    ) async throws -> FeedFetchResult {
        let answer = try await answer(
            to: url, etag: etag, lastModified: lastModified, discretionary: discretionary, headers: [:],
            sink: .memory(limit: limit)
        )
        if answer.isNotModified {
            return .notModified(permanentURL: answer.permanentURL)
        }
        return .body(FeedFetchedBody(
            data: answer.outcome.data,
            finalURL: answer.finalURL,
            permanentURL: answer.permanentURL,
            etag: answer.response.value(forHTTPHeaderField: "ETag"),
            lastModified: answer.response.value(forHTTPHeaderField: "Last-Modified"),
            mimeType: answer.response.mimeType,
            textEncodingName: answer.response.textEncodingName
        ))
    }

    /// Fetches whatever is at `url` into the file `destination` with one
    /// GET (FR67), as `fetch` fetches a feed: the validators given are sent,
    /// so an unchanged file comes back as `.notModified`; redirects are
    /// followed to http and https addresses only; and no cookie, cache, or
    /// Referer is used. `headers` are sent besides (an `Accept`). `admit`
    /// sees the successful answer's headers before any of its body comes,
    /// and refuses the answer, its reason thrown as it is, or admits it up
    /// to a limit of its own (`FeedFileAdmission`); the body is written up
    /// to that limit, and never past `limit` bytes. Whatever the fetch
    /// leaves at `destination` when it throws is the caller's to remove. The
    /// work is the listener's own unless `discretionary` (a scheduled
    /// reload, FR69), which stays off expensive and constrained networks as
    /// a scheduled refresh does (`request(for:discretionary:)`). Cancelling the task
    /// that awaits this stops the fetch. It runs on the download session
    /// (`session(for:)`), so only a server that sends nothing for
    /// `requestTimeout` seconds times it out.
    /// - Throws: `FeedFetchError`, or what `admit` gave.
    package func fetchFile(
        _ url: URL,
        etag: String? = nil,
        lastModified: String? = nil,
        headers: [String: String] = [:],
        discretionary: Bool = false,
        to destination: URL,
        limit: Int64,
        admit: @escaping @Sendable (HTTPURLResponse) -> FeedFileAdmission
    ) async throws -> FeedFileFetchResult {
        let answer = try await answer(
            to: url, etag: etag, lastModified: lastModified, discretionary: discretionary, headers: headers,
            sink: .file(destination, limit: limit, admit: admit)
        )
        if answer.isNotModified {
            return .notModified(permanentURL: answer.permanentURL)
        }
        return .file(FeedFetchedFile(
            file: destination,
            byteCount: answer.outcome.bytesWritten,
            finalURL: answer.finalURL,
            permanentURL: answer.permanentURL,
            etag: answer.response.value(forHTTPHeaderField: "ETag"),
            lastModified: answer.response.value(forHTTPHeaderField: "Last-Modified"),
            mimeType: answer.response.mimeType,
            suggestedFilename: answer.response.suggestedFilename,
            contentDisposition: answer.response.value(forHTTPHeaderField: "Content-Disposition")
        ))
    }

    /// The session a fetch into `sink` runs on. A body held in memory, a
    /// feed's, is held to the feed session's two minutes in all, as a feed's
    /// fetch always has been. A body written to a file, Add from URL's and
    /// Reload's (FR67), may be as large as an audiobook
    /// (`WebFetcher.maximumFileBytes`), so it has as long as an episode's
    /// download, and only a server that sends nothing for `requestTimeout`
    /// seconds ends it, as the design has it.
    package func session(for sink: FeedBodySink) -> URLSession {
        switch sink {
        case .memory: feedSession
        case .file: downloadSession
        }
    }

    /// A successful answer to one GET, or the word that nothing changed.
    private struct Answer {
        /// What the data task produced.
        var outcome: FeedDataTaskOutcome
        /// The final response.
        var response: HTTPURLResponse
        /// The address it came from, after any redirects.
        var finalURL: URL
        /// The final address, when every redirect on the way was permanent.
        var permanentURL: URL?
        /// Whether the server said 304 Not Modified to validators sent.
        var isNotModified: Bool
    }

    /// Sends one GET for `url` with `feedSession` and returns its successful
    /// answer, the one piece of work `fetch` and `fetchFile` share: the
    /// checks before anything is sent (a cancelled task, an address that is
    /// no web address, a device offline, a server that asked to be left
    /// alone, `FeedHostWaits`), the validators and `headers`, the body into
    /// `sink`, and every failure as a `FeedFetchError`, a 429's Retry-After
    /// noted for the requests that follow.
    /// - Throws: `FeedFetchError`, or what a file sink's `admit` returned.
    private func answer(
        to url: URL,
        etag: String?,
        lastModified: String?,
        discretionary: Bool,
        headers: [String: String],
        sink: FeedBodySink
    ) async throws -> Answer {
        // A fetch whose task is cancelled already ends here as cancelled,
        // before any URLSession task exists, as a download does
        // (`download(_:resumingFrom:to:discretionary:handle:progress:)`):
        // below, `onCancel` would run at once, cancelling the data task
        // before it has its delegate, whose end could then reach no one,
        // and the fetch, with the refresh awaiting it, would wait for good
        // (board #4438).
        if Task.isCancelled {
            throw FeedFetchError.cancelled
        }
        let host = FeedHost.of(url)
        guard FeedTransport.isWebAddress(url) else { throw FeedFetchError.notAWebAddress }
        guard reachability.isOnline() else { throw FeedFetchError.offline }
        // A server that said 429 with a Retry-After is left alone until then.
        if let until = hostWaits.wait(for: url) {
            throw FeedFetchError.tooManyRequests(host: host, retryAfter: until)
        }
        var request = request(for: url, discretionary: discretionary)
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        let task = session(for: sink).dataTask(with: request)
        let outcome: FeedDataTaskOutcome
        do {
            outcome = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FeedDataTaskOutcome, Error>) in
                    let delegate = FeedDataTaskDelegate(sink: sink, continuation: continuation)
                    task.delegate = delegate
                    // Cancelled since the check above, the fetch ends here as
                    // cancelled, its data task never resumed.
                    task.resumeUnlessCancelled { delegate.finishCancelled() }
                }
            } onCancel: {
                task.cancel()
            }
        } catch let refused as FeedFetchRefused {
            throw refused.reason
        } catch {
            throw FeedFetchError.from(error, host: host)
        }

        guard let response = outcome.response else {
            // Translators: The reason a connection to a feed's server failed: it sent nothing back. Follows "<server> couldn't be reached:". Lower case, without a full stop.
            throw FeedFetchError.connectionFailed(host: host, reason: InterfaceText.line("feedNetwork.serverSentNo", "the server sent no answer"))
        }
        let finalHost = response.url.map(FeedHost.of) ?? host
        let finalURL = response.url ?? url
        let allPermanent = !outcome.redirects.isEmpty && outcome.redirects.allSatisfy { [301, 308].contains($0) }
        let permanentURL = allPermanent ? finalURL : nil
        let isNotModified = response.statusCode == 304 && (etag != nil || lastModified != nil)
        if !isNotModified,
           let failure = FeedFetchError.from(status: response.statusCode, host: finalHost, retryAfter: hostWaits.note(response)) {
            throw failure
        }
        return Answer(
            outcome: outcome, response: response, finalURL: finalURL, permanentURL: permanentURL, isNotModified: isNotModified
        )
    }
}

/// What one data task produced.
package struct FeedDataTaskOutcome: Sendable {
    /// The final response.
    package var response: HTTPURLResponse?
    /// The body, up to the limit, for a fetch into memory; empty for one
    /// into a file.
    package var data: Data
    /// How many bytes a fetch into a file wrote there.
    package var bytesWritten: Int64 = 0
    /// The status of each redirect followed, in order.
    package var redirects: [Int]
}

/// One data task's delegate: it collects the body up to a limit, in memory
/// or in a file (`FeedBodySink`, whose file takes only a successful answer's
/// body), follows redirects only to http and https addresses and never from
/// beyond the listener's own network into it, notes each redirect's status,
/// and resumes the fetch that waits for it once, when the task completes, or
/// as cancelled when the fetch was cancelled before the task could report to
/// it (`finishCancelled()`), whichever comes first.
///
/// Every stored property is a constant: what the task reports is kept in
/// `state`, behind an unfair lock, since URLSession calls the delegate on a
/// queue of its own.
private final class FeedDataTaskDelegate: NSObject, URLSessionDataDelegate {
    /// What the task has reported so far.
    private struct State {
        var data = Data()
        var redirects: [Int] = []
        var exceededLimit = false
        /// Why the answer was refused before its body, or while it was
        /// written: what a file sink's `admit` gave, or a write's failure.
        var refusal: (any Error & Sendable)?
        /// The file a file sink writes, once a successful answer opened it.
        var handle: FileHandle?
        /// How many bytes were written to it.
        var written: Int64 = 0
        /// The most bytes a file sink writes of the answer it admitted.
        var bodyLimit: Int64 = 0
        /// What a file sink's fetch fails with past `bodyLimit`, when its
        /// admission named a reason; too large otherwise.
        var overLimit: (any Error & Sendable)?
        /// Whether a file sink stopped the task at an answer that is no
        /// success, which is then the fetch's answer, its body never read.
        var endsAtItsAnswer = false
    }

    /// Where the body goes, and how much of it.
    private let sink: FeedBodySink
    /// The fetch waiting for the task, resumed once at most.
    private let continuation: FeedOnceContinuation<FeedDataTaskOutcome>
    /// What the task has reported, guarded by its lock.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// A delegate sending the body to `sink`, resuming `continuation`.
    init(sink: FeedBodySink, continuation: CheckedContinuation<FeedDataTaskOutcome, Error>) {
        self.sink = sink
        self.continuation = FeedOnceContinuation(continuation)
    }

    /// Refuses a body declared larger than the limit before any of it
    /// comes; for a file sink, asks `admit` about a successful answer first,
    /// then opens the file, and stops at once at any other answer.
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        switch sink {
        case .memory(let limit):
            if response.expectedContentLength > Int64(limit) {
                state.withLock { $0.exceededLimit = true }
                completionHandler(.cancel)
                return
            }
        case .file(let file, let limit, let admit):
            // The body of an answer that is no success (an error page, a
            // 304) is no file of anyone's: the answer is the fetch's, and its
            // body, which may never end, is never downloaded.
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                state.withLock { $0.endsAtItsAnswer = true }
                completionHandler(.cancel)
                return
            }
            let bodyLimit: Int64
            switch admit(http) {
            case .refuse(let reason):
                state.withLock { $0.refusal = reason }
                completionHandler(.cancel)
                return
            case .admit(let admitted, let overLimit):
                bodyLimit = min(limit, admitted)
                state.withLock { state in
                    state.bodyLimit = bodyLimit
                    state.overLimit = overLimit
                }
            }
            if response.expectedContentLength > bodyLimit {
                state.withLock { $0.exceededLimit = true }
                completionHandler(.cancel)
                return
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let handle = try FileHandle(forWritingTo: file)
                state.withLock { $0.handle = handle }
            } catch {
                let failure = FeedFetchError.connectionFailed(host: FeedHost.of(http.url ?? file), reason: error.localizedDescription)
                state.withLock { $0.refusal = failure }
                completionHandler(.cancel)
                return
            }
        }
        completionHandler(.allow)
    }

    /// Keeps each part of the body, in memory or in the sink's file,
    /// stopping the task once it passes the limit or a write fails.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let stop = state.withLock { state -> Bool in
            switch sink {
            case .memory(let limit):
                state.data.append(data)
                if state.data.count > limit {
                    state.exceededLimit = true
                    state.data = Data()
                }
            case .file:
                // No file is open for an answer that is no success.
                guard let handle = state.handle else { return false }
                state.written += Int64(data.count)
                if state.written > state.bodyLimit {
                    state.exceededLimit = true
                } else {
                    do {
                        try handle.write(contentsOf: data)
                    } catch {
                        state.refusal = FeedFetchError.connectionFailed(
                            host: dataTask.originalRequest?.url.map(FeedHost.of) ?? FeedHost.serverName,
                            reason: error.localizedDescription
                        )
                    }
                }
            }
            return state.exceededLimit || state.refusal != nil
        }
        if stop {
            dataTask.cancel()
        }
    }

    /// Follows a redirect only to an http or https address, noting its
    /// status. A redirect from an address beyond the listener's own network
    /// to one on it is never followed (`FeedFetchError.refusingRedirect`):
    /// the fetch ends, saying why.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, FeedTransport.isWebAddress(url) else {
            completionHandler(nil)
            return
        }
        if let refusal = FeedFetchError.refusingRedirect(from: task.originalRequest?.url, by: response, to: url) {
            state.withLock { $0.refusal = refusal }
            completionHandler(nil)
            task.cancel()
            return
        }
        state.withLock { $0.redirects.append(response.statusCode) }
        completionHandler(request)
    }

    /// Resumes the fetch with what the task produced, or why it failed, the
    /// sink's file closed first.
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished = state.withLock { state -> State in
            try? state.handle?.close()
            state.handle = nil
            return state
        }
        let host = task.originalRequest?.url.map(FeedHost.of) ?? FeedHost.serverName
        if finished.exceededLimit, let overLimit = finished.overLimit {
            continuation.resume(throwing: FeedFetchRefused(reason: overLimit))
        } else if finished.exceededLimit {
            continuation.resume(throwing: FeedFetchError.tooLarge(host: host))
        } else if let refusal = finished.refusal {
            continuation.resume(throwing: FeedFetchRefused(reason: refusal))
        } else if finished.endsAtItsAnswer, let response = task.response as? HTTPURLResponse {
            // Stopped at its answer on purpose: the answer, without its body.
            continuation.resume(returning: FeedDataTaskOutcome(response: response, data: Data(), redirects: finished.redirects))
        } else if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume(returning: FeedDataTaskOutcome(
                response: task.response as? HTTPURLResponse,
                data: finished.data,
                bytesWritten: finished.written,
                redirects: finished.redirects
            ))
        }
    }

    /// Ends the fetch as cancelled, unless the task's end has already ended
    /// it: for a fetch cancelled before its URLSession task had this
    /// delegate, whose end may then reach no one
    /// (`URLSessionTask.resumeUnlessCancelled(otherwise:)`).
    func finishCancelled() {
        continuation.resume(throwing: FeedFetchError.cancelled)
    }
}

// MARK: - Starting a Task Whose Awaiter May Be Cancelled (board #4438)

/// The wait for a URLSession task, resumed once at most, by whichever
/// resumes it first: the task's delegate, as the task ends, or the transfer
/// awaiting it, ending itself as cancelled before the task could report to
/// that delegate (`URLSessionTask.resumeUnlessCancelled(otherwise:)`). A
/// `CheckedContinuation` resumed twice traps, so every later resume is
/// dropped.
package final class FeedOnceContinuation<Value: Sendable>: Sendable {
    /// The wait.
    private let continuation: CheckedContinuation<Value, Error>
    /// Whether the wait was resumed, guarded by its lock, since a task's
    /// delegate hears it end on URLSession's queue.
    private let isResumed = OSAllocatedUnfairLock(initialState: false)

    /// The wait `continuation`, resumed once at most.
    package init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    /// Resumes the wait returning `value`, unless it was resumed already.
    package func resume(returning value: Value) {
        resume(with: .success(value))
    }

    /// Resumes the wait throwing `error`, unless it was resumed already.
    package func resume(throwing error: Error) {
        resume(with: .failure(error))
    }

    /// Resumes the wait with `outcome`, unless it was resumed already.
    private func resume(with outcome: Result<Value, Error>) {
        let isFirst = isResumed.withLock { isResumed -> Bool in
            defer { isResumed = true }
            return !isResumed
        }
        if isFirst {
            continuation.resume(with: outcome)
        }
    }
}

extension URLSessionTask {
    /// Resumes this task, once it has its delegate, unless the Swift task
    /// awaiting it was cancelled meanwhile. That task's cancellation handler
    /// may then have cancelled this one before it had its delegate, and
    /// URLSession can report such a task's end to no one, leaving the wait
    /// for good. So this task is cancelled instead, never resumed, and
    /// `endCancelled` ends the wait as cancelled in its delegate's place;
    /// should its end reach its delegate too, the wait is resumed once
    /// (`FeedOnceContinuation`).
    package func resumeUnlessCancelled(otherwise endCancelled: () -> Void) {
        if Task.isCancelled {
            cancel()
            endCancelled()
        } else {
            resume()
        }
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension FeedFetchError {
    package var description: String {
        switch self {
        case .offline: return "offline"  // l10n: no (log text)
        case .hostNotFound(let host): return "hostNotFound(host: \(String(reflecting: host)))"  // l10n: no (log text)
        case .timedOut(let host): return "timedOut(host: \(String(reflecting: host)))"  // l10n: no (log text)
        case .notFound: return "notFound"  // l10n: no (log text)
        case .needsPassword: return "needsPassword"  // l10n: no (log text)
        case .forbidden(let host): return "forbidden(host: \(String(reflecting: host)))"  // l10n: no (log text)
        case .tooManyRequests(let host, let retryAfter):
            return "tooManyRequests(host: \(String(reflecting: host)), retryAfter: \(String(reflecting: retryAfter)))"  // l10n: no (log text)
        case .gone: return "gone"  // l10n: no (log text)
        case .serverError(let status, let host):
            return "serverError(status: \(status), host: \(String(reflecting: host)))"  // l10n: no (log text)
        case .tooLarge(let host): return "tooLarge(host: \(String(reflecting: host)))"  // l10n: no (log text)
        case .connectionFailed(let host, let reason):
            return "connectionFailed(host: \(String(reflecting: host)), reason: \(String(reflecting: reason)))"  // l10n: no (log text)
        case .notAWebAddress: return "notAWebAddress"  // l10n: no (log text)
        case .constrainedNetwork: return "constrainedNetwork"  // l10n: no (log text)
        case .cancelled: return "cancelled"  // l10n: no (log text)
        }
    }
}
