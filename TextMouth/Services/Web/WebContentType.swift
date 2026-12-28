import Foundation
import TextMouthArchives
import TextMouthParsers
import UniformTypeIdentifiers

// MARK: - What a Web Address Answered With (FR67)

/// Decides what kind of file a web address answered with, so it is saved
/// under the extension its import reads it by (`BookFormat.detect(from:)`
/// goes by extension): Add from URL… and Reload (FR67).
///
/// The kind is looked for in this order, and the first that names a file
/// TextMouth imports wins:
/// 1. the Content-Type, through `extensionsByMIMEType` and then the
///    system's own table (`UTType`);
/// 2. the file name the Content-Disposition suggests;
/// 3. the extension of the address the answer came from, unless it only
///    names the program that made the page (.php and its like);
/// 4. the file's first bytes (`sniffedExtension(of:)`), for a server that
///    calls everything `application/octet-stream` or `text/plain`.
///
/// A Content-Type that says nothing certain (`uninformativeTypes`) is
/// passed over at step 1; `text/plain` that nothing else explains is plain
/// text after all, and `text/xml` or `application/xml` that nothing else
/// explains stays `"xml"` (B156).
enum WebContentType {
    /// The extension of each MIME type a book may come as, besides the
    /// audio and video types an episode may come as
    /// (`FeedEpisodeImporter.extensionsByMIMEType`) and what the system's
    /// own table knows.
    static let documentExtensionsByMIMEType: [String: String] = [
        "text/html": "html", "application/xhtml+xml": "html",
        "application/epub+zip": "epub",
        "application/pdf": "pdf", "application/x-pdf": "pdf",
        "text/markdown": "md", "text/x-markdown": "md",
        "application/rtf": "rtf", "text/rtf": "rtf",
        "application/msword": "doc",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
        "application/vnd.oasis.opendocument.text": "odt",
        "application/vnd.oasis.opendocument.presentation": "odp",
        "application/vnd.oasis.opendocument.spreadsheet": "ods",
        "application/x-mobipocket-ebook": "mobi", "application/vnd.amazon.ebook": "azw",
        "application/x-webarchive": "webarchive",
        "application/ssml+xml": "ssml",
        "text/csv": "csv", "text/tab-separated-values": "tsv",
        "application/zip": "zip", "application/x-zip-compressed": "zip",
        "application/x-7z-compressed": "7z", "application/vnd.rar": "rar", "application/x-rar-compressed": "rar",
        "application/x-tar": "tar", "application/gzip": "gz", "application/x-gzip": "gz",
    ]

    /// Generic XML MIME types that say only that the file is XML without
    /// naming which document format it holds (B156).
    static let xmlTypes: Set<String> = ["text/xml", "application/xml"]

    /// Extensions of XML-based formats TextMouth imports that may override a
    /// generic `text/xml` or `application/xml` Content-Type (B156). Non-XML
    /// extensions such as `.html` are excluded so an RSS or Atom feed at a
    /// `.html` address is never misread as a web page.
    private static let xmlImportableExtensions: Set<String> = [
        "ttml", "dfxp", "itt", "ssml", "pef", "fb2", "opf", "bopf", "fodt", "fodp", "fods", "xhtml", "xml",
    ]

    /// The types a server gives a file it knows nothing about, or that only
    /// say plain text or XML without naming a specific format: the answer's
    /// name and bytes decide instead (B156).
    static let uninformativeTypes: Set<String> = [
        "application/octet-stream", "binary/octet-stream", "application/x-download", "application/force-download",
        "application/download", "text/plain", "text/xml", "application/xml",
    ]

    /// Extensions of an address that name the program that made the page,
    /// not what the page is.
    static let programExtensions: Set<String> = ["php", "asp", "aspx", "jsp", "cgi", "do", "pl"]

    /// How many of a file's first bytes `sniffedExtension(of:)` reads.
    static let sniffLength = 64 * 1024

    /// What an answer says of itself, before its body is looked at.
    struct Headers: Equatable, Sendable {
        /// The Content-Type's MIME type, as the URL loading system reads it.
        var mimeType: String?
        /// The file name the answer suggests (`URLResponse.suggestedFilename`).
        var suggestedFilename: String?
        /// The Content-Disposition header, as the server wrote it.
        var contentDisposition: String?
        /// The address the answer came from, after any redirects.
        var finalURL: URL
    }

    /// `mimeType` without its parameters, in lower case; nil for none.
    static func bareType(_ mimeType: String?) -> String? {
        guard let mimeType else { return nil }
        let bare = (mimeType.split(separator: ";").first.map(String.init) ?? mimeType)
            .trimmingCharacters(in: .whitespaces).lowercased()
        return bare.isEmpty ? nil : bare
    }

