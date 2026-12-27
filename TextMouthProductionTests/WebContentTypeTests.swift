import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// How the kind of file a web address answered with is decided (FR67,
/// `WebContentType`): by its Content-Type, then its Content-Disposition,
/// then its address, then its first bytes; and the small rules beside it
/// (addresses on the listener's own network, addresses compared for the
/// duplicate check, the name a download gets). Nothing here reaches the
/// network.
final class WebContentTypeTests: XCTestCase {
    /// The headers of an answer from `address`, with the type and
    /// disposition given.
    private func headers(
        _ mimeType: String?, disposition: String? = nil, address: String = "https://books.example/get"
    ) throws -> WebContentType.Headers {
        WebContentType.Headers(
            mimeType: mimeType, suggestedFilename: nil, contentDisposition: disposition,
            finalURL: try XCTUnwrap(URL(string: address))
        )
    }

    // MARK: - The Order

    /// Step 1: the Content-Type names the kind, whatever the address says,
    /// its parameters and letter case ignored.
    func testTheContentTypeDecidesFirst() throws {
        let cases: [(String, String)] = [
            ("text/html; charset=utf-8", "html"), ("application/xhtml+xml", "html"), ("Application/EPUB+ZIP", "epub"),
            ("application/pdf", "pdf"), ("application/msword", "doc"), ("audio/mpeg", "mp3"), ("audio/x-m4b", "m4b"),
            ("application/vnd.openxmlformats-officedocument.wordprocessingml.document", "docx"), ("text/markdown", "md"),
            ("application/zip", "zip"),
        ]
        for (type, expected) in cases {
            let found = WebContentType.fileExtension(headers: try headers(type, address: "https://books.example/page.php"), firstBytes: [])
            XCTAssertEqual(found, expected, type)
        }
    }

    /// A FictionBook has no one type, so each name that servers give it
    /// counts, plain or zipped (FMT26); FictionBook 3 is another format.
    func testEveryNameOfAFictionBooksTypeCounts() throws {
        let names: [(String, String?)] = [
            ("application/x-fictionbook+xml", "fb2"), ("application/x-fictionbook", "fb2"), ("application/fb2+xml; charset=windows-1251", "fb2"),
            ("application/x-zip-compressed-fb2", "zip"), ("application/fictionbook2+zip", "zip"), ("application/fictionbook3+zip", nil),
        ]
        for (type, expected) in names {
            let answer = try headers(type, address: "https://books.example/b/158/download")
            XCTAssertEqual(WebContentType.fileExtension(headers: answer, firstBytes: []), expected, type)
            XCTAssertEqual(WebContentType.isKnownUnreadable(answer), expected == nil, type)
        }
    }

    /// Step 2: a type that says nothing certain passes to the file name the
    /// Content-Disposition gives, plain or extended.
    func testTheContentDispositionDecidesNext() throws {
        let plain = try headers("application/octet-stream", disposition: "attachment; filename=\"Harbour Lights.epub\"")
        XCTAssertEqual(WebContentType.fileExtension(headers: plain, firstBytes: []), "epub")
        let extended = try headers("binary/octet-stream", disposition: "attachment; filename*=UTF-8''Le%20Phare.pdf")
        XCTAssertEqual(WebContentType.fileExtension(headers: extended, firstBytes: []), "pdf")
        XCTAssertEqual(WebContentType.dispositionFilename("attachment; filename*=UTF-8''Le%20Phare.pdf"), "Le Phare.pdf")
        XCTAssertEqual(WebContentType.dispositionFilename("attachment; filename=\"../../etc/notes.txt\""), "notes.txt")
        XCTAssertNil(WebContentType.dispositionFilename("inline"))
        XCTAssertNil(WebContentType.dispositionFilename(nil))
    }

    /// Step 3: then the address's extension, unless it only names the
    /// program that made the page.
    func testTheAddressDecidesNext() throws {
        let book = try headers("application/octet-stream", address: "https://books.example/files/ledger.EPUB?session=1")
        XCTAssertEqual(WebContentType.fileExtension(headers: book, firstBytes: []), "epub")
        for program in ["php", "aspx", "jsp", "cgi"] {
            let page = try headers(nil, address: "https://books.example/read.\(program)")
            XCTAssertNil(WebContentType.extensionFromHeaders(page), program)
        }
    }

