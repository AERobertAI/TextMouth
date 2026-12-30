import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthFeeds
import TextMouthParsers

extension TMouth {
    /// Inspect saved bytes only. With no base URL a relative link cannot
    /// resolve to a file on this Mac. Never start a fetch or a subscription.
    func feed(_ request: Request, _ source: Input) throws {
        let file = source.url
        let piped = source.pipedAs != nil
        if !piped { try Self.regularFile(file) }
        let isOutline = !piped && file.pathExtension.lowercased() == "opml"
        let limit = Int64(isOutline ? FeedOPML.maximumBytes : FeedParser.maximumBytes)
        let bytes = try DocumentByteLimit.$current.withValue(min(limit, DocumentByteLimit.current)) {
            if !piped { return try DocumentByteLimit.contents(of: file) }
            return try pipedData(smallerLimit: FeedOPML.maximumBytes, applies: FeedOPML.hasOPMLRoot(in:))
        }
        let damaged = Failure(message: TMouthWording.unreadable)
        // A pipe has no extension. The strict OPML reader checks the root
        // element and its smaller byte limit before accepting an outline.
        if (isOutline || piped), let rows = FeedOPML.completeSubscriptions(in: bytes) {
            if request.json {
                let links = rows.map { ["title": $0.title, "url": $0.feedURL.absoluteString] }
                try json(["format": "opml", "subscriptions": links] as [String: Any])
            } else {
                for row in rows {
                    try line(Self.field(row.title))
                    try line(Self.field(row.feedURL.absoluteString))
                }
            }
            return
        }

        // A partial result would look like a complete feed to a script.
        guard !isOutline, JSONFeedParser.looksLikeJSON(bytes) || XMLInputGuard.problem(with: bytes) == nil,
              let feed = try? FeedParser.parse(bytes, baseURL: nil), feed.repair == nil, !feed.reachedItemLimit
        else { throw damaged }
        if request.json {
            let items = feed.items.map { item -> [String: Any] in
                ["title": item.title, "link": item.link?.absoluteString as Any, "author": item.author as Any,
                 "duration": item.duration as Any, "enclosure": item.enclosure?.url.absoluteString as Any,
                 "type": item.enclosure?.mimeType as Any, "bytes": item.enclosure?.length as Any,
                 "transcripts": item.transcripts.map { $0.url.absoluteString }, "chapters": item.chapters?.url.absoluteString as Any]
            }
            try json(["title": feed.title, "format": feed.format.rawValue, "author": feed.author as Any,
                      "link": feed.siteLink?.absoluteString as Any, "items": items] as [String: Any])
            return
        }
        try line(Self.field(feed.title))
        try line(Self.labelled(MetadataEditorWording.formatRow, feed.format.rawValue.uppercased()))
        if let author = feed.author { try line(Self.labelled(MetadataEditorWording.authorField, author)) }
        for (index, item) in feed.items.enumerated() {
            try line("\(index + 1). " + Self.field(item.title))
            try address(item.link, label: WebSourceWording.addressRow)
            try address(item.enclosure?.url, label: AudioEditorWording.fileLabel)
            for transcript in item.transcripts { try address(transcript.url, label: BookExportWording.name(of: .transcript)) }
            try address(item.chapters?.url, label: BookExportWording.name(of: .headings))
        }
    }

    /// A link occupies a line of its own, with its purpose spoken first.
    private func address(_ url: URL?, label: String) throws {
        if let url { try line(Self.labelled(label, url.absoluteString)) }
    }
}

extension TMouthWording {
    static var feed: String {
        // Translators: Terminal help for a local feed or OPML file.
        InterfaceText.line("tmouth.feed", "List items in a saved feed or subscriptions in an OPML file.")
    }
}
