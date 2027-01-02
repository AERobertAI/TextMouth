import Foundation
import TextMouthBase
import TextMouthParsers

// EditedTextTravel.swift: text edited with Edit Text travels with its book (FU26).
//
// A text book's edit lives in content.md, which each device reads for itself from the book's own
// file, so content.md never travels. The edit travels as one file of the package beside it,
// `.editedText.json`, which the changed-content path carries like any other file (B37): the whole
// edited text, its digest, and when the edit was taken. A device reconciles the file with its own
// content.md whenever its backup looks at its books: it writes the file from an edit made here, or
// takes the file's text as an edit made elsewhere, through the check that takes an edit saved while
// TextMouth was closed, so the book's places move with their words. An audiobook's edit is written
// into its transcript, which travels already.
//
// Nothing a person wrote is replaced without a copy kept beside content.md first. A device that only takes
// what others write keeps none, as long as each new edit was written over the one it holds.
// research/SYNC-BOOK-DATA-2026-11-30.md is the design.

/// The edit of a book's text as it travels: `.editedText.json` in the book's package.
struct EditedTextEnvelope: Codable, Equatable, Sendable {
    /// The layout this TextMouth writes and reads; a file of a later layout is left alone.
    static let currentVersion = 1

    /// The layout the file is written in.
    var formatVersion = EditedTextEnvelope.currentVersion
    /// When the edit was taken on the device that made it, or, for a drop, when it was dropped.
    var takenAt: Date
    /// The digest of the edited content.md's bytes (`EditedText.cacheDigest`); nil for a drop.
    var digest: String?
    /// The whole edited content.md; nil for a drop: the edit was replaced on purpose by the text
    /// of the book's own file (Redo Text Extraction, a re-read in another encoding).
    var text: String?
    /// The digests of the edits it was written over (`EditedText.writtenOver`); nil for a drop, for a book's
    /// first edit, and from TextMouth 0.6.17 or earlier.
    var writtenOver: [String]?

    /// Whether the envelope says the edit was dropped.
    var isDrop: Bool { text == nil }
}

/// Writing, reading, and reconciling a book's traveling edit.
enum EditedTextTravel {
    /// The file's name in a package. Hidden, because an older TextMouth takes any other name it
    /// does not know for the book's own file (`FileImportService.isPackageContentName`).
    static let fileName = ".editedText.json"

    /// Where the traveling edit of the package at `package` is.
    static func url(in package: URL) -> URL {
        package.appendingPathComponent(fileName)
    }

    /// How the file is written: sorted keys and whole seconds, so one edit is always the same bytes.
    private static func encoded(_ envelope: EditedTextEnvelope) throws -> Data {
        try StoredJSON.encoder(.sortedKeys, isoDates: true).encode(envelope)
    }

    /// The traveling edit in the package at `package`; nil when there is none, when it is only in
    /// the cloud (nothing is downloaded), when it does not decode, and when a later TextMouth wrote it.
    static func read(in package: URL) -> EditedTextEnvelope? {
        let data = DatalessFiles.withoutDownloading { try? Data(contentsOf: url(in: package)) }
        guard let data else { return nil }
        let decoder = StoredJSON.decoder(isoDates: true)
        guard let envelope = try? decoder.decode(EditedTextEnvelope.self, from: data),
              envelope.formatVersion == EditedTextEnvelope.currentVersion else { return nil }
        return envelope
    }

    /// Writes `envelope` as the traveling edit of the package at `package`, in one step.
    static func write(_ envelope: EditedTextEnvelope, in package: URL) throws {
        try SavedFile.write(encoded(envelope), to: url(in: package))
    }

    /// Notes that the edit of the book in `package` was replaced on purpose by the text of the
    /// book's own file, so the listener's other devices follow. Only a package that already holds a
    /// traveling edit is written to: a library that never synced gets no file (R1). Nothing is
    /// thrown: a note that can't be written leaves the edit to travel as it was.
    /// - Parameter date: when it was replaced; nil for now (`time(in:now:)`).
    static func noteDropped(in package: URL, at date: Date? = nil) {
        guard holdsTravelingText(in: package) else { return }
        try? writeDrop(in: package, at: date ?? time(in: package))
    }

