import Foundation
import TextMouthParsers

// MARK: - A Web Page As It Reads (FR67)

/// What a fetched web page reads as, before it is imported: the text a
/// reload compares, since a page's bytes change with every load (a clock,
/// an advertisement, a token) while its text does not.
enum WebPageText {
    /// A page, read.
    struct Reading: Equatable, Sendable {
        /// The page's own title, when it names one.
        var title: String?
        /// How many words its text holds, counted as a book's are, which a
        /// reload compares it with (`isFarLess(_:than:)`).
        var wordCount: Int
        /// The SHA-256 digest of its text, in hexadecimal.
        var digest: String
    }

    /// Reads the page in the file at `file` as its book would be read in
    /// `reading`, from the web address `sourceURL`: decoded as an import
    /// decodes an HTML file, passed through reader mode when that is the
    /// reading, and converted as the Markdown cache converts it, without
    /// page markers. Nothing is written.
    /// - Throws: why the file could not be read as a page.
    static func read(pageAt file: URL, reading: HTMLReading, sourceURL: URL?) throws -> Reading {
        let html = try TextFileDecoder.readText(at: file, format: .html, policy: .guess)
        let request = reading == .article ? HTMLArticleRequest(sourceURL: sourceURL) : nil
        let text = try HTMLToMarkdownConverter.convert(
            HTMLReaderMode.reading(of: html, as: request), stripDuplicateNavigation: true, includesPages: false
        )
        return Reading(title: title(of: html), wordCount: Chapter.wordCount(of: text), digest: WebFetcher.digest(ofText: text))
    }

    /// The page's own title, its white space run together, or nil when it
    /// names none or can't be parsed.
    static func title(of html: String) -> String? {
        let title = (try? MarkupGuard.parse(html).title())?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }

    /// The title of the page in the file at `file`, decoded as an import
    /// decodes an HTML file: what names a book added from the web, and its
    /// copy after a reload (FR67). Nil when the file can't be read, or the
    /// page names no title.
    static func title(ofPageAt file: URL) -> String? {
        (try? TextFileDecoder.readText(at: file, format: .html, policy: .guess)).flatMap(title(of:))
    }

    /// `download`'s record with the digest a later reload compares: the one
    /// its fetch took of a file's bytes, or, for a web page, the digest of
    /// the text it reads as in `reading`. A page that can't be read keeps
    /// no digest, so its next reload counts as changed.
    static func sourceWithDigest(of download: WebDownload, reading: HTMLReading) -> WebSource {
        var source = download.source
        if download.isPage {
            source.digest = (try? read(pageAt: download.file, reading: reading, sourceURL: source.address))?.digest
        }
        return source
    }

    /// Whether `title` reads as an error page's: the words a server puts in
    /// the title of a page that answers 200 for something that is not there
    /// or not allowed (a "soft" error).
    static func readsAsError(_ title: String?) -> Bool {
        guard let title = title?.lowercased() else { return false }
        return ["404", "not found", "access denied", "403 forbidden", "error 403"].contains { title.contains($0) } // l10n: no (words matched in a web page's title)
    }

    /// The least share of a page's words a reloaded copy holds without the
    /// listener being asked: a quarter or less reads as a sign-in form, a
    /// paywall's teaser, or an error page (the user's answer to question 12).
    static let leastShareOfWords = 0.25

    /// Whether a copy of `newWords` words holds too little of the
    /// `oldWords` the book has to replace it unasked: a quarter or less.
    /// A book with no words yet is replaced by anything.
    static func isFarLess(_ newWords: Int, than oldWords: Int) -> Bool {
        oldWords > 0 && Double(newWords) <= Double(oldWords) * leastShareOfWords
    }
}
