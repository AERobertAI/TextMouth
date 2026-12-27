import Foundation
import os
import TextMouthBase
import ZIPFoundation

// MARK: - What a Listener Hears

/// `RARError` in words (FMT58). Each kind of refusal has one sentence, none
/// of which names the file: an import's failure does (`ImportFailure`).
extension RARError: LocalizedError, LogDescribing {
    package var errorDescription: String? {
        switch self {
        case .notRAR, .damaged, .truncated, .checksumMismatch, .endOfInput:
            return RARWording.damaged
        case .passwordRequired, .wrongPassword:
            return RARWording.passwordProtected
        case .wrongPasswordOrDamaged:
            return RARWording.wrongPasswordOrDamaged
        case .unsupported:
            return RARWording.unsupported
        case .tooLarge:
            return RARWording.tooLarge
        case .unusableName:
            return ArchiveStandInWording.unusableName
        case .missingVolume:
            return RARWording.missingVolume
        case .missingVolumeNamed(let name):
            return RARWording.missingVolume(named: name)
        }
    }

    /// The error in English for the debug log, with the detail a sentence
    /// leaves out; it holds no name from inside the archive.
    package var logDescription: String {
        "RAR archive: \(self)" // l10n: no (debug log)
    }
}

/// The sentences of a RAR archive's refusals.
package enum RARWording {
    /// A RAR archive that does not hold together.
    package static var damaged: String {
        // Translators: Why a RAR archive (or a comic in one) could not be opened: its file is damaged or cut short. RAR is a format's name.
        InterfaceText.line("rar.damaged", "The RAR archive is damaged or incomplete.")
    }
    /// A RAR archive of many books that needs a password, which a batch
    /// import cannot ask for.
    package static var passwordProtected: String {
        // Translators: Why a RAR archive could not be imported: it is protected by a password.
        InterfaceText.line("rar.passwordProtected", "The RAR archive is protected by a password.")
    }
    /// RAR 3 and 4 cannot tell a wrong password from damage.
    package static var wrongPasswordOrDamaged: String {
        // Translators: Said and shown when a typed password does not open a RAR archive of a kind that cannot tell a wrong password from a damaged file.
        InterfaceText.line("rar.wrongPasswordOrDamaged", "Wrong password, or the archive is damaged.")
    }
    /// A RAR archive packed in a way this reader does not read.
    package static var unsupported: String {
        // Translators: Why a RAR archive could not be opened: it was packed in a way TextMouth does not read.
        InterfaceText.line("rar.unsupported", "The RAR archive is packed in a way TextMouth can't read.")
    }
    /// A RAR archive past what TextMouth holds or unpacks.
    package static var tooLarge: String {
        // Translators: Why a RAR archive could not be opened: it is larger than TextMouth can open.
        InterfaceText.line("rar.tooLarge", "The RAR archive is too large for TextMouth to open.")
    }
    /// A multi-volume RAR archive whose part `name` is missing.
    package static func missingVolume(named name: String) -> String {
        // Translators: Why a RAR archive could not be opened: it comes in several files (parts), and the one named is not among them. The argument is that file's name. What to do follows: the parts must be chosen together.
        InterfaceText.line("rar.missingVolumeNamed", "The RAR archive has several parts, and “\(name)” is missing. Put all the parts in one folder, then choose them together.")
    }
    /// Why a file named as a part of the archive `name` was left out of it: the archive says that it ends before it.
    package static func isWhole(_ name: String) -> String {
        // Translators: Why a RAR file could not be imported. Its name says that it is a part of the archive %@ (a file's name), but that archive was imported and has all its parts without this file. It follows the sentence "Could not import “Dune.part4.rar”."
        InterfaceText.line("rar.isWhole", "It isn't part of “\(name)”, which is complete without it.")
    }
    /// A multi-volume RAR archive whose parts' names don't match their order, as after one was renamed, so that none can be
    /// named as the missing one (`RARFileVolumes.missingName`). The advice can be followed on a Mac and on an iPhone, which
    /// sees only the files chosen or sent.
    package static var missingVolume: String {
        // Translators: Why a RAR archive could not be opened: it comes in several files (parts), and what the files hold is not in the order that their names say, as after someone renamed one. What to do follows: the parts must be chosen together.
        InterfaceText.line("rar.missingVolume", "The RAR archive has several parts, and their names don't match their order. Give the parts their original names, put them all in one folder, then choose them together.")
    }
}