    /// Writes a drop dated `date` as the traveling edit of the package at `package`: the edit was replaced
    /// on purpose then, by Redo Text Extraction, a re-read, or Replace Existing (`noteDropped(in:at:)`,
    /// `DuplicateReplacement`).
    static func writeDrop(in package: URL, at date: Date) throws {
        try write(EditedTextEnvelope(takenAt: date, digest: nil, text: nil), in: package)
    }

    /// Whether the package at `package` holds an edit that travels, not a drop: one the listener's other
    /// devices may hold too.
    static func holdsTravelingText(in package: URL) -> Bool {
        read(in: package).map { !$0.isDrop } ?? false
    }

    /// The time of an edit or a drop made at `now` in the package at `package`: after the one that has traveled there by
    /// then, whatever the clocks say. With this device's clock behind, or the other's ahead, the text that was written over
    /// would come back at every look, since the later of two edits wins.
    static func time(in package: URL, now: Date = Date()) -> Date {
        read(in: package).map { max(now, $0.takenAt.addingTimeInterval(1)) } ?? now
    }

    // MARK: Deciding

    /// What reconciling a device's own edit with the traveling one calls for.
    enum Decision: Equatable, Sendable {
        /// The two agree, or there is nothing on either side.
        case nothing
        /// The device's edit is the newer, or the only one: the file is written from it.
        case publish
        /// The traveling edit is the newer, or the only one: the device takes its text.
        case take
        /// The traveling file says the edit was dropped after this device's was taken. The device's
        /// text is left as it is, for the listener to read again from the book's file when they wish.
        case dropped
    }

    /// The decision for a device whose content.md holds the edit `local` (nil when it holds none)
    /// and whose package holds `traveling` (nil when it holds none). Of two edits that differ, the
    /// one taken later wins, on every device alike. The file has whole seconds, and the row in memory
    /// has more: of two edits taken in one second, each device would send its own again and again. Pure.
    static func decide(local: EditedText?, traveling: EditedTextEnvelope?) -> Decision {
        guard let traveling else { return local == nil ? .nothing : .publish }
        guard let local else { return traveling.isDrop ? .nothing : .take }
        let isLater = local.takenAt.timeIntervalSince(traveling.takenAt) >= 1
        if traveling.isDrop { return isLater ? .publish : .dropped }
        if traveling.digest == local.cacheDigest { return .nothing }
        return isLater ? .publish : .take
    }

    // MARK: Reconciling

    /// What reconciling one book did.
    enum Outcome: Sendable {
        /// Nothing changed.
        case nothing
        /// The traveling file was written from this device's edit; the backup uploads it.
        case published
        /// The traveling edit was taken as the book's text: the book as its record now holds it, the
        /// places the take moved, and the copy kept of text a person had written here, if any.
        case taken(committed: Book, movedPlaces: MovedPlaces?, keptCopy: URL?)
        /// The traveling edit could not be taken now (the book's text here is outdated, its own file
        /// is not here or changed, a file is only in the cloud): a later look tries again.
        case waits
        /// The traveling edit can't be taken here at all (its text does not read as a book on this
        /// TextMouth); the device's text is as it was, and the edit is not tried again in this run.
        case refused
    }

