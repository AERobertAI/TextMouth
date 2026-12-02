import Foundation

// MARK: - Where on the Web a Book Came From (FR67)

/// The web address a book was added from with Add from URL… (FR67), and
/// what its server said of it when it was last fetched, so Reload can ask
/// whether it changed (`WebReloader`).
///
/// Kept in the book's row (`Book.webSource`) and its package record
/// (`BookMetadata.webSource`). Nil for every book added any other way, and
/// left out of both files then, so they are exactly as they were.
///
/// Later phases add keys here, and an older TextMouth keeps them as it
/// found them (`unknownKeys`, V04): phase 2 a reload interval (`reload`),
/// and phase 4 whether the page's scripts run before it is read
/// (`runsScripts`).
struct WebSource: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The address the book is fetched from: the one the listener gave, or
    /// the one every redirect led to when all were permanent (301, 308).
    var address: URL
    /// The address the last answer came from, after any redirects; nil when
    /// it is `address` itself.
    var finalAddress: URL?
    /// The ETag the server sent with the copy the book holds, exactly as it
    /// wrote it, weak or strong, for `If-None-Match`.
    var etag: String?
    /// The Last-Modified date the server sent with that copy, as it wrote
    /// it, for `If-Modified-Since`.
    var lastModified: String?
    /// The SHA-256 digest that tells a changed copy from the same one when
    /// the server sends no validator, in hexadecimal: of the file's bytes,
    /// or, for a web page, of the text it reads as, since a page's bytes
    /// change with every load (a clock, an advertisement, a token).
    var digest: String?
    /// When the address was last asked, successfully.
    var lastChecked: Date?
    /// When a fetch last brought a copy unlike the one before it.
    var lastChanged: Date?
    /// Why the last reload kept the old copy, in a sentence Book
    /// Information shows; nil once a reload succeeds.
    var lastProblem: String?
    /// The keys of the stored record that this TextMouth does not know
    /// (V04), written back as they were; none in a record made here.
    var unknownKeys = UnknownKeys()

    /// A record of `address` with nothing fetched yet.
    init(address: URL) {
        self.address = address
    }

    /// The address as two records of the same page share it, whatever the
    /// letter case of its scheme and host, a trailing slash, or a fragment:
    /// what the duplicate check of Add from URL… compares
    /// (`comparisonKey(of:)`).
    var comparisonKey: String {
        Self.comparisonKey(of: address)
    }

    /// `url` as the duplicate check compares it: its scheme and host in
    /// lower case, "www." dropped, the default port dropped, its path
    /// without a trailing slash, its query kept as written, and no
    /// fragment. http and https count as one address, as a listener means
    /// them.
    static func comparisonKey(of url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        var host = (parts.host ?? "").lowercased()
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        parts.fragment = nil
        let port = parts.port.map { [80, 443].contains($0) ? "" : ":\($0)" } ?? ""
        let query = parts.percentEncodedQuery.map { "?\($0)" } ?? ""
        return host + port + path + query
    }
}

// MARK: - Coding

// In an extension, so the struct keeps its own initializer.
extension WebSource {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case address, finalAddress, etag, lastModified, digest, lastChecked, lastChanged, lastProblem
    }

    /// The names of a record's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored record holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(names: knownKeyNames)

    /// Reads a record: its address is required, so a record without one is
    /// none (the row and the package record both read a record that cannot
    /// be read as nil); every other key is optional, and one that cannot be
    /// read counts as missing. Every key this version does not know is kept
    /// as it is (V04).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        address = try container.decode(URL.self, forKey: .address)
        finalAddress = try? container.decodeIfPresent(URL.self, forKey: .finalAddress)
        etag = try? container.decodeIfPresent(String.self, forKey: .etag)
        lastModified = try? container.decodeIfPresent(String.self, forKey: .lastModified)
        digest = try? container.decodeIfPresent(String.self, forKey: .digest)
        lastChecked = try? container.decodeIfPresent(Date.self, forKey: .lastChecked)
        lastChanged = try? container.decodeIfPresent(Date.self, forKey: .lastChanged)
        lastProblem = try? container.decodeIfPresent(String.self, forKey: .lastProblem)
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the record after the keys this version does not know (V04),
    /// leaving out what it does not hold.
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(address, forKey: .address)
        try container.encodeIfPresent(finalAddress, forKey: .finalAddress)
        try container.encodeIfPresent(etag, forKey: .etag)
        try container.encodeIfPresent(lastModified, forKey: .lastModified)
        try container.encodeIfPresent(digest, forKey: .digest)
        try container.encodeIfPresent(lastChecked, forKey: .lastChecked)
        try container.encodeIfPresent(lastChanged, forKey: .lastChanged)
        try container.encodeIfPresent(lastProblem, forKey: .lastProblem)
    }
}

// MARK: - How an HTML Book Is Read (FR67)

/// How an HTML book's page is read (FR67): Book Information's Reading
/// pop-up, for every HTML book and web archive (`Book.offersHTMLReadingChoice`).
///
/// Kept in the book's row and its package record by its raw value
/// (`Book.htmlReading`). Nil is the whole page, which is how every HTML book
/// was read before the choice, so no existing book's text changes. A page
/// added from a web address starts on `.article`.
enum HTMLReading: String, Codable, Hashable, Sendable, CaseIterable {
    /// Reader mode: the page's article alone, without its navigation,
    /// sidebars, and comments (`HTMLReaderMode`). A page in which no
    /// article is found is read whole, and Book Information says so.
    case article
    /// The whole page, as TextMouth has always read HTML.
    case wholePage
}

/// What reading a page in reader mode needs besides the page: the web
/// address it came from, for the "From example.com" line and the link at
/// its end; nil for a page that is a file of the listener's own. Passed to
/// the two readers of an HTML book (`BookParser.parse`, the Markdown
/// cache's `extractCache`); no request reads the whole page.
struct HTMLArticleRequest: Equatable, Sendable {
    /// The address the page was added from, if any.
    var sourceURL: URL?
    /// Whether the search goes on past the most text reader mode searches
    /// on its own (`HTMLReaderMode.longestPageCharacters`), up to the most
    /// it searches when asked (`longestChosenPageCharacters`).
    var searchesLongPages = false
}

extension Book {
    /// Whether Book Information offers this book the Reading pop-up: an
    /// HTML book or a web archive that is no feed's item (a feed's article
    /// is written by TextMouth from the article already found) and is not
    /// locked.
    var offersHTMLReadingChoice: Bool {
        (format == .html || format == .webarchive) && !isFeedItem && !isPasswordProtected
    }

    /// How this book's page is read now: its recorded reading, or the whole
    /// page when it records none.
    var standingHTMLReading: HTMLReading {
        htmlReading ?? .wholePage
    }

    /// The request the readers of this book's file take: one for reader
    /// mode, naming the web address the book came from, or nil for the
    /// whole page and for every format but HTML and web archives.
    ///
    /// A file of the listener's own reads as an article only because they
    /// chose Article only in Book Information, so its search goes on past
    /// the length reader mode searches on its own (FU23). A page added from
    /// the web was set to Article only by Add from URL…, which keeps that
    /// length, as a feed's articles do.
    var htmlArticleRequest: HTMLArticleRequest? {
        guard format == .html || format == .webarchive, standingHTMLReading == .article else { return nil }
        return HTMLArticleRequest(sourceURL: webSource?.address, searchesLongPages: webSource == nil)
    }
}
