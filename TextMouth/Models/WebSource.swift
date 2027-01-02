import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Where on the Web a Book Came From (FR67)

/// The web address a book was added from with Add from URL… (FR67), and
/// what its server said of it when it was last fetched, so Reload can ask
/// whether it changed (`WebReloader`).
///
/// Kept in the book's row (`Book.webSource`) and its package record
/// (`BookMetadata.webSource`). Nil for every book added any other way, and
/// left out of both files then, so they are exactly as they were.
///
/// Phase 2 (FR69) added the reload interval (`reloadHours`), the count of
/// scheduled reloads that failed in a row (`failedReloads`) and when the
/// last of them failed (`lastFailed`), and whether this device has yet to
/// fetch the book at all (`awaitsFirstLoad`). Later
/// phases add keys here, and an older TextMouth keeps them as it found them
/// (`unknownKeys`, V04): phase 4 whether the page's scripts run before it
/// is read (`runsScripts`).
struct WebSource: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The address the book is fetched from: the one the listener gave, or
    /// the one every redirect led to when all were permanent (301, 308).
    var address: URL
    /// The path to this book in each enclosing archive, outermost first
    /// (FU37). An empty list names an entire DAISY or tracks archive.
    /// Nil for an ordinary download. Only compared with discovered books,
    /// never used to construct a path on disk.
    var archiveMember: [String]?
    /// The files that came with this member, by leaf name and SHA-256.
    /// The package can hold their effect alone, as for a WavPack correction
    /// or captions later edited by the listener. Local to this fetched copy.
    /// Nil for older records, or for formats without companions.
    var companionDigests: [String: String]?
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
    /// Settings shows; nil once a reload succeeds.
    var lastProblem: String?
    /// How often TextMouth reloads the book by itself, in hours, from 1 to
    /// 168 (`reloadHoursRange`); nil, the default, for never, when only the
    /// listener reloads it (FR69). Stored under the key `reload`.
    var reloadHours: Int?
    /// How many scheduled reloads in a row kept the copy for a problem; nil
    /// for none. Three mark the book's row (`couldNotBeReloaded`), and any
    /// reload that reaches the address clears it.
    var failedReloads: Int?
    /// When TextMouth's own reload of the book last failed (FR69): a failing
    /// address is asked again only a whole interval later (`isDue(at:)`),
    /// as a healthy one is after `lastChecked`, through relaunches too; nil
    /// once a reload reaches the address. This device's own, as the other
    /// times are.
    var lastFailed: Date?
    /// Whether this device has not fetched the book yet: another device
    /// reloads it on a schedule, so its file is no part of the sync's
    /// backup, and this device's row was made from the synced registers
    /// alone (`SyncApplication.webBooksToAdd`); or the book was here and its
    /// package is gone (`LibraryViewModel.lookForWebBook(_:)`, B196).
    /// Written only while true.
    var awaitsFirstLoad = false
    /// The keys of the stored record that this TextMouth does not know
    /// (V04), written back as they were; none in a record made here.
    var unknownKeys = UnknownKeys()

    /// A record of `address` with nothing fetched yet.
    init(address: URL) {
        self.address = address
    }

    /// Apply sync's location without sending the previous resource's
    /// validators to this one. Even addresses Add treats as duplicates
    /// (for example, with and without a trailing slash) can answer differently.
    /// The digests tell which file this device holds, whoever serves it. They
    /// go only when the book is another member: the same file at the new
    /// address is then no change, and an edit of the book stays in place.
    mutating func takeLocation(_ url: URL, member: [String]?) {
        // An older device can send an interval for this same address
        // without knowing which book we took from the archive.
        let next = member ?? (address == url ? archiveMember : nil)
        guard address != url || archiveMember != next else { return }
        if archiveMember != next {
            digest = nil
            companionDigests = nil
        }
        address = url
        archiveMember = next
        finalAddress = nil
        etag = nil
        lastModified = nil
        failedReloads = nil
        lastFailed = nil
        lastProblem = nil
        // Keep when this device last checked and changed its copy. A
        // lost book can be known to have been here by that check alone.
    }

    // MARK: The Reload Schedule (FR69)

    /// The hours a stored reload interval may be: every hour to every week.
    /// Book Settings sets one of `WebReloadChoice`'s; a record edited by
    /// hand may hold any other in this range, which is kept as it is.
    static let reloadHoursRange = 1...168

    /// How many scheduled reloads must fail in a row before the book's
    /// library row says so.
    static let failuresThatMarkTheRow = 3

    /// Whether TextMouth reloads the book by itself, on `reloadHours`.
    var isScheduled: Bool {
        reloadHours != nil
    }

    /// Whether the book's row says it couldn't be reloaded: its last
    /// `failuresThatMarkTheRow` scheduled reloads, or more, kept the copy.
    var couldNotBeReloaded: Bool {
        (failedReloads ?? 0) >= Self.failuresThatMarkTheRow
    }

    /// The hours between tries to fetch a book this device has yet to
    /// fetch, when its record names no interval of its own (the other
    /// device set it back to manual before this one fetched it).
    static let firstLoadRetryHours = 24

    /// Whether TextMouth's own reload is due at `now`: the book is
    /// scheduled, or still to be fetched here (`awaitsFirstLoad`), and
    /// either was never asked here (a book this device has yet to fetch, or
    /// one just scheduled) or was last asked, successfully or not, a whole
    /// interval ago or more. A failure waits a whole interval too
    /// (`lastFailed`), so a server in trouble is asked no more often than a
    /// healthy one, however often TextMouth is opened.
    func isDue(at now: Date) -> Bool {
        guard let hours = reloadHours ?? (awaitsFirstLoad ? Self.firstLoadRetryHours : nil) else { return false }
        guard let asked = [lastChecked, lastFailed].compactMap({ $0 }).max() else { return true }
        return now.timeIntervalSince(asked) >= TimeInterval(hours) * 3_600
    }

    /// The address as two records of the same page share it, whatever the
    /// letter case of its scheme and host, a trailing slash, or a fragment:
    /// what the duplicate check of Add from URL… compares
    /// (`comparisonKey(of:)`).
    var comparisonKey: String {
        Self.comparisonKey(of: address)
    }

    /// The book as sync knows it. The second component distinguishes a
    /// whole archive (no paths) from a standalone book at the same address.
    var bookKey: [String] {
        guard let archiveMember else { return [comparisonKey] }
        return [comparisonKey, "archive"] + archiveMember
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
/// One choice of Book Settings' Reload pop-up (FR69), the user's own
/// list (question 13 of November 29): only when the listener asks, the
/// default, or every hour, 6, 12, or 24 hours, or weekly. Its raw value is
/// the hours it stores in `WebSource.reloadHours` (0 for none), so the
/// record keeps the form it had before the pop-up.
enum WebReloadChoice: Int, CaseIterable, Identifiable, Sendable {
    /// Only when the listener asks: no interval, how a book starts.
    case onlyWhenAsked = 0
    /// Every hour.
    case everyHour = 1
    /// Every 6 hours.
    case every6Hours = 6
    /// Every 12 hours.
    case every12Hours = 12
    /// Every 24 hours.
    case every24Hours = 24
    /// Every week: 168 hours.
    case weekly = 168

    /// The choice's identity in the pop-up: its hours.
    var id: Int { rawValue }

    /// The interval the choice stores, in hours; nil for only when asked.
    var hours: Int? {
        self == .onlyWhenAsked ? nil : rawValue
    }

    /// The choice the pop-up shows for `hours`, a stored interval: its own
    /// choice, only when asked for none, or, for an interval that is none
    /// of the choices (a record edited by hand), the scheduled choice
    /// nearest to it, the shorter of two as near. Showing it writes nothing:
    /// the interval stays as stored until the listener picks a choice.
    static func shown(forStoredHours hours: Int?) -> WebReloadChoice {
        guard let hours else { return .onlyWhenAsked }
        // `min(by:)` keeps the first of equals, and the choices run from the shortest interval.
        return allCases.filter { $0 != .onlyWhenAsked }.min { abs($0.rawValue - hours) < abs($1.rawValue - hours) } ?? .weekly
    }
}

extension WebSource {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case address, archiveMember, companionDigests, finalAddress, etag, lastModified, digest, lastChecked, lastChanged, lastProblem
        case reloadHours = "reload"
        case failedReloads, lastFailed, awaitsFirstLoad
    }

    /// The names of a record's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored record holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    static let keySchema = StoredKeySchema(names: knownKeyNames)

    /// The address and any archive path must be readable, or a reload
    /// might fetch another book. The row and package then keep the raw
    /// record as unreadable. Other optional keys that cannot be read
    /// count as missing. Every key this version does not know is kept
    /// as it is (V04).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        address = try container.decode(URL.self, forKey: .address)
        archiveMember = try container.decodeIfPresent([String].self, forKey: .archiveMember)
        companionDigests = try? container.decodeIfPresent([String: String].self, forKey: .companionDigests)
        finalAddress = try? container.decodeIfPresent(URL.self, forKey: .finalAddress)
        etag = try? container.decodeIfPresent(String.self, forKey: .etag)
        lastModified = try? container.decodeIfPresent(String.self, forKey: .lastModified)
        digest = try? container.decodeIfPresent(String.self, forKey: .digest)
        lastChecked = try? container.decodeIfPresent(Date.self, forKey: .lastChecked)
        lastChanged = try? container.decodeIfPresent(Date.self, forKey: .lastChanged)
        lastProblem = try? container.decodeIfPresent(String.self, forKey: .lastProblem)
        // An interval outside the range (a damaged record, or a later TextMouth's) reads as never.
        let hours = try? container.decodeIfPresent(Int.self, forKey: .reloadHours)
        reloadHours = hours.flatMap { Self.reloadHoursRange.contains($0) ? $0 : nil }
        failedReloads = try? container.decodeIfPresent(Int.self, forKey: .failedReloads)
        lastFailed = try? container.decodeIfPresent(Date.self, forKey: .lastFailed)
        awaitsFirstLoad = (try? container.decodeIfPresent(Bool.self, forKey: .awaitsFirstLoad)) ?? false
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the record after the keys this version does not know (V04),
    /// leaving out what it does not hold.
    func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(address, forKey: .address)
        try container.encodeIfPresent(archiveMember, forKey: .archiveMember)
        try container.encodeIfPresent(companionDigests, forKey: .companionDigests)
        try container.encodeIfPresent(finalAddress, forKey: .finalAddress)
        try container.encodeIfPresent(etag, forKey: .etag)
        try container.encodeIfPresent(lastModified, forKey: .lastModified)
        try container.encodeIfPresent(digest, forKey: .digest)
        try container.encodeIfPresent(lastChecked, forKey: .lastChecked)
        try container.encodeIfPresent(lastChanged, forKey: .lastChanged)
        try container.encodeIfPresent(lastProblem, forKey: .lastProblem)
        try container.encodeIfPresent(reloadHours, forKey: .reloadHours)
        try container.encodeIfPresent(failedReloads, forKey: .failedReloads)
        try container.encodeIfPresent(lastFailed, forKey: .lastFailed)
        if awaitsFirstLoad {
            try container.encode(true, forKey: .awaitsFirstLoad)
        }
    }
}

