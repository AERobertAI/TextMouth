import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Error Types

/// Errors that can occur when parsing a DOCX file
package enum DOCXParserError: LocalizedError, LogDescribing {
    case fileNotFound(String)
    case invalidArchive
    case missingEntry(String)
    /// A part of the package is damaged: its markup breaks off or is not
    /// well-formed, so reading on would silently yield a partial document,
    /// or it holds more than TextMouth reads from one file. `file` is the
    /// part's path inside the package; `reason` completes the sentence "The
    /// file is damaged or incomplete: …".
    case malformedXML(file: String, reason: String)
    /// The ZIP's own checksum disagrees, even if the XML still parses.
    case wrongChecksum(file: String, reason: String)
    /// A part TextMouth will not read although it is not damaged: it defines
    /// entities of its own, or is written in an encoding the guard cannot see
    /// through (`XMLInputGuard`). `file` is the part's path inside the package.
    case unsafeXML(file: String, problem: XMLInputGuard.Problem)

    package var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            // Translators: Word (.docx) import error. %@: file path.
            return InterfaceText.line("docxParserError.fileNotFound", "DOCX file not found at: \(path)")
        case .invalidArchive:
            // Translators: Word (.docx) import error (ZIP archive couldn't open).
            return InterfaceText.line("docxParserError.invalidArchive", "The DOCX file could not be opened as a ZIP archive.")
        case .missingEntry(let path):
            // Translators: Word (.docx) import error. %@: missing internal file path.
            return InterfaceText.line("docxParserError.missingEntry", "The DOCX file is missing required entry: \(path)")
        case .malformedXML(let file, let reason), .wrongChecksum(let file, let reason):
            return PackageDamage.message(file: file, reason: reason, container: .document)
        case .unsafeXML(let file, let problem):
            return XMLInputGuard.refusalSentence(for: problem, file: file, in: .document)
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .fileNotFound(let path): return "DOCX file not found at: \(path)" // l10n: no (debug log)
        case .invalidArchive: return "The DOCX file could not be opened as a ZIP archive." // l10n: no (debug log)
        case .missingEntry(let path): return "The DOCX file is missing required entry: \(path)" // l10n: no (debug log)
        case .malformedXML(let file, let reason), .wrongChecksum(let file, let reason):
            return PackageDamage.logMessage(file: file, reason: reason, container: .document)
        case .unsafeXML(let file, let problem):
            return XMLInputGuard.logRefusalSentence(for: problem, file: file, in: .document) ?? ""
        }
    }

    /// Optional parts can recover from broken markup. A checksum failure
    /// during import must reach the listener even for those parts (FU86).
    func refuseWrongChecksum() throws {
        if case .wrongChecksum = self { throw self }
    }
}

// MARK: - DOCX Parser

