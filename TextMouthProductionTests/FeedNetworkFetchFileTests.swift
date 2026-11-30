import XCTest
@testable import TextMouth

/// The feed engine's network as Add from URL… and Reload use it (FR67), and
/// the wording and behaviour FU19 gave every fetch: a fetch to a file with
/// one conditional GET, redirects, a body admitted by its headers, the size
/// limit, 403 and 429 with Retry-After, the one wording of a failure for a
/// feed, a file, and an address, and the User-Agent per device. Every
/// request is answered by a stub server (`FeedStubServer`): none reaches
/// the network.
final class FeedNetworkFetchFileTests: XCTestCase {
    /// The stub server of one test.
    private var server = FeedStubServer()
    /// A network whose requests the stub servers answer.
    private var network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
    /// The folder the fetched files go in.
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        try super.setUpWithError()
        server = FeedStubServer()
        network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FetchFile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    /// Fetches `path` of the stub server into a file of the test's folder.
    private func fetchFile(
        _ path: String,
        etag: String? = nil,
        lastModified: String? = nil,
        limit: Int64 = 1_000_000,
        admit: @escaping @Sendable (HTTPURLResponse) -> FeedFileAdmission = { _ in .admit(limit: .max) }
    ) async throws -> FeedFileFetchResult {
        try await network.fetchFile(
            server.url(path), etag: etag, lastModified: lastModified, headers: ["Accept": "text/html"],
            to: folder.appendingPathComponent("download"), limit: limit, admit: admit
        )
    }

    /// The error a fetch of `path` throws, or nil when it throws none.
    private func failure(fetching path: String, limit: Int64 = 1_000_000) async -> FeedFetchError? {
        do {
            _ = try await fetchFile(path, limit: limit)
            return nil
        } catch {
            return error as? FeedFetchError
        }
    }

    // MARK: - The Fetch

