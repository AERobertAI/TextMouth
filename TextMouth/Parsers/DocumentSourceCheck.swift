import Foundation
import TextMouthBase
import ZIPFoundation

/// What a document's own first bytes say, checked before a reader reads it
/// (FMT13). A reader reads the one format it is given, so it cannot tell a
/// listener two things that a few bytes of the file can: that a file named
/// .doc is really RTF, and that a document is protected by a password rather
/// than damaged.
///
/// Every check is a pure function of one file. None of them reads a whole
/// file at once, so a large or hostile document costs a few kilobytes at
/// most (a Word file's scan stops at 8 MB). Each answers false for anything
/// it cannot make sense of: a missing file, a folder, a damaged file. The
/// reader that follows then fails with its own sentence.
package enum DocumentSourceCheck {

    // MARK: - RTF under another name

    /// Whether the file at `url` begins as RTF: after an optional UTF-8
    /// byte-order mark and any ASCII white space, its next bytes are
    /// `{\rtf`. Many files named .doc are RTF (Word's "Save as RTF" keeps
    /// the name), so such a file is read as RTF whatever its
    /// extension. Reads at most the first 64 bytes.
    package static func beginsAsRTF(_ url: URL) -> Bool {
        guard let head = leadingBytes(of: url, count: 64) else { return false }
        return head.dropFirst(firstContentIndex(in: head)).starts(with: Array(#"{\rtf"#.utf8))
    }

    // MARK: - HTML under another name

    /// How many leading bytes `beginsAsHTML(_:)` reads: enough for a long run
    /// of blank lines before the document's first tag.
    private static let htmlSniffLength = 1_024

    /// Whether the file at `url` begins as an HTML page: after an optional
    /// UTF-8 byte-order mark and any ASCII white space, within its first
    /// `htmlSniffLength` bytes, its next bytes are `<!DOCTYPE html` or
    /// `<html` (compared without regard to case), and the name ends there
    /// (white space, `>`, `/`, or the end of what was read). Word's "Web
    /// Page" format and many web exports keep the name .doc. Such a page is
    /// read by TextMouth's own HTML reader.
    /// A page in UTF-16 is not recognized. Reads at most `htmlSniffLength`
    /// bytes.
    package static func beginsAsHTML(_ url: URL) -> Bool {
        guard let head = leadingBytes(of: url, count: htmlSniffLength) else { return false }
        let content = head.dropFirst(firstContentIndex(in: head))
        return ["<!doctype html", "<html"].contains { beginsWith($0, content) } // l10n: no (a file signature, not interface text)
    }

    /// Whether `bytes` begin with the ASCII `tag`, compared without regard
    /// to case, and the next byte, if there is one, cannot continue a name.
    private static func beginsWith(_ tag: String, _ bytes: ArraySlice<UInt8>) -> Bool {
        let expected = Array(tag.utf8)
        guard bytes.count >= expected.count,
              zip(bytes, expected).allSatisfy({ lowercased($0) == $1 }) else { return false }
        guard let next = bytes.dropFirst(expected.count).first else { return true }
        return next == UInt8(ascii: ">") || next == UInt8(ascii: "/") || isWhiteSpace(next)
    }

    /// `byte` with an ASCII capital made lowercase.
    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    /// Whether `byte` is ASCII white space: tab, line feed, vertical tab,
    /// form feed, carriage return, or space.
    private static func isWhiteSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (0x09...0x0D).contains(byte)
    }

    /// The index in `head` of the first byte that is neither an optional
    /// UTF-8 byte-order mark (some editors write one before the text) nor
    /// ASCII white space after it; `head.count` when there is none.
    private static func firstContentIndex(in head: [UInt8]) -> Int {
        var index = head.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while index < head.count, isWhiteSpace(head[index]) {
            index += 1
        }
        return index
    }

    // MARK: - Markup under a package's name

    /// The bytes that may stand before a document's first tag, besides white
    /// space: a UTF-8 or UTF-16 byte-order mark, and the zero half of a
    /// UTF-16 character.
    private static let bytesBeforeMarkup: Set<UInt8> = [0xEF, 0xBB, 0xBF, 0xFE, 0xFF, 0x00]

    /// Whether the file at `url` begins as markup: after an optional
    /// byte-order mark and any white space, its first character is `<`. An
    /// OpenDocument text saved as one flat XML file (`.fodt`) begins so, and
    /// a package, which is a ZIP archive, never does. Reads at most the first
    /// 64 bytes.
    package static func beginsAsMarkup(_ url: URL) -> Bool {
        guard let head = leadingBytes(of: url, count: 64) else { return false }
        return head.first { !isWhiteSpace($0) && !bytesBeforeMarkup.contains($0) } == UInt8(ascii: "<")
    }

    // MARK: - A Word 97-2003 document with a password

    /// The signature every compound file (the container of Word 97-2003
    /// files) begins with.
    private static let compoundFileSignature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    /// The size of a compound file's sectors. The first one is its header.
    private static let sectorSize = 512
    /// The alignment a stream starts on in the file. A large stream starts
    /// on a sector boundary (512 bytes), but a stream under 4096 bytes, as
    /// the `WordDocument` stream of a very short document is, lives in the
    /// file's mini stream, whose 64-byte mini sectors lie inside sectors:
    /// the sample `libreoffice-tdf104239_chapterNumbering.doc` has its block
    /// at offset 5312, which is 64-aligned but not 512-aligned.
    private static let streamAlignment = 64
    /// How far into a file the File Information Block is looked for.
    private static let fibSearchLimit = 8 * 1024 * 1024
    /// The `nFib` values of Word 97 and after (0x00C1 for Word 97, higher
    /// for later versions, up to 0x0200). [MS-DOC] FibBase says such a
    /// block's `nFibBack`, 12 bytes in, MUST be one of `modernFibBackValues`.
    private static let modernFibVersions: ClosedRange<UInt16> = 0x00C1...0x0200
    /// The only values `nFibBack` may hold in a block of `modernFibVersions`.
    /// A match on the two signature bytes and an `nFib` alone is weak with
    /// a 64-byte scan, and a false match would read a random flags word and
    /// might refuse a readable document as password-protected, so this
    /// check must pass as well.
    private static let modernFibBackValues: Set<UInt16> = [0x00BF, 0x00C1]
    /// The `nFib` values of Word 6 and Word 95 (0x0065 to 0x0068), whose
    /// block predates the `nFibBack` rule and is accepted on `nFib` alone.
    private static let legacyFibVersions: ClosedRange<UInt16> = 0x0065...0x0068
    /// Where `nFibBack` lies in a File Information Block.
    private static let fibBackOffset = 0x0C
    /// Where the 16-bit flags word lies in a File Information Block, and
    /// the bit of it that says the document is encrypted (`fEncrypted`;
    /// bit 0x0001 is `fDot`, a template).
    private static let fibFlagsOffset = 0x0A
    private static let fibEncryptedBit: UInt16 = 0x0100

    /// Whether the file at `url` is a Word 97-2003 document ([MS-DOC]) whose
    /// File Information Block says it is encrypted. False when the file is
    /// no compound file or holds no such block: the Word reader then reads it,
    /// and fails with its own sentence if it must.
    ///
    /// The `WordDocument` stream starts on a 64-byte boundary at least, so
    /// the block is found without parsing the compound file, by
    /// `fibOffset(in:from:)` over the file read in chunks.
    package static func isEncryptedWordDocument(_ url: URL) -> Bool {
        // One unlocked for now is read from its plain bytes.
        guard !UnlockedSources.isUnlocked(url), let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        // A multiple of the stream alignment, so a block never straddles
        // two chunks.
        let chunkSize = 64 * 1024
        var chunkStart = 0
        while chunkStart < fibSearchLimit {
            guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else { return false }
            if chunkStart == 0, !chunk.starts(with: compoundFileSignature) { return false }
            // The first sector is the compound file's header, never a stream.
            if let offset = fibOffset(in: chunk, from: chunkStart == 0 ? sectorSize : 0) {
                return fibFlags(in: chunk, at: offset) & fibEncryptedBit != 0
            }
            chunkStart += chunk.count
        }
        return false
    }

    /// The offset in `data` of the first File Information Block, or nil. A
    /// block starts on a 64-byte boundary (`streamAlignment`) with `wIdent`
    /// 0xA5EC (the bytes EC A5), then an `nFib` that is either Word 6 or
    /// Word 95's (0x0065 to 0x0068) or a later one (0x00C1 to 0x0200) with
    /// a valid `nFibBack`, and has room for its fields through `nFibBack`. A
    /// candidate that fails these is passed over and the scan goes on.
    /// `data` is taken to start on such a boundary, and `start` is the first
    /// offset looked at (512 by default, to pass over the compound file's
    /// header sector).
    package static func fibOffset(in data: Data, from start: Int = 512) -> Int? {
        // The block as far as this check reads it: through `nFibBack`.
        let blockEnd = fibBackOffset + 2
        for offset in stride(from: start, to: data.count, by: streamAlignment) {
            guard offset + blockEnd <= data.count else { return nil }
            guard word(in: data, at: offset) == 0xA5EC else { continue }
            let version = word(in: data, at: offset + 2)
            if legacyFibVersions.contains(version) { return offset }
            if modernFibVersions.contains(version),
               modernFibBackValues.contains(word(in: data, at: offset + fibBackOffset)) {
                return offset
            }
        }
        return nil
    }

    /// The flags word (little-endian) of the block at `offset` in `data`.
    private static func fibFlags(in data: Data, at offset: Int) -> UInt16 {
        word(in: data, at: offset + fibFlagsOffset)
    }

    /// The 16-bit little-endian word at `offset` in `data`. The caller has
    /// checked that two bytes lie there.
    private static func word(in data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    // MARK: - An OpenDocument package with a password

    /// The package's manifest. It is found without regard to the case of its
    /// path, and read up to the most TextMouth reads from one document
    /// (`DocumentByteLimit`): a manifest of a package of many files can be large.
    private static let manifestPath = "META-INF/manifest.xml"

    /// Whether the OpenDocument package at `url` (.odt or .ott) has an
    /// encrypted part: its `META-INF/manifest.xml` holds a
    /// `manifest:encryption-data` element for each one. False when the file
    /// is no ZIP, the manifest is missing, too large, or unreadable.
    package static func isEncryptedOpenDocument(_ url: URL) -> Bool {
        // One unlocked for now is read from its plain package.
        guard !UnlockedSources.isUnlocked(url), let archive = Archive.openedForReading(at: url),
              let entry = archive.file(at: manifestPath),
              let manifest = try? ArchiveEntryReader.read(entry, in: archive, limit: DocumentByteLimit.current).data
        else { return false }

        // A manifest that the parser would take too long over (`XMLInputGuard`)
        // is not read, and is taken for one with no encryption data.
        guard XMLInputGuard.problem(with: manifest) == nil else { return false }
        let finder = EncryptionDataFinder()
        let parser = XMLParser.untrusted(manifest, delegate: finder, namespaces: true)
        parser.parse()
        return finder.found
    }

    /// Refuses an OpenDocument file with a password that was not unlocked, in
    /// words that say so: a newer kind of protection, which TextMouth can't
    /// open, says how to save the file without one.
    /// - Throws: `PasswordProtectedDocument`.
    package static func refuseEncryptedOpenDocument(at url: URL) throws {
        guard isEncryptedOpenDocument(url) else { return }
        throw PasswordProtectedDocument(isNewerKind: OpenDocumentDecryptor.protection(ofFileAt: url) == .newer)
    }

    // MARK: - Shared

    /// The first `count` bytes of the file at `url` (fewer when it is
    /// shorter), or nil when it cannot be read: missing, a folder, no
    /// permission.
    private static func leadingBytes(of url: URL, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: count) else { return nil }
        return [UInt8](data)
    }
}

/// Watches a manifest for an element whose local name is `encryption-data`
/// and stops the parse at the first one.
private final class EncryptionDataFinder: NSObject, XMLParserDelegate {
    /// Whether an `encryption-data` element was met.
    private(set) var found = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        // With namespaces processed the name is the local one, but a prefix
        // is dropped here as well in case the parser keeps it.
        if elementName.split(separator: ":").last == "encryption-data" {
            found = true
            parser.abortParsing()
        }
    }
}