/// Parses .docx files (Office Open XML) by extracting and converting the XML content
/// to Markdown. A .docx file is a ZIP archive. Its relationships name
/// the main story and the parts that supply its notes and formatting.
package enum DOCXParser {

    /// Conventional paths for packages that omit a relationship.
    package enum Part {
        /// The document's text: paragraphs, runs, tables, and hyperlinks.
        package static let document = "word/document.xml"
        /// Paragraph style definitions, which mark headings and list styles.
        package static let styles = "word/styles.xml"
        /// List definitions, which say whether each list is bulleted or numbered.
        package static let numbering = "word/numbering.xml"
        /// The fonts' declared character sets, which say how a symbol is read.
        package static let fontTable = "word/fontTable.xml"
        /// The document's relationships, which hold its hyperlink targets.
        package static let documentRelationships = "word/_rels/document.xml.rels"
        /// Core properties: the document's title and author.
        package static let coreProperties = "docProps/core.xml"
        /// The document's footnotes, read after its text.
        package static let footnotes = "word/footnotes.xml"
        /// The document's endnotes, read after its footnotes.
        package static let endnotes = "word/endnotes.xml"
        /// The comments on the document's words, read last when they are read.
        package static let comments = "word/comments.xml"
        /// The document's settings, which say whether its even pages have
        /// headers and footers of their own.
        package static let settings = "word/settings.xml"
    }

    /// The same paths for reading text, locating pictures and checking
    /// a book already in the library for tables and equations.
    struct Parts {
        let links: OfficeRelationships
        var document: String { links.source }
        static let notes = [Part.footnotes, Part.endnotes, Part.comments]
        var stories: [String] { [document] + Self.notes.compactMap(path) }

        /// Both links are relative to the part that owns them. An external
        /// or out-of-package target never supplies the story.
        init(read: (String) throws -> Data?) throws {
            let root = try OfficeRelationships(of: "", data: read(OfficePartPaths.relationshipsPath(ofPartAt: "")))
            guard let main = root.firstPart(ofKind: "/officeDocument", otherwise: Part.document) else {
                throw Self.brokenLink(from: "")
            }
            links = try OfficeRelationships(of: main, data: read(OfficePartPaths.relationshipsPath(ofPartAt: main)))
        }

        /// A secondary reader already has the open package.
        init(in package: ODTDocumentReader.Package) throws {
            try self.init { try package.part($0) }
        }

        /// A full reading uses Word's index and its own entry limits.
        init(in archive: IndexedArchive) throws {
            try self.init { try extractOptionalData(from: archive, path: $0) }
        }

        /// Word's relationships for notes, settings and styles end in
        /// the conventional filename without its .xml extension.
        func path(_ conventional: String) -> String? {
            let name = (conventional as NSString).lastPathComponent
            let kind = (name as NSString).deletingPathExtension
            return links.firstPart(ofKind: "/" + kind, otherwise: conventional)
        }

        /// Report the link's own file, never an address outside the ZIP.
        static func brokenLink(from source: String) -> DOCXParserError {
            .malformedXML(file: OfficePartPaths.relationshipsPath(ofPartAt: source), reason: OfficeRelationships.missingTarget)
        }
    }

    /// An installed book can have lost a renamed part without a trace
    /// in its text. Check the two relationship lists once. Absent parts
    /// give no reason to replace the text that is already in the library.
    package static func usesRenamedParts(at file: URL) -> Bool {
        guard let archive = try? openArchive(at: file), let parts = try? Parts(in: archive),
              archive[parts.document] != nil else { return false }
        if parts.document != Part.document { return true }
        return (Parts.notes + [Part.styles, Part.numbering, Part.fontTable, Part.settings]).contains { conventional in
            guard let actual = parts.path(conventional), actual != conventional else { return false }
            return archive[actual] != nil
        }
    }

    /// Parse a DOCX file into DocumentContent for reading/playback
    package static func parse(url: URL) throws -> DocumentContent {
        // This parse reads no page markers (its Markdown goes to the plain
        // `MarkdownDocParser.parse`), so none are written (PG07).
        let markdown = try extractMarkdown(from: url, includesPages: false, keepsLineBreaks: true)
        let title = url.deletingPathExtension().lastPathComponent
        let metadata = try readMetadata(from: url)

        // Parse the generated Markdown using the shared Markdown parser
        // A title or author the core properties leave empty is not a name:
        // the file's name and the unknown author stand, as for a document
        // with no core properties at all.
        let docTitle = metadata?.namedTitle ?? title
        let docAuthor = metadata?.namedAuthor ?? AuthorPlaceholder.unknownAuthor

        // A reading that reads tables with commas (B26) reads the Markdown
        // tables the conversion keeps so, as the book's content.md does.
        let content = try MarkdownDocParser.parse(
            markdown: markdown, title: docTitle, tables: TableExtraction.current?.lines()
        )
        return DocumentContent(
            title: docTitle,
            author: docAuthor,
            chapters: content.chapters
        )
    }

    /// Extract Markdown text from a DOCX file. This is the main conversion entry point
    /// used by MarkdownCacheService for generating the content.md cache.
    /// - Parameter includesPages: whether page markers are written where each
    ///   page begins (PG07); false writes what cache format 3.0.7 wrote, byte for byte.
    /// - Parameter keepsLineBreaks: whether a line break inside a paragraph
    ///   stays one, as it does where pages are included unless this says
    ///   otherwise; false writes the plain line feed of cache format 3.0.7.
    /// - Parameter reportIncompleteContent: receives a diagnostic when the
    ///   document's text part broke off after some of its text was read.
    ///   That text stays in the result; the diagnostic never enters it. The
    ///   default writes the diagnostic to the console and the debug log.
    /// - Throws: `DOCXParserError.malformedXML` naming the part when the
    ///   styles, numbering, or relationships part is present but damaged,
    ///   since reading on would silently turn headings into plain paragraphs,
    ///   numbered steps into bullets, or links into bare text; or when the
    ///   text part is damaged before any of its text. Broken notes markup
    ///   is reported and its notes left out. `DOCXParserError.wrongChecksum`
    ///   stops an import for any text part, including notes and margins.
    ///   `ImportCancelled` when the import running it is cancelled.
    package static func extractMarkdown(
        from url: URL,
        includesPages: Bool = true,
        keepsLineBreaks: Bool? = nil,
        reportIncompleteContent: (DOCXParserError) -> Void = DOCXParser.logIncompleteContent
    ) throws -> String {
        let archive = try openArchive(at: url)
        let keepsLineBreaks = keepsLineBreaks ?? includesPages

        // Parse styles first so we can identify heading paragraph styles
        try ImportCancellation.throwIfCancelled()
        let parts = try Parts(in: archive)
        var styles = try parseStyles(from: archive, parts: parts)
        styles.fonts = try parseFontTable(from: archive, parts: parts)

        // Parse numbering definitions for bullet and numbered lists
        try ImportCancellation.throwIfCancelled()
        let numbering = try parseNumbering(from: archive, parts: parts)

        // Read the main document content. Its raw bytes go to the parser,
        // which honors the declared encoding and reports any invalid byte.
        try ImportCancellation.throwIfCancelled()
        let documentXML = try extractData(from: archive, path: parts.document)

        // The headers and footers, when the listener asks for them (DR16)
        let reading = MarginReading.current
        var margins: [[MarginText]] = []
        if reading.readsHeadersAndFooters {
            var reader = DOCXMarginReader(
                part: { try extractOptionalData(from: archive, path: $0, limit: $1) },
                lines: { [styles] data, path in
                    try DOCXToMarkdownConverter(
                        data: data, file: path, styles: styles, numbering: numbering, relationships: [:], readsMargin: true
                    ).marginLines()
                }
            )
            let sections = try DOCXSections.read(from: documentXML, file: parts.document)
            margins = try reader.margins(of: sections.sections, settings: parts.path(Part.settings), resolve: parts.links.part(for:))
            reader.damage.forEach(reportIncompleteContent)
        }

        let conversion = try DOCXToMarkdownConverter(
            data: documentXML,
            file: parts.document,
            styles: styles,
            numbering: numbering,
            relationships: parts.links.targets,
            includesPages: includesPages,
            keepsLineBreaks: keepsLineBreaks,
            margins: margins
        ).convert()
        if let diagnostic = conversion.diagnostic {
            reportIncompleteContent(diagnostic)
        }

        // The footnotes and then the endnotes follow the text, each in the
        // order its part keeps them (a Word document reads them the same way),
        // those a read reference points to, and last, when the listener asks
        // for them (DR15), the comments on the text and on its notes. A notes
        // part with damaged markup or too many bytes loses its notes and
        // is reported. A wrong ZIP checksum stops the import.
        var markdown = conversion.markdown
        let references = conversion.references
        var comments = references.comments
        for kind in Parts.notes where kind != Part.comments || reading.readsComments {
            let ids = switch kind {
            case Part.footnotes: references.footnotes
            case Part.endnotes: references.endnotes
            default: comments
            }
            try ImportCancellation.throwIfCancelled()
            guard let notesPart = parts.path(kind) else {
                if !ids.isEmpty { reportIncompleteContent(Parts.brokenLink(from: parts.document)) }
                continue
            }
            do {
                let notes = try convertNotes(
                    from: archive, at: notesPart, ids: ids, referenceStyles: references.runStyles,
                    styles: styles, numbering: numbering, keepsLineBreaks: keepsLineBreaks
                )
                if notes == nil, !ids.isEmpty {
                    reportIncompleteContent(.missingEntry(notesPart))
                } else if let diagnostic = notes?.diagnostic {
                    reportIncompleteContent(diagnostic)
                }
                if let ofNotes = notes?.references.comments { comments.formUnion(ofNotes) }
                if let notesMarkdown = notes?.markdown, !notesMarkdown.isEmpty {
                    markdown = markdown.isEmpty ? notesMarkdown : markdown + "\n\n" + notesMarkdown
                }
            } catch let cancelled as ImportCancelled {
                throw cancelled
            } catch let damage as DOCXParserError {
                try damage.refuseWrongChecksum()
                reportIncompleteContent(damage)
            } catch {
                reportIncompleteContent(.malformedXML(file: notesPart, reason: "it could not be unpacked")) // l10n: no (a parser's damage reason)
            }
        }
        return markdown
    }

    /// The notes part at `path` as Markdown, or nil when the package has no
    /// such part. The part goes through the same conversion as the text, with
    /// these differences: no page begins in it, its text is never a heading,
    /// only the notes `ids` lists are read (those a read reference points to),
    /// the notes that are only separators are left out, the marks that stand
    /// for the notes' numbers (`w:footnoteRef`, `w:endnoteRef`, and a custom
    /// mark in the style `referenceStyles` names) are not read, and a link in
    /// it keeps its label alone (its targets are in a part of their own, not
    /// read). The part is held to the size limit every part is.
    /// - Throws: `DOCXParserError.malformedXML` naming the part when it holds
    ///   more than `ArchiveEntryLimits.current` allows, or is damaged before
    ///   any of its text.
    private static func convertNotes(
        from archive: IndexedArchive,
        at path: String,
        ids: Set<String>,
        referenceStyles: Set<String>,
        styles: DOCXStyles,
        numbering: DOCXNumbering,
        keepsLineBreaks: Bool
    ) throws -> DOCXConversion? {
        guard let data = try extractOptionalData(from: archive, path: path) else { return nil }
        return try DOCXToMarkdownConverter(
            data: data,
            file: path,
            styles: styles,
            numbering: numbering,
            relationships: [:],
            includesPages: false,
            keepsLineBreaks: keepsLineBreaks,
            readsNotes: true,
            noteIDs: ids,
            referenceStyles: referenceStyles
        ).convert()
    }

    /// Give the cache the same recovered words as a direct reading, with
    /// enough information to warn on Add and keep an earlier copy on Reload.
    package static func extract(from url: URL, includesPages: Bool) throws -> (markdown: String, report: ExtractionReport) {
        var report = ExtractionReport()
        let markdown = try extractMarkdown(from: url, includesPages: includesPages) { problem in
            logIncompleteContent(problem)
            report.noteDocumentProblem(problem)
        }
        return (markdown, report)
    }

    /// Keep each diagnostic in the log, including later damaged parts.
    package static func logIncompleteContent(_ diagnostic: DOCXParserError) {
        PackageDamage.log(diagnostic, tag: "DOCX_INCOMPLETE_CONTENT")
    }

    /// Read basic metadata (title, author) from the DOCX core properties.
    /// - Parameter reportDamagedMetadata: receives the error when the core
    ///   properties part is present but damaged. Its metadata is then not
    ///   used at all, so the document keeps its file name as its title: a
    ///   damaged part never fails an import. The default writes the error
    ///   to the console and the debug log.
    /// - Returns: nil when the file cannot be opened, has no core properties,
    ///   or has damaged ones.
    package static func readMetadata(
        from url: URL,
        reportDamagedMetadata: (DOCXParserError) -> Void = DOCXParser.logDamagedMetadata
    ) throws -> DOCXMetadata? {
        // Missing or unreadable properties leave the defaults. Cancel while
        // checking the archive must still stop the import before the copy.
        guard let archive = try ImportCancellation.attempt({ try openArchive(at: url) }) else { return nil }

        // Core properties live in docProps/core.xml
        guard let coreData = try? extractData(from: archive, path: Part.coreProperties) else {
            return nil
        }

        do {
            return try DOCXMetadataParser(data: coreData, file: Part.coreProperties).parse()
        } catch let damage as DOCXParserError {
            reportDamagedMetadata(damage)
            return nil
        }
    }

    /// Default report for damaged core properties: one line in the console
    /// and in the debug log. The document is read under its file name.
    package static func logDamagedMetadata(_ damage: DOCXParserError) {
        PackageDamage.log(damage, tag: "DOCX_DAMAGED_METADATA")
    }

    /// Read style semantics using the same archive path as full conversion.
    /// Exposed internally so regression tests validate the production style parser.
    /// - Throws: `DOCXParserError.malformedXML` when the styles part is damaged.
    package static func readStyles(from url: URL) throws -> DOCXStyles {
        let archive = try openArchive(at: url)
        let parts = try Parts(in: archive)
        return try parseStyles(from: archive, parts: parts)
    }

    // MARK: - ZIP Extraction Helpers

    // Each part is found in the package's entries, read once into an index
    // when the package is opened (`IndexedArchive`, PERF20).

    /// Open the DOCX package at `url` for reading.
    /// - Throws: `DOCXParserError.fileNotFound` when no file is there,
    ///   `.invalidArchive` when it cannot be opened as a ZIP archive,
    ///   `PasswordProtectedDocument` when an entry is protected by a
    ///   password, what `ArchiveListing` throws for a package that could be
    ///   read only in part, and what stops a RAR or 7z archive's stand-in
    ///   (`UnlockedSources.openArchive(at:orThrow:)`).
    private static func openArchive(at url: URL) throws -> IndexedArchive {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DOCXParserError.fileNotFound(url.path)
        }
        // A password-protected archive is refused in words that say so (B27).
        do {
            try UnlockedSources.refuseIfLocked(at: url)
        } catch is EncryptedArchiveError {
            // The reader's own refusal for a package with a password.
            throw PasswordProtectedDocument()
        }
        let archive = IndexedArchive(try UnlockedSources.openArchive(at: url) { _ in DOCXParserError.invalidArchive })
        // A part missing from a damaged package reads as one the document
        // never had, such as its styles (B76).
        try ArchiveListing.refuseShortListing(holding: archive.entries.count, of: archive.archive) { file, reason in
            DOCXParserError.malformedXML(file: file, reason: reason)
        }
        return archive
    }

    /// Extract raw data from a ZIP archive entry
    private static func extractData(from archive: IndexedArchive, path: String) throws -> Data {
        guard let data = try extractOptionalData(from: archive, path: path) else {
            throw DOCXParserError.missingEntry(path)
        }
        return data
    }

    /// Extract the raw data of the entry at `path`, or nil when the archive
    /// has no such entry. The entry is read through the shared
    /// `ArchiveEntryReader`, so a part larger than the most TextMouth reads
    /// from one file is refused rather than read whole into memory (TODO I05).
    /// - Throws: `DOCXParserError.malformedXML` naming the part when it holds
    ///   more than `ArchiveEntryLimits.current` allows, or when the entry
    ///   exists but cannot be unpacked (the ZIP damage is then said in plain
    ///   words, and ZIPFoundation's own error is logged as `DOCX_ZIP_ERROR`).
    private static func extractOptionalData(from archive: IndexedArchive, path: String, limit: Int64? = nil) throws -> Data? {
        guard let entry = archive[path] else { return nil }
        do {
            // A margin also has a shared budget across its parts. Keep
            // the ordinary limit for this entry even when that is lower.
            let bound = limit.map { min($0, ArchiveEntryLimits.current.limit(forEntryAt: entry.path)) }
            return try ArchiveEntryReader.readDocumentPart(entry, in: archive.archive, limit: bound)
        } catch let overflow as ArchiveEntryOverflow {
            throw DOCXParserError.malformedXML(file: path, reason: overflow.reason)
        } catch {
            let reason = ArchiveEntryReader.unreadableReason(of: entry, error: error, tag: "DOCX_ZIP_ERROR")
            if case Archive.ArchiveError.invalidCRC32 = error {
                throw DOCXParserError.wrongChecksum(file: path, reason: reason)
            }
            throw DOCXParserError.malformedXML(file: path, reason: reason)
        }
    }

    // MARK: - Structure Parts

    /// Parse the optional part at `path` with `parse`, which receives the
    /// part's bytes and its path, or return `absent` when the package has no
    /// such part: a document without lists, say, simply has no numbering.
    /// - Throws: `DOCXParserError.malformedXML` naming the part when it is
    ///   present but damaged, or cannot be unpacked.
    private static func parseOptionalPart<Content>(
        _ path: String?,
        in archive: IndexedArchive,
        absent: Content,
        parse: (_ data: Data, _ path: String) throws -> Content
    ) throws -> Content {
        guard let path, let data = try extractOptionalData(from: archive, path: path) else { return absent }
        return try parse(data, path)
    }

    /// Extract and parse the styles.xml to build a map of style IDs to heading levels
    private static func parseStyles(from archive: IndexedArchive, parts: Parts) throws -> DOCXStyles {
        try parseOptionalPart(parts.path(Part.styles), in: archive, absent: DOCXStyles()) { data, path in
            try DOCXStylesParser(data: data, file: path).parse()
        }
    }

    /// Extract and parse fontTable.xml for the character sets of the fonts.
    /// A missing or malformed table leaves only the font name for symbols.
    /// - Throws: `ImportCancelled` or a checksum failure on import.
    private static func parseFontTable(from archive: IndexedArchive, parts: Parts) throws -> WordXMLFonts {
        do {
            return try parseOptionalPart(parts.path(Part.fontTable), in: archive, absent: WordXMLFonts()) { data, path in
                try DOCXFontTableParser(data: data, file: path).parse()
            }
        } catch let damage as DOCXParserError {
            try damage.refuseWrongChecksum()
            return WordXMLFonts()
        }
    }

    /// Extract and parse numbering.xml for list definitions
    private static func parseNumbering(from archive: IndexedArchive, parts: Parts) throws -> DOCXNumbering {
        try parseOptionalPart(parts.path(Part.numbering), in: archive, absent: DOCXNumbering()) { data, path in
            try DOCXNumberingParser(data: data, file: path).parse()
        }
    }
}