    /// Reconciles the edit of `book`, a text book that is not in use, with its package's traveling
    /// edit (`decide(local:traveling:)`), as storage work. The caller has checked that the book is
    /// free: not open in a reader, not being edited, exported, or read again.
    ///
    /// Taking an edit:
    /// - waits while this device's text of the book is outdated, and while the book's file is not
    ///   the one the text was read from, since the check that takes an edit compares both; a book
    ///   never read here takes the edit as its first reading, so it is never read here without it;
    /// - keeps a copy beside content.md of any text there that TextMouth did not write (an edit of
    ///   this device's own that lost, or a save no edit took), before anything is replaced; an edit
    ///   that a sync brought needs none where the new one was written over it (`isContinued`);
    /// - writes the traveling text as content.md and runs `BookTextEditSessions.check`, which
    ///   parses it, indexes it, commits it to the book's record with the edit's own time, and moves
    ///   the book's places by the words around them (`PlaceRelocator`), from the text it replaces;
    /// - undoes only its own write when the check refuses the edit.
    static func reconcile(
        _ book: Book,
        access: MaintenanceFileAccess = .live,
        readingTexts: ReadingTextCache = .shared,
        boundary: StorageBoundary = .shared
    ) -> Outcome {
        guard !book.format.isAudio, !book.tmbDirectoryName.isEmpty, !book.isFeedItem else { return .nothing }
        return boundary.perform(.contentAnalysis) { _ -> Outcome in
            let current = boundary.rebasedToCurrent(book)
            let package = current.tmbDirectory
            let traveling = read(in: package)
            // The common case, a book nobody edited, reads nothing more than that.
            if traveling == nil, current.editedText == nil { return .nothing }
            // The words of a book protected by a password never leave the library (FR41).
            if current.isPasswordProtected { return .nothing }

            let cacheURL = MarkdownCacheService.cacheURL(for: current)
            guard !access.isInCloud(package), !access.isInCloud(cacheURL) else { return .waits }
            let bytes = try? access.read(cacheURL) { try Data(contentsOf: cacheURL) }
            let recorded = BookTextEditSessions.recordedEdit(of: current, access: access)
            // The device's edit counts only while content.md still holds exactly its text.
            let local = bytes.flatMap { bytes in recorded.flatMap { access.hasher.digestOfData(bytes) == $0.cacheDigest ? $0 : nil } }

            switch decide(local: local, traveling: traveling) {
            case .nothing, .dropped:
                return .nothing
            case .publish:
                // The other devices write this text as it is, so it must give the bytes of the digest it travels with.
                guard let local, let bytes, let text = ContentMarkdown.exactText(of: bytes) else { return .nothing }
                let envelope = EditedTextEnvelope(
                    takenAt: local.takenAt, digest: local.cacheDigest, text: text, writtenOver: local.writtenOver
                )
                guard envelope != traveling else { return .nothing }
                return (try? write(envelope, in: package)) == nil ? .nothing : .published
            case .take:
                guard let traveling, let text = traveling.text else { return .nothing }
                return take(text, of: traveling, as: current, over: local, replacing: bytes, access: access, readingTexts: readingTexts)
            }
        }
    }

    /// Whether `edit`, which a book's content.md holds here, needs no copy as `traveling` replaces it: a sync
    /// brought it, so nobody wrote it here, and the new one was written over it. Where the writer of the new
    /// one hadn't received it, a copy stays here as well as on the device that wrote it, which may be gone. Pure.
    static func isContinued(_ edit: EditedText?, by traveling: EditedTextEnvelope) -> Bool {
        guard let edit, edit.isFromAnotherDevice == true else { return false }
        return traveling.writtenOver?.contains(edit.cacheDigest) ?? false
    }

    /// Takes `text`, that of the edit `traveling` made on another device, as the text of `book`, whose
    /// content.md holds `oldBytes` now, which are the edit `local` if it isn't nil, as `reconcile`
    /// describes. A book whose text this device has never read (`hasNoReadingHere`) takes the edit as its
    /// first reading, checked against the book's own file as it is now: its content.md, if any, is another
    /// device's, fetched with the book, and no place was saved in a reading of this device's, so the
    /// places stay as they traveled and a reader finds them by their words.
    private static func take(
        _ text: String, of traveling: EditedTextEnvelope, as book: Book, over local: EditedText?, replacing oldBytes: Data?,
        access: MaintenanceFileAccess, readingTexts: ReadingTextCache
    ) -> Outcome {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        let newBytes = Data(text.utf8)
        let sourceURL = BookTextEditSessions.sourceURL(of: book)
        // A content.md that is there but could not be read is never written over.
        if oldBytes == nil, FileStamp(of: cacheURL) != nil { return .waits }
        if hasNoReadingHere(book, access: access) {
            guard !access.isInCloud(sourceURL), let source = FileFingerprint(of: sourceURL, hasher: access.hasher) else { return .waits }
            let baseline = BookTextBaseline(source: source, cache: .ofNoFile)
            return install(newBytes, from: traveling, of: book, against: baseline, placesFrom: nil, keptCopy: nil, putBack: oldBytes, access: access, readingTexts: readingTexts)
        }
        // The text this device read from the book's file, with what both files held then.
        guard let oldBytes, book.cacheFormatVersion == MarkdownCacheService.currentCacheVersion,
              let fingerprint = BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: access) else { return .waits }
        // The edit is this device's own reading already: there is nothing to take.
        if oldBytes == newBytes { return .nothing }
        if access.isInCloud(sourceURL) || BookTextEditSessions.hasChanged(fingerprint.source, at: sourceURL, access: access) { return .waits }

