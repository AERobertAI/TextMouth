import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - A Converted File Never Stays Beside Its Source (FU107)

/// What this device notes of the conversion of a library book (B06) before
/// the converted files take their names beside the files they were made from,
/// until one of each two is gone.
///
/// iOS may end an app that left the screen, and a Mac can lose power, while
/// both are there. A converted file that the book's record doesn't name would
/// stay for good, and count as a track of its own once the folder is read
/// again; so would a source whose converted file the book plays by then.
/// Nothing in the package tells such a file from one the listener put there,
/// so the next launch goes by this note
/// (`LibraryViewModel.settleStoppedConversions(access:)`): a file counts as
/// TextMouth's own only while its identity, size and modification time
/// match the file TextMouth wrote.
struct AudioConversionJournal: Sendable {
    /// A conversion may read two files for one track. Both have to be
    /// the same when we retire them, even if a correction first appeared
    /// after the conversion and has the expected name.
    struct Source: Equatable, Sendable {
        let audio: OriginalFileStamp
        let correction: OriginalFileStamp?

        /// An unreadable file is never proof that a source is unchanged.
        init?(of url: URL) {
            guard let audio = OriginalFileStamp(of: url) else { return nil }
            self.audio = audio
            if let companion = OwnAudioConverter.companion(of: url) {
                guard let correction = OriginalFileStamp(of: companion) else { return nil }
                self.correction = correction
            } else {
                correction = nil
            }
        }
    }

    /// One file of the book, and the one made from it.
    struct File: Codable, Equatable, Sendable {
        /// The source's path from the folder of the book's audio.
        var source: String
        /// The source as it was converted.
        var sourceStamp: FileStamp
        /// An unrelated file can take the source's place with the same stamp.
        var sourceIdentity: FileIdentity?
        /// A WavPack correction is moved with its track. Identify it too.
        var correction: OriginalFileStamp?
        /// The converted file, whose stamp its new name leaves as it is.
        var convertedStamp: FileStamp
        /// Renaming a track keeps its device and inode. A file already
        /// there can have the same size and date, even with different
        /// sound. Older notes lack this proof and leave both files alone.
        var convertedIdentity: FileIdentity?
    }

    /// The note, as it is kept in JSON.
    struct Record: Codable, Equatable, Sendable {
        var bookID: UUID
        var files: [File]
    }

    /// Where the note is kept.
    let url: URL
    let record: Record
    /// The note's file, on a Mac locked until the last copy of this value
    /// goes, or TextMouth ends. While a conversion goes on, no other launch can
    /// take it for a leftover: a second TextMouth would remove the converted
    /// files as the first goes on to delete the ones they were made from.
    private let hold: FileHandle

    // MARK: Beginning and Finishing