    /// Step 4: then the first bytes, for a server that names no kind.
    func testTheFirstBytesDecideLast() throws {
        let unnamed = try headers("application/octet-stream")
        var epub: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        epub += Array(repeating: 0, count: 26)
        epub += Array("mimetypeapplication/epub+zip".utf8)
        var word: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        word += Array(repeating: 0, count: 26)
        word += Array("word/document.xml".utf8)
        var archive: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        archive += Array("chapter-one.txt".utf8)
        var bomPage: [UInt8] = [0xEF, 0xBB, 0xBF]
        bomPage += Array("\n  <!DOCTYPE HTML><html>".utf8)
        var flac: [UInt8] = Array("fLaC".utf8)
        flac += [0, 0, 0, 34]
        let cases: [([UInt8], String?)] = [
            (Array("%PDF-1.7\n".utf8), "pdf"), (epub, "epub"), (word, "docx"), (archive, "zip"),
            (Array("{\\rtf1\\ansi".utf8), "rtf"), ([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0], "doc"),
            (bomPage, "html"), (Array("<html lang=\"en\">".utf8), "html"), (flac, "flac"),
            ([0x00, 0x01, 0x02, 0x03], nil), ([], nil),
        ]
        for (bytes, expected) in cases {
            XCTAssertEqual(WebContentType.fileExtension(headers: unnamed, firstBytes: bytes), expected, "\(bytes.prefix(8))")
        }
    }

    /// `text/plain` that nothing else explains is plain text; bytes that
    /// say otherwise win over it.
    func testPlainTextIsTheLastWordOfATextType() throws {
        let plain = try headers("text/plain; charset=utf-8")
        XCTAssertEqual(WebContentType.fileExtension(headers: plain, firstBytes: Array("Call me Ishmael.".utf8)), "txt")
        XCTAssertEqual(WebContentType.fileExtension(headers: plain, firstBytes: Array("%PDF-1.4".utf8)), "pdf")
    }

    /// `text/xml` and `application/xml` say only that the file is XML: a
    /// disposition filename or URL extension TextMouth reads wins first, then
    /// the root element decides (TTML, SSML), while DAISY, PEF, Word 2003 XML,
    /// OPML, feeds, and unrecognized XML stay `"xml"` (B156).
    func testGenericXMLTypesYieldToNameAndRootElementAndKeepFallbackXML() throws {
        for xmlType in ["text/xml; charset=utf-8", "application/xml"] {
            // Disposition filename wins over generic XML Content-Type.
            let fromDisposition = try headers(xmlType, disposition: "attachment; filename=\"captions.ttml\"")
            XCTAssertEqual(WebContentType.fileExtension(headers: fromDisposition, firstBytes: []), "ttml", xmlType)

            // Address extension wins over generic XML Content-Type.
            let ttmlURL = try headers(xmlType, address: "https://books.example/episode.ttml")
            XCTAssertEqual(WebContentType.fileExtension(headers: ttmlURL, firstBytes: []), "ttml", xmlType)
            let ssmlURL = try headers(xmlType, address: "https://books.example/chapter.ssml")
            XCTAssertEqual(WebContentType.fileExtension(headers: ssmlURL, firstBytes: []), "ssml", xmlType)

            // Without a known extension, the XML root element decides.
            let unnamed = try headers(xmlType, address: "https://books.example/get")
            XCTAssertEqual(WebContentType.fileExtension(headers: unnamed, firstBytes: Array("<FictionBook/>".utf8)), "fb2")
            XCTAssertEqual(
                WebContentType.fileExtension(
                    headers: unnamed,
                    firstBytes: Array("<?xml version=\"1.0\"?><tt xmlns=\"http://www.w3.org/ns/ttml\"/>".utf8)
                ),
                "ttml", xmlType
            )
            XCTAssertEqual(
                WebContentType.fileExtension(
                    headers: unnamed,
                    firstBytes: Array("<speak xmlns=\"http://www.w3.org/2001/10/synthesis\">Hi</speak>".utf8)
                ),
                "ssml", xmlType
            )

            // DAISY, PEF, Word 2003 XML, OPML, and feeds stay "xml" as before.
            let stayXML = [
                "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"/>",
                "<pef xmlns=\"http://www.daisy.org/ns/2008/pef\"/>",
                "<w:wordDocument xmlns:w=\"http://schemas.microsoft.com/office/word/2003/wordml\"/>",
                "<opml version=\"2.0\"><body/></opml>",
                "<!-- feed --><rss version=\"2.0\"><channel/></rss>",
                "<feed xmlns=\"http://www.w3.org/2005/Atom\"/>",
                "",
            ]
            for sample in stayXML {
                XCTAssertEqual(
                    WebContentType.fileExtension(headers: unnamed, firstBytes: Array(sample.utf8)),
                    "xml", "\(xmlType) for \(sample)"
                )
            }
            let opmlURL = try headers(xmlType, address: "https://books.example/subscriptions.opml")
            XCTAssertEqual(WebContentType.fileExtension(headers: opmlURL, firstBytes: Array("<opml/>".utf8)), "xml", xmlType)
            // A feed at a .html address sent as text/xml or application/xml stays "xml", never "html".
            let feedAtHTML = try headers(xmlType, address: "https://books.example/podcast.html")
            XCTAssertEqual(
                WebContentType.fileExtension(
                    headers: feedAtHTML,
                    firstBytes: Array("<?xml version=\"1.0\"?><rss version=\"2.0\"><channel/></rss>".utf8)
                ),
                "xml", xmlType
            )
            XCTAssertFalse(WebContentType.isKnownUnreadable(unnamed), xmlType)
        }
    }