    /// A successful answer's body is written to the file, with what the
    /// server said of it; the request carries the headers given, TextMouth's
    /// User-Agent, and no cookie or Referer.
    func testASuccessfulAnswerIsWrittenToTheFileWithItsHeaders() async throws {
        let body = Data("<html><body><p>Tide tables.</p></body></html>".utf8)
        server.serve("/page", StubResponse(headers: [
            "Content-Type": "text/html; charset=utf-8", "ETag": "W/\"v7\"", "Last-Modified": "Sat, 28 Nov 2026 10:00:00 GMT",
            "Content-Disposition": "inline; filename=\"tides.html\"",
        ], body: body))

        guard case .file(let fetched) = try await fetchFile("/page") else { return XCTFail("no file came") }

        XCTAssertEqual(try Data(contentsOf: fetched.file), body)
        XCTAssertEqual(fetched.byteCount, Int64(body.count))
        XCTAssertEqual(fetched.mimeType, "text/html")
        XCTAssertEqual(fetched.etag, "W/\"v7\"")
        XCTAssertEqual(fetched.lastModified, "Sat, 28 Nov 2026 10:00:00 GMT")
        XCTAssertEqual(fetched.contentDisposition, "inline; filename=\"tides.html\"")
        XCTAssertEqual(fetched.finalURL, server.url("/page"))
        XCTAssertNil(fetched.permanentURL)
        let request = try XCTUnwrap(server.requests(to: "/page").first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/html")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), network.userAgent)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
        XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
    }

    /// The validators given are sent, and a 304 comes back as not modified,
    /// with nothing written.
    func testA304ToTheValidatorsSentIsNotModified() async throws {
        server.serve("/page", StubResponse(status: 304))

        let result = try await fetchFile("/page", etag: "\"v7\"", lastModified: "Sat, 28 Nov 2026 10:00:00 GMT")

        guard case .notModified(let permanentURL) = result else { return XCTFail("a 304 was taken for a file") }
        XCTAssertNil(permanentURL)
        let request = try XCTUnwrap(server.requests(to: "/page").first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"v7\"")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-Modified-Since"), "Sat, 28 Nov 2026 10:00:00 GMT")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("download").path))
    }

    /// Redirects are followed; the final address is kept as permanent only
    /// when every redirect on the way was (301, 308).
    func testRedirectsAreFollowedAndPermanentOnesAreKept() async throws {
        let body = StubResponse(headers: ["Content-Type": "text/html"], body: Data("<html><body>Here.</body></html>".utf8))
        server.serve("/old", .redirect(301, to: server.url("/older")))
        server.serve("/older", .redirect(308, to: server.url("/new")))
        server.serve("/tonight", .redirect(302, to: server.url("/new")))
        server.serve("/new", body)

        guard case .file(let moved) = try await fetchFile("/old") else { return XCTFail("no file came") }
        XCTAssertEqual(moved.finalURL, server.url("/new"))
        XCTAssertEqual(moved.permanentURL, server.url("/new"))

        guard case .file(let lent) = try await fetchFile("/tonight") else { return XCTFail("no file came") }
        XCTAssertEqual(lent.finalURL, server.url("/new"))
        XCTAssertNil(lent.permanentURL)
    }

    /// A redirect from a server beyond the listener's own network to an
    /// address on it is never followed, by a fetch to a file or a feed's:
    /// the fetch ends, saying why, and nothing on that network is asked. An
    /// address on that network may still redirect within it.
    func testARedirectIntoTheLocalNetworkIsNeverFollowed() async throws {
        let lan = FeedStubServer(host: "\(UUID().uuidString.lowercased()).local")
        defer { lan.stop() }
        lan.serve("/admin", StubResponse(headers: ["Content-Type": "text/html"], body: Data("<html>Router</html>".utf8)))
        lan.serve("/start", .redirect(302, to: lan.url("/admin")))
        server.serve("/away", .redirect(302, to: lan.url("/admin")))
        let refused = FeedFetchError.connectionFailed(host: server.host, reason: FeedFetchError.redirectedToLocalNetworkReason)

        let byFile = await failure(fetching: "/away")
        XCTAssertEqual(byFile, refused)
        do {
            _ = try await network.fetch(server.url("/away"), discretionary: false)
            XCTFail("a feed's fetch followed a redirect into the local network")
        } catch {
            XCTAssertEqual(error as? FeedFetchError, refused)
        }
        XCTAssertEqual(lan.requests(to: "/admin").count, 0, "an address on the local network was asked")
        XCTAssertEqual(
            refused.message(for: .address(name: server.host), isPhone: false),
            "\(server.host) couldn't be reached: it redirected to an address on your own network, which TextMouth doesn't follow"
        )

        // Within the local network, a redirect is followed.
        let result = try await network.fetchFile(
            lan.url("/start"), to: folder.appendingPathComponent("inside"), limit: 1_000, admit: { _ in .admit(limit: 1_000) }
        )
        guard case .file(let inside) = result else { return XCTFail("no file came") }
        XCTAssertEqual(inside.finalURL, lan.url("/admin"))
    }

    /// Which addresses are on the listener's own network, in every form the
    /// system reads an address in: names, IPv4 in its short and numeric
    /// forms, and IPv6, an IPv4 address carried in one included. Each row is
    /// checked.
    func testWhichAddressesAreOnTheListenersOwnNetwork() throws {
        let local = [
            "http://localhost/", "http://LOCALHOST:8080/", "http://app.localhost/", "http://printer.local/", "http://printer.local./",
            "http://nas/", "http://10.0.0.5/", "http://172.16.0.1/", "http://172.31.255.255/", "http://192.168.1.20/",
            "http://127.0.0.1/", "http://127.1/", "http://0x7f.1/", "http://2130706433/", "http://0.0.0.0/",
            "http://169.254.169.254/", "http://100.64.1.1/", "http://[::1]/", "http://[::]/", "http://[fe80::1]/",
            "http://[fe80::1%25en0]/", "http://[fd12:3456::1]/", "http://[fec0::1]/", "http://[::ffff:192.168.0.1]/",
            "http://[::ffff:7f00:1]/",
        ]
        let beyond = [
            "https://example.com/", "https://172.32.0.1/", "https://8.8.8.8/", "https://192.169.0.1/", "https://100.128.0.1/",
            "https://[2001:db8::1]/", "https://[::ffff:8.8.8.8]/", "https://news.example/", "https://10.example/", "https://1.2.3/",
        ]
        for (expected, addresses) in [(true, local), (false, beyond)] {
            for address in addresses {
                let url = try XCTUnwrap(URL(string: address), address)
                XCTAssertEqual(WebAddressKind.isLocal(url), expected, address)
            }
        }
    }

    /// What `admit` returns refuses a successful answer before its body, and
    /// is thrown as it is; an error status never reaches `admit`.
    func testAdmitRefusesAnAnswerByItsHeadersBeforeItsBody() async throws {
        struct NotWanted: Error, Equatable {
            let type: String?
        }
        server.serve("/tool", StubResponse(headers: ["Content-Type": "application/x-msdownload"], body: Data(count: 4_096)))
        server.serve("/gone", StubResponse(status: 404, headers: ["Content-Type": "text/html"], body: Data("<html>Nope</html>".utf8)))

        do {
            _ = try await fetchFile("/tool", admit: { .refuse(NotWanted(type: $0.mimeType)) })
            XCTFail("the answer was admitted")
        } catch {
            XCTAssertEqual(error as? NotWanted, NotWanted(type: "application/x-msdownload"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("download").path), "a refused body was written")

        do {
            _ = try await fetchFile("/gone", admit: { _ in .refuse(NotWanted(type: "asked about an error page")) })
            XCTFail("an error status came back as a file")
        } catch {
            XCTAssertEqual(error as? FeedFetchError, .notFound)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("download").path), "an error page was written")
    }

    /// A body declared larger than the limit is refused before it comes,
    /// and one that turns out larger is stopped as it arrives.
    func testABodyOverTheLimitIsTooLarge() async {
        let host = server.host
        server.serve("/declared", StubResponse(headers: ["Content-Type": "audio/mpeg", "Content-Length": "5000"], body: Data(count: 10)))
        var growing = StubResponse(headers: ["Content-Type": "audio/mpeg", "Content-Length": "-1"], body: Data(count: 6_000))
        growing.chunkSize = 1_000
        server.serve("/growing", growing)

        let declared = await failure(fetching: "/declared", limit: 4_000)
        XCTAssertEqual(declared, .tooLarge(host: host))
        let grown = await failure(fetching: "/growing", limit: 4_000)
        XCTAssertEqual(grown, .tooLarge(host: host))
    }

    /// The limit an admission sets holds the body as it comes, under the
    /// fetch's own, and the fetch then fails with the admission's reason
    /// when it names one; within it, the whole body is written.
    func testTheAdmittedLimitHoldsTheBodyAsItComes() async throws {
        struct NoRoom: Error, Equatable {}
        var growing = StubResponse(headers: ["Content-Type": "text/html", "Content-Length": "-1"], body: Data(count: 6_000))
        growing.chunkSize = 1_000
        server.serve("/growing", growing)

        do {
            _ = try await fetchFile("/growing", admit: { _ in .admit(limit: 2_500) })
            XCTFail("a body past its admitted limit was kept")
        } catch {
            XCTAssertEqual(error as? FeedFetchError, .tooLarge(host: server.host))
        }
        do {
            _ = try await fetchFile("/growing", admit: { _ in .admit(limit: 2_500, overLimit: NoRoom()) })
            XCTFail("a body past its admitted limit was kept")
        } catch {
            XCTAssertEqual(error as? NoRoom, NoRoom())
        }
        guard case .file(let fetched) = try await fetchFile("/growing", admit: { _ in .admit(limit: 6_000) }) else {
            return XCTFail("no file came")
        }
        XCTAssertEqual(fetched.byteCount, 6_000)
    }

    /// The body of an answer that is no success is never downloaded: the
    /// fetch ends at once with the answer's status, though its body would
    /// never end (it waits at a gate the test opens only afterwards).
    func testTheBodyOfAnErrorPageIsNeverDownloaded() async {
        let gate = WorkGate()
        gate.arm()
        defer { gate.release() }
        var endless = StubResponse(status: 404, headers: ["Content-Type": "text/html", "Content-Length": "-1"], body: Data(count: 4_096))
        endless.chunkSize = 1_024
        endless.failAfterBytes = 2_048
        endless.failureGate = gate
        server.serve("/missing", endless)

        let found = await failure(fetching: "/missing")

        XCTAssertEqual(found, .notFound)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("download").path), "an error page was written")
    }

    // MARK: - 403, 404, 429 (FU19)

    /// Each status is its own failure: 401 asks for a password, 403 is a
    /// refusal, 404 is nothing there, 410 is gone, 429 is too many
    /// requests, and any other is the server's error.
    func testEachStatusIsItsOwnFailure() async {
        let host = server.host
        let cases: [(Int, FeedFetchError)] = [
            (401, .needsPassword), (403, .forbidden(host: host)), (404, .notFound), (410, .gone),
            (429, .tooManyRequests(host: host, retryAfter: nil)), (503, .serverError(status: 503, host: host)),
        ]
        for (status, expected) in cases {
            server.serve("/s\(status)", StubResponse(status: status))
            let found = await failure(fetching: "/s\(status)")
            XCTAssertEqual(found, expected, "\(status)")
        }
    }

    /// A 429 with a Retry-After is honoured: until then no request goes to
    /// that server, from a fetch to a file or a feed's fetch, and each fails
    /// at once with the time to try again; another server is still asked.
    func testRetryAfterIsHonouredForTheWholeServer() async throws {
        server.serve("/busy", StubResponse(status: 429, headers: ["Retry-After": "120"]))
        server.serve("/other", StubResponse(headers: ["Content-Type": "text/html"], body: Data("<html></html>".utf8)))
        let elsewhere = FeedStubServer()
        defer { elsewhere.stop() }
        elsewhere.serve("/page", StubResponse(headers: ["Content-Type": "text/html"], body: Data("<html></html>".utf8)))

        let first = await failure(fetching: "/busy")
        guard case .tooManyRequests(let host, let until?) = first else { return XCTFail("\(String(describing: first))") }
        XCTAssertEqual(host, server.host)
        XCTAssertEqual(until.timeIntervalSinceNow, 120, accuracy: 10)

        let second = await failure(fetching: "/other")
        XCTAssertEqual(second, .tooManyRequests(host: server.host, retryAfter: until))
        XCTAssertEqual(server.requests(to: "/other").count, 0, "a request went to a server that asked to be left alone")
        do {
            _ = try await network.fetch(server.url("/other"), discretionary: false)
            XCTFail("a feed's fetch went to a server that asked to be left alone")
        } catch {
            XCTAssertEqual(error as? FeedFetchError, .tooManyRequests(host: server.host, retryAfter: until))
        }
        XCTAssertEqual(server.requests(to: "/other").count, 0)

        _ = try await network.fetchFile(
            elsewhere.url("/page"), to: folder.appendingPathComponent("elsewhere"), limit: 1_000, admit: { _ in .admit(limit: 1_000) }
        )
        XCTAssertEqual(elsewhere.requests(to: "/page").count, 1)
    }

    /// Retry-After is read as seconds or as an HTTP date, never for longer
    /// than an hour, and not at all when it names no time ahead.
    func testRetryAfterIsSecondsOrADateAndAnHourAtMost() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        XCTAssertEqual(FeedHostWaits.date(ofRetryAfter: "90", now: now), now.addingTimeInterval(90))
        XCTAssertEqual(FeedHostWaits.date(ofRetryAfter: " 30 ", now: now), now.addingTimeInterval(30))
        XCTAssertEqual(FeedHostWaits.date(ofRetryAfter: "86400", now: now), now.addingTimeInterval(3_600))
        for nothing in [nil, "", "0", "-5", "soon", "Thu, 01 Jan 1998 00:00:00 GMT"] as [String?] {
            XCTAssertNil(FeedHostWaits.date(ofRetryAfter: nothing, now: now), String(describing: nothing))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let inTenMinutes = formatter.string(from: now.addingTimeInterval(600))
        XCTAssertEqual(FeedHostWaits.date(ofRetryAfter: inTenMinutes, now: now), now.addingTimeInterval(600))
        let tomorrow = formatter.string(from: now.addingTimeInterval(86_400))
        XCTAssertEqual(FeedHostWaits.date(ofRetryAfter: tomorrow, now: now), now.addingTimeInterval(3_600))
    }

    /// A wait ends at its time, and is kept by host, whatever its case.
    func testAWaitEndsAtItsTime() throws {
        let waits = FeedHostWaits()
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let url = try XCTUnwrap(URL(string: "https://Busy.example/feed"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "60"]))
        XCTAssertEqual(waits.note(response, now: now), now.addingTimeInterval(60))
        XCTAssertEqual(waits.wait(for: try XCTUnwrap(URL(string: "https://busy.example/other")), now: now.addingTimeInterval(59)), now.addingTimeInterval(60))
        XCTAssertNil(waits.wait(for: url, now: now.addingTimeInterval(60)))
        XCTAssertNil(waits.wait(for: try XCTUnwrap(URL(string: "https://calm.example/")), now: now))
        let fine = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Retry-After": "60"]))
        XCTAssertNil(waits.note(fine, now: now), "a Retry-After on a success made a wait")
    }

    // MARK: - One Wording (FU19)

    /// 403 and 429 say the same of a feed, a file, and an address; the
    /// sentences that name what was fetched keep their own words; and an
    /// address the listener gave is worded as a file is, but for a missing
    /// page and a server not found, where the address is what is wrong.
    func testOneWordingServesFeedsFilesAndAddresses() {
        let host = "news.example"
        let subjects: [FeedFetchSubject] = [.feed(name: "Harbour Report"), .file(title: "Episode 4"), .address(name: host)]
        for subject in subjects {
            XCTAssertEqual(
                FeedFetchError.forbidden(host: host).message(for: subject, isPhone: false),
                "news.example refused the request (error 403). Some sites block apps like TextMouth."
            )
            XCTAssertEqual(
                FeedFetchError.tooManyRequests(host: host, retryAfter: nil).message(for: subject, isPhone: false),
                "news.example is getting too many requests (error 429). Try again later."
            )
            XCTAssertEqual(FeedFetchError.timedOut(host: host).message(for: subject, isPhone: false), "news.example didn't answer for 30 seconds.")
        }
        let until = Date(timeIntervalSince1970: 1_796_000_000)
        let time = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(InterfaceLanguage.current.locale))
        XCTAssertEqual(
            FeedFetchError.tooManyRequests(host: host, retryAfter: until).message(for: .address(name: host), isPhone: true),
            "news.example is getting too many requests (error 429). Try again after \(time)."
        )

        let address = FeedFetchSubject.address(name: host)
        XCTAssertEqual(FeedFetchError.notFound.message(for: address, isPhone: false), "The server says nothing is at that address (error 404).")
        XCTAssertEqual(
            FeedFetchError.hostNotFound(host: host).message(for: address, isPhone: false),
            "The server news.example couldn't be found. Check the address."
        )
        XCTAssertEqual(
            FeedFetchError.offline.message(for: address, isPhone: true),
            "This iPhone is offline, so “news.example” can't be downloaded. Connect to the internet and try again."
        )
        XCTAssertEqual(FeedFetchError.tooLarge(host: host).message(for: address, isPhone: false), "The page at news.example is larger than TextMouth reads.")
        XCTAssertEqual(
            FeedFetchError.serverError(status: 503, host: host).message(for: address, isPhone: false),
            "news.example couldn't send the file (error 503). Try again later."
        )

        // The two older functions are the one wording, for their subjects.
        let every: [FeedFetchError] = [
            .offline, .hostNotFound(host: host), .timedOut(host: host), .notFound, .needsPassword, .forbidden(host: host),
            .tooManyRequests(host: host, retryAfter: nil), .gone, .serverError(status: 500, host: host), .tooLarge(host: host),
            .connectionFailed(host: host, reason: "the server sent no answer"), .notAWebAddress, .constrainedNetwork, .cancelled,
        ]
        for error in every {
            for isPhone in [false, true] {
                XCTAssertEqual(error.message(about: "Harbour Report", isPhone: isPhone), error.message(for: .feed(name: "Harbour Report"), isPhone: isPhone))
                XCTAssertEqual(error.downloadMessage(about: "Episode 4", isPhone: isPhone), error.message(for: .file(title: "Episode 4"), isPhone: isPhone))
            }
        }
        XCTAssertEqual(FeedFetchError.notFound.message(about: "Harbour Report"), "There's no feed at that address any more.")
        XCTAssertEqual(FeedFetchError.notFound.downloadMessage(about: "Episode 4"), "The server says the file is gone.")
        XCTAssertEqual(FeedFetchError.needsPassword.message(about: "Harbour Report"), "This feed needs a password, which TextMouth can't send yet.")
    }

    /// The User-Agent names the device it runs on, and never a browser.
    func testTheUserAgentNamesItsDevice() {
        let mac = FeedNetwork.makeUserAgent(isPhone: false)
        let phone = FeedNetwork.makeUserAgent(isPhone: true)
        XCTAssertTrue(mac.hasPrefix("TextMouth/"), mac)
        XCTAssertTrue(mac.hasSuffix("(Macintosh; podcast and article reader)"), mac)
        XCTAssertTrue(phone.hasSuffix("(iPhone; podcast and article reader)"), phone)
        XCTAssertFalse(phone.contains("Macintosh"), phone)
        XCTAssertFalse(mac.contains("Mozilla"), mac)
        XCTAssertEqual(network.userAgent, FeedNetwork.makeUserAgent())
    }
}