    /// Notes `conversions` of the book `bookID`, whose converted files are
    /// about to take their names, in a file of its own in `folder`; `base` is
    /// the folder of the book's audio. Nil when that can't be written, which
    /// only the debug log says: a stop in the next moment could then leave a
    /// file behind, as it did before there were notes.
    static func begin(
        for bookID: UUID,
        _ conversions: [ImportAudioConverter.Conversion],
        in base: URL,
        sources: [URL: Source] = [:],
        folder: URL = MachineLocalPaths.conversionJournals
    ) -> AudioConversionJournal? {
        let files = conversions.compactMap { conversion -> File? in
            guard let source = sources[conversion.source] ?? Source(of: conversion.source),
                  let converted = OriginalFileStamp(of: conversion.converted) else { return nil }
            return File(
                source: AudioBookParser.relativeName(of: conversion.source, in: base),
                sourceStamp: source.audio.stamp, sourceIdentity: source.audio.identity, correction: source.correction,
                convertedStamp: converted.stamp, convertedIdentity: converted.identity
            )
        }
        let url = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let record = Record(bookID: bookID, files: files)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let hold = lock(url, creating: true) else { throw CocoaError(.fileWriteUnknown) }
            try hold.write(contentsOf: JSONEncoder().encode(record))
            // On the disk before any file takes its name, or a power loss could leave the file and no note.
            try hold.synchronize()
            return AudioConversionJournal(url: url, record: record, hold: hold)
        } catch {
            try? FileManager.default.removeItem(at: url)
            DiagnosticLog.event(.storage, "CONVERSION_NOT_NOTED: \(LibraryViewModel.loggable(error))")
            return nil
        }
    }

    /// Opens the note at `url`, on a Mac for one alone, in this TextMouth or
    /// another; nil while somebody holds it, or when it can't be opened. The
    /// lock is taken as the file is opened or made, so no moment lies between.
    ///
    /// An iPhone runs one TextMouth, which converts one book after another, so
    /// nothing needs the lock there (`FileLocks`).
    private static func lock(_ url: URL, creating: Bool = false) -> FileHandle? {
        let descriptor = open(url.path, O_RDWR | O_CLOEXEC | FileLocks.openFlags | (creating ? O_CREAT | O_EXCL : 0), 0o600)
        return descriptor < 0 ? nil : FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// Removes the note once no source is left beside its converted file in
    /// `base`: the book plays the converted files and the sources are gone,
    /// or the other way round. Until then the next launch needs it, and also
    /// when `base` is gone: a book moved meanwhile took both files along.
    func finishIfDone(in base: URL) {
        guard FileManager.default.fileExists(atPath: base.path), pairs(in: base).isEmpty else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Every note in `folder` that no conversion under way holds; none when
    /// there is no such folder.
    static func leftovers(in folder: URL = MachineLocalPaths.conversionJournals) -> [AudioConversionJournal] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().compactMap { name in
            let url = folder.appendingPathComponent(name)
            guard let hold = lock(url), let data = try? hold.readToEnd(),
                  let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
            return AudioConversionJournal(url: url, record: record, hold: hold)
        }
    }

    // MARK: Settling

    /// Each source in `base` and the file made from it, while both are there
    /// just as they were noted.
    private func pairs(in base: URL) -> [ImportAudioConverter.Conversion] {
        record.files.compactMap { file in
            let source = base.appendingPathComponent(file.source)
            // The note may be read after a restart, which can give the
            // volume another device number: each file is known by its inode.
            guard let now = Source(of: source), Self.isNoted(now.correction, as: file.correction),
                  let noted = file.sourceIdentity, now.audio.identity.isSameFile(asNoted: noted),
                  now.audio.stamp == file.sourceStamp,
                  let identity = file.convertedIdentity,
                  let converted = Self.convertedFile(beside: source, file.convertedStamp, identity: identity) else { return nil }
            return ImportAudioConverter.Conversion(
                source: source, converted: converted, duration: 0, secondsTaken: 0,
                bytesBefore: file.sourceStamp.byteCount, bytesAfter: file.convertedStamp.byteCount, bitRate: nil
            )
        }
    }

    /// The file beside `source` with the noted identity and stamp under one of the
    /// names its converted file can have taken
    /// (`ImportAudioConverter.givingFinalName(_:)`): "03.m4a", or, when others
    /// had that and the next, "03 2.m4a", "03 3.m4a", ….
    private static func convertedFile(beside source: URL, _ stamp: FileStamp, identity: FileIdentity) -> URL? {
        let stem = source.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let name = ImportAudioConverter.candidateName(stem: stem, number: number)
            let file = source.deletingLastPathComponent().appendingPathComponent(name)
            guard let found = OriginalFileStamp(of: file) else { return nil }
            if found.stamp == stamp, found.identity.isSameFile(asNoted: identity) { return file }
            number += 1
        }
    }

    /// Whether the correction file beside a source now is the one the note
    /// has (`OriginalFileStamp.isSameFile(asNoted:)`), or there is none now.
    /// One that came since, where none was noted, isn't the conversion's.
    ///
    /// One that went since is no change of the track: a correction goes
    /// before its track does (`ImportAudioConverter.removeSources(of:)`,
    /// `keepSources(of:from:inPackage:)`), so a stop between the two leaves
    /// the track without it, and nothing is there for settling to lose.
    private static func isNoted(_ now: OriginalFileStamp?, as noted: OriginalFileStamp?) -> Bool {
        switch (now, noted) {
        case (nil, _): return true
        case let (now?, noted?): return now.isSameFile(asNoted: noted)
        case (_?, nil): return false
        }
    }

    /// Makes one file of each two that a stop left in the package of `book`,
    /// the row of the note's book, by which of them the book plays:
    ///
    /// - The source: the converted file is removed, once the manifest and the
    ///   record name the source again.
    /// - The converted file: the source is moved among the package's kept
    ///   originals, whatever Settings says, so nothing the listener had goes.
    /// - Both, or neither, as once something else has changed the book: both
    ///   files stay, and so does everything that isn't as it was noted.
    /// - Throws: Why nothing is known, or something could not be done, now:
    ///   the book's files are in the cloud, or its record or manifest can't be
    ///   read. The note is then needed again.
    @MainActor
    func settle(_ book: Book, access: MaintenanceFileAccess) throws {
        try access.requireOnThisMac(book, reading: [.content, .record])
        let package = book.tmbDirectory
        let isFolder = try book.bookFileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let base = isFolder ? book.bookFileURL : book.bookFileURL.deletingLastPathComponent()
        let saved = try recorded(package, access)
        let index = saved.contentIndex
        if isFolder, index == nil { throw CocoaError(.fileReadCorruptFile) }

        /// Whether the book plays the file at `url`.
        func isPlayed(_ url: URL) -> Bool {
            guard isFolder else { return url.lastPathComponent == book.bookFileURL.lastPathComponent }
            return index?.renamingAudioFiles([AudioBookParser.relativeName(of: url, in: base): ""]) != index
        }
        let both = pairs(in: base)
        let strays = both.filter { isPlayed($0.source) && !isPlayed($0.converted) }
        let replaced = both.filter { isPlayed($0.converted) && !isPlayed($0.source) }

        if isFolder, !strays.isEmpty {
            guard try ImportAudioConverter.renameTracks(of: strays.map(\.reversed), inManifestOf: base, bookID: book.id) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } else if !isFolder, let unused = strays.first?.converted ?? replaced.first?.source {
            // Either write can fail. The library may still name the source
            // when the record advanced, or the record may be the one behind.
            // Both must name the file that will stay in place.
            if saved.metadata.originalFileName == unused.lastPathComponent {
                LibraryPersistenceService.saveBookInfo(for: book)
                LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
            }
            guard try recorded(package, access).metadata.originalFileName == book.bookFileURL.lastPathComponent else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        for stray in strays {
            let path = AudioEditPackage.path(of: stray.converted, in: package)
            try FileManager.default.removeItem(at: stray.converted)
            StoreFetch.noteDeleted([path].compactMap { $0 }, in: package)
        }
        for conversion in replaced {
            try FileImportService.retireSource(of: conversion, from: base, inPackage: package, keepingOriginal: true)
        }
        try FileManager.default.removeItem(at: url)
        DiagnosticLog.event(
            .storage,
            "CONVERSION_SETTLED: \(book.diagnosticTitle): a stop left \(strays.count) converted file(s), removed, and \(replaced.count) original(s), kept"
        )
    }

    /// The record in `package`, as it is on the disk now.
    private func recorded(_ package: URL, _ access: MaintenanceFileAccess) throws -> BookInfo {
        try access.read(TextMouthPaths.bookInfoPath(in: package)) { try BookInfo.load(from: package) }
    }
}