    /// A type that names, for certain, a kind TextMouth does not read is
    /// refused from its headers alone, and never read by its bytes.
    func testAKnownUnreadableKindIsRefusedFromItsHeaders() throws {
        let program = try headers("application/x-msdownload", address: "https://tools.example/setup")
        XCTAssertTrue(WebContentType.isKnownUnreadable(program))
        XCTAssertNil(WebContentType.fileExtension(headers: program, firstBytes: Array("%PDF-1.4".utf8)))
        XCTAssertEqual(WebContentType.describedKind(of: program), "application/x-msdownload")
        XCTAssertFalse(WebContentType.isKnownUnreadable(try headers("application/octet-stream")))
        XCTAssertFalse(WebContentType.isKnownUnreadable(try headers("text/html")))
        XCTAssertFalse(WebContentType.isKnownUnreadable(try headers(nil)))
    }

    // MARK: - Beside the Kind

    /// The downloaded file is named from the answer's suggested name, else
    /// its address, else its host, cleared of what a name can't hold.
    func testADownloadIsNamedForItsBook() throws {
        let named = try headers("application/epub+zip", disposition: "attachment; filename=\"Tide: Tables/1.epub\"")
        XCTAssertEqual(WebFetcher.fileName(headers: named, fileExtension: "epub"), "1.epub")
        let fromAddress = try headers("text/html", address: "https://news.example/2026/the%20ferry-returns.html?ref=x")
        XCTAssertEqual(WebFetcher.fileName(headers: fromAddress, fileExtension: "html"), "the ferry-returns.html")
        let bare = try headers("text/html", address: "https://news.example/")
        XCTAssertEqual(WebFetcher.fileName(headers: bare, fileExtension: "html"), "news.example.html")
        let long = try headers("text/html", address: "https://news.example/" + String(repeating: "a", count: 200))
        XCTAssertEqual(WebFetcher.fileName(headers: long, fileExtension: "html").count, 85)
    }

    /// The name a PDF gets that its answer suggests is `name`.
    private func named(_ name: String) throws -> String {
        WebFetcher.fileName(headers: try headers("application/pdf", disposition: "attachment; filename=\"\(name)\""), fileExtension: "pdf")
    }

    /// A name a server suggests is never a path, never hidden, and never
    /// longer than a file name may be in bytes, whatever its characters;
    /// with nothing left of it, the file is named for the host.
    func testASuggestedNameIsAPlainFileNameOfAFewBytes() throws {
        XCTAssertEqual(try named("../../etc/passwd.pdf"), "passwd.pdf")
        XCTAssertEqual(try named(".."), "books.example.pdf")
        XCTAssertEqual(try named(".profile.pdf"), "profile.pdf")
        XCTAssertEqual(try named("a\u{202E}fdp.exe.pdf"), "afdp.exe.pdf")
        // Eighty characters of 63 bytes each: a letter under 31 marks, the
        // most a file name holds in a row (B44).
        let marked = String(repeating: "e" + String(repeating: "\u{301}", count: 31), count: 80)
        let long = try named(marked + ".pdf")
        XCTAssertLessThanOrEqual(long.utf8.count, 255, "\(long.utf8.count) bytes")
        XCTAssertLessThanOrEqual(long.utf8.count - ".pdf".utf8.count, WebFetcher.longestNameStemBytes)
        XCTAssertTrue(long.hasSuffix(".pdf"), long)
        // Cut at whole characters: what is left is the name's first
        // characters, each with all 31 of its marks. (A String compares
        // whole characters, so no part of one is a prefix of it.)
        let stem = String(long.dropLast(".pdf".count))
        XCTAssertFalse(stem.isEmpty, long)
        XCTAssertTrue(marked.hasPrefix(stem), long)
    }

