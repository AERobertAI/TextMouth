import Foundation
import ZIPFoundation
import SwiftSoup
import TextMouthArchives
import TextMouthBase

/// The Kindle refusal names its format. Keep the same sentence for EPUB
/// with a separate translation so each language can name the book naturally.
private enum EPUBProtectionWording {
    static var copyProtected: String {
        // Translators: EPUB import error. Match the Kindle copy-protection refusal, with EPUB.
        InterfaceText.line("epubParserError.copyProtected", "This EPUB book is copy-protected, and TextMouth can't read copy-protected books.")
    }
}

/// Explain why the writer kept a credit that serves more than one purpose.
private enum EPUBAuthorWording {
    /// A shared name, for example an author who also narrates the book.
    static var sharedCredit: String {
        // Translators: EPUB save error. Editing the author would overwrite another book detail.
        InterfaceText.line("epubParserError.sharedAuthorCredit", "Changing the author in this EPUB would also change other book details.")
    }
}

package enum EPUBParserError: LocalizedError, LogDescribing {
    case invalidArchive
    /// A chapter of the reading order is encrypted (B28): the book's
    /// encryption list names it with a cipher, and it holds ciphertext.
    /// TextMouth never decrypts it.
    case copyProtected
    case fileNotFound(String)
    case missingContainer
    case missingOPF
    case invalidOPF
    case missingSpine
    /// Editing this credit would also overwrite other metadata.
    case sharedAuthorCredit
    case writeFailed(String)
    /// A file in the package is present but unusable: its data could not be
    /// decompressed, it does not match the checksum the archive stores for
    /// it, or it holds more than TextMouth reads from one file. `file` is
    /// the file's path inside the package; `reason` completes the sentence
    /// "The file is damaged or incomplete: …".
    case damagedFile(file: String, reason: String)
    /// A file in the package that TextMouth will not read although it is not
    /// damaged: it defines entities of its own, or is written in an encoding
    /// the guard cannot see through (`XMLInputGuard`). `file` is the file's
    /// path inside the package.
    case unsafeFile(file: String, problem: XMLInputGuard.Problem)
    /// No chapter in the reading order holds text that could be read.
    /// `report` names each chapter that could not be read and why; when it
    /// names none, every chapter was blank or the spine held no documents.
    case noReadableChapters(ExtractionReport)

    package var errorDescription: String? {
        switch self {
        case .invalidArchive:
            // Translators: EPUB import error.
            return InterfaceText.line("epubParserError.invalidArchive", "The EPUB file could not be opened as a ZIP archive.")
        case .copyProtected:
            return EPUBProtectionWording.copyProtected
        case .fileNotFound(let path):
            // Translators: EPUB import error. %@: file path.
            return InterfaceText.line("epubParserError.fileNotFound", "The EPUB file was not found at: \(path)")
        case .missingContainer:
            // Translators: EPUB import error. Keep META-INF/container.xml (file path) as is.
            return InterfaceText.line("epubParserError.missingContainer", "The EPUB is missing META-INF/container.xml.")
        case .missingOPF:
            // Translators: EPUB import error.
            return InterfaceText.line("epubParserError.missingOPF", "The EPUB is missing its package document (OPF file).")
        case .invalidOPF:
            // Translators: EPUB import error; package document is an OPF file.
            return InterfaceText.line("epubParserError.invalidOPF", "The EPUB package document could not be parsed.")
        case .missingSpine:
            // Translators: EPUB import error; "spine" is EPUB's term for reading order.
            return InterfaceText.line("epubParserError.missingSpine", "The EPUB has no reading order (spine).")
        case .sharedAuthorCredit:
            return EPUBAuthorWording.sharedCredit
        case .writeFailed(let msg):
            // Translators: EPUB metadata save error. %@: reason phrase in English.
            return InterfaceText.line("epubParserError.writeFailed", "Failed to write EPUB metadata: \(msg)")
        case .unsafeFile(let file, let problem):
            return XMLInputGuard.refusalSentence(for: problem, file: file, in: .epubBook)
        case .damagedFile(let file, let reason):
            return PackageDamage.message(file: file, reason: reason, container: .epubBook)
        case .noReadableChapters(let report):
            // Blank pages alone are not damage, so there is nothing to replace.
            guard !report.isComplete else {
                // Translators: EPUB import error: every chapter is blank.
                return InterfaceText.line("epubParserError.noReadableChapters.read", "This EPUB book has no text to read.")
            }
            var sentences = [report.message]
            let blank = report.blankChapterCount
            if blank == 1 {
                // Translators: Warning sentence after partial EPUB import: one other blank chapter.
                sentences.append(InterfaceText.line("epubParserError.noReadableChapters.chapter", "The other chapter has no text."))
            } else if blank > 1 {
                // Translators: Warning sentence after partial EPUB import. %lld: blank chapters, two or more.
                sentences.append(InterfaceText.line("epubParserError.noReadableChapters.other", "The other \(number: blank) chapters have no text."))
            }
            // Translators: Last sentence of damaged-EPUB import error.
            sentences.append(InterfaceText.line("epubParserError.noReadableChapters.import", "Get a fresh copy of the book, then import it again."))
            return SentenceWording.joined(sentences)
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .invalidArchive: return "The EPUB file could not be opened as a ZIP archive." // l10n: no (debug log)
        case .copyProtected: return "This EPUB book is copy-protected, and TextMouth can't read copy-protected books." // l10n: no (debug log)
        case .fileNotFound(let path): return "The EPUB file was not found at: \(path)" // l10n: no (debug log)
        case .missingContainer: return "The EPUB is missing META-INF/container.xml." // l10n: no (debug log)
        case .missingOPF: return "The EPUB is missing its package document (OPF file)." // l10n: no (debug log)
        case .invalidOPF: return "The EPUB package document could not be parsed." // l10n: no (debug log)
        case .missingSpine: return "The EPUB has no reading order (spine)." // l10n: no (debug log)
        case .sharedAuthorCredit: return "Changing the author in this EPUB would also change other book details." // l10n: no (debug log)
        case .writeFailed(let msg): return "Failed to write EPUB metadata: \(msg)" // l10n: no (debug log)
        case .unsafeFile(let file, let problem):
            return XMLInputGuard.logRefusalSentence(for: problem, file: file, in: .epubBook) ?? ""
        case .damagedFile(let file, let reason):
            return PackageDamage.logMessage(file: file, reason: reason, container: .epubBook)
        case .noReadableChapters(let report):
            guard !report.isComplete else { return "This EPUB book has no text to read." } // l10n: no (debug log)
            let blank = report.blankChapterCount
            let others = blank == 0 ? "" // l10n: no (debug log)
                : blank == 1 ? " The other chapter has no text." // l10n: no (debug log)
                : " The other \(blank) chapters have no text." // l10n: no (debug log)
            return "\(report.logMessage)\(others) Get a fresh copy of the book, then import it again." // l10n: no (debug log)
        }
    }
}

