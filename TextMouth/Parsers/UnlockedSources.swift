import CryptoKit
import Foundation
import os
import PDFKit
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Schemes

/// The password schemes TextMouth opens (FR41): which kind of protection a
/// book's own file has, found by looking at the file and never by asking for
/// the password. DRM is not here: it is refused where each format is read.
package enum ProtectionScheme: String, Sendable, Equatable {
    /// TextMouth's own encrypted book, of any non-audio format.
    case sealed
    /// A ZIP archive whose entries are encrypted (ZipCrypto or WinZip AES),
    /// and every format inside one: EPUB, DAISY, comic archives, DOCX or
    /// ODT zipped with a password.
    case zip
    /// A PDF with a user password.
    case pdf
    /// A Word document (and its kinds) saved with a password: not a ZIP but
    /// a compound file holding an encrypted package (`OfficeCryptoDecryptor`).
    case officeOpenXML
    /// A RAR archive whose headers or files are encrypted (FMT58): a comic
    /// book archive kept as one. A 7z archive's (FMT60) is the same scheme,
    /// since both are unlocked into the ZIP archive that stands in for them
    /// (`ArchiveStandIn`). Its raw value stays "rar", the one this Mac's
    /// caches keep (`ProtectionDetector`'s ProtectionLooks.json).
    case ownArchive = "rar"
    /// An OpenDocument file whose parts its own manifest says are encrypted
    /// (`OpenDocumentDecryptor`).
    case openDocument
    /// A Word 97-2003 document saved with a password
    /// (`LegacyWordEncryption`).
    case wordBinary
}

// MARK: - Detection