    /// A suggested name is held to the UTF-16 units the file system counts,
    /// too (B44), since Foundation hands it a name decomposed: a Greek letter
    /// under three marks, three bytes as written, is four units then, so 70
    /// of them, which 200 bytes alone would cut to 66 (264 units), keep the
    /// 62 that the 251 units ".pdf" leaves can hold. A name the file system
    /// takes keeps every character it had: 80 "ǖ", 164 bytes and 244 units.
    func testASuggestedNameIsHeldToTheUnitsTheFileSystemCounts() throws {
        let greek = try named(String(repeating: "\u{1F82}", count: 70) + ".pdf")
        XCTAssertEqual(greek, String(repeating: "\u{1F82}", count: 62) + ".pdf", "\(FileNameLength(of: greek))")
        XCTAssertTrue(FileNameLength(of: greek).fits(in: .limit), "\(FileNameLength(of: greek))")
        let pinyin = String(repeating: "\u{1D6}", count: 80) + ".pdf"
        XCTAssertEqual(try named(pinyin), pinyin, "\(FileNameLength(of: pinyin))")
    }

    /// A suggested name keeps no more marks in a row than a file name holds
    /// (B44): each letter under forty keeps its first 31, and the file can be
    /// made.
    func testASuggestedNameKeepsTheMarksAFileNameHolds() throws {
        let letter = { (marks: Int) in "e" + String(repeating: "\u{301}", count: marks) }
        let made = try named(String(repeating: letter(40), count: 3) + ".pdf")
        XCTAssertEqual(Array(made.unicodeScalars), Array((String(repeating: letter(31), count: 3) + ".pdf").unicodeScalars))
        try assertFileNameCanBeMade(made)
    }

    /// Addresses on the listener's own network are known by their host, in
    /// every form the system reads an address in: names, IPv4 in its short
    /// and numeric forms, and IPv6, an IPv4 address carried in one included.
    func testLocalAddressesAreKnownByTheirHost() throws {
        let local = [
            "http://localhost:8080/a", "http://app.localhost/", "http://printer.local/", "http://printer.local./", "http://nas/books",
            "http://192.168.1.20/", "http://10.0.0.5/", "http://172.16.4.4/", "http://172.31.0.1/", "http://127.0.0.1/",
            "http://169.254.10.10/", "http://127.1/", "http://0x7f.1/", "http://2130706433/", "http://0.0.0.0/",
            "http://100.64.1.1/", "http://[::1]/", "http://[::]/", "http://[fe80::1]/", "http://[fe80::1%25en0]/",
            "http://[fd12:3456::1]/", "http://[fec0::1]/", "http://[::ffff:192.168.0.1]/", "http://[::ffff:7f00:1]/",
        ]
        let remote = [
            "https://example.com/", "https://172.32.0.1/", "https://192.169.1.1/", "https://8.8.8.8/", "https://local.example/",
            "https://100.128.0.1/", "https://[2001:db8::1]/", "https://[::ffff:8.8.8.8]/", "https://10.example/", "https://1.2.3/",
        ]
        for (expected, addresses) in [(true, local), (false, remote)] {
            for address in addresses {
                XCTAssertEqual(WebAddressKind.isLocal(try XCTUnwrap(URL(string: address), address)), expected, address)
            }
        }
    }

    /// The sheet's warnings: plain http, then the listener's own network.
    func testTheSheetsWarningsFollowTheAddress() throws {
        XCTAssertEqual(AddFromURLWording.notes(for: try XCTUnwrap(URL(string: "https://example.com/a"))), [])
        XCTAssertEqual(
            AddFromURLWording.notes(for: try XCTUnwrap(URL(string: "http://example.com/a"))),
            ["This address isn't private (http): others on the network can see what you fetch."]
        )
        XCTAssertEqual(
            AddFromURLWording.notes(for: try XCTUnwrap(URL(string: "http://192.168.1.20/a"))),
            [
                "This address isn't private (http): others on the network can see what you fetch.",
                "This address is on your own network. The system may ask for permission to reach it.",
            ]
        )
    }

    /// Two addresses of one page compare alike whatever their scheme, the
    /// case of their host, "www.", a default port, a trailing slash, or a
    /// fragment; a path or a query that differs is another page.
    func testAddressesAreComparedAsAListenerMeansThem() throws {
        func key(_ address: String) throws -> String {
            WebSource.comparisonKey(of: try XCTUnwrap(URL(string: address)))
        }
        let same = ["https://Example.com/essays/tides/", "http://www.example.com/essays/tides", "https://example.com:443/essays/tides#part2"]
        for address in same {
            XCTAssertEqual(try key(address), "example.com/essays/tides", address)
        }
        XCTAssertNotEqual(try key("https://example.com/essays/tides?page=2"), try key("https://example.com/essays/tides"))
        XCTAssertNotEqual(try key("https://example.com/essays/Tides"), try key("https://example.com/essays/tides"))
        XCTAssertNotEqual(try key("https://example.com:8443/essays/tides"), try key("https://example.com/essays/tides"))
    }
}
