import CryptoKit
import Foundation
import PDFKit
import TextMouthBase
import TextMouthParsers

/// Takes a password off a book's own file, once the book is unlocked and the
/// person asks (FR41): the file in the library is rewritten without its
/// password, in place, never into a second copy, and the book is then an
/// ordinary book. The person's original, outside the library, is never
/// touched.
enum ProtectionRemoval {

    /// Why the password could not be taken off.
    enum Failure: Error, Equatable {
        /// The book is not unlocked, so there is nothing plain to write.
        case notUnlocked
        /// The file could not be rewritten; it is as it was.
        case couldNotWrite
        /// Some part of the document might be lost or invalidated.
        case wouldChangeDocument
    }

    /// Rewrites the file at `url`, which is unlocked for now and read as
    /// `format`, without its password.
    ///
    /// The new file is written under a hidden name beside the old one, then
    /// put in place with one rename, so a crash leaves the protected file
    /// whole, with a leftover. A failed write or rename removes its own
    /// copy, which holds the book without its password, and the launch
    /// sweeps up one a crash left, once the library's index is read
    /// (`LibraryViewModel.sweepLeftoversOfStoppedSaves()`,
    /// `removeLeftovers(among:inPackageAt:)`). The space needed is one copy,
    /// for as long as the write lasts.
    /// - Parameter destination: In a package exchange the caller supplies
    ///   an empty destination, then installs the document and its notes
    ///   together. A standalone removal does its own rename.
    /// - Returns: The new file's checksum, read before the rename, so that a
    ///   file whose checksum can't be read never takes the book's place.
    /// - Throws: `Failure`.
    @discardableResult
    static func removePassword(fromFileAt url: URL, format: BookFormat, writingTo destination: URL? = nil) throws -> String {
        guard UnlockedSources.isUnlocked(url), let scheme = ProtectionDetector.scheme(ofFileAt: url, format: format) else {
            throw Failure.notUnlocked
        }
        let temporary = destination ?? url.deletingLastPathComponent().appendingPathComponent(temporaryPrefix + UUID().uuidString)
        guard !FileManager.default.fileExists(atPath: temporary.path) else { throw Failure.couldNotWrite }
        let original = UnlockedSources.nativeSourceDigest(for: url)
        let newHash: String
        do {
            switch scheme {
            case .sealed:
                // An envelope can contain a folder and companion files.
                // Only a whole-package exchange can restore it.
                throw Failure.wouldChangeDocument
            case .zip, .officeOpenXML, .ownArchive, .openDocument, .wordBinary:
                guard let plain = UnlockedSources.plainArchiveData(for: url) else { throw Failure.notUnlocked }
                // A document may be readable while a signature, protected
                // property set or object cannot safely be saved plain.
                if scheme == .wordBinary, try !LegacyWordEncryption.canRemovePassword(from: DocumentByteLimit.contents(of: url)) {
                    throw Failure.wouldChangeDocument
                }
                if scheme == .openDocument, !OpenDocumentDecryptor.canRemovePassword(fromFileAt: url) {
                    throw Failure.wouldChangeDocument
                }
                try SavedFile.write(plain, to: temporary)
                guard try FileDigest.sha256(of: temporary) == SHA256.hash(data: plain).lowercaseHex else {
                    throw Failure.couldNotWrite
                }
            case .pdf:
                // The unlocked document is written with empty passwords: it
                // opens with no prompt, and keeps its outline, labels, and
                // information, which a copy of its pages would lose.
                guard let document = UnlockedSources.openPDF(at: url), !document.isLocked,
                      document.write(to: temporary, withOptions: [.userPasswordOption: "", .ownerPasswordOption: ""]),
                      isWhole(temporary, copyOf: document) else {
                    throw Failure.couldNotWrite
                }
            }
            // On the disk before the rename puts it in place: the rename
            // replaces the library's only copy of the book, so a power loss
            // just after it must not leave a name over bytes never written.
            try SavedFile.flushToDisk(temporary)
            newHash = try FileImportService.contentChecksum(of: temporary, format: format)
            // A sync can replace the original during a long write. A
            // second PDF can even accept the first one's password.
            guard let original, try FileDigest.sha256(of: url) == original else { throw Failure.notUnlocked }
            if destination == nil { try SavedFile.renameReplacing(temporary, url) }
        } catch let failure as Failure {
            discard(temporary)
            throw failure
        } catch {
            discard(temporary)
            throw Failure.couldNotWrite
        }
        // What was found about the old file no longer holds.
        if destination == nil { ProtectionDetector.forget(url) }
        return newHash
    }

    /// Whether the file at `copy` holds all of `document`, which PDFKit has
    /// just written there. On a disk without room PDFKit says that it wrote
    /// the file, and leaves one cut short that no reader opens (tried on
    /// macOS 27.2): it would take the place of the only copy of the book.
    static func isWhole(_ copy: URL, copyOf document: PDFDocument) -> Bool {
        guard let written = PDFDocument(url: copy), !written.isLocked else { return false }
        return written.pageCount == document.pageCount
    }

    /// The prefix of the hidden copy's name.
    static let temporaryPrefix = ".unprotecting-"

    /// Deletes a copy of the book without its password, which a failed
    /// write or rename left. Its name is a path this code made itself.
    private static func discard(_ temporary: URL) {
        try? FileManager.default.removeItem(at: temporary)
    }

    /// Deletes the copies a crash left in the package at `package`, whose
    /// files are `names`, each by its exact path, and returns how many.
    @discardableResult
    static func removeLeftovers(among names: [String], inPackageAt package: URL) -> Int {
        var removed = 0
        for name in names where name.hasPrefix(temporaryPrefix) {
            if (try? FileManager.default.removeItem(at: package.appendingPathComponent(name))) != nil { removed += 1 }
        }
        return removed
    }
}