/// Whether a book's file is protected by a password, by looking at the file.
/// The checks read little (a ZIP's central directory, a PDF's header), and
/// each answer is kept by path, format and file stamp, so a library of
/// thousands is looked at once. Nothing is stored in a book's record: the
/// record and `library.json` keep their formats, and an older TextMouth
/// reads the same files without a surprise.
package enum ProtectionDetector {

    /// A new file can arrive with the same size and date. Record the
    /// file number and the format used for the look on this device.
    /// Older versions can still read the common fields.
    private struct Remembered: Codable {
        var size: UInt64
        var date: TimeInterval
        var number: UInt64?
        var format: String?
        var scheme: String?
        /// Absent in caches from before FR41, when a plain ZIP ended the look.
        var checkedManifest: Bool?
        /// Older readers know a protected ZIP and refuse its encryption.
        /// Preserve that answer even when both versions share a cache.
        var sealed: Bool?

        /// Prefer the more specific result when this reader knows it.
        var protection: ProtectionScheme? {
            sealed == true ? .sealed : scheme.flatMap(ProtectionScheme.init(rawValue:))
        }
    }

    /// The answers kept, by file path, read from this Mac's caches the
    /// first time they are asked for.
    private static let remembered = OSAllocatedUnfairLock<[String: Remembered]>(initialState: [:])

    /// Whether the saved answers have been read into `remembered`. They are
    /// read by the first look (`scheme(ofFileAt:format:)`), which runs off
    /// the main thread at launch, never by a list.
    private static let loaded = OSAllocatedUnfairLock(initialState: false)

    /// Reads the saved answers once.
    private static func ensureLoaded() {
        let first = loaded.withLock { done -> Bool in
            let was = !done
            done = true
            return was
        }
        guard first else { return }
        let saved = loadRemembered()
        // Files that are gone are dropped, so the answers never only grow
        // (FU10); a file that comes back is looked at again.
        let kept = existingFilesOnly(saved)
        remembered.withLock { current in current.merge(kept) { fresh, _ in fresh } }
        if kept.count != saved.count { saveSoon() }
    }

    /// `answers`, without those for paths that hold no file.
    package static func existingFilesOnly<Answer>(_ answers: [String: Answer]) -> [String: Answer] {
        answers.filter { FileManager.default.fileExists(atPath: $0.key) }
    }

    /// The file the answers are kept in.
    private static var rememberedFile: URL {
        MachineLocalPaths.caches.appendingPathComponent("ProtectionLooks.json")
    }

    /// The answers saved by an earlier launch, or none.
    private static func loadRemembered() -> [String: Remembered] {
        guard let data = try? Data(contentsOf: rememberedFile),
              let saved = try? JSONDecoder().decode([String: Remembered].self, from: data) else { return [:] }
        return saved
    }

    /// Whether a save of the answers is already waiting.
    private static let saveWaiting = OSAllocatedUnfairLock(initialState: false)

    /// Readers need the answer in memory. A shared cache must not retain
    /// the name of a temporary source when another book triggers a save.
    package static func canRememberOnDisk(_ path: String) -> Bool {
        !MachineLocalPaths.isTemporarySource(path)
    }

    /// Saves the answers a few seconds from now, once for every look made
    /// meanwhile. A cache that cannot be written is only slower next launch.
    private static func saveSoon() {
        guard !saveWaiting.withLock({ waiting -> Bool in
            let was = waiting
            waiting = true
            return was
        }) else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            saveWaiting.withLock { $0 = false }
            let snapshot = remembered.withLock { $0 }.filter { canRememberOnDisk($0.key) }
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: MachineLocalPaths.caches, withIntermediateDirectories: true)
            try? SavedFile.write(data, to: rememberedFile)
        }
    }

    /// Take the size, date and identity from the same lookup.
    private static func stamp(of url: URL) -> (size: UInt64, date: TimeInterval, number: UInt64?)? {
        guard !DatalessFiles.isDataless(url),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.standardizedFileURL.path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return (size, date.timeIntervalSinceReferenceDate, (attributes[.systemFileNumber] as? NSNumber)?.uint64Value)
    }

    /// The answer kept for the file at `url`: a lookup in memory, with no
    /// stat and no file read, for a list that must not wait on anything
    /// (nil when none is kept, which reads as no password until the
    /// background look has made its pass). A file replaced since is
    /// corrected by that pass (and at once by `forget(_:)` for a removal).
    package static func keptScheme(ofFileAt url: URL) -> ProtectionScheme? {
        remembered.withLock { $0[url.standardizedFileURL.path] }?.protection
    }

    /// After the import renames a package, keep its file's answer under
    /// the new name. The file has not changed, so the same size and date
    /// still tell a later look whether it can use the answer.
    package static func didMoveFile(from source: URL, to destination: URL) {
        let oldPath = source.standardizedFileURL.path
        let newPath = destination.standardizedFileURL.path
        remembered.withLock { answers in
            if let answer = answers.removeValue(forKey: oldPath) {
                answers[newPath] = answer
            }
        }
        saveSoon()
    }

    /// The formats whose file is a ZIP archive that a password can lock.
    private static let zipFormats: Set<BookFormat> = [.epub, .daisy, .comic, .kfx, .docx, .odt, .slides, .spreadsheet]

    /// The formats Office saves with a password as an encrypted package in
    /// a compound file: a Word document, a PowerPoint presentation, and an
    /// Excel workbook.
    private static let officePackageFormats: Set<BookFormat> = [.docx, .slides, .spreadsheet]

    /// The formats that may be an OpenDocument file encrypted by its manifest.
    private static let openDocumentFormats: Set<BookFormat> = [.odt, .slides, .spreadsheet]

    /// The scheme protecting the file at `url`, read as `format`, or nil when
    /// it has no password (or cannot be looked at). Whether it is unlocked
    /// for now does not matter here (`UnlockedSources.isUnlocked`).
    /// - Parameter afterReplacement: Sync knows a different file arrived,
    ///   even if its size and date stayed the same. Keep the old answer
    ///   available to rows until the new one is ready.
    package static func scheme(
        ofFileAt url: URL, format: BookFormat, afterReplacement: Bool = false, bookID: UUID? = nil
    ) -> ProtectionScheme? {
        guard !format.isAudio else { return nil }
        #if os(macOS)
        // Even the unlock's second look must leave the saved answers alone.
        if TextMouthRuntime.isTerminalCommand { return look(at: url, format: format) }
        #endif
        // (A .docx may be a ZIP archive with a password or an encrypted package.)
        let path = url.standardizedFileURL.path
        // A file that is only in the cloud is not looked at: any read would
        // download it. It is looked at once it is here.
        ensureLoaded()
        guard let stamp = stamp(of: url) else {
            if afterReplacement { forget(url) }
            // A search, export offer or saved row may still name the
            // original just after Protect replaced it with one archive.
            if let bookID {
                let name = SealedFile.libraryName(for: bookID, format: format)
                let replacement = url.deletingLastPathComponent().appendingPathComponent(name)
                if replacement.path != url.path,
                   DatalessFiles.withoutDownloading({ SealedFile.recognizes(replacement) }) { return .sealed }
            }
            return nil
        }
        // All formats get the wrapper check. A negative answer for
        // plain text says nothing about a later look as an EPUB.
        let needsManifest = openDocumentFormats.contains(format)
        if !afterReplacement, let known = remembered.withLock({ $0[path] }), known.size == stamp.size, known.date == stamp.date,
           known.number == stamp.number, known.format == format.rawValue || known.sealed == true {
            return known.protection
        }
        let found = DatalessFiles.withoutDownloading { look(at: url, format: format) }
        let recorded: ProtectionScheme? = found == .sealed ? .zip : found
        let answer = Remembered(
            size: stamp.size, date: stamp.date, number: stamp.number, format: format.rawValue, scheme: recorded?.rawValue,
            checkedManifest: needsManifest ? true : nil, sealed: recorded == .zip ? found == .sealed : nil
        )
        remembered.withLock { $0[path] = answer }
        if canRememberOnDisk(path) { saveSoon() }
        return found
    }

    /// The scheme of the file, looked at afresh.
    private static func look(at url: URL, format: BookFormat) -> ProtectionScheme? {
        // A stop after an atomic exchange can leave the library index one
        // save behind its package. Check the marker even under the old name.
        if SealedFile.recognizes(url) { return .sealed }
        guard format == .pdf || format == .doc || zipFormats.contains(format) else { return nil }
        if format == .pdf {
            // A PDF needs a password to open only with a user password; one
            // that restricts only copying or printing opens and reads as usual.
            return PDFDocument(url: url)?.isLocked == true ? .pdf : nil
        }
        if format == .doc {
            // A document too large for the Word reader needs no password
            // look. Check before mapping, including the target of a link.
            guard (try? DocumentByteLimit.size(ofFileAt: url)) != nil,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return LegacyWordEncryption.isOpenable(data) ? .wordBinary : nil
        }
        if !EncryptedArchiveGuard.encryptedNames(inFileAt: url).isEmpty { return .zip }
        // An unknown scheme is not asked about: the reader refuses it
        // in words (`DocumentSourceCheck`).
        if openDocumentFormats.contains(format), OpenDocumentDecryptor.protection(ofFileAt: url) == .openable {
            return .openDocument
        }
        // A comic book archive may be a RAR or 7z archive, whatever it is named.
        if format == .comic, ArchiveStandIn.isProtected(fileAt: url) { return .ownArchive }
        // A password-protected Word document, PowerPoint presentation, or
        // Excel workbook is a compound file, not a ZIP.
        if officePackageFormats.contains(format), let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           OfficeCryptoDecryptor.isEncryptedPackage(data) {
            return .officeOpenXML
        }
        return nil
    }

    /// Whether the file at `url`, read as `format`, is protected by a
    /// password: unlocked for now, or found so by a look. A file unlocked for
    /// now is protected whatever a look says meanwhile, since only a
    /// protected file is ever unlocked (`UnlockedSources.unlock`) and its
    /// plain form is in memory: a look that finds nothing while it is open
    /// (its file only in the cloud, replaced by a sync, or not readable for
    /// a moment) can never let that plain form be written to a file.
    package static func isProtected(fileAt url: URL, format: BookFormat, bookID: UUID? = nil) -> Bool {
        UnlockedSources.isUnlocked(url) || scheme(ofFileAt: url, format: format, bookID: bookID) != nil
    }

    /// Forgets what was found about the file at `url`, after it was rewritten.
    package static func forget(_ url: URL) {
        let path = url.standardizedFileURL.path
        remembered.withLock { _ = $0.removeValue(forKey: path) }
        if canRememberOnDisk(path) { saveSoon() }
    }
}