/// A limit of the temporary ZIP shared by RAR, 7z and tar readers.
package enum ArchiveStandInWording {
    /// No name from inside a protected book needs to be revealed.
    package static var unusableName: String {
        // Translators: A file in a RAR, 7z or tar archive has no name, or its name cannot fit in the temporary ZIP used to read it.
        InterfaceText.line("archiveEntry.unusableName", "A file name in this archive is empty or too long for TextMouth to use.")
    }
}

// MARK: - A RAR Archive as a ZIP Archive

/// Stands a plain ZIP archive in for a RAR archive (FMT58), so every reader
/// of a ZIP, a comic book archive's and a batch import's among them, reads a
/// RAR archive with no code of its own. A 7z archive (FMT60), and a tar
/// archive or a compressed file (FMT61), are stood in for in the same way:
/// everything here is written against `OwnArchive`, and "RAR archive" below
/// means any of them.
///
/// The stand-in holds the RAR archive's files and folders stored, not
/// compressed, each file checked against the RAR archive's own CRC32 or
/// BLAKE2sp record as it is written. A file that fails its check, or does
/// not unpack, is written with no bytes and a checksum no empty file has, so
/// each ZIP reader refuses it in its own words (a comic's page as damaged, a
/// batch as an archive that cannot be read) and none of it is shown. Links
/// are left out.
///
/// A RAR archive is read anew when it is opened: its own file stays as it is
/// in the library, so a protected one stays protected on disk, and its
/// checksum stays the one the library knows it by. A protected archive's
/// stand-in is made in memory, as a protected ZIP's plain archive is
/// (`ZipDecryptor`); any other's is a temporary file, kept for a minute after
/// its last use so that the reads of one import (a comic's names, then its
/// pages) unpack it once (`RecentStandIn`).
package enum ArchiveStandIn {

    /// The most bytes a stand-in may hold: this writer makes no ZIP64.
    package static let largestArchive: Int64 = 0xFFFF_0000
    /// The complete plain ZIP of a protected book must fit on this device.
    package static let largestInMemory = min(Int64(ZipDecryptor.largestArchive), ArchiveReaderLimits.standard.memory)
    /// The most entries a stand-in may hold, for the same reason.
    package static let largestEntryCount = 0xFFFF

    // MARK: Asking About a File

    /// Whether the file at `url` starts with a RAR signature. Only its first
    /// bytes are read, so asking this of every archive a reader opens costs
    /// nothing; a self-extracting RAR archive, whose signature lies behind a
    /// program, answers false here and is found by `RARArchive.isRAR(fileAt:)`.
    package static func isRAR(fileAt url: URL) -> Bool {
        OwnArchives.kind(ofFileAt: url) == .rar
    }

    /// Whether the RAR archive at `url` needs a password: its headers are
    /// encrypted, or any of its files is. False for a file that is no RAR
    /// archive or cannot be read, and for a tar archive or compressed file
    /// (FMT61), which keeps no password and is not opened to ask.
    package static func isProtected(fileAt url: URL) -> Bool {
        guard let kind = OwnArchives.kind(ofFileAt: url), kind != .tar else { return false }
        do {
            return try OwnArchives.open(at: url).hasEncryptedFile
        } catch let error as any OwnArchiveError {
            return error.refusal == .passwordRequired
        } catch {
            return false
        }
    }

    // MARK: Making the Stand-In

    /// The stand-in of the protected RAR archive at `url`, made in memory
    /// with `password`, as it was typed and then in each Unicode form.
    /// - Throws: the archive's own error (`OwnArchiveError`): a wrong
    ///   password when no form of the password opens it, too large past what
    ///   a protected archive may hold in memory (`largestInMemory`).
    package static func plainArchive(ofFileAt url: URL, password: Secret) throws -> Data {
        try withEachForm(of: password) { form in
            try plainArchive(of: OwnArchives.open(at: url, password: form))
        }
    }

    /// The stand-in of `archive`, opened with its password, made in memory.
    /// Tests may supply a smaller limit.
    static func plainArchive<Source: OwnArchive>(of archive: Source, limit: Int64 = largestInMemory) throws -> Data {
        var output = MemoryArchiveOutput()
        try write(archive, to: &output, limit: min(limit, largestInMemory), passwordGiven: true)
        return output.data
    }

    /// What `body` makes with `password` as it was typed, and then with each
    /// Unicode form of it, the first that is not refused as the wrong
    /// password: a RAR archive's password was composed or not by its writer.
    /// - Throws: `wrongPassword` or `wrongPasswordOrDamaged` when no form
    ///   fits; any other error of `body` at once.
    package static func withEachForm<Made>(of password: Secret, _ body: (String) throws -> Made) throws -> Made {
        let typed = password.text
        var forms = [typed]
        for form in [typed.precomposedStringWithCanonicalMapping, typed.decomposedStringWithCanonicalMapping] {
            // String equality folds these forms together. The file distinguishes their bytes.
            if !forms.contains(where: { $0.utf8.elementsEqual(form.utf8) }) { forms.append(form) }
        }
        var refusal: any Error = RARError.wrongPassword
        // A typed password gets a fresh allowance for all its forms.
        // Remembered passwords already share the automatic allowance.
        let budget = ArchiveKeyBudget.forAttempt()
        for form in forms {
            do {
                return try budget.sharing { try body(form) }
            } catch let error as any OwnArchiveError
                where error.refusal == .wrongPassword || error.refusal == .wrongPasswordOrDamaged {
                refusal = error
            }
        }
        throw refusal
    }

    /// Whether the stand-in of `archive` fits what a stand-in may hold: its
    /// entries, and the bytes its files declare with every entry's headers
    /// (`largestArchive`, or `limit` in a test). A RAR archive that does not
    /// fit is extracted straight to disk instead (FR66,
    /// `ArchiveExtractor.extract(ownArchive:into:budget:isCancelled:progress:)`).
    package static func fits<Source: OwnArchive>(_ archive: Source, limit: Int64 = largestArchive) -> Bool {
        var total: Int64 = Int64(endRecordSize)
        guard archive.members.count <= largestEntryCount, total <= limit else { return false }
        for member in archive.members where !member.isLink {
            // Each entry's two headers and descriptor, its name twice, and its bytes.
            let headers = Int64(localHeaderSize + centralHeaderSize + dataDescriptorSize + 2 * zipName(of: member).utf8.count)
            total = total.clampedPlus(headers.clampedPlus(member.unpackedSize ?? 0))
            if total > limit { return false }
        }
        return true
    }

    /// Both ZIP headers store the folder's trailing slash, even when the
    /// source archive marks the folder only by its attributes.
    private static func zipName(of member: some OwnArchiveMember) -> String {
        member.isDirectory && !member.name.hasSuffix("/") ? member.name + "/" : member.name
    }

    /// Hosted launches must never sweep a running app's temporary folder.
    private static var temporaryFolder: URL {
        let runtime = TextMouthRuntime.current
        return runtime.isHostedTest ? runtime.homeDirectory : FileManager.default.temporaryDirectory
    }

    /// What the name of every on-disk stand-in begins and ends with, 7z's and tar's too.
    private static let temporaryPrefix = "rar-" // l10n: no (temporary file name)
    private static let temporarySuffix = ".zip" // l10n: no (temporary file name)

    /// The name of the stand-in known by `id`.
    private static func temporaryName(_ id: UUID) -> String {
        temporaryPrefix + id.uuidString + temporarySuffix
    }

    /// Clears the temporary ZIPs a quit or crash left behind (B46).
    package static func removeLeftovers() {
        removeLeftovers(in: temporaryFolder)
    }

    /// How old a file under its first name (`FileArchiveOutput.makingExtension`)
    /// must be, in seconds, before the sweep takes it for one that a stop left:
    /// a writer locks and renames its own at once.
    private static let oldestBeingMade: time_t = 3_600

    /// Match only direct children with the exact spelling the writer generates.
    /// - Parameter locked: Whether a stand-in in use is told by its lock, as
    ///   on a Mac, or else by this process having made it (`FileLocks`);
    ///   tests pass the other.
    static func removeLeftovers(in folder: URL, locked: Bool = FileLocks.areTaken) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(temporaryPrefix) {
            let isBeingMade = name.hasSuffix("." + FileArchiveOutput.makingExtension)
            let finalName = isBeingMade ? String(name.dropLast(FileArchiveOutput.makingExtension.count + 1)) : name
            guard finalName.hasSuffix(temporarySuffix),
                  let id = UUID(uuidString: String(finalName.dropFirst(temporaryPrefix.count).dropLast(temporarySuffix.count))),
                  finalName == temporaryName(id) else { continue }
            if !locked, FileArchiveOutput.madeHere.withLock({ $0.contains(finalName) }) { continue }
            let path = folder.appendingPathComponent(name, isDirectory: false).path
            // On a Mac, a writer or the minute-long cache here or in another
            // copy holds the lock. Never wait, follow a link or remove a tree.
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            // Its writer may not hold the lock yet (B89).
            if isBeingMade, time(nil) - info.st_mtimespec.tv_sec < oldestBeingMade { continue }
            let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | FileLocks.openFlags)
            guard descriptor >= 0 else { continue }
            defer { close(descriptor) }
            guard unlink(path) == 0 else { continue }
            // Logged as the extraction directories' sweep logs its own: by
            // TextMouth's own name for the file, and the space it gave back.
            DiagnosticLog.event(.import, "ARCHIVE_STAND_IN_REMOVED: \(name): \(info.st_size) bytes left by an earlier launch")
        }
    }

    /// The stand-in of the RAR archive at `url`, opened for reading from a
    /// temporary file: the one made last when it was made from this very
    /// file (`RecentStandIn`), or a new one.
    /// - Throws: `RARError`, among them `passwordRequired` for a protected
    ///   archive; the file system's error when the file cannot be written.
    package static func temporaryArchive(ofFileAt url: URL) throws -> Archive {
        let source = RecentStandIn.Source(of: url)
        if let source, let archive = RecentStandIn.reopen(made: source) { return archive }
        // A hosted process can open an archive before it has made its library.
        if TextMouthRuntime.current.isHostedTest {
            try FileManager.default.createDirectory(at: temporaryFolder, withIntermediateDirectories: true)
        }
        let file = temporaryFolder.appendingPathComponent(temporaryName(UUID()))
        let output = try FileArchiveOutput(creatingLockedFileAt: file)
        do {
            // Stored members may never invoke a decoder. Ask between their
            // chunks too, and let the catch below discard any partial file.
            let cancellation = ImportCancellation.current
            try writeStandIn(
                of: OwnArchives.open(at: url), passwordGiven: false, to: file,
                lockedOutput: output, isCancelled: { cancellation?.isCancelled ?? false }
            )
            let archive = try Archive(url: file, accessMode: .read)
            // A file that cannot be told again (its size or date unread) is
            // not kept: the open archive reads through its own descriptor.
            if let source {
                RecentStandIn.keep(file, lockedBy: output.handle, madeFrom: source)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
            return archive
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The temporary stand-in made last, kept while it is in use and for a
    /// minute after, so that a comic's import, which reads its names and
    /// then its pages, unpacks the RAR archive once and not twice. Only one
    /// is kept: the next RAR archive's replaces it. An open `Archive` reads
    /// through its own descriptor, so removing the file never disturbs one.
    package enum RecentStandIn {
        /// How long the stand-in is kept after its last use.
        package static let keptFor: TimeInterval = 60

        /// What tells a RAR archive's file from another, or from itself
        /// changed: its path, its file number, its size, and its date.
        package struct Source: Equatable, Sendable {
            package let path: String
            package let fileNumber: Int
            package let size: Int64
            package let modified: Date

            /// The file at `url` as it is now; nil when it cannot be read.
            package init?(of url: URL) {
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
                      let size = (attributes[.size] as? NSNumber)?.int64Value,
                      let modified = attributes[.modificationDate] as? Date else { return nil }
                path = url.resolvingSymlinksInPath().path
                fileNumber = (attributes[.systemFileNumber] as? NSNumber)?.intValue ?? 0
                self.size = size
                self.modified = modified
            }
        }

        /// The stand-in kept, what it was made from, and when it was last used.
        private struct Kept: Sendable {
            let file: URL
            /// Keeps the writer's lock, on a Mac, until replacement or expiry.
            let lock: FileHandle
            let source: Source
            var lastUsed: Date
        }

        /// The stand-in kept, if any, and how many stand-ins have been kept
        /// since launch (for tests).
        private static let state = OSAllocatedUnfairLock<(kept: Kept?, made: Int)>(initialState: (nil, 0))

        /// How many stand-ins have been kept since launch, for tests.
        package static var madeCount: Int { state.withLock { $0.made } }

        /// The kept stand-in opened again, when it was made from `source`.
        /// The kept stand-in opened again, when it was made from `source`;
        /// nil when it was not, or another thread has just replaced it.
        package static func reopen(made source: Source) -> Archive? {
            let file: URL? = state.withLock { state in
                guard let kept = state.kept, kept.source == source else { return nil }
                state.kept?.lastUsed = Date()
                return kept.file
            }
            guard let file else { return nil }
            do {
                let archive = try Archive(url: file, accessMode: .read)
                scheduleExpiry()
                return archive
            } catch {
                return nil
            }
        }

        /// Keeps `file`, the stand-in just made from `source`, in place of the
        /// one kept before, which is removed.
        package static func keep(_ file: URL, lockedBy lock: FileHandle, madeFrom source: Source) {
            let replaced = state.withLock { state -> URL? in
                defer { state = (Kept(file: file, lock: lock, source: source, lastUsed: Date()), state.made + 1) }
                return state.kept?.file
            }
            if let replaced { try? FileManager.default.removeItem(at: replaced) }
            scheduleExpiry()
        }

        /// Removes the stand-in kept once it has gone unused for `keptFor`.
        private static func scheduleExpiry() {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + keptFor) {
                let expired = state.withLock { state -> URL? in
                    guard let kept = state.kept, Date().timeIntervalSince(kept.lastUsed) >= keptFor else { return nil }
                    state.kept = nil
                    return kept.file
                }
                if let expired { try? FileManager.default.removeItem(at: expired) }
            }
        }
    }

    /// Writes the stand-in of the RAR archive at `url` to a new file at
    /// `file`, within the limits a batch import keeps: its entries, the size
    /// it unpacks to, and the space left on the disk (`ArchiveLimits`).
    /// - Throws: `RARError`; `ArchiveBudgetError` past a limit;
    ///   `ImportCancelled` when `isCancelled` says to stop.
    package static func writeStandIn(ofFileAt url: URL, to file: URL, isCancelled: ImportCancellationCheck = { false }) throws {
        try writeStandIn(of: OwnArchives.open(at: url), passwordGiven: false, to: file, isCancelled: isCancelled)
    }

    /// Writes the stand-in of `archive`, opened with a password when
    /// `passwordGiven` (FR65), to a new file at `file`, within the limits
    /// a batch import keeps, as `writeStandIn(ofFileAt:to:isCancelled:)` does.
    /// - Parameter limit: the most bytes the stand-in may hold, and the most
    ///   that may be unpacked for it (`largestArchive`); tests give less.
    /// - Parameter lockedOutput: For a cached ZIP, write through the handle
    ///   the caller already locked and will keep open.
    package static func writeStandIn<Source: OwnArchive>(
        of archive: Source, passwordGiven: Bool, to file: URL, limit: Int64 = largestArchive,
        lockedOutput: FileArchiveOutput? = nil,
        isCancelled: ImportCancellationCheck = { false }
    ) throws {
        try ArchiveBudget().admit(ArchiveInspection(of: archive), extractingInto: file.deletingLastPathComponent())
        var output = try lockedOutput ?? FileArchiveOutput(creatingFileAt: file)
        defer { if lockedOutput == nil { output.close() } }
        try write(archive, to: &output, limit: limit, passwordGiven: passwordGiven, isCancelled: isCancelled)
    }

    // MARK: Writing

    /// What the central directory records of one entry.
    private struct Entry {
        /// The entry's path, in UTF-8.
        let name: [UInt8]
        /// The CRC32 recorded for the entry's bytes.
        let checksum: UInt32
        /// The entry's size.
        let size: UInt32
        /// The offset of the entry's local header.
        let offset: UInt32
    }

    /// The checksum recorded for a file that could not be unpacked: an empty
    /// entry's real CRC32 is 0, so no reader takes the entry as sound.
    package static let failedEntryChecksum: UInt32 = 0xDEAD_DA7A

    /// Writes `archive` as a stored ZIP archive to `output`.
    /// - Parameters:
    ///   - limit: the most bytes the stand-in may hold, and the most that
    ///     may be unpacked for it, kept or not.
    ///   - passwordGiven: whether a password was given, which a file that
    ///     does not open then judges.
    private static func write<Source: OwnArchive, Target: ArchiveOutput>(
        _ archive: Source, to output: inout Target, limit: Int64, passwordGiven: Bool,
        isCancelled: ImportCancellationCheck = { false }
    ) throws {
        guard archive.members.count <= largestEntryCount else { throw Source.Failure.tooManyMembers }
        var entries: [Entry] = []
        // Reserve the directory as we go. Checking just before appending
        // it misses the second copy of every name and the end record.
        var directoryBytes = Int64(endRecordSize)
        guard limit >= directoryBytes else { throw Source.Failure.memberTooLarge }
        // The bytes unpacked so far, kept or dropped. A file that fails is
        // cut from the stand-in, and a RAR 5 file may declare no size, which
        // no budget then counts: without this count, an archive of files
        // that each unpack to the limit and then fail would be unpacked
        // file after file, with no end the limit could set.
        var unpacked: Int64 = 0
        // Whether an encrypted file has unpacked soundly, which proves the password.
        var passwordIsProven = archive.headersAreEncrypted
        for (index, member) in archive.members.enumerated() where !member.isLink {
            if isCancelled() { throw ImportCancelled() }
            let name = Array(zipName(of: member).utf8)
            guard !member.name.isEmpty, name.count <= ZipDecryptor.longestName else { throw Source.Failure.unusableName }
            let start = output.count
            directoryBytes += Int64(centralHeaderSize + name.count)
            let dataEnd = limit - directoryBytes - Int64(dataDescriptorSize)
            guard start + Int64(localHeaderSize + name.count) <= dataEnd else { throw Source.Failure.memberTooLarge }
            try output.append(localHeader(name: name)[...])
            var checksum: UInt32 = 0
            var size: Int64 = 0
            if member.isFile {
                do {
                    var crc = ArchiveCRC32()
                    try archive.unpack(memberAt: index, limit: limit) { piece in
                        if isCancelled() { throw ImportCancelled() }
                        unpacked += Int64(piece.count)
                        guard unpacked <= limit, output.count + Int64(piece.count) <= dataEnd else {
                            throw Source.Failure.memberTooLarge
                        }
                        try output.append(piece)
                        crc.update(piece)
                    }
                    checksum = crc.value
                    size = output.count - start - Int64(localHeaderSize + name.count)
                    if member.isEncrypted { passwordIsProven = true }
                } catch let error as Source.Failure
                    where isOneFilesFailure(error.refusal, passwordIsProven: passwordIsProven || !member.isEncrypted) {
                    // Nothing of a file that failed is kept: its entry holds
                    // no bytes, and a checksum that says so.
                    try output.truncate(to: start + Int64(localHeaderSize + name.count))
                    checksum = failedEntryChecksum
                }
            }
            guard start <= limit, size <= limit else { throw Source.Failure.memberTooLarge }
            try output.append(dataDescriptor(checksum: checksum, size: UInt32(size))[...])
            entries.append(Entry(name: name, checksum: checksum, size: UInt32(size), offset: UInt32(start)))
        }
        guard output.count <= limit - directoryBytes else { throw Source.Failure.memberTooLarge }
        try output.append(centralDirectory(of: entries, at: UInt32(output.count))[...])
    }

    /// Whether `error` refuses one file and leaves the archive's others
    /// readable: damage to that file's own data. A password that is missing
    /// or wrong, a way of packing this reader does not read, and a size past
    /// the limits refuse the whole archive. While no file has proven the
    /// password, a file that cannot say whether its password or its data is
    /// at fault refuses the archive too, in those words.
    private static func isOneFilesFailure(_ refusal: OwnArchiveRefusal, passwordIsProven: Bool) -> Bool {
        switch refusal {
        case .damaged: return true
        case .wrongPasswordOrDamaged: return passwordIsProven
        default: return false
        }
    }

    // MARK: ZIP Records

    /// The size of a local header before its name.
    private static let localHeaderSize = 30
    /// The size of a central directory record before its name.
    private static let centralHeaderSize = 46
    /// The size of the record after an entry's data.
    private static let dataDescriptorSize = 16
    /// The size of the record that ends the archive.
    private static let endRecordSize = 22
    /// The flags of every entry: sizes follow the data (bit 3), and the
    /// name is UTF-8 (bit 11).
    private static let flags: UInt16 = 0x0808
    /// The date every entry carries, January 1, 1980: a stand-in keeps no times.
    private static let date: UInt16 = 0x0021

    /// `value` as little-endian bytes.
    private static func bytes<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
        (0..<(Value.bitWidth / 8)).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// The local header of an entry named `name`, whose checksum and sizes
    /// follow its data.
    private static func localHeader(name: [UInt8]) -> [UInt8] {
        var header = bytes(UInt32(0x0403_4B50)) + bytes(UInt16(20)) + bytes(flags)
        // Stored, no time, the fixed date, and no checksum or sizes yet.
        header += bytes(UInt16(0)) + bytes(UInt16(0)) + bytes(date)
        header += bytes(UInt32(0)) + bytes(UInt32(0)) + bytes(UInt32(0))
        header += bytes(UInt16(name.count)) + bytes(UInt16(0))
        return header + name
    }

    /// The record after an entry's data: its checksum and its size, twice,
    /// since stored bytes are as long packed as unpacked.
    private static func dataDescriptor(checksum: UInt32, size: UInt32) -> [UInt8] {
        bytes(UInt32(0x0807_4B50)) + bytes(checksum) + bytes(size) + bytes(size)
    }

    /// The central directory of `entries` and the record that ends the
    /// archive, for a directory that starts at `offset`.
    private static func centralDirectory(of entries: [Entry], at offset: UInt32) -> [UInt8] {
        var directory: [UInt8] = []
        for entry in entries {
            directory += bytes(UInt32(0x0201_4B50)) + bytes(UInt16(20)) + bytes(UInt16(20)) + bytes(flags)
            directory += bytes(UInt16(0)) + bytes(UInt16(0)) + bytes(date)
            directory += bytes(entry.checksum) + bytes(entry.size) + bytes(entry.size)
            directory += bytes(UInt16(entry.name.count))
            // No extra field, no comment, disk 0, no attributes.
            directory += [UInt8](repeating: 0, count: 2 + 2 + 2 + 2 + 4)
            directory += bytes(entry.offset) + entry.name
        }
        var end = bytes(UInt32(0x0605_4B50)) + bytes(UInt16(0)) + bytes(UInt16(0))
        end += bytes(UInt16(entries.count)) + bytes(UInt16(entries.count))
        end += bytes(UInt32(directory.count)) + bytes(offset) + bytes(UInt16(0))
        return directory + end
    }
}
