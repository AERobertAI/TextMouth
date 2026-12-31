import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Subscription Lists (FR03)

/// One subscription an OPML file lists (FR03): the feed's address, its
/// title as the file gives it, its web site and its enclosing folders.
package struct OPMLSubscription: Equatable, Sendable {
    /// The feed's title, as the outline's title or text gives it, or the
    /// address's host when it gives neither.
    package var title: String
    /// The feed's address.
    package var feedURL: URL
    /// The feed's web site, when the outline names one.
    package var siteURL: URL?
    /// A flat table keeps even a deeply nested document safe to release.
    /// All subscriptions from one read share the finished table.
    fileprivate struct Folder: Sendable {
        let name: String
        let parent: Int?
    }
    fileprivate var groups: [Folder] = []
    fileprivate var folderIndex: Int?

    /// The named outlines around this subscription, outermost first.
    /// Only the feed being imported needs its path expanded (FMT38).
    package var folders: [String] {
        var names: [String] = []
        var index = folderIndex
        while let current = index {
            let folder = groups[current]
            names.append(folder.name)
            index = folder.parent
        }
        return names.reversed()
    }

    /// Make a single subscription, including one supplied without a file.
    package init(title: String, feedURL: URL, siteURL: URL?, folders: [String] = []) {
        self.title = title
        self.feedURL = feedURL
        self.siteURL = siteURL
        for name in folders {
            groups.append(Folder(name: name, parent: folderIndex))
            folderIndex = groups.count - 1
        }
    }

    /// Only this feed's own path matters when comparing two exports.
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.feedURL == rhs.feedURL && lhs.siteURL == rhs.siteURL && lhs.folders == rhs.folders
    }
}

/// A subscription as TextMouth writes it into an OPML file (FR03): what
/// `FeedOPML.document` reads of each feed. The app's
/// subscriptions (`Feed`) conform, so the feed engine names no record of
/// the app's.
package protocol OPMLListedFeed {
    /// The feed's title, written as the outline's text and title.
    var title: String { get }
    /// The feed's address, written as the outline's xmlUrl.
    var feedURL: URL { get }
    /// The feed's web site, written as the outline's htmlUrl when it names
    /// one.
    var siteLink: URL? { get }
}

/// Why an OPML file could not be read (FR03), in sentences a listener reads.
package enum OPMLReadError: Error, Equatable, Sendable, SelfDescribingCase {
    /// The file is empty.
    case empty
    /// The file is not an OPML document.
    case notOPML
    /// The file could not be read even after repairing its markup.
    case damaged(problem: String, line: Int)
    /// The file lists no feed TextMouth can subscribe to.
    case noFeeds

    /// The sentence the Library window shows and VoiceOver speaks.
    package var message: String {
        switch self {
        case .empty:
            // Translators: OPML import error: file is empty.
            return InterfaceText.line("opmlReadError.message.empty", "That file is empty.")
        case .notOPML:
            // Translators: OPML import error: not an OPML subscription list.
            return InterfaceText.line("opmlReadError.message.notOPML", "That file isn't an OPML list of subscriptions.")
        case let .damaged(problem, line):
            // Translators: OPML import error: damaged markup. First %@: line number (no digit grouping). Second %@: English parser reason.
            return InterfaceText.line("opmlReadError.message.damaged", "That OPML file is damaged at line \(String(line)): \(problem).")
        case .noFeeds:
            // Translators: OPML import error: no subscribable feeds listed.
            return InterfaceText.line("opmlReadError.message.noFeeds", "That OPML file lists no feeds.")
        }
    }
}

