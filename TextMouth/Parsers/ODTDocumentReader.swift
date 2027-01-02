import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - TextMouth's Own Reader of OpenDocument Text

/// TextMouth's own reader of OpenDocument text documents (FMT27): `.odt`
/// files, the `.ott` template, which is the same package under another
/// media type, and the flat `.fodt` (FMT59), which is the same markup in one
/// XML file. It turns a document into the HTML `OwnDocumentReaders`
/// describes, and runs in both apps, with no AppKit.
///
/// Compared with the reading of Apple's textutil, which this reader
/// replaced:
/// - the headings are the document's own: `text:h` with its
///   `text:outline-level`, and a paragraph whose style has
///   `style:default-outline-level`. A document that names none keeps the
///   headings textutil's reading finds by size (`RTFSizeHeadings`);
/// - bold and italic in body text are `strong` and `em`, through styles
///   and the styles they are based on;
/// - lists are lists, numbered or bulleted by their list style, and the
///   number or bullet an item shows is not read as one of its words;
///   tables are tables;
/// - page breaks (a style's `fo:break-before` and `fo:break-after`, a
///   paragraph or table that names a master page, and the layout's own
///   `text:soft-page-break`) are pages, where textutil's HTML loses them;
/// - hidden text and tracked deletions are not read, and comments, headers,
///   and footers only when the listener asks for them; notes follow the text;
///   a field is read for its result (`ODTContentReader` lists every rule).
///
/// The package is a ZIP archive read with ZIPFoundation and, for its XML
/// parts, `XMLParser` with external entities off and no document type
/// declaration allowed. Every part is held to `DocumentByteLimit` as it is
/// inflated, and to the size the archive records for it, so a ZIP bomb is
/// refused. A flat document is held to the same limit before it is read, and
/// parsed the same way. The first bytes tell the two apart, not the name.
///
/// The specification is OpenDocument 1.3 (OASIS, 2021). The reader is
/// written from it; odfdo (Apache 2.0) and the ODF Toolkit (Apache 2.0)
/// were maps of the format only, and none of their code is used.
///
/// A document is untrusted input. One that cannot be read ends the read
/// with `DocumentReadFailure.unreadable(.odt)`, the sentence for a
/// document that cannot be read.
package enum ODTDocumentReader {

    // MARK: Reading

    /// The HTML document of the OpenDocument text at `url`.
    /// - Parameter includesPages: whether page-break elements are written.
    /// - Parameter reportDamagedPart: receives the damage of `styles.xml` or
    ///   `meta.xml` when that part is damaged, missing its end, or past its
    ///   limit. The book is then read without what the part gave (the styles'
    ///   headings and emphasis, or the title and author), as the DOCX reader
    ///   reads a document with damaged properties. The default writes one
    ///   line to the console and the debug log.
    /// - Throws: `FileImportError.noTextToRead` for an empty file,
    ///   `DocumentTooLargeError` for a file, `content.xml`, or text past
    ///   `DocumentByteLimit`, the file system's error for a file that cannot
    ///   be read, and `DocumentReadFailure.unreadable` for a file that
    ///   is neither an OpenDocument text package nor a flat text document, or
    ///   whose content is damaged. In a package only `content.xml` refuses
    ///   the book.
    package static func html(
        of url: URL,
        includesPages: Bool,
        reportDamagedPart: (ODTPartDamage) -> Void = ODTDocumentReader.logDamagedPart
    ) throws -> String {
        try checkSize(of: url)
        // A package is a ZIP archive, which never begins as markup does.
        guard !DocumentSourceCheck.beginsAsMarkup(url) else {
            return try html(ofFlatDocument: try DocumentByteLimit.contents(of: url), includesPages: includesPages)
        }
        let package = try Package(at: url)
        return try html(of: package, includesPages: includesPages, reportDamagedPart: reportDamagedPart)
    }

    /// Default report for a damaged optional part: one line in the console
    /// and in the debug log. The import layer has no warning channel yet.
    package static func logDamagedPart(_ damage: ODTPartDamage) {
        PackageDamage.log(damage, tag: "ODT_DAMAGED_PART")
    }

    /// Refuses a file that is empty or past the byte limit, before it is
    /// opened: the archive itself is not read into memory, only its parts
    /// as they are needed.
    private static func checkSize(of url: URL) throws {
        _ = try DocumentByteLimit.size(ofFileAt: url)
    }

    /// The HTML document of the package: its styles, then its content, with
    /// the title and author its metadata names.
    private static func html(
        of package: Package,
        includesPages: Bool,
        reportDamagedPart: (ODTPartDamage) -> Void
    ) throws -> String {
        let sheet = ODTStyleSheet()
        // The styles are optional: what was read of a damaged part stands.
        do {
            if let styles = try package.part(Package.stylesPath) {
                try ODTStylesReader(data: styles, file: Package.stylesPath, sheet: sheet).read()
            }
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            reportDamagedPart(ODTPartDamage(file: Package.stylesPath, error: error))
        }
        guard let content = try package.part(Package.contentPath) else {
            throw DocumentReadFailure.unreadable(.odt)
        }
        let reader = ODTContentReader(
            data: content,
            file: Package.contentPath,
            sheet: sheet,
            includesPages: includesPages,
            limit: DocumentByteLimit.current
        )
        reader.formulas = try package.formulas()
        try reader.read()
        var document = try reader.finish()
        // The names are the document's own, when it gives them. A damaged
        // metadata part loses the names and nothing else.
        do {
            if let meta = try package.part(Package.metaPath) {
                let metadata = ODTMetadataReader(data: meta, file: Package.metaPath)
                try metadata.read()
                document.title = metadata.title
                document.author = metadata.author
            }
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            reportDamagedPart(ODTPartDamage(file: Package.metaPath, error: error))
        }
        return RTFHTMLWriter.html(of: document, includesPages: includesPages, equations: reader.equations)
    }

    /// The HTML document of the flat document `data` (FMT59): one XML file
    /// that holds what a package keeps in its parts, the metadata and the
    /// styles before the body that uses them, so one pass reads it all.
    /// - Throws: `DocumentReadFailure.unreadable(.odt)` for one that is
    ///   damaged anywhere, or that has no text document's body (a flat
    ///   spreadsheet under this name, or any other XML), and
    ///   `DocumentTooLargeError`.
    private static func html(ofFlatDocument data: Data, includesPages: Bool) throws -> String {
        let reader = ODTContentReader(
            data: data,
            file: "the document", // l10n: no (a parser's damage reason)
            sheet: ODTStyleSheet(),
            includesPages: includesPages,
            limit: DocumentByteLimit.current
        )
        try reader.read()
        guard reader.hasTextBody else { throw DocumentReadFailure.unreadable(.odt) }
        return RTFHTMLWriter.html(of: try reader.finish(), includesPages: includesPages, equations: reader.equations)
    }

    /// Whether a table of the document at `url` hides a row or a column, which
    /// were read until B506.
    package static func hidesTableParts(at url: URL) -> Bool {
        let content = DocumentSourceCheck.beginsAsMarkup(url)
            ? try? DocumentByteLimit.contents(of: url)
            : try? Package(at: url).part(Package.contentPath)
        return content.map { HiddenTableParts.occur(in: $0, countingEach: true) } ?? false
    }

    // MARK: The Package

    /// An OpenDocument package: a ZIP archive whose parts are read one at a
    /// time.
    package struct Package {
        /// The parts this reader reads.
        package static let contentPath = "content.xml"
        package static let stylesPath = "styles.xml"
        package static let metaPath = "meta.xml"
        private static let mimetypePath = "mimetype"

        /// The media type every text document begins with: the document,
        /// its template (`-template`), its master (`-master`), and its web
        /// form (`-web`).
        package static let textMediaType = "application/vnd.oasis.opendocument.text"

        /// The media type every spreadsheet begins with: the document and
        /// its template (`-template`).
        package static let spreadsheetMediaType = "application/vnd.oasis.opendocument.spreadsheet"

        /// The media type every presentation begins with: the document and
        /// its template (`-template`).
        package static let presentationMediaType = "application/vnd.oasis.opendocument.presentation"

        /// What every OpenDocument media type begins with.
        private static let openDocumentMediaTypes = "application/vnd.oasis.opendocument."

        /// Whether `stated`, the media type a package's `mimetype` entry or a
        /// flat document's root states, lets the file be read as the kind
        /// whose media types begin with `kind`: only a type that names
        /// another kind of OpenDocument document (a spreadsheet under a
        /// deck's name, say) refuses; one that is junk says nothing.
        package static func allows(mediaType stated: String, of kind: String) -> Bool {
            let text = stated.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.hasPrefix(kind) || !text.hasPrefix(openDocumentMediaTypes)
        }

        /// Whether the package's own `mimetype` entry lets it be read as
        /// `kind` (`allows(mediaType:of:)`). Packages written by other tools
        /// may lack the entry or damage it, and one that cannot be read
        /// says nothing.
        package func allows(kind: String) -> Bool {
            guard let stated = try? part(Self.mimetypePath, limit: 256) else { return true }
            return Self.allows(mediaType: String(decoding: stated, as: UTF8.self), of: kind)
        }

        /// The archive, its entries indexed by path once (`IndexedArchive`):
        /// a slide deck looks up three parts for each of its slides, and a
        /// lookup in the archive itself reads its whole directory.
        private let archive: IndexedArchive

        /// Find a container such as a zipped iWork package's Index.zip
        /// even when the package's enclosing folder is in the archive.
        func firstFile(where matches: (String) -> Bool) -> String? {
            archive.entries.first { $0.type == .file && matches($0.path) }?.path
        }

        /// The error of a package, or a part of it, that cannot be read: the
        /// sentence of a document of its kind that cannot be read.
        private let unreadable: Error

        /// Opens the package at `url`, a document whose media type begins
        /// with `mediaType`: a text document unless the caller reads another
        /// kind (a spreadsheet, FMT36), which gives its own `unreadable`.
        /// A nil `mediaType` opens any ZIP package and checks no media type:
        /// an Office Open XML package (FMT35) states none, and is read
        /// through the same bounds.
        /// - Throws: `unreadable` (`DocumentReadFailure.unreadable(.odt)`
        ///   for a text document) for a file that is not a ZIP archive, or
        ///   whose media type, when it states one, is that of another kind
        ///   of OpenDocument document (a spreadsheet with an `.odt` name,
        ///   say); `PasswordProtectedDocument` for one locked with a
        ///   password; what `ArchiveListing` throws for one that could be
        ///   read only in part; and what stops a RAR or 7z archive's
        ///   stand-in (`UnlockedSources.openArchive(at:orThrow:)`).
        package init(
            at url: URL,
            mediaType: String? = Package.textMediaType,
            unreadable: Error = DocumentReadFailure.unreadable(.odt)
        ) throws {
            self.unreadable = unreadable
            // A password-protected package is refused in words that say so (B27).
            do {
                try UnlockedSources.refuseIfLocked(at: url)
            } catch is EncryptedArchiveError {
                // The reader's own refusal for a package with a password.
                throw PasswordProtectedDocument()
            }
            archive = IndexedArchive(try UnlockedSources.openArchive(at: url) { _ in unreadable })
            // A part missing from a damaged package reads as one the
            // document never had, such as a slide (B76).
            try ArchiveListing.refuseShortListing(holding: archive.entries.count, of: archive.archive) { _, _ in unreadable }
            // The media type is the first entry of a package, stored
            // uncompressed: only one that names another kind refuses.
            if let mediaType, !allows(kind: mediaType) { throw unreadable }
        }

        /// Whether the package has a part at `path`.
        package func contains(_ path: String) -> Bool {
            archive.file(at: path)?.type == .file
        }

        /// An object has its own content.xml. Read each small candidate
        /// once, before parsing the body, so a reference never starts a
        /// parser from inside another XML parser's callback. A damaged or
        /// oversized object keeps its description and replacement image.
        func formulas() throws -> [String: Equation] {
            var result: [String: Equation] = [:]
            var remaining = min(DocumentByteLimit.current, 16 * 1_024 * 1_024)
            for entry in archive.entries where entry.path.hasSuffix("/content.xml") {
                try ImportCancellation.throwIfCancelled()
                guard entry.uncompressedSize <= EquationReader.maximumBytes else { continue }
                remaining -= max(1_024, Int64(entry.uncompressedSize))
                guard remaining >= 0 else { break }
                if let data = try? part(entry.path, limit: Int64(EquationReader.maximumBytes)),
                   let formula = EquationXML.openDocument(data) {
                    // Compact input (a long run of signs, for example) can
                    // produce substantially more markup than it started with.
                    remaining -= Int64(formula.content.utf8.count + formula.reading.utf8.count)
                    guard remaining >= 0 else { break }
                    result[entry.path] = formula
                }
            }
            return result
        }

        /// The bytes of the part at `path`, or nil when the package has no
        /// such part. The part is held to the byte limit, and to the size
        /// the archive records for it, as it is inflated.
        /// - Throws: `DocumentTooLargeError` for a part past the limit, and
        ///   the package's `unreadable` for a part that holds more than the
        ///   archive records for it, whose checksum is not the one the
        ///   archive records, or that cannot be inflated.
        package func part(_ path: String, limit: Int64 = DocumentByteLimit.current) throws -> Data? {
            guard let entry = archive.file(at: path), entry.type == .file else { return nil }
            do {
                let part = try ArchiveEntryReader.read(
                    entry, in: archive.archive, limit: limit, holdingToDeclaredSize: true
                )
                // The reader only takes the checksum of what it read: a part
                // that is not the part the archive recorded is damaged.
                guard entry.matches(part.checksum) else { throw unreadable }
                return part.data
            } catch let overflow as ArchiveEntryOverflow {
                switch overflow {
                case .pastLimit: throw DocumentTooLargeError(limit: limit)
                case .pastDeclaredSize: throw unreadable
                }
            } catch {
                throw unreadable
            }
        }
    }
}