// MARK: - How an HTML Book Is Read (FR67)

/// How an HTML book's page is read (FR67): Book Settings' Reading
/// pop-up, for every HTML book and web archive (`Book.offersHTMLReadingChoice`).
///
/// Kept in the book's row and its package record by its raw value
/// (`Book.htmlReading`). Nil is the whole page, which is how every HTML book
/// was read before the choice, so no existing book's text changes. A page
/// added from a web address starts on `.article`.
enum HTMLReading: String, Codable, Hashable, Sendable, CaseIterable {
    /// Reader mode: the page's article alone, without its navigation,
    /// sidebars, and comments (`HTMLReaderMode`). A page in which no
    /// article is found is read whole, and Book Settings says so.
    case article
    /// The whole page, as TextMouth has always read HTML.
    case wholePage
}

extension Book {
    /// Whether Reload from Web is offered for this book (FR69): the one
    /// rule of Book Settings' button, the Library row's command, the
    /// Book menu's, the iPhone's Book Actions, and the command's key. A book
    /// added from a web address that is no feed's item. A temporary book has it
    /// where the reload happens in the open reader: any other is an import into
    /// the library, where that book isn't (FR131).
    var offersWebReload: Bool {
        webSource != nil && !isFeedItem && !isProtectedForDisplay && (belongsToSharedLibrary || reloadsInPlace)
    }