    /// Whether TextMouth imports a file with the extension `fileExtension`:
    /// a book's format, an archive of books, a playlist, or a cue sheet.
    static func isImportable(_ fileExtension: String) -> Bool {
        let lowered = fileExtension.lowercased()
        guard !lowered.isEmpty else { return false }
        return BookFormat.allCases.contains { $0.fileExtensions.contains(lowered) }
            || ArchiveInspection.isArchiveOrCompressedFile(named: "file." + lowered) // l10n: no (a made-up file name for the check)
            || ["m3u", "m3u8", "cue", "xml"].contains(lowered)
    }

    /// The extension the Content-Type names, when it names a file TextMouth
    /// imports; nil for a type that says nothing certain, and for one
    /// TextMouth does not read.
    static func extensionFromType(_ mimeType: String?) -> String? {
        guard let bare = bareType(mimeType), !uninformativeTypes.contains(bare) else { return nil }
        let named = documentExtensionsByMIMEType[bare]
            ?? FeedEpisodeImporter.extensionsByMIMEType[bare]
            ?? fictionBookExtension(ofType: bare)
            ?? UTType(mimeType: bare)?.preferredFilenameExtension
        return named.flatMap { isImportable($0) ? $0.lowercased() : nil }
    }

    /// The extension a FictionBook's type names, plain or zipped (FMT26);
    /// nil for any other type. Servers agree on no one name for it:
    /// "application/x-fictionbook+xml", "application/fb2+xml", and, zipped,
    /// "application/fictionbook2+zip" are all in use. So any type that says
    /// FB2 is one, but not FictionBook 3, which is another format.
    private static func fictionBookExtension(ofType bare: String) -> String? {
        guard ["fb2", "x-fictionbook", "fictionbook2"].contains(where: bare.contains) else { return nil }
        return bare.contains("zip") ? "zip" : "fb2"
    }