// MARK: - The Title and Author

/// Reads the title and author a document's `meta.xml` names: `dc:title`
/// and `dc:creator`, or else `meta:initial-creator`, who made it first.
package final class ODTMetadataReader: ODTXMLReader {
    /// The names read so far.
    private var names = OpenDocumentNames()

    /// The title, empty when the document names none.
    package var title: String { names.title }
    /// The author, empty when the document names none.
    package var author: String { names.author }

    /// An element starts: the title or the creator is the one whose text is read.
    package override func startElement(_ name: String, attributes: [String: String]) {
        names.startElement(name)
    }

    /// An element ends: at the end of the metadata the first creator stands in for a missing author.
    package override func endElement(_ name: String) {
        names.endElement(name)
    }

    /// Text of the title or a creator.
    package override func characters(_ text: String) {
        names.characters(text)
    }
}

/// The title and author an OpenDocument document's `office:meta` names,
/// gathered from the elements a reader passes on: `dc:title` and
/// `dc:creator`, or else `meta:initial-creator`, who made it first. The
/// metadata part of a package and the head of a flat document (a `.fodt`, a
/// `.fods`, or a `.fodp`) hold the same elements, so the readers of both feed
/// this.
package struct OpenDocumentNames {
    /// The title, empty when the document names none.
    package private(set) var title = ""
    /// The author, empty when the document names none.
    package private(set) var author = ""

    /// The creator that first made the document, which stands in for an
    /// author the document does not name.
    private var initialCreator = ""
    /// The element whose text is being read, if it is one of these.
    private var current: String?

    /// An element starts: the title or the creator is the one whose text is read.
    package mutating func startElement(_ name: String) {
        current = ["dc:title", "dc:creator", "meta:initial-creator"].contains(name) ? name : nil
    }

    /// An element ends: at the end of the metadata the first creator stands in for a missing author.
    package mutating func endElement(_ name: String) {
        current = nil
        if name == "office:meta" && author.isEmpty { author = initialCreator }
    }

    /// Text of the title or a creator.
    package mutating func characters(_ text: String) {
        // A name is a few words; a part that holds more is not read further.
        switch current {
        case "dc:title" where title.utf8.count < 4_096: title += text
        case "dc:creator" where author.utf8.count < 4_096: author += text
        case "meta:initial-creator" where initialCreator.utf8.count < 4_096: initialCreator += text
        default: break
        }
    }
}

// MARK: - A Damaged Optional Part

/// Damage to a document part, shared by OpenDocument, slides and iWork.
/// Optional parts can be logged and skipped. A failed checksum on import
/// names the part in the same sentence (`PackageDamage`).
package struct ODTPartDamage: LocalizedError, LogDescribing {
    /// The part's path inside the package.
    package let file: String
    /// What was wrong, completing "is damaged or incomplete: …".
    package let reason: String

    /// The reader already knows which check failed.
    init(file: String, reason: String) {
        self.file = file
        self.reason = reason
    }

    /// The damage `error` was, found while reading `file`.
    package init(file: String, error: Error) {
        let reason = error is DocumentTooLargeError
            ? "it holds more than TextMouth reads from one file" // l10n: no (a parser's damage reason)
            : "its markup is not well-formed or it could not be unpacked" // l10n: no (a parser's damage reason)
        self.init(file: file, reason: reason)
    }

    package var errorDescription: String? {
        PackageDamage.message(file: file, reason: reason, container: .document)
    }

    /// The damage in English for the debug log (FR34).
    package var logDescription: String {
        PackageDamage.logMessage(file: file, reason: reason, container: .document)
    }
}