// MARK: - The Refusal

/// A document protected by a password, which a reader would fail on as on a
/// damaged one. Its sentence tells the listener what to do; it never
/// names the file, which the import's failure does (`ImportFailure`).
package struct PasswordProtectedDocument: LocalizedError, LogDescribing, Equatable {
    /// Whether it is protected by a newer kind (OpenDocument's Argon2id).
    package let isNewerKind: Bool

    package init(isNewerKind: Bool = false) {
        self.isNewerKind = isNewerKind
    }

    package var errorDescription: String? {
        if isNewerKind {
            return SentenceWording.joined([
                // Translators: First sentence of why a document could not be imported: it has a newer kind of password protection that TextMouth can't open. "Argon2id" is the name of that protection, not translated.
                InterfaceText.line("passwordProtectedDocument.error.newer", "This document has a newer kind of password protection, Argon2id, which TextMouth can't open yet."),
                // Translators: Last sentence: how to save the document without its password in the LibreOffice app, then import it. Use LibreOffice's own names for its menu and check box in this language.
                InterfaceText.line("passwordProtectedDocument.error.newerWithout", "In LibreOffice, choose File, then Save As, turn off Save with password, and import that copy."),
            ])
        }
        return SentenceWording.joined([
            // Translators: First sentence of why a document could not be imported: it is locked with a password TextMouth does not have.
            InterfaceText.line("passwordProtectedDocument.error.locked", "This document is protected by a password."),
            // Translators: Last sentence of why a password-protected document could not be imported: what to do.
            InterfaceText.line("passwordProtectedDocument.error.without", "Save a copy without the password, then import that copy."),
        ])
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        "This document is protected by a password. Save a copy without the password, then import that copy." // l10n: no (debug log)
    }
}