    /// The file name a Content-Disposition header gives (RFC 6266): its
    /// `filename*` parameter, percent-decoded, or else its `filename`,
    /// without quotes and without any folder before it. Nil when it gives
    /// none.
    static func dispositionFilename(_ header: String?) -> String? {
        guard let header else { return nil }
        var plain: String?
        var extended: String?
        for part in header.split(separator: ";").dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { continue }
            let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            switch pair[0].lowercased() {
            case "filename":
                plain = value
            case "filename*":
                // charset'language'percent-encoded name
                let encoded = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false).last.map(String.init) ?? value
                extended = encoded.removingPercentEncoding ?? encoded
            default:
                break
            }
        }
        guard let name = extended ?? plain else { return nil }
        let last = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        return last.isEmpty ? nil : last
    }

    /// The extension the answer's headers name, without its body: steps 1
    /// to 3 of the type's order. Nil when none of them names a file
    /// TextMouth imports.
    static func extensionFromHeaders(_ headers: Headers) -> String? {
        if let fromType = extensionFromType(headers.mimeType) {
            return fromType
        }
        let isGenericXML = bareType(headers.mimeType).map { xmlTypes.contains($0) } ?? false
        func accepts(_ ext: String) -> Bool {
            isImportable(ext) && (!isGenericXML || xmlImportableExtensions.contains(ext))
        }
        if let named = dispositionFilename(headers.contentDisposition) {
            let fromName = (named as NSString).pathExtension.lowercased()
            if accepts(fromName) {
                return fromName
            }
        }
        let fromAddress = headers.finalURL.pathExtension.lowercased()
        if !programExtensions.contains(fromAddress), accepts(fromAddress) {
            return fromAddress
        }
        return nil
    }

    /// Whether the answer's headers already say it is a file TextMouth does
    /// not read, so it is refused before its body: a Content-Type that
    /// names a kind for certain, which is none TextMouth imports, and no
    /// file name or address that says otherwise.
    static func isKnownUnreadable(_ headers: Headers) -> Bool {
        guard let bare = bareType(headers.mimeType), !uninformativeTypes.contains(bare) else { return false }
        return extensionFromHeaders(headers) == nil
    }

    /// The extension the file's first `bytes` name by their signature, as
    /// the WHATWG MIME Sniffing rules read them: a PDF, a ZIP that is an
    /// EPUB or an Office document or a plain archive, rich text, a Word
    /// 97-2003 document, a web page, or the audio `AudioContentSniffer`
    /// knows. Nil when they name none.
    static func sniffedExtension(of bytes: [UInt8]) -> String? {
        if starts(bytes, with: "%PDF-") {
            return "pdf"
        }
        if starts(bytes, with: "PK\u{03}\u{04}") {
            return zipExtension(of: bytes)
        }
        if starts(bytes, with: "{\\rtf") {
            return "rtf"
        }
        if bytes.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            return "doc"
        }
        if let xml = xmlExtension(of: bytes) {
            return xml
        }
        if looksLikeHTML(bytes) {
            return "html"
        }
        switch AudioContentSniffer.kind(of: bytes) {
        case .mpegLayerIII: return "mp3"
        case .mpeg4: return "m4a"
        case .wave: return "wav"
        case .flac: return "flac"
        case .aiff, .aifc: return "aiff"
        case .adts: return "aac"
        case .ogg: return "ogg"
        default: return nil
        }
    }

    /// The extension of the answer whose headers are `headers` and whose
    /// first bytes are `bytes`: every step of the type's order. Nil when
    /// TextMouth reads no such file.
    static func fileExtension(headers: Headers, firstBytes bytes: [UInt8]) -> String? {
        if let fromHeaders = extensionFromHeaders(headers) {
            return fromHeaders
        }
        // Only an answer whose type says nothing certain is read by its bytes.
        guard !isKnownUnreadable(headers) else { return nil }
        // A generic XML type names no specific format: let the XML root
        // element decide, and fall back to "xml" so DAISY, PEF, WordML, OPML,
        // and feeds sent as text/xml or application/xml behave as before (B156).
        if let bare = bareType(headers.mimeType), xmlTypes.contains(bare) {
            return xmlExtension(of: bytes) ?? "xml"
        }
        if let sniffed = sniffedExtension(of: bytes) {
            return sniffed
        }
        return bareType(headers.mimeType) == "text/plain" ? "txt" : nil
    }

    /// What a refusal calls the kind of an answer TextMouth does not read:
    /// its Content-Type, or else the extension of its address, or nil when
    /// neither says anything.
    static func describedKind(of headers: Headers) -> String? {
        if let bare = bareType(headers.mimeType), !uninformativeTypes.contains(bare) {
            return bare
        }
        let fromAddress = headers.finalURL.pathExtension.lowercased()
        return fromAddress.isEmpty ? nil : "." + fromAddress
    }

    // MARK: Signatures

    /// Whether `bytes` begin with the ASCII of `text`.
    private static func starts(_ bytes: [UInt8], with text: String) -> Bool {
        bytes.starts(with: Array(text.utf8))
    }

    /// Whether `bytes` holds the ASCII of `text` anywhere.
    private static func contains(_ bytes: [UInt8], _ text: String) -> Bool {
        Data(bytes).range(of: Data(text.utf8)) != nil
    }

    /// What a ZIP file's first bytes say it is: an EPUB (its `mimetype`
    /// entry comes first), a Word, PowerPoint, or Excel document (the folder
    /// its parts are in), or else an archive.
    private static func zipExtension(of bytes: [UInt8]) -> String {
        if contains(bytes, "application/epub+zip") {
            return "epub"
        }
        for (folder, fileExtension) in [("word/", "docx"), ("ppt/", "pptx"), ("xl/", "xlsx")] where contains(bytes, folder) {
            return fileExtension
        }
        return "zip"
    }

    /// The extension an XML document's root element names (`XMLDocumentSniffer`,
    /// B156): `"ttml"` for TTML, `"ssml"` for SSML, `"fb2"` for FictionBook, `"xml"` for DTBook, WordML,
    /// and PEF (which `BookFormat.detect(from:)` opens as `.xml`), and nil for
    /// any other XML or non-XML bytes.
    private static func xmlExtension(of bytes: [UInt8]) -> String? {
        switch XMLDocumentSniffer.rootKind(of: Data(bytes)) {
        case .ttml: return "ttml"
        case .fictionBook: return "fb2"
        case .ssml: return "ssml"
        case .dtbook, .wordML, .pef: return "xml"
        case .other: return nil
        }
    }

    /// Whether `bytes` begin, after a byte-order mark and white space, as a
    /// web page does: a doctype, an `html` or `head` or `body` element, or
    /// a comment, in any letter case.
    private static func looksLikeHTML(_ bytes: [UInt8]) -> Bool {
        var start = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while start < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x0C].contains(bytes[start]) {
            start += 1
        }
        let head = String(decoding: bytes[start..<min(bytes.count, start + 16)], as: UTF8.self).lowercased()
        return ["<!doctype html", "<html", "<head", "<body", "<!--"].contains { head.hasPrefix($0) } // l10n: no (HTML markup)
    }
}
