import XCTest
import ZIPFoundation

/// A small EPUB 3 with Media Overlays, written for a test: the documents of
/// its reading order, what each one's overlay reads, and its navigation.
///
/// Every file lies under OEBPS/ in the archive: a document "one" is
/// one.xhtml, and its overlay one.smil. The audio is any bytes unless a test
/// gives a sound file, since reading a narration reads no audio.
struct NarratedEPUBFixture {
    /// One `par` of an overlay: the text it reads and the stretch of audio
    /// that reads it, each as the overlay writes it. A time that is nil is
    /// left out.
    struct Par {
        var text: String
        var audio = NarratedEPUBFixture.voice
        var begin: String?
        var end: String?

        /// The `par` that reads `text` from `begin` to `end`, in seconds.
        init(_ text: String, _ begin: Double, _ end: Double, audio: String = NarratedEPUBFixture.voice) {
            self.init(text, begin: "\(begin)s", end: "\(end)s", audio: audio)
        }

        /// The `par` that reads `text`, with its times written as given.
        init(_ text: String, begin: String?, end: String?, audio: String = NarratedEPUBFixture.voice) {
            (self.text, self.begin, self.end, self.audio) = (text, begin, end, audio)
        }

        /// The `par` as the overlay writes it.
        fileprivate var markup: String {
            let times = [begin.map { " clipBegin=\"\($0)\"" }, end.map { " clipEnd=\"\($0)\"" }].compactMap { $0 }.joined()
            return "<par><text src=\"\(text)\"/><audio src=\"\(audio)\"\(times)/></par>"
        }
    }

    /// A document of the reading order: the markup of its body, and what its
    /// overlay reads; a document nobody reads has none.
    struct Document {
        var name: String
        var body: String
        var pars: [Par]?
        /// The document whose overlay this one shares, instead of its own.
        var overlayOf: String?

        init(_ name: String, _ body: String, pars: [Par]? = nil, overlayOf: String? = nil) {
            (self.name, self.body, self.pars, self.overlayOf) = (name, body, pars, overlayOf)
        }
    }

    /// The path of the audio file every `par` reads unless it says otherwise.
    static let voice = "audio/voice.wav"

    var title = "The Narrated Book"
    var documents: [Document]
    /// The items of the navigation document's contents list.
    var contents = "<li><a href=\"one.xhtml\">Chapter One</a></li>"
    /// More items for the package's manifest, as it writes them.
    var items = ""
    /// The book's audio files, by their paths under OEBPS/.
    var audio = [NarratedEPUBFixture.voice: Data("not a sound".utf8)]
    /// Any other files, by their paths in the archive, which take the place
    /// of the ones written here.
    var files: [String: Data] = [:]
    /// How the archive holds its files: as they are, unless a test says
    /// otherwise.
    var compression = CompressionMethod.none

    /// The XHTML document whose body is `body`.
    static func xhtml(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>T</title></head><body>\(body)</body></html>
        """
    }

    /// The overlay made of `pars`, the markup of its `par` elements.
    static func smil(_ pars: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body>\(pars)</body></smil>
        """
    }

    /// Writes the book, named `name`, into a new folder of `test`'s own, and
    /// returns its URL.
    func write(in test: XCTestCase, named name: String = "Narrated.epub") throws -> URL {
        let texts: [String: String] = [
            "META-INF/container.xml": """
                <?xml version="1.0"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
                </container>
                """,
            "OEBPS/content.opf": packageDocument,
            "OEBPS/nav.xhtml": Self.xhtml("<nav epub:type=\"toc\"><ol>\(contents)</ol></nav>"),
        ]
        var members = texts.mapValues { Data($0.utf8) }
        for document in documents {
            members["OEBPS/\(document.name).xhtml"] = Data(Self.xhtml(document.body).utf8)
            if let pars = document.pars {
                members["OEBPS/\(document.name).smil"] = Data(Self.smil(pars.map(\.markup).joined()).utf8)
            }
        }
        for (path, data) in audio { members["OEBPS/\(path)"] = data }
        members.merge(files) { _, given in given }

        let mimetype = TestZIPEntry("mimetype", Data("application/epub+zip".utf8))
        let zip = try makeTemporaryZip(
            prefix: "TextMouthNarrated",
            orderedEntries: [mimetype] + members.sorted { $0.key < $1.key }.map { TestZIPEntry($0.key, $0.value) },
            compressionMethod: compression
        )
        let epub = try test.makeSandboxDirectory("NarratedEPUB").appendingPathComponent(name)
        try FileManager.default.moveItem(at: zip, to: epub)
        return epub
    }

    /// The package document, which names each document's overlay.
    private var packageDocument: String {
        let listed = documents.map { document -> String in
            let (name, readsItself) = (document.name, document.pars != nil)
            let overlay = document.overlayOf ?? (readsItself ? name : nil)
            let attribute = overlay.map { " media-overlay=\"\($0)-overlay\"" } ?? ""
            let item = "<item id=\"\(name)\" href=\"\(name).xhtml\" media-type=\"application/xhtml+xml\"\(attribute)/>"
            let ownOverlay = "<item id=\"\(name)-overlay\" href=\"\(name).smil\" media-type=\"application/smil+xml\"/>"
            return readsItself ? item + ownOverlay : item
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="id">urn:uuid:\(UUID().uuidString)</dc:identifier>
            <dc:title>\(title)</dc:title><dc:creator>A Narrator</dc:creator><dc:language>en</dc:language>
            <meta property="media:narrator">Ute Halvorsen</meta>
            </metadata>
            <manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>\(listed.joined())\(items)</manifest>
            <spine>\(documents.map { "<itemref idref=\"\($0.name)\"/>" }.joined())</spine>
            </package>
            """
    }
}
