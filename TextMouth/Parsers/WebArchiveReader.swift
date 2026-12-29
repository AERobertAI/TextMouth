import Foundation
import TextMouthBase

// MARK: - Web Archive Reader

/// Reads the main page of a Safari web archive (.webarchive), a property
/// list whose `WebMainResource` holds the page's bytes (`WebResourceData`),
/// their MIME type (`WebResourceMIMEType`), and their text encoding
/// (`WebResourceTextEncodingName`). The page's text goes to the HTML path
/// (or the text path), so its headings, lists, and tables arrive as they do
/// in an HTML book (FMT03).
///
/// Import reads only the main page. Describe Pictures may look up an
/// image in `WebSubresources` (`WebArchivePictures`). Neither follows
/// a URL, loads a frame or hands the archive to WebKit.
package enum WebArchiveReader {

    // MARK: Results

    /// The main page of an archive: its text, and whether that text is HTML
    /// (a web page) rather than plain text.
    package struct MainPage: Equatable {
        package let text: String
        package let isHTML: Bool
    }

    /// Why an archive's main page cannot be read. Each sentence never names
    /// the file: an import's failure names it before the sentence
    /// (`ImportFailure`).
    package enum Failure: LocalizedError, LogDescribing, Equatable {
        /// The file is not a property list holding a main resource with data.
        case notAWebArchive
        /// The main resource is a file of another type (an image, a PDF),
        /// which has no text to read. `mimeType` is as the archive wrote it.
        case notAPage(mimeType: String)

        package var errorDescription: String? {
            switch self {
            case .notAWebArchive:
                // Translators: Why a file could not be imported as a web archive (.webarchive, which Safari saves): it does not hold a main page.
                return InterfaceText.line("failure.notAWebArchive", "This file is not a web archive TextMouth can read. It may be damaged, or another kind of file.")
            case .notAPage(let mimeType):
                // Translators: Why a web archive (.webarchive, which Safari saves) could not be imported: its main file is not a page or text, but a picture or a PDF. %@ is the file's media type, such as image/png, which stays as it is.
                return InterfaceText.line("failure.notAPage", "This web archive holds a file of the type “\(mimeType)”, not a web page or text, so it has nothing to read.")
            }
        }

        /// The failure in English for the debug log (FR34).
        package var logDescription: String {
            switch self {
            case .notAWebArchive:
                return "This file is not a web archive TextMouth can read. It may be damaged, or another kind of file." // l10n: no (debug log)
            case .notAPage(let mimeType):
                return "This web archive holds a file of the type “\(mimeType)”, not a web page or text, so it has nothing to read." // l10n: no (debug log)
            }
        }
    }

    // MARK: Reading

    /// The main page of the web archive at `url`. The bytes come through
    /// `DocumentByteLimit.contents(of:)`, so an empty file has no text to
    /// read and one past the limit is refused before it is read.
    /// - Throws: `FileImportError.noTextToRead`, `DocumentTooLargeError`,
    ///   the file system's error, or what `mainPage(in:fileName:)` throws.
    package static func mainPage(of url: URL) throws -> MainPage {
        try mainPage(in: DocumentByteLimit.contents(of: url), fileName: url.lastPathComponent)
    }

    /// The main page of the web archive whose bytes are `data`; `fileName`
    /// is named in a text encoding error.
    /// - Throws: `Failure`, `FileImportError.noTextToRead` for an empty main
    ///   resource, or `TextEncodingError`.
    package static func mainPage(in data: Data, fileName: String) throws -> MainPage {
        // Binary and XML property lists read alike; anything else, or a
        // list of another shape, is not an archive.
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let main = root["WebMainResource"] as? [String: Any],
              let bytes = main["WebResourceData"] as? Data
        else { throw Failure.notAWebArchive }

        // The type decides how the bytes are read. A missing or empty type
        // is read as HTML: Safari always writes one, other tools may not.
        let writtenType = trimmed(main["WebResourceMIMEType"])
        let isHTML: Bool
        switch normalizedType(writtenType) {
        case "", "text/html", "application/xhtml+xml": isHTML = true
        case "text/plain": isHTML = false
        default: throw Failure.notAPage(mimeType: writtenType)
        }
        guard !bytes.isEmpty else { throw FileImportError.noTextToRead }
        return MainPage(text: try text(of: main, bytes: bytes, isHTML: isHTML, fileName: fileName), isHTML: isHTML)
    }

    /// The text of the page `main`, an archive's main resource, whose bytes
    /// are `bytes`, for the reading and for the formatted Book content alike
    /// (`FormattedBookFiles`).
    /// - Throws: `TextEncodingError`, which names `fileName`.
    package static func text(of main: [String: Any], bytes: Data, isHTML: Bool, fileName: String) throws -> String {
        // The archive's own encoding name wins when the bytes read in it
        // (ISO Latin 1 and ASCII as Windows-1252, as browsers read them, by
        // the file decoder's one rule); otherwise the file decoder's rules
        // (byte-order mark, UTF-8, the page's own declaration, Windows-1252)
        // read them.
        if let encoding = TextFileDecoder.encoding(forLabel: trimmed(main["WebResourceTextEncodingName"])),
           let text = TextFileDecoder.decodedText(bytes, in: encoding) {
            return TextFileDecoder.normalizingLineEndings(TextFileDecoder.droppingLeadingByteOrderMarks(text))
        }
        // The old evidence: this reader has no page reader version to raise, so what
        // it reads does not change with the book decoder's newer rules
        // (`TextFileDecoder.Evidence.legacy`).
        return try TextFileDecoder.decode(bytes, fileName: fileName, format: isHTML ? .html : .txt, evidence: .legacy).text
    }

    // MARK: Helpers

    /// A property list value as trimmed text: empty when it is missing or
    /// not a string, as the archive's fields are all optional.
    private static func trimmed(_ value: Any?) -> String {
        (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `type` as a MIME type is compared: lowercased, without the
    /// parameters after a semicolon ("text/plain; charset=utf-8"), trimmed.
    /// The formatted Book content reads an archive's types by it too
    /// (`FormattedBookFiles`).
    package static func normalizedType(_ type: String) -> String {
        let base = type.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return base.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// A saved HTML file can supply its own picture. Never open a URL or
/// look for a file beside the page, even for a relative address.
package struct InlinePictures: BookPictureSource {
    /// No state belongs to a stand-alone page.
    package init() {}

    /// The only address that carries a picture, even inside a chapter
    /// with its own relative file names. Compare the scheme alone.
    static func isInline(_ address: String) -> Bool {
        address.prefix(5).lowercased() == "data:"
    }

    /// Other addresses on a standalone page are outside the book.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        isInline(source) ? source : nil
    }

    /// Decode one data URL. Percent escapes denote bytes, which need
    /// not form UTF-8. A wrapped base64 value can contain whitespace.
    package func bytes(atPath path: String) -> Data? {
        guard Self.isInline(path), path.utf8.count <= EPUBPictures.maximumPictureBytes,
              let comma = path.firstIndex(of: ","), path[..<comma].utf8.count <= 1_024 else { return nil }
        let body = path[path.index(after: comma)...].prefix { $0 != "#" }
        let data = EmailPart.unescape(Data(body.utf8), marker: 37)
        guard path[..<comma].lowercased().hasSuffix(";base64") else { return data }
        // Remove only HTML whitespace. Keep other control bytes so
        // the strict decoder rejects the damaged picture.
        let compact = data.contains(where: Ascii.isTagSpace) ? data.filter { !Ascii.isTagSpace($0) } : data
        return Data(base64Encoded: compact)
    }
}

/// A web archive's addresses are keys in a property list, never a
/// request to fetch a missing picture. Only decode the matching data.
package struct WebArchivePictures: BookPictureSource {
    private let url: URL
    private static let addressKey = CodingUserInfoKey(rawValue: "address")

    /// Keep only the URL of the listener's own archive between calls.
    package init(at url: URL) { self.url = url }

    /// A relative URL refers to the main page, wherever it was saved.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? { source }

    /// The shared source has already handled any inline data URL.
    package func bytes(atPath path: String) -> Data? {
        guard !path.isEmpty, let key = Self.addressKey else { return nil }
        let decoder = PropertyListDecoder()
        decoder.userInfo[key] = path
        return try? decoder.decode(Match.self, from: DocumentByteLimit.contents(of: url)).bytes
    }

    /// Visit only the immediate resources. Never follow a subframe or
    /// decode another resource's data while looking for this picture.
    private struct Match: Decodable {
        private enum Key: String, CodingKey {
            case main = "WebMainResource", files = "WebSubresources", address = "WebResourceURL" // l10n: no (plist keys)
            case bytes = "WebResourceData", type = "WebResourceMIMEType" // l10n: no (plist keys)
        }
        var bytes: Data?

        /// Match either the page's spelling or the resolved URL. A
        /// fragment selects a place in the image and names no new file.
        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Key.self)
            let page = try root.nestedContainer(keyedBy: Key.self, forKey: .main)
            guard let key = WebArchivePictures.addressKey, let source = decoder.userInfo[key] as? String else { return }
            let base = (try? page.decode(String.self, forKey: .address)).flatMap { URL(string: $0) }
            let address = String(source.prefix { $0 != "#" })
            guard !address.isEmpty else { return }
            let full = URL(string: address, relativeTo: base)?.absoluteString
            var files = try root.nestedUnkeyedContainer(forKey: .files)
            var match: KeyedDecodingContainer<Key>?
            while !files.isAtEnd {
                guard files.currentIndex < PictureDescriptionRecord.maximumPictures else { return }
                // Advance even past a malformed resource. Defer decoding
                // any bytes until we know the address is unambiguous.
                let entry = try files.superDecoder()
                guard let file = try? entry.container(keyedBy: Key.self),
                      let name = try? file.decode(String.self, forKey: .address) else { continue }
                let path = String(name.prefix { $0 != "#" })
                guard path == full || path == address else { continue }
                guard match == nil else { return }
                match = file
            }
            guard let match else { return }
            let type = (try? match.decode(String.self, forKey: .type)) ?? ""
            guard type.isEmpty || WebArchiveReader.normalizedType(type).hasPrefix("image/") else { return }
            bytes = try match.decode(Data.self, forKey: .bytes)
        }
    }
}