// MARK: - Unlocked for Now

/// Why a book could not be unlocked.
package enum UnlockFailure: Error, Equatable, SelfDescribingCase {
    /// The password does not fit.
    case wrongPassword
    /// The file uses a scheme TextMouth does not open (strong encryption, a
    /// provider outside TextMouth).
    case unsupported
    /// The protected book exceeds a byte limit of the in-memory reader.
    case tooLarge
    /// The comic needs another volume. Only a single file can be kept.
    case missingVolume
    /// A file name cannot be represented in the plain copy.
    case unusableName
    /// The 7z archive could not be read from its storage.
    case readFailed
    /// The file is damaged.
    case damaged
    /// The file has no password.
    case notProtected
    /// The password does not fit, or the file is damaged: a RAR 3 or 4
    /// archive holds nothing that tells the two apart.
    case wrongPasswordOrDamaged

    /// What the single-book password panel can tell from a RAR or 7z refusal.
    package init(archive failure: any OwnArchiveError) {
        switch failure.refusal {
        case .wrongPassword, .passwordRequired: self = .wrongPassword
        case .wrongPasswordOrDamaged: self = .wrongPasswordOrDamaged
        case .unsupported: self = .unsupported
        case .tooLarge: self = .tooLarge
        case .missingVolume: self = .missingVolume
        case .unusableName: self = .unusableName
        case .readFailed: self = .readFailed
        case .damaged: self = .damaged
        }
    }
}