// MARK: - At Launch

extension LibraryViewModel {
    /// Settles the conversions a stop left half-way (`AudioConversionJournal`)
    /// before any other launch pass, or any reader, looks at the books: on the
    /// calling thread, as `settleStoppedRereads(access:)` does. With no note,
    /// as at nearly every launch, it only lists one folder of this device's
    /// own. A note of a book this library doesn't hold waits for the library
    /// that does.
    /// - Parameter bookID: The one book to settle, before it is converted
    ///   again: what a launch had to leave, as while its files were in the
    ///   cloud, would else stay for good beside what is converted now.
    func settleStoppedConversions(ofBook bookID: UUID? = nil, access: MaintenanceFileAccess = .live) {
        let folder = home.localFolder(MachineLocalPaths.conversionJournals)
        for journal in AudioConversionJournal.leftovers(in: folder) where bookID == nil || journal.record.bookID == bookID {
            guard let row = bookByID(journal.record.bookID) else { continue }
            let boundary = StorageBoundary.shared
            do {
                try boundary.perform(.audioEditing) { _ in
                    try journal.settle(boundary.rebasedToCurrent(row), access: access)
                }
            } catch {
                DiagnosticLog.event(.storage, "CONVERSION_NOT_SETTLED: \(row.diagnosticTitle): \(Self.loggable(error, for: row))")
            }
        }
    }
}