        // Text a person wrote here is kept beside content.md before it is replaced.
        var keptCopy: URL?
        if !isContinued(local, by: traveling), DuplicateReplacement.holdsUnwrittenText(oldBytes, of: book, hasher: access.hasher) {
            keptCopy = BookTextEditSessions.keepCopy(of: cacheURL, bytes: oldBytes)
            guard keptCopy != nil else { return .waits }
        }
        // The places move from the text they were saved in, when content.md still held it.
        let wasWritten = DuplicateReplacement.holdsTextOfPlaces(oldBytes, of: book, hasher: access.hasher)
        let snapshot = wasWritten ? BookTextEditSessions.keepOldText(oldBytes, of: book) : nil
        defer { snapshot?.discard() }
        let baseline = BookTextBaseline(source: fingerprint.source, cache: fingerprint.cache)
        return install(newBytes, from: traveling, of: book, against: baseline, placesFrom: snapshot, keptCopy: keptCopy, putBack: oldBytes, access: access, readingTexts: readingTexts)
    }

    /// Whether this device has never read `book`'s text: its row records no reading (no cache format, no
    /// fingerprints, which every reading here records, an old one included) and no edit, and neither does
    /// its record. Only a book that came by sync and was never opened here is so; its content.md, if any,
    /// is the reading of the device it was fetched from.
    static func hasNoReadingHere(_ book: Book, access: MaintenanceFileAccess) -> Bool {
        book.recordsNoReadingHere
            && BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: access) == nil
            && BookTextEditSessions.recordedEdit(of: book, access: access) == nil
    }

    /// Writes `newBytes` as `book`'s content.md and has the check take them as the edit `traveling`
    /// against `baseline` (`BookTextEditSessions.check`), moving the places from `snapshot`. When the check
    /// takes nothing, undo the write unless another save has replaced it.
    private static func install(
        _ newBytes: Data, from traveling: EditedTextEnvelope, of book: Book, against baseline: BookTextBaseline, placesFrom snapshot: PlaceSnapshot?,
        keptCopy: URL?, putBack: Data?, access: MaintenanceFileAccess, readingTexts: ReadingTextCache
    ) -> Outcome {
        let cacheURL = MarkdownCacheService.cacheURL(for: book)
        // A save during the source check belongs to the reader too.
        let before = PackageFileBeforeInstall(cacheURL)
        guard before.isKept, before.keptBytes == putBack else { return .waits }
        do {
            try SavedFile.write(newBytes, to: cacheURL)
        } catch {
            return .waits
        }
        let found = BookTextEditSessions.check(
            book, against: baseline, access: access, readingTexts: readingTexts, placesFrom: snapshot, from: traveling
        ).found
        if case .adopted(let edit) = found {
            // The title only, never text.
            DiagnosticLog.event(.storage, "SYNC_RUN: \(book.diagnosticTitle) took the text edited on another device") // l10n: no (debug log text)
            return .taken(committed: edit.committed, movedPlaces: edit.movedPlaces, keptCopy: keptCopy)
        }
        // A first reading removes only the file we just wrote.
        before.putBack(overDigest: access.hasher.digestOfData(newBytes), of: book, logTag: "SYNC_RUN") // l10n: no (debug log)
        if case .inCloud = found { return .waits }
        DiagnosticLog.event(.storage, "SYNC_RUN: \(book.diagnosticTitle) keeps its own text; the text edited on another device was not taken") // l10n: no (debug log text)
        return .refused
    }
}

// MARK: - A Book Never Read Here

extension Book {
    /// Whether this row records no reading of the book's text on this device: no cache format, no
    /// fingerprints, and no edit, which every reading here records, an old one included. Only a book
    /// that came by sync and was never opened here is so (`EditedTextTravel.hasNoReadingHere` asks the
    /// record too); its first reading takes another device's edit and choices (FU25, FU26).
    var recordsNoReadingHere: Bool {
        cacheFormatVersion == nil && textCacheFingerprint == nil && editedText == nil
    }
}