package enum EPUBParser {

    /// How sentences about a damaged or incomplete EPUB name the book, as in
    /// "The file “OEBPS/ch07.xhtml” in this EPUB book is damaged …".
    package static let bookNameInMessages = "this EPUB book" // l10n: no (a parser's damage reason: inside ExtractionReport's English chapter problems)

    /// Where every EPUB keeps its container file, which names the package
    /// document.
    package static let containerPath = "META-INF/container.xml"

    /// Where an EPUB lists the resources it holds encrypted (EPUB 3.3,
    /// 4.2.6.3.2, the encryption file).
    package static let encryptionListPath = "META-INF/encryption.xml"

    /// The two font obfuscation algorithms, the IDPF's (EPUB 3.3, 4.4) and
    /// Adobe's. Each scrambles only a font's first bytes (1,040 and 1,024),
    /// with a key any reader makes from the book's identifier, so neither is
    /// copy protection: a book that uses them is free to read.
    private static let fontObfuscationMethods: Set<String> = [
        "http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC",
    ]

    /// The files of `archive` that its encryption list says a cipher
    /// encrypts (B28), by their paths as the archive spells them: those its
    /// entries name with any method but a font obfuscation
    /// (`fontObfuscationMethods`), an entry without a method included. An
    /// entry naming no file the archive holds says nothing of the book and
    /// is left out, whatever else the book holds, a rights or license file
    /// among them. Only a document of the reading order among these files
    /// can stop the book (`preparedChapters`); fonts, pictures, sounds,
    /// stylesheets, and documents TextMouth doesn't read never do. Most
    /// books have no list, so the usual cost is one index lookup.
    ///
    /// The list can only stop a book, so a list TextMouth can't read (empty,
    /// damaged, larger than TextMouth reads from one file, nested too deep,
    /// defining entities of its own, or in an encoding the XML guard can't
    /// see through) declares nothing: the book is read as it was before
    /// TextMouth read lists, as a book whose navigation can't be read is,
    /// and one `EPUB_ENCRYPTION_LIST_IGNORED` line in the debug log says why.
    /// No part of such a list is trusted, so it can neither stop a book nor
    /// name a file through an entity.
    /// - Throws: `ImportCancelled` when the import is cancelled while the
    ///   list is checked, and nothing else.
    static func encryptedMembers(of archive: IndexedArchive) throws -> Set<String> {
        guard let entry = archive.file(at: encryptionListPath) else { return [] }
        do {
            let reader = EncryptionListReader(
                data: try data(of: entry, in: archive.archive), file: encryptionListPath, archive: archive
            )
            try reader.parseDocument()
            return reader.encryptedMembers
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            PackageDamage.log(error, tag: "EPUB_ENCRYPTION_LIST_IGNORED")
            return []
        }
    }

    /// Whether `data`, a file the book's encryption list encrypts, holds
    /// ciphertext rather than markup (B28). A list can outlive the
    /// encryption it names, as when a book's chapters were decrypted and its
    /// list kept; such a chapter is markup, and reads as it did before
    /// TextMouth read lists. Markup begins with `<` after any byte order mark
    /// and white space; a document a UTF-16 byte order mark begins is taken
    /// for markup too, as is one of nothing but white space. Ciphertext, an
    /// initialization vector and cipher blocks, may begin with any byte: the
    /// one time in 256 it is `<`, the chapter reads as gibberish, as every
    /// encrypted chapter did before B28.
    static func holdsCiphertext(_ data: Data) -> Bool {
        // UTF-16's byte order marks, either way round.
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]) { return false }
        let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]
        let text = data.starts(with: utf8Mark) ? data.dropFirst(utf8Mark.count) : data
        guard let first = text.first(where: { !XMLEscaping.isWhitespace($0) }) else { return false }
        return first != UInt8(ascii: "<")
    }

    /// Streams an encryption list through the package XML guard, keeping the
    /// files its entries encrypt with a cipher: at most one name for each
    /// file the archive holds, however long the list. Elements match by
    /// their local names, so a default namespace and any prefix read alike.
    /// An entry is an `EncryptedData` child of the root, so a key's own
    /// entry (`EncryptedKey`) names nothing of the book's.
    private final class EncryptionListReader: PackageSAXParser {
        /// The book's archive, which the files an entry names must be in.
        private let archive: IndexedArchive
        /// The local names of the elements open now, from the root.
        private var openElements: [String] = []
        /// Whether the entry being read names a font obfuscation.
        private var obfuscates = false
        /// The path, as the archive spells it, of the file the entry being
        /// read names, when the archive holds that file.
        private var member: String?
        /// The files a cipher encrypts, found so far.
        private(set) var encryptedMembers: Set<String> = []

        /// Prepares to read `data`, the list at `file`, of `archive`'s book.
        init(data: Data, file: String, archive: IndexedArchive) {
            self.archive = archive
            super.init(
                data: data, file: file,
                malformedXMLError: EPUBParserError.damagedFile,
                refusedXMLError: EPUBParserError.unsafeFile
            )
        }

        /// Notes the entry's method and the file it names. A reference is
        /// read from the archive's root, as every path in META-INF is (EPUB
        /// 3.3, 4.2.6.2), and finds its file as every reference in the book
        /// does, in another case too (ST09). A list nested deeper than any
        /// XML TextMouth reads (`PortableXMLDocument.maximumDepth`) is
        /// stopped, so it is not read.
        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            guard openElements.count < PortableXMLDocument.maximumDepth else {
                parser.abortParsing()
                return
            }
            openElements.append(ParserUtilities.stripNamespacePrefix(elementName))
            switch openElements {
            case ["encryption", "EncryptedData"]:
                obfuscates = false
                member = nil
            case ["encryption", "EncryptedData", "EncryptionMethod"]:
                let method = attributes["Algorithm"]?.trimmingCharacters(in: .whitespacesAndNewlines) // l10n: no (XML Encryption attribute)
                obfuscates = method.map(EPUBParser.fontObfuscationMethods.contains) ?? false
            case ["encryption", "EncryptedData", "CipherData", "CipherReference"]:
                guard let uri = attributes["URI"] else { return }
                let path = ParserUtilities.resolvedPackagePath(uri, relativeTo: "", preserveFragment: false)
                if let file = archive.file(at: path), file.type == .file { member = file.path }
            default:
                break
            }
        }

        /// Keeps the entry's file once the whole entry is read, so its method
        /// counts wherever it stands in the entry, and a font obfuscation
        /// spares only its own entry's file.
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if openElements == ["encryption", "EncryptedData"], !obfuscates, let member {
                encryptedMembers.insert(member)
            }
            _ = openElements.popLast()
        }
    }

    /// An EPUB read in reading order: its package metadata, the chapters that
    /// could be read, and a report of the chapters that could not.
    package struct PreparedBook {
        package var title: String
        package var author: String
        /// The complete byline when the package names several authors.
        package var authors: [String]?
        package var chapters: [PreparedChapter]
        package var report: ExtractionReport
    }

    /// Parse the EPUB at `url` for direct reading. Chapters that cannot be
    /// read are left out (see `prepareBook(url:)`).
    package static func parse(url: URL) throws -> DocumentContent {
        let book = try prepareBook(url: url)
        return DocumentContent(
            title: book.title,
            author: book.author,
            chapters: book.chapters.map(\.chapter)
        )
    }

    /// Open the EPUB at `url` and prepare every chapter its reading order
    /// names. The direct reader and the Markdown cache both read EPUBs here,
    /// so they share navigation recovery, exact text coordinates, and the
    /// report of what was left out.
    /// - Parameter includesPages: whether page markers are written (PG05); false writes what cache format 3.0.7 wrote.
    /// - Throws: `EPUBParserError` when the file is missing, is not a ZIP
    ///   archive, or lacks a readable container or package document,
    ///   `.copyProtected` when a chapter of its reading order is encrypted
    ///   (B28), and `.noReadableChapters` when no chapter holds text.
    package static func prepareBook(url: URL, includesPages: Bool = true) throws -> PreparedBook {
        let (archive, opfPath, opfData) = try openPackage(at: url)

        // Read the chapters in spine order, recording any left out. A
        // chapter the book's encryption list encrypts stops the whole book
        // as copy-protected (B28), so no part of it is ever kept. The list
        // is read only now, since what it names counts only when it is a
        // chapter, and the container and package document it may never
        // encrypt (EPUB 3.3, 4.2.6.3.2) are read already.
        let prepared = try preparedChapters(
            archive: archive, opfPath: opfPath, opfData: opfData, includesPages: includesPages,
            encryptedMembers: try encryptedMembers(of: archive)
        )
        return PreparedBook(
            title: opfData.title,
            author: opfData.author,
            authors: opfData.authors,
            chapters: prepared.chapters,
            report: prepared.report
        )
    }

    /// Open the EPUB at `url` and read its package document, which its
    /// container file names. Every document the book holds is looked up, so
    /// its archive's entries are read into an index once (PERF20).
    /// - Throws: what `openArchive(at:wholeArchive:)` throws, and
    ///   `EPUBParserError` when the container or the package document is
    ///   missing or cannot be read.
    static func openPackage(at url: URL) throws -> (archive: IndexedArchive, opfPath: String, opfData: OPFData) {
        let archive = IndexedArchive(try openArchive(at: url))
        let (opfPath, opfData) = try readPackage(in: archive)
        return (archive, opfPath, opfData)
    }

    /// The document that the EPUB at `url` is read from in place of each
    /// picture or other file with a text alternative, by archive paths.
    /// - Throws: what `openPackage(at:)` throws.
    package static func textAlternatives(ofBookAt url: URL) throws -> [String: String] {
        try openPackage(at: url).opfData.fallbackPaths
    }

    /// Resolve EPUB alternatives once, so the text, pictures, equations and
    /// narration all use the same documents. Other users of the package
    /// format, such as eBraille, still read the spine exactly as written.
    static func readPackage(in archive: IndexedArchive) throws -> (path: String, data: OPFData) {
        let opfPath = try parseContainerForOPFPath(try extractString(archive: archive, path: containerPath))
        var opfData = try parseOPF(try extractString(archive: archive, path: opfPath), file: opfPath)
        resolveSpineFallbacks(in: &opfData, opfPath: opfPath, archive: archive)
        return (opfPath, opfData)
    }

    /// Open the EPUB at `url` for reading.
    /// - Throws: `EPUBParserError.fileNotFound` when no file is there, checked
    ///   first so a missing file is not reported as `.invalidArchive`, which
    ///   is thrown when the file cannot be opened as a ZIP archive,
    ///   `EncryptedArchiveError` when an entry is protected by a password,
    ///   `PackageGuardRefusal` when the package holds too many entries or too
    ///   much once unpacked (`PackageGuard`), and what stops a RAR or 7z
    ///   archive's stand-in (`UnlockedSources.openArchive(at:orThrow:)`).
    package static func openArchive(at url: URL, wholeArchive: Bool = false) throws -> Archive {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw EPUBParserError.fileNotFound(url.path)
        }
        // A password-protected archive is refused in words that say so, since
        // ZIPFoundation would list it empty or short (B27). The scan stops at
        // an import's Cancel in a long directory (B72), but an EPUB's import
        // finishes its book after Cancel, as "Cancelling after this book"
        // says (`BookFormat.stopsAtCancelWhileReadingText`, B60), so it scans
        // as if Cancel had not been pressed. An eBraille book, opened here
        // too, stops at its own checks (`EBraillePackage`).
        try ImportCancellation.$current.withValue(nil) {
            try UnlockedSources.refuseIfLocked(at: url, wholeArchive: wholeArchive)
        }
        let archive = try UnlockedSources.openArchive(at: url) { _ in EPUBParserError.invalidArchive }
        // One guard for every book kept in a package that is opened here, an
        // EPUB or an eBraille book: a package of too many entries, or of
        // more than a book holds once unpacked, is refused before any of it
        // is read (FU44).
        try PackageGuard.admit(archive)
        return archive
    }

    // MARK: - Metadata

    package static func readMetadata(url: URL) throws -> EPUBMetadata {
        let archive = try openArchive(at: url)
        let containerXML = try extractString(archive: archive, path: containerPath)
        let opfPath = try parseContainerForOPFPath(containerXML)
        let opfXML = try extractString(archive: archive, path: opfPath)
        return try parseMetadata(opfXML, file: opfPath)
    }

    package static func parseMetadata(_ xml: String, file: String) throws -> EPUBMetadata {
        try readingXML(xml, file: file) { doc in
            // One walk of the document finds every element asked for below.
            let index = XMLElementIndex(doc)
            func firstText(of name: String) -> String { index.elements(named: name).first?.stringValue ?? "" }
            let title = firstText(of: "title")
            let authors = authorNames(in: index)
            let publisher = firstText(of: "publisher")
            let date = firstText(of: "date")
            var language = firstText(of: "language")
            // "und" is the tag for a language that is undetermined, which is how a
            // book says it names none (TextMouth's own EPUB export does, for a
            // book whose language it does not know): there is no language to show.
            if language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "und" {
                language = ""
            }

            // Extract identifier (often ISBN). A valid ISBN is recognized with
            // or without a scheme or prefix (B179), and kept as the publisher
            // wrote it without the prefix.
            var isbn = ""
            let identifiers = index.elements(named: "identifier")
            for elem in identifiers {
                let val = elem.stringValue ?? ""
                if let display = ISBN.displayValue(of: val) {
                    isbn = display
                    continue
                }
                // Keep a scheme-marked identifier (without its prefix) unless
                // it is a repeated-digit placeholder, so a publisher typo still
                // appears in Book Settings.
                let scheme = elem.attribute(forName: "scheme")?.stringValue ?? ""
                let opfScheme = elem.attribute(forName: "opf:scheme")?.stringValue ?? ""
                if (scheme.uppercased().contains("ISBN") || opfScheme.uppercased().contains("ISBN")),
                   !ISBN.isPlaceholder(val) {
                    isbn = ISBN.strippingPrefix(from: val)
                }
            }

            // EPUB version from package element, which also says by its ID
            // which identifier is the book's own (B441). The last one stands
            // for a package that names none, or an empty one.
            let package = index.elements(named: "package").first
            let version = package?.attribute(forName: "version")?.stringValue ?? ""
            let mainIdentifier = packageIdentifier(in: index)?.stringValue?.nonBlank ?? identifiers.last?.stringValue ?? ""

            return EPUBMetadata(
                title: title,
                author: authors.first ?? "",
                publisher: publisher,
                publicationDate: date,
                isbn: isbn,
                language: language,
                identifier: mainIdentifier,
                epubVersion: version,
                hasMediaOverlays: index.elements(named: "item").contains {
                    $0.attribute(forName: mediaOverlayAttribute)?.stringValue?.isEmpty == false
                },
                details: namedDetails(in: index, authors: authors)
            )
        }
    }

    /// Write updated metadata back to the EPUB file in place.
    /// Returns the new MD5 hash of the modified file.
    ///
    /// The update is prepared and checked in a copy beside the file, and the
    /// copy then replaces the file in one step. The copy is hashed before
    /// that step, which moves exactly those bytes into place, so nothing that
    /// could fail is left once the file has been replaced: a write that
    /// throws has always left the file as it was, and the hash returned
    /// describes the file the caller now has (TODO A09).
    ///
    /// Only the package document's entry is written anew, at the end of the
    /// archive and compressed as it was; every other entry keeps its bytes
    /// and its order, so `mimetype` stays first and stored. `packageWriter`
    /// says how the package document itself is rewritten
    /// (`EPUBPackageWriter`). With `.keepingBytes`, a save that changes
    /// nothing in the package document leaves the file untouched and returns
    /// the hash it has.
    package static func writeMetadata(
        _ metadata: EPUBMetadata,
        to url: URL,
        packageWriter: EPUBPackageWriter = .ofThisPlatform,
        replacingWith replacement: ((URL, URL) throws -> Void)? = nil
    ) throws -> String {
        // A protected book's file is never rewritten: its archive keeps only the
        // entries before the first encrypted one when an entry is removed,
        // so the copy would lose the rest of the book (FR41). One unlocked for
        // now is protected whatever a look at its file says meanwhile.
        if ProtectionDetector.isProtected(fileAt: url, format: .epub) {
            throw PasswordProtectedDocument()
        }
        // A file that is not there is said to be missing, not to be a damaged
        // archive, as reading the metadata says it.
        let archive = try openArchive(at: url, wholeArchive: true)

        let containerXML = try extractString(archive: archive, path: containerPath)
        let opfPath = try parseContainerForOPFPath(containerXML)
        guard let opfEntry = archive.file(at: opfPath) else {
            throw EPUBParserError.invalidOPF
        }
        let opfData = try data(of: opfEntry, in: archive)

        // The package document with the metadata in it.
        let updatedData: Data
        switch packageWriter {
        case .keepingBytes:
            updatedData = try EPUBPackageEditor.edited(opfData, file: opfPath, taking: metadata)
            // The package already reads as the metadata: the file is right
            // as it stands, and is not rewritten.
            if updatedData == opfData {
                return try ContentChecksum.md5Hash(of: url)
            }
#if os(macOS)
        case .rebuildingTree:
            let updatedXML = try updateOPFMetadata(opfXML: TextFileDecoder.markupText(opfData), file: opfPath, metadata: metadata)
            updatedData = Data(updatedXML.utf8)
#endif
        }

        // Rewriting the archive copies only the entries ZIPFoundation lists,
        // and its listing ends at the first entry it cannot read: a book
        // whose listing holds fewer entries than its archive records is
        // refused before anything is copied, or the saved book would lose
        // every entry from that one on (`ArchiveListing`, B65).
        try ArchiveListing.refuseShortListing(of: archive, inFileAt: url) { file, reason in
            EPUBParserError.damagedFile(file: file, reason: reason)
        }

        // Rewriting the archive copies every other entry by the size the
        // archive records for it, which only a crafted file records wrongly:
        // a book recording more for an entry than its whole file holds is
        // refused before anything is copied (`recordsMoreThanFits`).
        guard let fileBytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw EPUBParserError.writeFailed("Could not read the size of the file") // l10n: no (a parser's damage reason)
        }
        if let oversized = archive.entries.first(where: { recordsMoreThanFits($0, inFileOf: UInt64(fileBytes)) }) {
            throw EPUBParserError.damagedFile(
                file: oversized.path, reason: "the size the archive records for it is too large to copy" // l10n: no (a parser's damage reason)
            )
        }

        // We need to create a new archive with the updated OPF. Under a
        // hidden name no one takes it for the book, on this device or, by the
        // sync, on another, should TextMouth be stopped here (B182).
        let tempURL = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)\(workingCopySuffix)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Copy original
        try FileManager.default.copyItem(at: url, to: tempURL)
        SavedFile.prepareCopy(at: tempURL)

        // Replace the OPF entry in the copy
        let writeArchive: Archive
        do {
            writeArchive = try Archive(url: tempURL, accessMode: .update)
        } catch {
            throw EPUBParserError.writeFailed("Could not open archive for writing") // l10n: no (a parser's damage reason)
        }

        // Remove old OPF and add updated one. Reading finds the package
        // document without regard to case (ST09), so the write does too: a
        // book whose container.xml spells the path in another case than its
        // ZIP does is saved, and the new entry takes the spelling the ZIP
        // already used, so nothing else in the book is renamed.
        guard let oldEntry = writeArchive.file(at: opfPath) else {
            throw EPUBParserError.writeFailed("Could not find OPF entry") // l10n: no (a parser's damage reason)
        }
        let storedOPFPath = oldEntry.path
        // The new entry is compressed if the old one was, as the book's
        // maker chose.
        let compression: CompressionMethod = oldEntry.isCompressed ? .deflate : .none
        try writeArchive.remove(oldEntry.entry)

        try writeArchive.addEntry(
            with: storedOPFPath,
            type: .file,
            uncompressedSize: Int64(updatedData.count),
            compressionMethod: compression,
            provider: { position, size in
                let start = Int(position)
                let end = min(start + size, updatedData.count)
                return updatedData[start..<end]
            }
        )

        // Reopen and parse the prepared archive before touching the original.
        // This catches a corrupt update while the source EPUB is still intact.
        guard let preparedArchive = Archive.openedForReading(at: tempURL),
              let preparedOPF = try? extractString(archive: preparedArchive, path: opfPath) else {
            throw EPUBParserError.writeFailed("Updated archive failed validation") // l10n: no (a parser's damage reason)
        }
        _ = try parseOPF(preparedOPF, file: opfPath)

        // Hash the prepared archive while a failure still leaves the original
        // untouched; the replacement below installs these exact bytes.
        let newHash = try ContentChecksum.md5Hash(of: tempURL)
        // A power cut must not leave the book's name over bytes never written (B174).
        try SavedFile.flushAllToDisk(at: tempURL)

        // Replace in one filesystem operation. Both files are in the same
        // directory, allowing FileManager to perform an atomic swap instead of
        // exposing a window where the original path does not exist.
        let replace = replacement ?? { originalURL, preparedURL in
            _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: preparedURL)
        }
        try replace(url, tempURL)
        return newHash
    }

    /// What follows the UUID in the hidden name of the copy that
    /// `writeMetadata` prepares beside a book's file.
    private static let workingCopySuffix = ".saving.epub"

    /// Deletes those of `names`, the files beside the EPUB at `book`, that
    /// saves of it were preparing when TextMouth was stopped, if they last
    /// changed before `limit` (B182): a save may still need a newer one.
    ///
    /// Such a file can be the last good copy of a damaged book, so none goes
    /// unless every file in the book reads as its archive recorded it. The
    /// book is read whole for that, but only beside one that would go. Run
    /// this where nothing is downloaded.
    ///
    /// Before 0.6.11 such a copy had a plain name, and the sync sent it to
    /// other devices as a file of the book. Each save into a book locked in
    /// the Finder left one too, since it was locked as well. Once it is gone
    /// here, the book's next version takes it from them. A listener's own
    /// file can have such a name, so one goes only when the book holds all
    /// that is in it (`holdsAll(ofFileAt:_:)`).
    /// - Returns: The names of those deleted.
    package static func removeLeftovers(among names: [String], ofSavesOf book: URL, changedBefore limit: Date) -> [String] {
        let bookName = book.lastPathComponent, folder = book.deletingLastPathComponent()
        /// Whether `name` is the very name that a save gives its copy.
        func isWorkingCopy(_ name: String) -> Bool {
            name.hasPrefix(".") && name.hasSuffix(workingCopySuffix)
                && UUID(uuidString: String(name.dropFirst().dropLast(workingCopySuffix.count))) != nil
        }
        /// Whether the file `name` is here since before `limit`. A copy had
        /// the date of the book's file before 0.6.11, so only that of its
        /// attributes tells.
        func isOld(_ name: String) -> Bool {
            let values = try? folder.appendingPathComponent(name).resourceValues(forKeys: [.attributeModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true, let changed = values?.attributeModificationDate else { return false }
            return changed < limit
        }
        // A book can have such a name itself, imported from what a stop left.
        let old = names.filter { name in
            name != bookName && (isWorkingCopy(name) || PackageFileNames.isStrayEPUB(name, among: [bookName])) && isOld(name)
        }
        guard !old.isEmpty, let archive = try? openArchive(at: book, wholeArchive: true) else { return [] }
        let own = IndexedArchive(archive)
        let leftovers = old.filter { isWorkingCopy($0) || holdsAll(ofFileAt: folder.appendingPathComponent($0), own) }
        guard !leftovers.isEmpty, isWhole(own, at: book) else { return [] }
        return leftovers.filter { name in
            let copy = folder.appendingPathComponent(name)
            SavedFile.unlock(copy)
            return (try? FileManager.default.removeItem(at: copy)) != nil
        }
    }

    /// Whether every file that `archive`, the EPUB at `url`, records can be
    /// read, and its bytes have the checksum recorded for them. A checksum
    /// that its writer left out proves nothing, so then the answer is false.
    private static func isWhole(_ archive: IndexedArchive, at url: URL) -> Bool {
        listsAll(archive, at: url) && archive.entries.allSatisfy { entry in
            (try? ArchiveEntryReader.stream(entry, in: archive.archive) { _ in }) == entry.checksum
        }
    }

    /// Whether the listing of `archive`, the EPUB at `url`, holds every file
    /// that the archive records (`ArchiveListing`).
    private static func listsAll(_ archive: IndexedArchive, at url: URL) -> Bool {
        (try? ArchiveListing.refuseShortListing(of: archive.archive, inFileAt: url) { _, _ in EPUBParserError.invalidArchive }) != nil
    }

    /// Whether `book` holds all that is in the EPUB at `copy`
    /// (`holdsAll(of:_:)`). False for a copy that can't be listed whole.
    private static func holdsAll(ofFileAt copy: URL, _ book: IndexedArchive) -> Bool {
        guard let archive = try? openArchive(at: copy, wholeArchive: true) else { return false }
        let copied = IndexedArchive(archive)
        return listsAll(copied, at: copy) && holdsAll(of: copied, book)
    }

    /// `names`, the files of a book in the package at `package`, without the
    /// EPUBs that stopped saves left beside the book before 0.6.11 (B182).
    /// Their names tell them (`PackageFileNames.isStrayEPUB(_:among:)`). One
    /// that is in the package says more: it is no such copy if it holds
    /// another book or edition than the EPUBs beside it. Nothing is
    /// downloaded.
    package static func withoutStrays(_ names: [String], in package: URL?) -> [String] {
        names.filter { name in
            guard PackageFileNames.isStrayEPUB(name, among: names) else { return true }
            guard let package else { return false }
            return DatalessFiles.withoutDownloading {
                names.filter { PackageFileNames.isStrayEPUB(name, among: [$0]) }.allSatisfy { book in
                    isAnotherBook(package.appendingPathComponent(name), than: package.appendingPathComponent(book))
                }
            }
        }
    }

    /// Whether the EPUB at `url` can be opened and holds a file that the one
    /// at `book` doesn't hold the same (`holdsAll(of:_:)`). True as well for
    /// one that is only in the cloud, which can't be told.
    private static func isAnotherBook(_ url: URL, than book: URL) -> Bool {
        guard let archive = try? openArchive(at: url) else { return DatalessFiles.isDataless(url) }
        guard let other = try? openArchive(at: book) else { return true }
        return !holdsAll(of: IndexedArchive(archive), IndexedArchive(other))
    }

    /// Whether `book` records every file that the EPUB `copy` lists, with the
    /// same size and checksum. Only the package document, which a save of the
    /// metadata writes anew, may differ.
    private static func holdsAll(of copy: IndexedArchive, _ book: IndexedArchive) -> Bool {
        guard let container = try? extractString(archive: book, path: containerPath),
              let packageDocument = try? parseContainerForOPFPath(container).lowercased() else { return false }
        return copy.entries.allSatisfy { entry in
            if entry.path.lowercased() == packageDocument { return true }
            guard let same = book[entry.path] else { return false }
            return same.checksum == entry.checksum && same.uncompressedSize == entry.uncompressedSize
        }
    }

    /// Whether the archive records more bytes for `entry` than its whole
    /// file, `fileBytes` long, holds, in a size `Archive.remove` copies an
    /// entry by: its compressed size, which ZIPFoundation 0.9.21 copies
    /// every entry by, or its own size when it is stored, which 0.9.20
    /// copied a stored entry by. No honest entry does, and 0.9.20 copied an
    /// entry by that size without asking whether the file had ended:
    /// - past the end it went on in 16 KiB steps that read nothing. A
    ///   recorded size of 2^34 took 0.1 s on a Mac, which makes 2^44 about
    ///   two minutes and 2^62 longer than anyone waits, with the interface
    ///   stopped throughout, since the save runs on the main thread;
    /// - it added the entry's headers to the size and turned the sum into an
    ///   `Int64` behind a guard that never refused (B65), so a size near
    ///   2^63 or past it trapped.
    ///
    /// ZIPFoundation 0.9.21 (B65) refuses a size past an `Int64` itself, but
    /// its copy, in 16 KiB reads, stops only at a read that finds nothing: a
    /// size that ends within the read in which the file ends is copied on
    /// through the end without an error, so the saved book would carry the
    /// bytes after the entry, the old directory among them, and only a
    /// larger one stops the save, in an error that names no member. The
    /// refusal here stays for both, as it names the member in the sentence
    /// a damaged book gets, before a copy is made.
    ///
    /// With 0.9.20, an entry that fits stepped past the end no more times
    /// than the file has 16 KiB pieces; with 0.9.21, one that fits but runs
    /// past the end from where it starts is still copied through the end or
    /// stops the save, as above, losing nothing.
    private static func recordsMoreThanFits(_ entry: ArchiveEntry, inFileOf fileBytes: UInt64) -> Bool {
        entry.compressedSize > fileBytes || (!entry.isCompressed && entry.uncompressedSize > fileBytes)
    }

#if os(macOS)
    /// The package document `opfXML` with `metadata` in it, written out anew
    /// from Foundation's tree: the Mac's writer (`EPUBPackageWriter.rebuildingTree`).
    /// Not private, so the tests can compare it with the writer that keeps
    /// the package's bytes on every shape of package.
    static func updateOPFMetadata(opfXML: String, file: String, metadata: EPUBMetadata) throws -> String {
        let revised = try EPUBPackageEditor.editingDetails(Data(opfXML.utf8), file: file, taking: metadata, decoded: true)
        return try readingXML(String(decoding: revised, as: UTF8.self), file: file) { doc in
            // Update title
            if let titleNode = (try? doc.nodes(forXPath: "//*[local-name()='title']"))?.first {
                titleNode.stringValue = metadata.title
            }

            // Use the same credits as the byte-preserving writer (B393).
            switch try authorEdit(in: XMLElementIndex(doc), to: metadata.author) {
            case .leave:
                break
            case .replace(let credits, let text):
                for credit in credits { credit.stringValue = text }
            case .add:
                if let metadataNode = metadataElement(in: doc) {
                    metadataNode.addChild(newDublinCoreElement("creator", holding: metadata.author, for: metadataNode))
                }
            }

            // Update publisher
            if let pubNode = (try? doc.nodes(forXPath: "//*[local-name()='publisher']"))?.first {
                pubNode.stringValue = metadata.publisher
            } else if !metadata.publisher.isEmpty, let metadataNode = metadataElement(in: doc) {
                // Add publisher if it doesn't exist
                metadataNode.addChild(newDublinCoreElement("publisher", holding: metadata.publisher, for: metadataNode))
            }

            // Update date
            if let dateNode = (try? doc.nodes(forXPath: "//*[local-name()='date']"))?.first {
                dateNode.stringValue = metadata.publicationDate
            } else if !metadata.publicationDate.isEmpty, let metadataNode = metadataElement(in: doc) {
                metadataNode.addChild(newDublinCoreElement("date", holding: metadata.publicationDate, for: metadataNode))
            }

            if let series = metadata.seriesToWrite {
                apply(seriesEdits(for: series, in: XMLElementIndex(doc)), to: doc, metadata: metadataElement(in: doc))
            }

            // Indenting the tree can insert a line break into the text
            // after an inline comment in an untouched description (B406).
            return doc.xmlString(options: [])
        }
    }

    /// A new Dublin Core element named `localName` (`creator`, `publisher`,
    /// or `date`) that holds `value`, to add to `metadataNode`. It is named
    /// as the byte-keeping writer names one (`EPUBPackageEditor.newElementName(in:)`):
    /// by the prefix the package gives Dublin Core there, and with a
    /// declaration of its own when the package gives it none.
    ///
    /// It was always `dc:` and nothing more, which is no XML in a package
    /// that binds another prefix, binds `dc:` only on an inner element (OEB
    /// 1.2's `dc-metadata`), or uses no prefix: the written package then
    /// failed its own check, and the save was refused.
    private static func newDublinCoreElement(_ localName: String, holding value: String, for metadataNode: XMLElement) -> XMLElement {
        // The namespaces in force inside the metadata element, by prefix:
        // its own declarations over those of each element around it.
        var scope: [String: String] = [:]
        var current: XMLElement? = metadataNode
        while let here = current {
            for namespace in here.namespaces ?? [] where scope[namespace.name ?? ""] == nil {
                scope[namespace.name ?? ""] = namespace.stringValue ?? ""
            }
            current = here.parent as? XMLElement
        }
        let name = EPUBPackageEditor.newElementName(in: scope)
        let element = XMLElement(name: name.prefix + localName)
        if name.declaresDublinCore, let declaration = XMLNode.namespace(withName: "dc", stringValue: EPUBPackageEditor.dublinCore) as? XMLNode {
            element.addNamespace(declaration)
        }
        element.stringValue = value
        return element
    }
#endif

    // MARK: - The Author a Package Names

    /// One decision for the tree and byte writers. The same author can
    /// occur several times, in elements of different kinds (B394).
    enum AuthorEdit {
        case leave
        case replace([XMLElement], String)
        case add
    }

    /// Leave an unchanged author where the package names them (B393).
    /// Adding a creator for a name read from a meta or a contributor
    /// would hide that source's other authors on the next read. An edit
    /// of the spelling alone, including an accent's form, still counts.
    static func authorEdit(in index: XMLElementIndex, to value: String) throws -> AuthorEdit {
        let typed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let clearing = AuthorPlaceholder.isUnknownAuthor(typed)
        let refined = refinements("role", in: index)
        let credits = authorCredits(in: index, refinedRoles: refined, includingFallbacks: clearing)
        let targets: [XMLElement]
        if let first = credits.first, let name = name(of: first) {
            let read = credits.count > 1 ? NamedDetails.oneLine(name) : name
            if read.hasSameSpelling(as: typed) { return .leave }
            // Clearing just one name would promote the next one, even in a
            // lower-priority source. Renaming changes only the first name
            // and its repetitions in the source the reader used.
            let firstName = NamedDetails.oneLine(read)
            targets = clearing ? credits : credits.filter { NamedDetails.oneLine($0.stringValue ?? "") == firstName }
        } else {
            guard !clearing else { return .leave }
            // Never fill an empty illustrator's or narrator's credit.
            let creators = index.elements(named: "creator")
            guard let empty = creators.first(where: { hasRole("aut", $0, refinedRoles: refined) })
                    ?? creators.first(where: { roles(of: $0, refinedRoles: refined).isEmpty }) else { return .add }
            targets = [empty]
        }

        // Refuse the whole save before changing a name shared with another
        // role (such as author and narrator) or replacing nested metadata.
        for target in targets {
            guard roles(of: target, refinedRoles: refined, includingAllRoles: true).allSatisfy({ $0 == "aut" }),
                  refinedID(of: target) == nil, !(target.children ?? []).contains(where: { $0 is XMLElement }) else {
                throw EPUBParserError.sharedAuthorCredit
            }
        }
        return .replace(targets, clearing ? AuthorPlaceholder.unknownAuthor : value)
    }

    /// The first author, also the name the existing single-field editor
    /// reads and writes. Use the caller's element index when available.
    package static func authorName(in doc: XMLDocument, index: XMLElementIndex? = nil) -> String? {
        authorNames(in: index ?? XMLElementIndex(doc)).first
    }

    /// All the names in the first source that names anyone (B390).
    /// Fallbacks can repeat the same author in other forms, so they never
    /// extend a higher-priority list.
    ///
    /// Most packages name the author in a `dc:creator` element, read first
    /// (`creatorElement(in:refinedRoles:)`). Packages written by some EPUB
    /// 3 converters name the author only in a
    /// `<meta property="dcterms:creator">` element, the generic form EPUB
    /// 3.0 allowed for every Dublin Core term, read next: on October 7,
    /// 2026, 150 of the 729 EPUBs in the user's library named their author
    /// that way alone, and every one was listed under an unknown author. A
    /// `dc:contributor` with the author role is read last. Every name is
    /// read by `name(of:)`, so an element holding only the placeholder
    /// "Unknown", which calibre writes for a book with no author, names no
    /// one, and the next place is read.
    static func authorNames(in index: XMLElementIndex) -> [String] {
        let names = authorCredits(in: index, refinedRoles: refinements("role", in: index)).compactMap(name(of:))
        // Keep a single name exactly as older imports read it. With a
        // list, the author field and the first entry must always agree.
        return names.count > 1 ? NamedDetails.names(names) : names
    }

    /// The elements the reader and both writers use. The first source
    /// naming anyone wins, unless every source is needed for a clear.
    static func authorCredits(
        in index: XMLElementIndex, refinedRoles roles: [String: [String]], includingFallbacks: Bool = false
    ) -> [XMLElement] {
        let creators = authorCreators(in: index, refinedRoles: roles, allowOtherRoles: false)
        if !includingFallbacks && !creators.isEmpty { return creators }

        let termSlots = index.elements(named: "meta").filter {
            $0.attribute(forName: "property")?.stringValue == "dcterms:creator"
        }
        let terms = termSlots.filter { name(of: $0) != nil }
        if !includingFallbacks && !terms.isEmpty { return terms }
        let contributorSlots = index.elements(named: "contributor").filter {
            hasRole("aut", $0, refinedRoles: roles)
        }
        let credits = creators + terms + contributorSlots.filter { name(of: $0) != nil }
        if !credits.isEmpty { return credits }

        // An illustrator is a last resort only when no source has an
        // author. Leave a cleared author blank on the next read (B402).
        if (termSlots + contributorSlots).contains(where: {
            $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) == AuthorPlaceholder.unknownAuthor
        }) { return [] }
        return authorCreators(in: index, refinedRoles: roles, allowOtherRoles: true)
    }

    /// The `dc:creator` element of `doc` that names the author, when one
    /// names anyone: the first with the author role, or else the first
    /// naming anyone, so a package listing its illustrator before its author
    /// names the author. One with the narrator's role alone comes last
    /// (FR114). An edit of the author is written into this element
    /// (`updateOPFMetadata`). `refinedRoles` are the roles `doc`'s meta
    /// elements give (`refinements(_:in:)`), read here when not given.
    package static func creatorElement(
        in doc: XMLDocument, refinedRoles: [String: [String]]? = nil, index: XMLElementIndex? = nil
    ) -> XMLElement? {
        let index = index ?? XMLElementIndex(doc)
        return authorCreators(in: index, refinedRoles: refinedRoles ?? refinements("role", in: index)).first
    }

    /// Prefer an explicit author, then an unqualified creator. Only fall
    /// back to another role if there are no author slots to read. Take all
    /// other authors and unqualified creators in document order, leaving
    /// out people credited only as translators, narrators or illustrators.
    private static func authorCreators(
        in index: XMLElementIndex, refinedRoles: [String: [String]], allowOtherRoles: Bool = true
    ) -> [XMLElement] {
        let creators = index.elements(named: "creator")
        let named = creators.filter { name(of: $0) != nil }
        // Once the author slots say Unknown, an illustrator or narrator
        // left beside them must not become the author. Still try the meta
        // and contributor sources, and keep the historical fallback for
        // a package whose only creator has another role (B394).
        func authorSlot(_ creator: XMLElement) -> Bool {
            let credits = roles(of: creator, refinedRoles: refinedRoles)
            return credits.isEmpty || credits.contains("aut")
        }
        if !named.contains(where: authorSlot) {
            guard allowOtherRoles, !creators.contains(where: {
                $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) == AuthorPlaceholder.unknownAuthor && authorSlot($0)
            }) else { return [] }
        }
        guard let first = named.first(where: { hasRole("aut", $0, refinedRoles: refinedRoles) })
                ?? named.first(where: authorSlot)
                ?? named.first(where: { !hasRole("nrt", $0, refinedRoles: refinedRoles) }) ?? named.first else { return [] }
        let others = named.filter { $0 !== first && authorSlot($0) }
        return [first] + others
    }

    /// The name `element` holds: its text without the spaces and line
    /// breaks around it, or nil when it holds none, or only the placeholder
    /// `AuthorPlaceholder.unknownAuthor`.
    static func name(of element: XMLElement) -> String? {
        let text = (element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AuthorPlaceholder.isUnknownAuthor(text) ? nil : text
    }

    /// Whether `element` has the role `role`, a MARC relator such as `aut`
    /// for an author, in its `opf:role` attribute (EPUB 2) or in a meta
    /// element refining it (EPUB 3, `refinedRoles`), where one person may
    /// have several roles.
    static func hasRole(_ role: String, _ element: XMLElement, refinedRoles: [String: [String]]) -> Bool {
        roles(of: element, refinedRoles: refinedRoles).contains(role)
    }

    /// Read the direct role in preference to refinements, as before. For
    /// write safety also check roles that the direct one would hide, such
    /// as an EPUB 3 narrator refinement beside an EPUB 2 author attribute.
    static func roles(
        of element: XMLElement, refinedRoles: [String: [String]], includingAllRoles: Bool = false, preservingCase: Bool = false
    ) -> [String] {
        let prefixed = element.attribute(forName: "opf:role")?.stringValue
        let plain = element.attribute(forName: "role")?.stringValue
        let roles: [String]
        if !includingAllRoles, let written = prefixed ?? plain {
            roles = [written]
        } else {
            let refined = element.attribute(forName: "id")?.stringValue.flatMap { refinedRoles[$0] } ?? []
            roles = [prefixed, plain].compactMap { $0 } + refined
        }
        let trimmed = roles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return preservingCase ? trimmed : trimmed.map { $0.lowercased() }
    }

    /// What the EPUB 3 meta elements of a package say of other elements
    /// under `property`, by the ID of the element each refines, in document
    /// order: `<meta refines="#aut" property="role"
    /// scheme="marc:relators">aut</meta>` gives the element with the ID
    /// `aut` the `role` `aut`.
    static func refinements(_ property: String, in index: XMLElementIndex) -> [String: [String]] {
        var values: [String: [String]] = [:]
        // `//*[local-name()='meta'][@refines][@property='…']`
        for meta in index.elements(named: "meta") where meta.attribute(forName: "property")?.stringValue == property {
            guard let refined = refinedID(of: meta), let value = meta.stringValue else { continue }
            values[refined, default: []].append(value)
        }
        return values
    }

    /// The ID of the element that `element`, a `meta` or a `link`, refines;
    /// nil when it speaks of the book itself.
    static func refinedID(of element: XMLElement) -> String? {
        guard let refines = element.attribute(forName: "refines")?.stringValue else { return nil }
        return refines.hasPrefix("#") ? String(refines.dropFirst()) : refines
    }

    /// The package's metadata element, which holds every Dublin Core
    /// element, or nil in a package document without one.
    private static func metadataElement(in doc: XMLDocument) -> XMLElement? {
        elements(in: doc, matching: "//*[local-name()='metadata']").first
    }

    /// The elements `path` names in `doc`, in document order; none when the
    /// path cannot be evaluated.
    private static func elements(in doc: XMLDocument, matching path: String) -> [XMLElement] {
        ((try? doc.nodes(forXPath: path)) ?? []).compactMap { $0 as? XMLElement }
    }

    // MARK: - Reading XML

    /// Read `xml`, one of the book's XML files (its container, package
    /// document, or NCX), as an XML document, and return what `body` makes
    /// of it. Every XML file of an EPUB is read here.
    ///
    /// External entities are never loaded (U01). By default XMLDocument
    /// loads every entity a `SYSTEM "file:///…"` declaration names on this
    /// Mac, so a crafted EPUB could put a local file's text into its title,
    /// author, or headings, from there into the library, and on Edit
    /// Metadata into the EPUB itself. Such an entity reads as nothing, as
    /// in the app's other XML readers (the feed and OPML readers).
    ///
    /// The document lasts only while `body` runs: then its tree is taken
    /// apart (`XMLDocument.takeApart()`), so `body` finishes all its work with the
    /// document, a write of it back into the book included, and returns
    /// none of its nodes.
    ///
    /// A file nested more than `PortableXMLDocument.maximumDepth` deep is
    /// refused on both apps (B300). Foundation builds its tree, but gives an
    /// element's text (`stringValue`) and writes a tree (`xmlString`, for
    /// Edit Metadata) by one call inside another for each level, of 48 and
    /// 144 bytes in macOS 27.2: a title that holds 11,000 elements, one in
    /// another, takes more than a worker thread's stack.
    /// - Parameters:
    ///   - xml: The file's text.
    ///   - file: The file's path inside the book, which a refusal names.
    /// - Throws: `EPUBParserError.damagedFile` for a tag with more attributes
    ///   than `XMLInputGuard` allows, XMLDocument's error when `xml` is not
    ///   well-formed, `PortableXMLError.tooDeep`, or what `body` throws.
    package static func readingXML<Result>(
        _ xml: String, file: String, _ body: (XMLDocument) throws -> Result
    ) throws -> Result {
        // A tag the XML parser would take too long over is refused as damage
        // before the parser reads it, and entities of its own or an encoding
        // the guard cannot read in the sentence for those (`XMLInputGuard`).
        // The text is decoded already, so its declared encoding is only read
        // for its name.
        if let problem = XMLInputGuard.problem(with: Data(xml.utf8), isDecodedText: true) {
            if problem == .tooManyAttributes {
                throw EPUBParserError.damagedFile(file: file, reason: XMLInputGuard.tooManyAttributesProblem)
            }
            throw EPUBParserError.unsafeFile(file: file, problem: problem)
        }
        let document = try XMLDocument(xmlString: withoutDeclaredEncoding(xml), options: [.nodeLoadExternalEntitiesNever])
        defer { document.takeApart() }
#if os(macOS)
        // The iPhone's tree refuses it while it is built.
        guard !document.nestsDeeper(than: PortableXMLDocument.maximumDepth) else { throw PortableXMLError.tooDeep }
#endif
        return try body(document)
    }

    /// `xml`, a file's decoded text, without the encoding its XML
    /// declaration names. Foundation reads the text once more in that
    /// encoding: a package that named ISO-8859-1 read "Häfen" as "HÃ¤fen",
    /// and the Mac's writer, which writes UTF-8 and the name it read, put
    /// every such letter into the book's file garbled.
    private static func withoutDeclaredEncoding(_ xml: String) -> String {
        guard let found = xml.prefixMatch(of: /\u{FEFF}?<\?xml[^>]*?(\s+encoding\s*=\s*(?:"[^"]*"|'[^']*'))/) else { return xml }
        var text = xml
        text.removeSubrange(found.output.1.startIndex..<found.output.1.endIndex)
        return text
    }

    // MARK: - Container Parsing (shared with MarkdownCacheService)

    package static func parseContainerForOPFPath(_ xml: String) throws -> String {
        try readingXML(xml, file: containerPath) { doc in
            guard let element = XMLElementIndex(doc).elements(named: "rootfile").first,
                  let fullPath = element.attribute(forName: "full-path")?.stringValue else {
                throw EPUBParserError.missingOPF
            }
            return fullPath
        }
    }

    // MARK: - OPF Parsing (shared with MarkdownCacheService)

    package struct OPFData {
        package var title: String
        package var author: String
        /// Several authors in the same order as Book Settings reads them.
        package var authors: [String]? = nil
        package var manifest: [String: ManifestItem]  // id -> item
        package var spineItemRefs: [String]  // ordered manifest IDs
        /// A contents or page link to an item replaced in the reading
        /// order now leads to its chosen document, by archive path.
        var fallbackPaths: [String: String] = [:]
        /// The overlay IDs of replaced spine entries. Two entries may
        /// share a text alternative but have different recordings (B492).
        var originalOverlays: [Int: String] = [:]
        /// Positions of entries whose alternative is read elsewhere: at
        /// its own place in the spine, or for an earlier entry (B442).
        var repeatedAlternatives = IndexSet()
        /// Positions marked linear="no". The same document may occur more
        /// than once, with a different place in the reading order each time.
        package var supplementaryItems = IndexSet()
        package var spineTOCID: String? = nil
        package var guideTOCHrefs: [String] = []
    }

    /// The manifest attribute that names an item's Media Overlay.
    private static let mediaOverlayAttribute = "media-overlay"

    package struct ManifestItem {
        package var href: String
        package var mediaType: String
        package var properties: String = ""
        /// The ID of the item's Media Overlay, the SMIL file that reads it
        /// aloud (EPUB 3.3, 9.3.5.1); empty for an item without one (FMT46).
        package var mediaOverlay: String = ""
        /// The manifest ID of the next alternative for this item (B442).
        var fallback: String?
    }

    /// - Parameter file: The package document's path inside the book, which a
    ///   refusal of it names.
    package static func parseOPF(_ xml: String, file: String = "package document") throws -> OPFData { // l10n: no (a stand-in file name inside a parser's damage reason)
        try readingXML(xml, file: file) { doc in
            // One walk of the document finds every element asked for below.
            let index = XMLElementIndex(doc)

            // Metadata
            let title = index.elements(named: "title").first?.stringValue ?? "Untitled" // l10n: no (stored id: the placeholder title a book is saved with, question 9)

            let authors = authorNames(in: index)

            // Manifest
            var manifest: [String: ManifestItem] = [:]
            for element in index.elements(named: "item") {
                guard let id = element.attribute(forName: "id")?.stringValue,
                      let href = element.attribute(forName: "href")?.stringValue,
                      let mediaType = element.attribute(forName: "media-type")?.stringValue else {
                    continue
                }
                // An empty attribute names no alternative to look for.
                let fallback = element.attribute(forName: "fallback")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                manifest[id] = ManifestItem(
                    href: href, mediaType: mediaType,
                    properties: element.attribute(forName: "properties")?.stringValue ?? "",
                    mediaOverlay: element.attribute(forName: mediaOverlayAttribute)?.stringValue ?? "",
                    fallback: fallback?.isEmpty == true ? nil : fallback
                )
            }

            // Spine
            var spineItemRefs: [String] = []
            var supplementaryItems = IndexSet()
            for element in index.elements(named: "itemref") {
                guard let id = element.attribute(forName: "idref")?.stringValue else { continue }
                if element.attribute(forName: "linear")?.stringValue == "no" {
                    supplementaryItems.insert(spineItemRefs.count)
                }
                spineItemRefs.append(id)
            }

            guard !spineItemRefs.isEmpty else {
                throw EPUBParserError.missingSpine
            }

            // Preserve the declared NCX and legacy visible-TOC references rather
            // than choosing navigation files by dictionary iteration order.
            let spine = index.elements(named: "spine").first
            let guideReferences = index.elements(named: "reference", insideParentNamed: "guide")
            let guideTOCHrefs = guideReferences.compactMap { element -> String? in
                guard element.attribute(forName: "type")?.stringValue == "toc" else { return nil }
                return element.attribute(forName: "href")?.stringValue
            }
            return OPFData(
                title: title,
                author: authors.first ?? AuthorPlaceholder.unknownAuthor,
                authors: authors.count > 1 ? authors : nil,
                manifest: manifest,
                spineItemRefs: spineItemRefs,
                supplementaryItems: supplementaryItems,
                spineTOCID: spine?.attribute(forName: "toc")?.stringValue,
                guideTOCHrefs: guideTOCHrefs
            )
        }
    }

    // MARK: - Chapter HTML Parsing

    /// Convert one EPUB spine document using the same navigation filtering as full parsing.
    package static func parseChapterHTML(_ html: String) throws -> Chapter {
        // Markdown records heading offsets during extraction, so an earlier
        // body occurrence of the label cannot steal the heading's position.
        let markdown = try HTMLToMarkdownConverter.convert(html, stripDuplicateNavigation: true)
        return try MarkdownDocParser.parseChapter(markdown: markdown, title: "")
    }

    // MARK: - ZIP Helpers (shared with MarkdownCacheService)

    /// The text of the archive member at `path`.
    /// - Throws: `EPUBParserError.missingContainer` or `.invalidOPF` when no
    ///   member is at `path`, and `.damagedFile` when it cannot be decoded.
    package static func extractString(archive: Archive, path: String) throws -> String {
        try extractString(entry: archive.file(at: path), at: path, in: archive)
    }

    /// The text of the member at `path` of an archive whose entries are
    /// indexed, found in its index (see `extractString(archive:path:)`).
    package static func extractString(archive: IndexedArchive, path: String) throws -> String {
        try extractString(entry: archive.file(at: path), at: path, in: archive.archive)
    }

    /// The text of `entry`, the member at `path` of `archive`, or nil when
    /// the archive has no member there.
    private static func extractString(entry: ArchiveEntry?, at path: String, in archive: Archive) throws -> String {
        guard let entry else {
            if path == containerPath {
                throw EPUBParserError.missingContainer
            }
            throw EPUBParserError.invalidOPF
        }
        return try text(of: entry, in: archive)
    }

    /// The text of the archive member `entry`, decoded as UTF-8, or as ISO
    /// Latin 1 when it is not valid UTF-8.
    ///
    /// The member is read through the shared `ArchiveEntryReader`, so one
    /// larger than the most TextMouth reads from a file is refused rather
    /// than read whole into memory (TODO I05).
    /// - Throws: `EPUBParserError.damagedFile` naming the member when its
    ///   data cannot be decompressed, does not match its checksum, or holds
    ///   more than `ArchiveEntryLimits.current` allows or than the archive
    ///   records for it.
    package static func text(of entry: ArchiveEntry, in archive: Archive) throws -> String {
        TextFileDecoder.markupText(try data(of: entry, in: archive))
    }

    /// The bytes of the archive member `entry`, read and checked as
    /// `text(of:in:)` says, for a caller that keeps them as they are (the
    /// package editor, FR90).
    package static func data(of entry: ArchiveEntry, in archive: Archive) throws -> Data {
        let reason: String
        do {
            // The package guard admitted the book by the sizes its archive
            // records (`PackageGuard`), so no member is read past its own.
            let (data, checksum) = try ArchiveEntryReader.read(entry, in: archive, holdingToDeclaredSize: true)
            guard entry.matches(checksum) else { throw Archive.ArchiveError.invalidCRC32 }
            return data
        } catch let overflow as ArchiveEntryOverflow {
            reason = overflow.reason
        } catch {
            reason = ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: "EPUB_ZIP_ERROR")
        }
        throw EPUBParserError.damagedFile(file: entry.path, reason: reason)
    }
}

// MARK: - Measuring and Releasing an XML Tree

extension XMLDocument {
#if os(macOS)
    /// Whether elements nest more than `limit` deep, the root being the
    /// first level. It goes down level by level, without recursion.
    fileprivate func nestsDeeper(than limit: Int) -> Bool {
        var level = rootElement().map { [$0] } ?? []
        for _ in 0..<limit {
            level = level.flatMap { ($0.children ?? []).compactMap { $0 as? XMLElement } }
            if level.isEmpty { return false }
        }
        return true
    }
#endif

    /// Take the tree apart, deepest nodes first, so that releasing it never
    /// recurses; call it when the document is done with, as every reader of
    /// an `XMLDocument` does. Foundation releases a tree one nested call per
    /// level, about 280 bytes of stack each: an XML file nested 2,000 levels
    /// deep, which XMLDocument reads without complaint, overflowed the
    /// 512 KiB stack of the worker thread an import runs on when it was
    /// released, ending TextMouth.
    ///
    /// Every node is gathered with an explicit stack, parents before their
    /// children; in the reverse of that order each element comes after all
    /// of its descendants, so emptying the elements in that order leaves
    /// none holding another by the time the nodes are released.
    package func takeApart() {
        var nodes: [XMLNode] = []
        var stack: [XMLNode] = [self]
        while let node = stack.popLast() {
            nodes.append(node)
            stack += node.children ?? []
        }
        for node in nodes.reversed() {
            (node as? XMLElement)?.setChildren(nil)
        }
    }
}
