import Compression
import CryptoKit
import XCTest
import ZIPFoundation
@testable import TextMouthParsers

// MARK: - Making OpenDocument Packages for the Tests of the Reader

/// Helpers that build small OpenDocument text packages in code, shared by the
/// tests of TextMouth's own OpenDocument reader (FMT27), its hostile-file
/// tests.
extension XCTestCase {
    /// The namespace declarations every part the tests build carries.
    static let odfNamespaces = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
        xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" \
        office:version="1.3"
        """

    /// The `content.xml` of a document whose body is `body` and whose
    /// automatic styles are `automaticStyles`.
    func odfContent(body: String, automaticStyles: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content \(Self.odfNamespaces)>\
        <office:automatic-styles>\(automaticStyles)</office:automatic-styles>\
        <office:body><office:text>\(body)</office:text></office:body>\
        </office:document-content>
        """
    }

    /// An OpenDocument text package holding the given parts, removed when the
    /// test ends.
    /// - Parameters:
    ///   - mediaType: the first entry, `mimetype`; nil leaves it out.
    ///   - styles: the whole `styles.xml`, or nil for none.
    ///   - meta: the whole `meta.xml`, or nil for none.
    ///   - compression: how the parts are stored.
    func makeODT(
        content: String,
        mediaType: String? = "application/vnd.oasis.opendocument.text",
        styles: String? = nil,
        meta: String? = nil,
        compression: CompressionMethod = .none
    ) throws -> URL {
        var entries: [TestZIPEntry] = []
        if let mediaType { entries.append(TestZIPEntry("mimetype", Data(mediaType.utf8))) }
        entries.append(TestZIPEntry("content.xml", Data(content.utf8)))
        if let styles { entries.append(TestZIPEntry("styles.xml", Data(styles.utf8))) }
        if let meta { entries.append(TestZIPEntry("meta.xml", Data(meta.utf8))) }
        return try makeODT(entries: entries, compression: compression)
    }

    /// An OpenDocument package holding exactly `entries`, in order.
    func makeODT(entries: [TestZIPEntry], compression: CompressionMethod = .none) throws -> URL {
        let url = try makeTemporaryZip(prefix: "ODT", orderedEntries: entries, compressionMethod: compression)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// An OpenDocument text package whose body is `body`.
    func makeODT(body: String, automaticStyles: String = "") throws -> URL {
        try makeODT(content: odfContent(body: body, automaticStyles: automaticStyles))
    }

    /// The `styles.xml` of a document with the given named styles.
    func odfStyles(_ styles: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-styles \(Self.odfNamespaces)>\
        <office:styles>\(styles)</office:styles>\
        </office:document-styles>
        """
    }

    /// The `meta.xml` of a document with `metadata` inside `office:meta`.
    func odfMeta(_ metadata: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-meta \(Self.odfNamespaces)><office:meta>\(metadata)</office:meta></office:document-meta>
        """
    }

    /// The lines of the body of `html`, an HTML document of the reader,
    /// without the blank ones.
    func odfBodyLines(_ html: String) -> [String] {
        guard let start = html.range(of: "<body>"), let end = html.range(of: "</body>") else { return [] }
        return html[start.upperBound..<end.lowerBound]
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    /// The line of the body that reads a picture as `words`.
    func odfPicture(_ words: String) -> String {
        "<p><img alt=\"\(words)\"></p>"
    }

    /// The body of the HTML the reader makes of a document with the given
    /// body and automatic styles, as lines.
    func odfLines(
        _ body: String,
        styles: String = "",
        pages: Bool = false
    ) throws -> [String] {
        let url = try makeODT(body: body, automaticStyles: styles)
        return odfBodyLines(try ODTDocumentReader.html(of: url, includesPages: pages))
    }

    /// The words a listener hears of the document whose body is `body`: the
    /// reading text (`MarkdownDocParser.parseChapter`, which writes no list
    /// marker) of the HTML the reader makes, split at white space.
    func odfHeard(_ body: String, styles: String = "") throws -> [String] {
        let url = try makeODT(body: body, automaticStyles: styles)
        let html = try ODTDocumentReader.html(of: url, includesPages: false)
        let markdown = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        return try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
            .text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The text of `html`'s body with no markup, for a test that cares about
    /// words alone.
    func odfPlainText(_ html: String) -> String {
        odfBodyLines(html).joined(separator: " ")
            .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - Making Argon2id + AES-GCM Wholesome OpenDocument Packages

    /// OpenSSL 4.1.1 constant derived key for password `"test"` (SHA-256 start
    /// key), salt `"0123456789abcdef"`, `iterations = 3`, `memoryKiB = 64`,
    /// `lanes = 4`, `keyLength = 32`.
    static let argon2TestPassword = "test"
    static let argon2TestSalt = Data("0123456789abcdef".utf8)
    static let argon2TestNonce = Data([0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B])
    static let argon2TestDerivedKey = Data([
        0x9e, 0xc1, 0x97, 0xbe, 0x56, 0x05, 0x50, 0x2b,
        0x46, 0x5d, 0x73, 0x26, 0xc4, 0x51, 0x68, 0xfa,
        0xdb, 0x71, 0xc9, 0x58, 0x9f, 0xf2, 0xde, 0x05,
        0xd2, 0x79, 0xf3, 0x14, 0xdb, 0xb0, 0x0b, 0x5a
    ])

    /// Wraps `innerPackage` as a LibreOffice-style wholesome-encrypted
    /// OpenDocument file using raw DEFLATE and CryptoKit's `AES.GCM`
    /// (`nonce || ciphertext || tag`) with the precomputed OpenSSL key.
    func makeArgon2ODFPackage(
        innerPackage: Data,
        mediaType: String = "application/vnd.oasis.opendocument.text",
        iterations: Int = 3,
        memoryKiB: Int = 64,
        lanes: Int = 4,
        salt: Data = XCTestCase.argon2TestSalt,
        nonce: Data = XCTestCase.argon2TestNonce,
        key: Data = XCTestCase.argon2TestDerivedKey,
        useODF15Names: Bool = false,
        mutateEncryptedBlob: ((inout Data) -> Void)? = nil,
        extraOuterEntries: [TestZIPEntry] = []
    ) throws -> URL {
        // Raw DEFLATE (RFC 1951), matching LibreOffice's InflateZlib(true).
        let rawInput = [UInt8](innerPackage)
        let capacity = max(rawInput.count + 1_024, 1_024)
        var deflated = [UInt8](repeating: 0, count: capacity)
        let compressedCount = compression_encode_buffer(&deflated, capacity, rawInput, rawInput.count, nil, COMPRESSION_ZLIB)
        XCTAssertGreaterThan(compressedCount, 0)
        let sealed = try AES.GCM.seal(
            Data(deflated.prefix(compressedCount)),
            using: SymmetricKey(data: key),
            nonce: try AES.GCM.Nonce(data: nonce)
        )
        var blob = Data()
        blob.append(nonce)
        blob.append(sealed.ciphertext)
        blob.append(sealed.tag)
        mutateEncryptedBlob?(&blob)

        let kdfURI = useODF15Names
            ? "urn:oasis:names:tc:opendocument:xmlns:manifest:1.5#argon2id"
            : "urn:org:documentfoundation:names:experimental:office:manifest:argon2id"
        let prefix = useODF15Names ? "manifest" : "loext"
        let loextDecl = useODF15Names
            ? ""
            : #" xmlns:loext="urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0""#
        let manifest = """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3"\(loextDecl)>
         <manifest:file-entry manifest:full-path="encrypted-package" manifest:media-type="\(mediaType)" manifest:size="\(innerPackage.count)">
          <manifest:encryption-data>
           <manifest:algorithm manifest:algorithm-name="http://www.w3.org/2009/xmlenc11#aes256-gcm" manifest:initialisation-vector="\(nonce.base64EncodedString())"/>
           <manifest:start-key-generation manifest:start-key-generation-name="http://www.w3.org/2001/04/xmlenc#sha256" manifest:key-size="32"/>
           <manifest:key-derivation manifest:key-derivation-name="\(kdfURI)" \(prefix):argon2-iterations="\(iterations)" \(prefix):argon2-memory="\(memoryKiB)" \(prefix):argon2-lanes="\(lanes)" manifest:salt="\(salt.base64EncodedString())" manifest:key-size="32"/>
          </manifest:encryption-data>
         </manifest:file-entry>
        </manifest:manifest>
        """
        var entries: [TestZIPEntry] = [
            TestZIPEntry("mimetype", Data(mediaType.utf8)),
            TestZIPEntry("encrypted-package", blob),
            TestZIPEntry("META-INF/manifest.xml", Data(manifest.utf8))
        ]
        entries.append(contentsOf: extraOuterEntries)
        return try makeODT(entries: entries)
    }
}