/// Reads and writes OPML 2.0 subscription lists (FR03), the format feed
/// readers exchange their subscriptions in: subscriptions only, with no
/// episode's state.
///
/// Reading takes every outline that names a feed (`xmlUrl`, which some
/// readers write in another letter case), at any depth, in document order,
/// each address once, walking into the outlines that only group others,
/// which are categories; external entities are never loaded. A file whose
/// markup is not well-formed, as files exported with a bare "&" in a title
/// often are, is read again after the portable repair, as a damaged feed
/// is. Writing gives each feed an outline with its type, text, title,
/// address, and web site, grouped by its enclosing folders.
package enum FeedOPML {
    /// The most bytes of an OPML file read: a list of thousands of feeds
    /// is a few hundred kilobytes.
    package static let maximumBytes = 10 * 1_024 * 1_024

    // MARK: Reading

    /// The bytes of the file at `url` that `subscriptions(in:)` needs: the
    /// whole of a file it reads, and of a larger one only its first
    /// `maximumBytes` and one more, which is enough for it to say the file
    /// is larger than TextMouth reads. So a file of any size, chosen by
    /// mistake in a panel or the iPhone's Files, is never held whole in
    /// memory, where an iPhone has little to spare.
    /// - Returns: The bytes; nil when the file can't be opened or read.
    package static func boundedContents(ofFileAt url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = maximumBytes + 1
        var contents = Data()
        // One read may bring fewer bytes than asked for (a file another app provides), so read until the limit or the
        // file's end, where `read(upToCount:)` gives nil or nothing.
        do {
            while contents.count < limit {
                guard let more = try handle.read(upToCount: limit - contents.count), !more.isEmpty else { break }
                contents.append(more)
            }
        } catch {
            return nil
        }
        return contents
    }

    #if os(macOS)
    /// At the first byte beyond the outline limit, Terminal needs only
    /// the root to decide whether the feed's larger limit applies.
    package static func hasOPMLRoot(in prefix: Data) -> Bool {
        guard !JSONFeedParser.looksLikeJSON(prefix), XMLInputGuard.problem(with: prefix) == nil else { return false }
        let reader = OPMLStrictReading(data: prefix, stopAtRoot: true)
        // Stopping at the root ends the parse early even for valid XML.
        _ = reader.read()
        return reader.rootIsOPML == true
    }

    /// Terminal needs an all-or-nothing result. The app's import sheet
    /// can show a repaired list for review before the user subscribes.
    package static func completeSubscriptions(in data: Data) -> [OPMLSubscription]? {
        guard data.count <= maximumBytes, XMLInputGuard.problem(with: data) == nil,
              case .read(let rows) = OPMLStrictReading(data: data).read(), !rows.isEmpty else { return nil }
        return rows
    }
    #endif

    /// The subscriptions the OPML document `data` lists.
    /// - Throws: `OPMLReadError`.
    package static func subscriptions(in data: Data) throws(OPMLReadError) -> [OPMLSubscription] {
        guard data.contains(where: { !XMLEscaping.isWhitespace($0) }) else { throw .empty }
        guard data.count <= maximumBytes else { throw .damaged(problem: "the file is larger than TextMouth reads", line: 1) }
        // As for a feed, the attributes and the encoding are asked, and not the
        // entities of the file's own (`XMLInputGuard`).
        if let problem = XMLInputGuard.problemLeavingDefinitions(with: data) {
            throw .damaged(problem: XMLInputGuard.reason(for: problem), line: 1)
        }
        let subscriptions: [OPMLSubscription]
        switch OPMLStrictReading(data: data).read() {
        case .read(let result):
            subscriptions = result
        case .notOPML:
            throw .notOPML
        case let .fault(code, line):
            guard let result = tidiedSubscriptions(in: data) else {
                throw .damaged(problem: PackageSAXParser.problem(forCode: code), line: line)
            }
            subscriptions = result
        }
        guard !subscriptions.isEmpty else { throw .noFeeds }
        return subscriptions
    }

    /// Both XML readers visit outlines in document order. Keep their
    /// nesting on a stack, so an empty group makes no folder and siblings
    /// cannot inherit a group that has already ended.
    fileprivate struct Outlines {
        private var pending: [OPMLSubscription] = []
        private var seen: Set<String> = []
        private var groups: [OPMLSubscription.Folder] = []
        private var folderIndex: Int?
        /// The parent to restore on closing each outline, including
        /// feeds and ignored links.
        private var parents: [Int?] = []

        /// Share the group names only once the table stops growing. A
        /// copy at each feed would take quadratic space in a deep list.
        var subscriptions: [OPMLSubscription] {
            pending.map { entry in
                var subscription = entry
                if subscription.folderIndex != nil { subscription.groups = groups }
                return subscription
            }
        }

        /// A feed's first occurrence wins, including its containing folders.
        /// Some writers mark a group as rss but give it no address. A
        /// link, an inclusion or an invalid address never names a folder.
        mutating func begin(_ attributes: [String: String]) {
            parents.append(folderIndex)
            let fields = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            let type = fields["type"]?.lowercased()
            if let address = fields["xmlurl"] {
                guard let url = FeedAddress.normalized(address),
                      seen.insert(FeedAddress.comparisonKey(url)).inserted else { return }
                let site = fields["htmlurl"].flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                var subscription = OPMLSubscription(
                    title: Self.name(fields["title"], fields["text"]) ?? url.host ?? url.absoluteString,
                    feedURL: url,
                    siteURL: site.flatMap { FeedTransport.isWebAddress($0) ? $0 : nil }
                )
                subscription.folderIndex = folderIndex
                pending.append(subscription)
            } else if fields["url"] == nil, type != "link", type != "include",
                      let name = Self.name(fields["text"], fields["title"]) {
                groups.append(.init(name: name, parent: folderIndex))
                folderIndex = groups.count - 1
            }
        }

        /// Leave exactly the outline whose closing tag we reached.
        mutating func end() {
            folderIndex = parents.popLast() ?? nil
        }

        /// The first nonblank spelling. A folder's name is its outline
        /// text. A subscription still prefers the feed's own title.
        private static func name(_ preferred: String?, _ other: String?) -> String? {
            [preferred, other].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
    }

    /// The subscriptions after repair. A nil on the work stack closes
    /// an outline after its children, without recursing into damaged XML.
    private static func tidiedSubscriptions(in data: Data) -> [OPMLSubscription]? {
        guard let root = PortableXMLDocument(repairingFeed: data)?.rootElement(),
              root.name?.lowercased() == "opml" else { return nil }
        var outlines = Outlines()
        var elements: [PortableXMLElement?] = [root]
        // Depth first, in document order: children before later siblings.
        while let item = elements.popLast() {
            guard let element = item else {
                outlines.end()
                continue
            }
            if element.name?.lowercased() == "outline" {
                var attributes: [String: String] = [:]
                for attribute in element.attributes ?? [] {
                    if let name = attribute.name, let value = attribute.stringValue {
                        attributes[name] = value
                    }
                }
                outlines.begin(attributes)
                elements.append(nil)
            }
            for case let child as PortableXMLElement in (element.children ?? []).reversed() {
                elements.append(child)
            }
        }
        return outlines.subscriptions
    }

    // MARK: Writing

    /// An OPML 2.0 list of subscriptions. Write each group at its first
    /// feed, keeping the order inside it. Without folders the document
    /// is the same flat list as before.
    package static func document<Listed: OPMLListedFeed>(
        listing feeds: [Listed], title: String, date: Date, folders: (Listed) -> [String] = { _ in [] }
    ) -> Data {
        let root = Group()
        for feed in feeds {
            var attributes = [
                ("type", "rss"),
                ("text", feed.title),
                ("title", feed.title),
                ("xmlUrl", feed.feedURL.absoluteString),
            ]
            if let site = feed.siteLink {
                attributes.append(("htmlUrl", site.absoluteString))
            }
            let written = attributes.map { "\($0.0)=\"\(XMLEscaping.attribute($0.1))\"" }.joined(separator: " ")
            root.add("<outline \(written)/>", in: folders(feed))
        }
        var outlines: [String] = []
        root.write(into: &outlines, indent: "    ")
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(XMLEscaping.attribute(title))</title>
            <dateCreated>\(rfc822(date))</dateCreated>
          </head>
          <body>
        \(outlines.joined(separator: "\n"))
          </body>
        </opml>

        """ // l10n: no (the OPML file format, not interface text)
        return Data(text.utf8)
    }

    /// A folder being written. Each parent keeps its own index by name,
    /// so two parents may both have a group called "Articles". Only the
    /// ancestors of subscriptions appear in the document.
    private final class Group {
        /// An outline in the order it was first encountered.
        private enum Entry {
            case feed(String)
            case group(String, Group)
        }

        private var entries: [Entry] = []
        private var children: [String: Group] = [:]

        /// Make just the missing parts of this feed's path.
        func add(_ outline: String, in path: [String]) {
            var parent = self
            for name in path {
                if let child = parent.children[name] {
                    parent = child
                } else {
                    let child = Group()
                    parent.children[name] = child
                    parent.entries.append(.group(name, child))
                    parent = child
                }
            }
            parent.entries.append(.feed(outline))
        }

        /// Only the library's few folder levels are written. Imported
        /// outlines of arbitrary depth never reach this recursion.
        func write(into lines: inout [String], indent: String) {
            for entry in entries {
                switch entry {
                case .feed(let outline):
                    lines.append(indent + outline)
                case .group(let name, let child):
                    lines.append("\(indent)<outline text=\"\(XMLEscaping.attribute(name))\">") // l10n: no (OPML markup around the folder's own name)
                    child.write(into: &lines, indent: indent + "  ")
                    lines.append(indent + "</outline>")
                }
            }
        }
    }

    /// `date` as RFC 822 writes it, as OPML's dateCreated asks: "Sun, 04 Oct
    /// 2026 15:30:00 GMT".
    package static func rfc822(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'" // l10n: no (the OPML file format, not interface text)
        return formatter.string(from: date)
    }
}

// MARK: - The Strict Reading

/// Reads an OPML document with `XMLParser`, never loading an external
/// entity, keeping the subscriptions and folders, or the first fault in
/// its markup.
private final class OPMLStrictReading: NSObject, XMLParserDelegate {
    /// How the reading ended.
    enum Outcome {
        /// The subscriptions of this OPML document, in order.
        case read([OPMLSubscription])
        /// The document's root is not OPML's.
        case notOPML
        /// The markup is not well-formed, at the line given; `code` is
        /// `XMLParser`'s error code.
        case fault(code: Int, line: Int)
    }

    /// The document.
    private let data: Data
    /// The subscriptions and their enclosing groups.
    private var outlines = FeedOPML.Outlines()
    /// Whether the root element has been seen, and whether it was OPML's.
    private(set) var rootIsOPML: Bool?
    /// A size check needs no subscriptions from a partial document.
    private let stopAtRoot: Bool
    /// The first fault the parser reported.
    private var firstFault: (code: Int, line: Int)?

    /// A reading of `data`.
    init(data: Data, stopAtRoot: Bool = false) {
        self.data = data
        self.stopAtRoot = stopAtRoot
    }

    /// Reads the document.
    func read() -> Outcome {
        let parser = XMLParser.untrusted(data, delegate: self)
        let finished = parser.parse()
        if rootIsOPML == false {
            return .notOPML
        }
        if !finished || firstFault != nil {
            let fault = firstFault ?? (
                (parser.parserError as NSError?)?.code ?? XMLParser.ErrorCode.internalError.rawValue,
                parser.lineNumber
            )
            return .fault(code: fault.code, line: fault.line)
        }
        return rootIsOPML == true ? .read(outlines.subscriptions) : .notOPML
    }

    /// Check the root before taking any outlines.
    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        if rootIsOPML == nil {
            rootIsOPML = name == "opml"
            if rootIsOPML == false || stopAtRoot {
                parser.abortParsing()
                return
            }
        }
        if name == "outline" {
            outlines.begin(attributeDict)
        }
    }

    /// End a folder before reading the outline beside it.
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "outline" { outlines.end() }
    }

    /// Keeps the first fault, which names the damage itself.
    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        guard firstFault == nil, rootIsOPML != false else { return }
        firstFault = ((parseError as NSError).code, parser.lineNumber)
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension OPMLReadError {
    package var description: String {
        switch self {
        case .empty: return "empty"  // l10n: no (log text)
        case .notOPML: return "notOPML"  // l10n: no (log text)
        case .damaged(let problem, let line):
            return "damaged(problem: \(String(reflecting: problem)), line: \(line))"  // l10n: no (log text)
        case .noFeeds: return "noFeeds"  // l10n: no (log text)
        }
    }
}