    /// Whether a reload replaces this book's file in place while a reader
    /// has it open, as Redo Text Extraction reads an open book again (FR69):
    /// a book read as text. An audiobook open in a reader plays the very
    /// file a reload would replace, so its reload waits for the reader to
    /// close, which the iPhone does itself (B192). An archive must also
    /// go through import to find its book before a copy can be replaced.
    var reloadsInPlace: Bool {
        !format.isAudio && webSource?.archiveMember == nil
    }

    /// Whether the sync leaves this book's files out of its backup (FR69):
    /// a book reloaded on a schedule, which each device fetches from its
    /// address itself, as each fetches a feed's items.
    var staysOffSyncBackup: Bool {
        if !belongsToSharedLibrary { return true }
        guard let source = webSource, !isFeedItem, !isProtectedForDisplay else { return false }
        // A book not fetched here yet has no file to back up, whatever its schedule says now.
        return source.isScheduled || source.awaitsFirstLoad
    }

    /// Whether this device has yet to fetch this book from its web address
    /// (`WebSource.awaitsFirstLoad`).
    var awaitsFirstWebLoad: Bool {
        webSource?.awaitsFirstLoad == true
    }

    /// Whether Book Settings offers this book the Reading pop-up: an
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
    /// chose Article only in Book Settings, so its search goes on past
    /// the length reader mode searches on its own (FU23). A page added from
    /// the web was set to Article only by Add from URL…, which keeps that
    /// length, as a feed's articles do. A page out of an archive is such a
    /// file too: the archive's address is not the page's (FU37).
    var htmlArticleRequest: HTMLArticleRequest? {
        guard format == .html || format == .webarchive, standingHTMLReading == .article else { return nil }
        let page = webSource?.archiveMember == nil ? webSource?.address : nil
        return HTMLArticleRequest(sourceURL: page, searchesLongPages: page == nil)
    }
}