/// The books unlocked for now: what a reader window holds while a protected
/// book is open, and nothing else (FR41, question 1). A ZIP's plain bytes
/// and a PDF's password live here in memory, by the book's file path, and
/// the parsers ask here before they open a file; the last window of a book
/// to close lets go of it, and nothing was written.
package enum UnlockedSources {

    /// What is held for one book.
    private enum Held {
        /// The plain ZIP archive made from a protected one, or, for a Word
        /// 97-2003 document, its plain compound file.
        case archive(Data)
        /// The password of a PDF, for `unlock(withPassword:)`.
        case pdfPassword(Secret)
        /// The file key authenticated by TextMouth, never the password.
        case sealed(SealedFile)
    }

    /// A held source and how many windows hold it.
    private struct Entry {
        var held: Held
        var holders: Int
        /// The file's stamp before it was read for `held`.
        var stamp: OriginalFileStamp?
        /// The native file whose password was proved. Reuse the reading
        /// copy's salt to check the source before a permanent replacement.
        var sourceDigest: String?
        /// For the book's private reading files, only while a window holds it.
        var readingKey: SymmetricKey?
        /// The reading keys of the files before this one, once a note asked for them.
        var earlierKeys: [SymmetricKey]?
    }

    /// Everything held, by standardized file path.
    private static let entries = OSAllocatedUnfairLock<[String: Entry]>(initialState: [:])

    /// The key of the file at `url`.
    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    // MARK: Unlocking

    /// Opens the protected book at `url` with `password` and holds its plain
    /// form until `release(_:)` has been called as often as this has.
    /// - Throws: `UnlockFailure`.
    package static func unlock(fileAt url: URL, format: BookFormat, password: Secret) throws {
        guard let scheme = ProtectionDetector.scheme(ofFileAt: url, format: format) else {
            // A book that is not protected holds nothing, and needs nothing.
            throw UnlockFailure.notProtected
        }
        let stamp = OriginalFileStamp(of: url)
        var sourceDigest: String?
        let held: Held
        switch scheme {
        case .sealed:
            let file = try SealedFile.unlock(url, password: password)
            // Reject damage anywhere in the book before a reading copy
            // could mask it. No plain bytes leave this pass.
            _ = try file.read(url)
            held = .sealed(file)
        case .zip:
            do {
                held = .archive(try ZipDecryptor.decrypt(archiveAt: url, password: password))
            } catch let failure as ZipDecryptor.Failure {
                switch failure {
                case .wrongPassword: throw UnlockFailure.wrongPassword
                case .unsupported: throw UnlockFailure.unsupported
                case .tooLarge: throw UnlockFailure.tooLarge
                case .damaged: throw UnlockFailure.damaged
                }
            }
        case .officeOpenXML, .wordBinary, .openDocument:
            do {
                if scheme == .openDocument {
                    _ = try DocumentByteLimit.size(ofFileAt: url)
                    sourceDigest = try FileDigest.sha256(of: url)
                    held = .archive(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: password))
                } else {
                    let file = try DocumentByteLimit.contents(of: url)
                    if scheme == .wordBinary {
                        held = .archive(try LegacyWordEncryption.decrypt(file, password: password))
                    } else {
                        held = .archive(try OfficeCryptoDecryptor.decrypt(file, password: password))
                    }
                    sourceDigest = SHA256.hash(data: file).lowercaseHex
                }
            } catch let failure as OfficeCryptoDecryptor.Failure {
                switch failure {
                case .wrongPassword: throw UnlockFailure.wrongPassword
                case .unsupported: throw UnlockFailure.unsupported
                case .damaged: throw UnlockFailure.damaged
                }
            } catch ZipDecryptor.Failure.tooLarge {
                throw UnlockFailure.tooLarge
            } catch ZipDecryptor.Failure.unsupported {
                throw UnlockFailure.unsupported
            } catch is DocumentTooLargeError {
                throw UnlockFailure.unsupported
            } catch where error is ImportCancelled || error is CancellationError {
                throw error
            } catch {
                throw UnlockFailure.damaged
            }
        case .ownArchive:
            do {
                held = .archive(try ArchiveStandIn.plainArchive(ofFileAt: url, password: password))
            } catch let failure as any OwnArchiveError {
                throw UnlockFailure(archive: failure)
            } catch {
                throw UnlockFailure.damaged
            }
        case .pdf:
            guard let document = PDFDocument(url: url) else { throw UnlockFailure.damaged }
            // As typed, then decomposed: a PDF's password was composed or not by its writer.
            let typed = password.text
            let forms = [typed, typed.decomposedStringWithCanonicalMapping, typed.precomposedStringWithCanonicalMapping]
            guard let working = forms.first(where: { document.unlock(withPassword: $0) }) else { throw UnlockFailure.wrongPassword }
            held = .pdfPassword(Secret(working))
        }
        // A native format offers no common key. Derive one only after its
        // own password check. The ciphertext identifies this edition across
        // devices, including after a replacement of the same size and date.
        // Failure to make a cache must never prevent opening the original.
        let readingKey: SymmetricKey?
        if case .sealed(let file) = held {
            readingKey = file.readingKey
        } else {
            if sourceDigest == nil { sourceDigest = try? FileDigest.sha256(of: url) }
            readingKey = sourceDigest.flatMap { try? SealedFile.passwordKey(password, salt: Data($0.utf8)) }
        }
        // Do not bind a reading or note to an edition that arrived
        // between the password check and the source digest.
        guard let stamp, let now = OriginalFileStamp(of: url), stamp.stillHoldsArchive(now) else { throw UnlockFailure.readFailed }
        entries.withLock { [sourceDigest] all in
            let path = key(url)
            all[path] = Entry(held: held, holders: (all[path]?.holders ?? 0) + 1, stamp: stamp,
                              sourceDigest: sourceDigest, readingKey: readingKey)
        }
    }

    /// Lets go of one hold on the book at `url`; the last one frees its
    /// plain bytes and wipes a held password.
    package static func release(_ url: URL) {
        entries.withLock { all in
            let path = key(url)
            guard var entry = all[path] else { return }
            entry.holders -= 1
            if entry.holders > 0 {
                all[path] = entry
                return
            }
            if case .pdfPassword(var secret) = entry.held { secret.wipe() }
            all.removeValue(forKey: path)
        }
    }

    /// Adds a hold to what is held for the book at `url`, let go of by a
    /// `release(_:)` of its own, for work that needs the plain form to its
    /// end though every window of the book closes meanwhile
    /// (`LibraryViewModel.removePassword(of:)`).
    /// - Returns: Whether the book was unlocked, and so is held once more.
    package static func hold(_ url: URL) -> Bool {
        entries.withLock { all in
            guard all[key(url)] != nil else { return false }
            all[key(url)]?.holders += 1
            return true
        }
    }

    /// Takes one hold on the book at `old` along to `new`, where its file is
    /// now. Each window of the book calls this as it hears of the move.
    /// - Parameter isCopy: Whether the file at `new` is no moved file but a
    ///   copy that TextMouth has just made of the one at `old`, which has a
    ///   stamp of its own.
    package static func moveHold(from old: URL, to new: URL, isCopy: Bool = false) {
        let copied = isCopy ? OriginalFileStamp(of: new) : nil
        entries.withLock { all in
            guard key(old) != key(new), var entry = all.removeValue(forKey: key(old)) else { return }
            entry.holders -= 1
            if entry.holders > 0 { all[key(old)] = entry }
            entry.holders = 0
            if let copied { entry.stamp = copied }
            all[key(new), default: entry].holders += 1
        }
    }

    /// Whether the book at `url` is unlocked for now.
    package static func isUnlocked(_ url: URL) -> Bool {
        entries.withLock { $0[key(url)] != nil }
    }

    // MARK: What Parsers Ask

    /// The bytes of the document at `url`, for a reader that reads it whole:
    /// the plain ones held when the book is unlocked for now, the file's
    /// otherwise.
    /// - Throws: What `DocumentByteLimit.contents(of:)` throws.
    package static func documentContents(of url: URL) throws -> Data {
        try archiveData(for: url) ?? DocumentByteLimit.contents(of: url)
    }

    /// The plain archive held for the file at `url`, or nil.
    private static func archiveData(for url: URL) -> Data? {
        entries.withLock { all in
            if case .archive(let data)? = all[key(url)]?.held { return data }
            return nil
        }
    }

    /// The reading key of this open book, while its file is still in place.
    package static func readingKey(for url: URL) -> SymmetricKey? {
        currentEntry(for: url)?.readingKey
    }

    /// A password change and a restore need the open envelope itself.
    package static func sealedFile(for url: URL) -> SealedFile? {
        guard case .sealed(let file)? = currentEntry(for: url)?.held else { return nil }
        return file
    }

    /// The reading keys of the files before the TextMouth file held at
    /// `url`, read from its directory by `read` the first time a note needs
    /// them and kept while the file is held. Nil when no such file is held.
    package static func earlierReadingKeys(for url: URL, read: (SealedFile) -> [SymmetricKey]) -> [SymmetricKey]? {
        guard let entry = currentEntry(for: url), case .sealed(let file) = entry.held else { return nil }
        if let known = entry.earlierKeys { return known }
        let keys = read(file)
        entries.withLock { $0[key(url)]?.earlierKeys = keys }
        return keys
    }

    /// Give an already verified replacement one hold while the library
    /// publishes it. Windows still showing this book can then take theirs,
    /// and a change of password replaces the old header in every hold.
    package static func holdReplacement(_ file: SealedFile, at url: URL) {
        let stamp = OriginalFileStamp(of: url)
        let path = key(url)
        entries.withLock { all in
            all[path] = Entry(held: .sealed(file), holders: (all[path]?.holders ?? 0) + 1,
                              stamp: stamp, readingKey: file.readingKey)
        }
    }

    /// Capture the material and its stamp together so that a new unlock
    /// at the same path cannot supply the bytes of a different edition.
    private static func currentEntry(for url: URL) -> Entry? {
        guard let entry = entries.withLock({ $0[key(url)] }),
              let made = entry.stamp, let now = OriginalFileStamp(of: url), made.matches(now) else { return nil }
        return entry
    }

    /// Capture this before writing. A later unlock at the same path
    /// must not authorize replacing another edition with the plain copy.
    package static func nativeSourceDigest(for url: URL) -> String? {
        currentEntry(for: url)?.sourceDigest
    }

    /// The plain archive held for the book at `url`, for rewriting its file
    /// without the password (`ProtectionRemoval`); nil when none is held, or
    /// when the file is no longer the one it was made from, as another Mac
    /// that shares the library can replace it: that file's words would go.
    package static func plainArchiveData(for url: URL) -> Data? {
        guard let entry = currentEntry(for: url), case .archive(let data) = entry.held,
              let digest = entry.sourceDigest, (try? FileDigest.sha256(of: url)) == digest else { return nil }
        return data
    }

    /// The ZIP archive at `url`, opened for reading: from memory when the
    /// book is unlocked for now, from the file otherwise. A RAR archive is
    /// opened as the ZIP archive that stands in for it (`ArchiveStandIn`,
    /// FMT58), so every reader of a ZIP reads it.
    /// - Throws: ZIPFoundation's own errors, as `Archive(url:accessMode:)`
    ///   does, and `RARError` for a RAR archive that cannot be read.
    package static func openArchive(at url: URL) throws -> Archive {
        if let data = archiveData(for: url) {
            return try Archive(data: data, accessMode: .read)
        }
        if OwnArchives.kind(ofFileAt: url) != nil {
            return try ArchiveStandIn.temporaryArchive(ofFileAt: url)
        }
        return try Archive(url: url, accessMode: .read)
    }

    /// The archive at `url`, opened as `openArchive(at:)` opens it, for a
    /// reader with an error of its own for a file that is no archive.
    ///
    /// A RAR, 7z or tar archive is unpacked into its stand-in first, which
    /// can end for reasons that are not the file's: the import is cancelled,
    /// or the disk has no room. Those pass as they are, so Cancel stays quiet
    /// and the listener is told of the disk, not of damage (B78).
    /// - Parameter damage: Makes the reader's error from the one that kept
    ///   the file from opening.
    /// - Throws: What `damage` makes, `ImportCancelled`,
    ///   `ArchiveBudgetError`, and the system's error for a full disk.
    package static func openArchive(at url: URL, orThrow damage: (any Error) -> any Error) throws -> Archive {
        do {
            return try openArchive(at: url)
        } catch where error is ImportCancelled || error is ArchiveBudgetError || ErrorLogDescription.isOutOfSpace(error) {
            throw error
        } catch {
            throw damage(error)
        }
    }

    /// The archive at `url` as `Archive.openedForReading(at:)` gives it:
    /// nil when it cannot be opened.
    package static func archiveOpenedForReading(at url: URL) -> Archive? {
        try? openArchive(at: url)
    }

    /// Refuses a ZIP archive that holds encrypted files and is not unlocked
    /// for now, with the words that say a password is why (B27).
    /// - Parameter wholeArchive: Whether an archive that holds more files than
    ///   it counts is refused too, as an import needs (B76). False where a
    ///   damaged archive is opened as far as it goes: an EPUB, whose import
    ///   names each chapter it lost, and a library book's formatted text.
    /// - Throws: `EncryptedArchiveError`, or `FileImportError.unreadableArchive`
    ///   if a whole listing is required and the count hides an entry.
    package static func refuseIfLocked(at url: URL, wholeArchive: Bool = true) throws {
        guard archiveData(for: url) == nil else { return }
        try EncryptedArchiveGuard.refuseEncrypted(at: url) {
            if wholeArchive && ArchiveListing.isEnforced { throw FileImportError.unreadableArchive }
        }
        // A protected RAR or 7z archive is refused in its own words (FMT58, FMT60).
        if ArchiveStandIn.isProtected(fileAt: url) { throw OwnArchives.passwordRequired(forFileAt: url) }
    }

    /// The PDF at `url`, opened, and unlocked when the book is unlocked for
    /// now. A locked PDF whose book is not unlocked comes back locked, as
    /// PDFKit gives it, for the caller to refuse.
    package static func openPDF(at url: URL) -> PDFDocument? {
        guard let document = PDFDocument(url: url) else { return nil }
        if document.isLocked,
           case .pdfPassword(let secret)? = entries.withLock({ $0[key(url)]?.held }) {
            _ = document.unlock(withPassword: secret.text)
        }
        return document
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension UnlockFailure {
    package var description: String {
        switch self {
        case .wrongPassword: return "wrongPassword"  // l10n: no (log text)
        case .unsupported: return "unsupported"  // l10n: no (log text)
        case .tooLarge: return "tooLarge"  // l10n: no (log text)
        case .missingVolume: return "missingVolume"  // l10n: no (log text)
        case .unusableName: return "unusableName"  // l10n: no (log text)
        case .readFailed: return "readFailed"  // l10n: no (log text)
        case .damaged: return "damaged"  // l10n: no (log text)
        case .notProtected: return "notProtected"  // l10n: no (log text)
        case .wrongPasswordOrDamaged: return "wrongPasswordOrDamaged"  // l10n: no (log text)
        }
    }
}
