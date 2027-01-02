import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - Which Books (FR17)

/// Edit Manifest in Default Editor and Edit Manifest With… (FR17): a
/// multi-track audiobook's manifest.json opens in the user's own editor, and
/// TextMouth takes what the user saves as the book's arrangement, as Edit
/// Text takes a book's edited text (FR05, `BookTextEditor`).
///
/// A ZIP's tracks sit unzipped in the book's package, with the ZIP's
/// manifest beside them, so a manifest edited there rearranges the book
/// without importing it again (the user's answer to question 8 of October
/// 13, 2026: "yes A").
enum BookManifestEditing {
    /// Whether `book`'s manifest can be edited, given whether its audio is
    /// a folder of tracks played one per heading (`isTrackFolder`, as
    /// `TrackFolderBooks` has found it): an audiobook of the library's own,
    /// in a package of its own (`LibraryAudioCommand.isAudioEditable`),
    /// never a feed's item, which the user decided is not editable (FR11,
    /// question 4). A single-file audiobook and a converted DAISY book,
    /// whose manifest's sections TextMouth writes itself, are no track
    /// folders, so neither is offered.
    static func canEditManifest(of book: Book, isTrackFolder: Bool) -> Bool {
        LibraryAudioCommand.isAudioEditable(book) && isTrackFolder
    }

    /// Whether `book`'s manifest can be edited, as the app knows which
    /// audiobooks play a folder of tracks (`TrackFolderBooks.shared`).
    @MainActor
    static func canEditManifest(of book: Book) -> Bool {
        canEditManifest(of: book, isTrackFolder: TrackFolderBooks.shared.contains(book.id))
    }

    /// Whether `book`'s audio is a folder of tracks in its own package that
    /// plays one track per heading (`isTrackFolder(_:isDataless:)`). False
    /// for any book `canEditManifest(of:isTrackFolder:)` refuses whatever
    /// its audio, and for a book whose audio folder is not inside its
    /// package. Looks at the disk: call it off the main thread.
    static func hasTrackFolder(_ book: Book, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Bool {
        guard mayHaveTrackFolder(book) else { return false }
        return isTrackFolder(book.bookFileURL, isDataless: isDataless) == true
    }

    /// Whether `book` could play a folder of tracks whose manifest can be
    /// edited, as its row tells without looking at the disk: a book
    /// `canEditManifest(of:isTrackFolder:)` offers whatever its audio, whose
    /// audio folder is inside its package.
    static func mayHaveTrackFolder(_ book: Book) -> Bool {
        canEditManifest(of: book, isTrackFolder: true) && book.filePath.hasPrefix(book.tmbDirectory.path + "/")
    }

    /// Whether `folder` is a folder of tracks that plays one track per
    /// heading, as the reader's parse plays it (`AudioBookParser.parseDirectory`):
    /// a folder without a manifest, or whose manifest gives no sections
    /// (`AudioManifest.segments`), the layout the content index calls
    /// `multiFile`. A manifest that cannot be read is read as none, as the
    /// parse reads it, so its tracks play one per heading too.
    ///
    /// False for a file, which is a single-file audiobook, for a folder
    /// whose manifest gives sections, as a converted DAISY book's does, and
    /// for nothing at all. Nil when it cannot be told without downloading
    /// (FR02): the folder or its manifest is only in the cloud. Reads only
    /// the manifest, never a track.
    static func isTrackFolder(_ folder: URL, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Bool? {
        guard folder.isFolder else { return false }
        // The folder is listed to find a manifest inside its one folder,
        // which would download the listing of a folder only in the cloud.
        guard !isDataless(folder) else { return nil }
        guard let location = AudioManifestLocation.find(in: folder) else { return true }
        guard !isDataless(location.url) else { return nil }
        guard let data = try? Data(contentsOf: location.url),
              let manifest = try? AudioManifest.decoded(from: data) else { return true }
        return (manifest.segments ?? []).isEmpty
    }
}

// MARK: - The Manifest's File (FR17)

/// A folder of tracks' manifest.json as Edit Manifest finds it, writes it
/// for a book without one, and writes every change TextMouth itself makes
/// to it, through one function (`write(_:at:of:sessions:)`).
enum BookManifestFile {
    /// Page recovery runs on the statistics worker, audio edits on their
    /// own queue. Keep each read, comparison and replacement together
    /// across those writers. A change calls the same write as a new file.
    private static let writes = NSRecursiveLock()

    /// Why a book's manifest could not be readied for editing.
    enum PreparationFailure: Error, Equatable {
        /// The book's audio is not a folder of tracks played one per
        /// heading, or it is gone.
        case notTrackFolder
        /// The folder, or its manifest, is only in the cloud (FR02).
        case inCloud
        /// The manifest could not be written or read, with why.
        case failed(String)
    }

    /// A manifest ready to edit: where it is, and its fingerprint, the
    /// baseline its edits are told from.
    struct Ready: Sendable {
        let location: AudioManifestLocation
        let fingerprint: FileFingerprint
    }

    /// The manifest of `book`'s folder of tracks, ready to edit, as storage
    /// work, so a data-directory move or a folder edit never moves the
    /// folder while it is written: found where the reader finds it, or, for
    /// a book without one, written first from the book as it is
    /// (`generated(for:names:)`). Reads only what is on this Mac. Runs off
    /// the main thread.
    static func prepare(
        _ book: Book,
        sessions: BookManifestEditSessions = .shared,
        hasher: FingerprintHasher = .md5,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> Result<Ready, PreparationFailure> {
        sessions.boundary.perform(.contentAnalysis) { _ in
            let current = sessions.boundary.rebasedToCurrent(book)
            let folder = current.bookFileURL
            switch BookManifestEditing.isTrackFolder(folder, isDataless: isDataless) {
            case nil:
                return .failure(.inCloud)
            case false?:
                return .failure(.notTrackFolder)
            case true?:
                break
            }
            let location: AudioManifestLocation
            if let found = AudioManifestLocation.find(in: folder) {
                location = found
            } else {
                location = AudioManifestLocation.forNewManifest(in: folder)
                do {
                    let names = try AudioBookParser.trackPaths(in: folder, scan: .package).map(location.name(ofTrackAt:))
                    try write(generated(for: current, names: names), at: location, of: current.id, sessions: sessions)
                    DiagnosticLog.event(.storage, "MANIFEST_WRITTEN: \(current.diagnosticTitle): \(names.count) track(s), for editing")
                } catch {
                    return .failure(.failed(error.localizedDescription))
                }
            }
            guard let fingerprint = FileFingerprint(of: location.url, hasher: hasher) else {
                return .failure(.failed(BookManifestEditWording.unreadable))
            }
            return .success(Ready(location: location, fingerprint: fingerprint))
        }
    }

    /// The manifest a book without one is given before it is edited
    /// (FR17, item 3): its tracks, `names`, spelled as the manifest spells
    /// them, in the order they play now, each with the title its heading
    /// shows now, in the tracks format; its present title and author, and
    /// the series, number and narrator it has (FU100); and
    /// no pause between tracks, since a book without a manifest plays
    /// straight on from track to track, and opening it for editing must not
    /// change that. A book without a manifest is arranged as `AudioTrackPlan`
    /// arranges a folder without one, so that plan gives the order and the
    /// titles.
    static func generated(for book: Book, names: [String]) -> AudioManifest {
        let plan = AudioTrackPlan(arranging: names, by: nil)
        var manifest = AudioManifest()
        manifest.title = book.title
        manifest.author = book.author
        manifest.series = book.details[.series]?.nonBlank
        manifest.seriesNumber = book.details[.seriesNumber]?.nonBlank
        manifest.narrator = book.details[.narrator]?.nonBlank
        manifest.pauseBetweenTracksMs = 0
        manifest.tracks = plan.tracks.map { track in
            .track(AudioManifestTrack(file: track.name, title: track.title))
        }
        return manifest
    }

    /// `manifest` as TextMouth writes a manifest into a book's package:
    /// indented, its keys sorted, its slashes as typed, so a person can read
    /// and edit it.
    static func encoded(_ manifest: AudioManifest) throws -> Data {
        try StoredJSON.encoder([.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).encode(manifest)
    }

    /// The one write of a book's manifest by TextMouth itself (FR17): the
    /// manifest Edit Manifest writes for a book without one, the title and
    /// author a metadata edit keeps in step, and a track the audio editor
    /// renames. It writes `manifest` at `location` at once, replacing the
    /// file whole, and tells the session editing the book `bookID`, if any,
    /// so its next check starts from what was written rather than take
    /// TextMouth's own write for the user's edit.
    static func write(
        _ manifest: AudioManifest,
        at location: AudioManifestLocation,
        of bookID: UUID,
        sessions: BookManifestEditSessions = .shared,
        hasher: FingerprintHasher = .md5
    ) throws {
        try write(data: encoded(manifest), at: location, of: bookID, sessions: sessions, hasher: hasher)
    }

    /// Writes `data`, a manifest's bytes, at `location`, as `write(_:at:of:sessions:hasher:)`
    /// does: the one place a manifest of a book's package is written.
    static func write(
        data: Data,
        at location: AudioManifestLocation,
        of bookID: UUID?,
        sessions: BookManifestEditSessions = .shared,
        hasher: FingerprintHasher = .md5
    ) throws {
        try writes.withLock {
            try SavedFile.write(data, to: location.url)
            if let bookID, let stamp = FileStamp(of: location.url) {
                sessions.noteWritten(bookID, FileFingerprint(stamp: stamp, digest: hasher.digestOfData(data)))
            }
        }
    }

    /// Changes the manifest at `location` of the book `bookID` with
    /// `change`, which is given the manifest's one JSON object, and writes
    /// it back through `write(data:at:of:sessions:hasher:)` when `change`
    /// changed it. The object is changed as JSON, so every key and value
    /// the user wrote stays, a key TextMouth does not read included; the
    /// file is written again indented, with its keys sorted, as TextMouth
    /// writes every manifest. A manifest that is not one JSON object, as
    /// while the user is midway through an edit, is left as it is.
    ///
    /// - Parameter expected: When a change depends on an earlier reading
    ///   of the manifest, its bytes then. Leave a changed file alone.
    /// - Returns: Whether the manifest was written.
    @discardableResult
    static func change(
        manifestAt location: AudioManifestLocation,
        of bookID: UUID?,
        sessions: BookManifestEditSessions = .shared,
        ifStill expected: Data? = nil,
        _ change: (inout [String: Any]) -> Void
    ) throws -> Bool {
        try writes.withLock {
            let data = try Data(contentsOf: location.url)
            if let expected, data != expected { return false }
            guard var object = (try? JSONSerialization.jsonObject(with: AudioManifest.withoutByteOrderMark(data))) as? [String: Any] else {
                return false
            }
            let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let before = try JSONSerialization.data(withJSONObject: object, options: options)
            change(&object)
            let after = try JSONSerialization.data(withJSONObject: object, options: options)
            guard after != before else { return false }
            if let expected, try Data(contentsOf: location.url) != expected { return false }
            try write(data: after, at: location, of: bookID, sessions: sessions)
            return true
        }
    }

    /// Renames the track `old` to `new`, both as the manifest spells them,
    /// everywhere `object`, a manifest's JSON object, names it: an entry of
    /// tracks (a name alone, or an object's file), order, a key of chapters,
    /// and the file of a section, of one of its clips, of its name clip, or
    /// of the name clip of a heading before it.
    static func renameTrack(_ old: String, to new: String, in object: inout [String: Any]) {
        /// `value` renamed when it names the track.
        func renamed(_ value: Any) -> Any {
            (value as? String) == old ? new : value
        }
        /// `value`, an object whose file may name the track, renamed.
        func renamedFile(_ value: Any) -> Any {
            guard var entry = value as? [String: Any] else { return renamed(value) }
            if let file = entry["file"] {
                entry["file"] = renamed(file)
            }
            if let clips = entry["clips"] as? [Any] {
                entry["clips"] = clips.map(renamedFile)
            }
            // A section's name clip, and those of the headings before it,
            // are heard again by a later naming (FMT63).
            if let nameClip = entry["nameClip"] {
                entry["nameClip"] = renamedFile(nameClip)
            }
            if let headings = entry["headingsBefore"] as? [Any] {
                entry["headingsBefore"] = headings.map(renamedFile)
            }
            return entry
        }
        let keys = AudioManifest.CodingKeys.self
        if let tracks = object[keys.tracks.rawValue] as? [Any] {
            object[keys.tracks.rawValue] = tracks.map(renamedFile)
        }
        if let order = object[keys.order.rawValue] as? [Any] {
            object[keys.order.rawValue] = order.map(renamed)
        }
        if var chapters = object[keys.chapters.rawValue] as? [String: Any], let title = chapters.removeValue(forKey: old) {
            chapters[new] = title
            object[keys.chapters.rawValue] = chapters
        }
        if let segments = object[keys.segments.rawValue] as? [Any] {
            object[keys.segments.rawValue] = segments.map(renamedFile)
        }
    }

    /// Keeps `title`, `author` and `details` (the series, number and
    /// narrator, FU100) in the manifest of `book`'s folder of tracks, nil or
    /// an absent detail leaving each as the manifest has it: the manifest's
    /// side of the one write of a manifest book's title, author and details
    /// (`LibraryViewModel.setTitleAndAuthor(ofManifestBook:title:author:details:)`).
    /// An empty detail empties its key, and adds none where there is none.
    /// A book without a manifest is given one first, from the book as it
    /// is (`generated(for:names:)`), so they are kept there too. Nothing for a book whose audio is no folder of tracks, or is
    /// only in the cloud, or whose manifest is not one JSON object: the
    /// caller keeps the edit owed then (`ManifestOwedFields`,
    /// `BookManifestEditSessions.settleOwedFields(of:adding:isDataless:)`),
    /// so it is written once the manifest can take it. Storage work, off the
    /// main thread.
    ///
    /// - Returns: Whether the manifest was written.
    @discardableResult
    static func keepTitleAndAuthor(
        of book: Book,
        title: String?,
        author: String?,
        details: Book.MetadataValues = [:],
        sessions: BookManifestEditSessions = .shared,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) throws -> Bool {
        try sessions.boundary.perform(.contentAnalysis) { _ in
            let current = sessions.boundary.rebasedToCurrent(book)
            let folder = current.bookFileURL
            guard BookManifestEditing.isTrackFolder(folder, isDataless: isDataless) == true else { return false }
            guard let location = AudioManifestLocation.find(in: folder) else {
                let location = AudioManifestLocation.forNewManifest(in: folder)
                var manifest = generated(for: current, names: try AudioBookParser.trackPaths(in: folder, scan: .package).map(location.name(ofTrackAt:)))
                manifest.title = title ?? manifest.title
                manifest.author = author ?? manifest.author
                // An emptied detail is left out, as `generated` leaves it.
                if let value = details[.series] { manifest.series = value.nonBlank }
                if let value = details[.seriesNumber] { manifest.seriesNumber = value.nonBlank }
                if let value = details[.narrator] { manifest.narrator = value.nonBlank }
                try write(manifest, at: location, of: current.id, sessions: sessions)
                return true
            }
            return try change(manifestAt: location, of: current.id, sessions: sessions) { object in
                let keys = AudioManifest.CodingKeys.self
                if let title, !(object[keys.title.rawValue] as? String).hasSameSpelling(as: title) {
                    object[keys.title.rawValue] = title
                }
                if let author, !(object[keys.author.rawValue] as? String).hasSameSpelling(as: author) {
                    object[keys.author.rawValue] = author
                }
                for (field, value) in details where !(object[field.rawValue] as? String ?? "").hasSameSpelling(as: value) {
                    object[field.rawValue] = value
                }
            }
        }
    }

    /// Whether the manifest of `book`'s folder of tracks holds the row's
    /// values of `fields` (the ones `ManifestOwedFields.owable` names): its
    /// strings equal the row's, a detail's absent key standing for an empty
    /// value. Also true when the
    /// book's audio is no longer a folder of tracks whose manifest TextMouth
    /// keeps (it is a file, or its manifest gives sections), since nothing
    /// can be owed there. False when the folder or the manifest is only in
    /// the cloud, when the folder is not there at all (a volume not mounted,
    /// a library midway through a move: it may be back, and the manifest is
    /// still owed what it was), when there is no manifest, and when the
    /// manifest cannot be read or is not one JSON object. A read that
    /// downloads nothing. Storage work, off the main thread.
    static func holds(
        _ fields: Set<Book.MetadataField>,
        of book: Book,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> Bool {
        let folder = book.bookFileURL
        switch BookManifestEditing.isTrackFolder(folder, isDataless: isDataless) {
        case nil:
            return false
        case false?:
            // Nothing is owed to audio that is no folder of tracks, but audio
            // that is not there at all may come back: it stays owed.
            return FileManager.default.fileExists(atPath: folder.path)
        case true?:
            break
        }
        guard let data = bytes(ofManifestIn: folder, isDataless: isDataless),
              let object = (try? JSONSerialization.jsonObject(with: AudioManifest.withoutByteOrderMark(data))) as? [String: Any]
        else { return false }
        let keys = AudioManifest.CodingKeys.self
        return fields.allSatisfy { field in
            switch field {
            case .title: (object[keys.title.rawValue] as? String).hasSameSpelling(as: book.title)
            case .author: (object[keys.author.rawValue] as? String).hasSameSpelling(as: book.author)
            // A detail's key is the field's own name.
            default: (object[field.rawValue] as? String ?? "").hasSameSpelling(as: book.details[field] ?? "")
            }
        }
    }

    /// What the manifest of `book`'s folder of tracks changes in its row
    /// (`AudioManifest.changes(to:)`); nil where there is none that can be
    /// read now. Downloads nothing. Storage work, off the main thread.
    static func changes(to book: Book, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Book.MetadataValues? {
        guard !isDataless(book.bookFileURL), let data = bytes(ofManifestIn: book.bookFileURL, isDataless: isDataless) else { return nil }
        return (try? AudioManifest.decoded(from: data))?.changes(to: book)
    }

    /// The bytes of the manifest of the audio folder `folder`; nil where
    /// there is none, or it is only in the cloud.
    private static func bytes(ofManifestIn folder: URL, isDataless: (URL) -> Bool) -> Data? {
        guard let location = AudioManifestLocation.find(in: folder), !isDataless(location.url) else { return nil }
        // Read with downloading switched off, so a manifest that went to the
        // cloud meanwhile refuses the read rather than download.
        return try? DatalessFiles.withoutDownloading { try Data(contentsOf: location.url) }
    }

    // MARK: Hand Edits Made Before Manifests Took Them

    /// What keeping a book's hand edits in its manifest did
    /// (`keepHandEdits(_:of:sessions:isDataless:)`).
    enum HandEditKeeping: Equatable, Sendable {
        /// The manifest was given one or more of the row's values.
        case kept
        /// Nothing to write: no field edited by hand, no manifest, or one
        /// that gives no other value.
        case unchanged
        /// The folder or the manifest is only in the cloud, or the manifest
        /// could not be read or written: the book waits for a later launch.
        case waiting
    }

    /// Writes into `book`'s manifest those of `fields` that the person typed
    /// (`Book.fieldsEditedByHand`), each only where the manifest gives
    /// another value (`AudioManifest.changes(to:)`), through
    /// `change(manifestAt:of:sessions:ifStill:_:)`, the one write of a manifest.
    ///
    /// A hand edit of an audiobook of tracks is written into its manifest at
    /// once, a title or an author since FR17 and a detail since FU100, so a
    /// row and a manifest that disagree about a field edited by hand can only
    /// hold an edit made before that, which the manifest would otherwise win
    /// once an edit made outside a session is taken (FR18). The one-time pass
    /// at launch keeps each such edit
    /// (`LibraryViewModel.keepHandEditedTitlesInManifestsOnce`), and every
    /// look does too until the pass is recorded as done
    /// (`BookManifestEditSessions.handEditsKeptFirst`). Downloads nothing.
    /// Storage work, off the main thread, on the manifest sessions' queue.
    static func keepHandEdits(
        _ fields: Set<Book.MetadataField>,
        of book: Book,
        sessions: BookManifestEditSessions = .shared,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> HandEditKeeping {
        sessions.boundary.perform(.contentAnalysis) { _ in
            let current = sessions.boundary.rebasedToCurrent(book)
            var typed = current.fieldsEditedByHand.intersection(fields)
            guard !typed.isEmpty, BookManifestEditing.mayHaveTrackFolder(current) else { return .unchanged }
            let folder = current.bookFileURL
            guard !isDataless(folder) else { return .waiting }
            guard let location = AudioManifestLocation.find(in: folder) else { return .unchanged }
            guard let given = changes(to: current, isDataless: isDataless) else { return .waiting }
            // A number counts in its own series only, so where the series
            // differ, the row's two stand together.
            let numbered: Set<Book.MetadataField> = [.series, .seriesNumber]
            let changingSeries = given[.series] != nil && !typed.isDisjoint(with: numbered)
            typed.formIntersection(given.keys)
            // Even an empty series may hide a number that would reappear
            // if we restored the series alone.
            if changingSeries { typed.formUnion(numbered) }
            guard !typed.isEmpty else { return .unchanged }
            let row = AudioManifest.rowValues(of: current)
            do {
                let written = try DatalessFiles.withoutDownloading {
                    try change(manifestAt: location, of: current.id, sessions: sessions) { object in
                        // A manifest's key is the field's own name.
                        for field in typed { object[field.rawValue] = row[field] }
                    }
                }
                return written ? .kept : .unchanged
            } catch {
                if !DatalessFiles.isDownloadRefusal(error) {
                    DiagnosticLog.event(.storage, "MANIFEST_NOT_WRITTEN: \(current.diagnosticTitle): \(current.loggable(error))")
                }
                return .waiting
            }
        }
    }
}

// MARK: - What a Manifest Changes in a Book

extension AudioManifest {
    /// The title, author, series, number and narrator this manifest changes
    /// in `book`'s row, each as it is then: a title or an author where the
    /// manifest gives one that is not blank, a detail (FU100) as
    /// `details(over:)` reads it, "" for none.
    func changes(to book: Book) -> Book.MetadataValues {
        var given = Book.MetadataField.values(in: details(over: book.namedDetails))
        given[.title] = title?.nonBlank
        given[.author] = author?.nonBlank
        let row = Self.rowValues(of: book)
        return given.keepingEntries { !row[$0.key].hasSameSpelling(as: $0.value) }
    }

    /// The values `book`'s row has of the fields a manifest keeps. The
    /// details are read as a manifest's are, so one typed as "2.0", which
    /// the manifest was given as typed, is no change.
    static func rowValues(of book: Book) -> Book.MetadataValues {
        var values = Book.MetadataField.values(in: AudioManifest().details(over: book.namedDetails))
        values[.title] = book.title
        values[.author] = book.author
        return values
    }
}

// MARK: - Fields a Manifest Is Owed (FR17)

/// The title, the author, and the series, number and narrator (FU100) of the
/// audiobooks of tracks that a write could
/// not put into the manifest yet (the manifest was only in the cloud, or the
/// user was midway through an edit of it), kept on this Mac across a quit:
/// per book, the fields whose row value the manifest is owed.
///
/// While a field is owed, the manifest's value for it is neither compared nor
/// adopted: the row's value stands, so a look never takes a stale manifest
/// title over the user's retitle. The owed fields are written at every look
/// before it compares, and are no longer owed once the manifest holds the
/// row's values (`BookManifestEditSessions.settleOwedFields(of:adding:isDataless:)`).
///
/// The record holds nothing but book IDs and field names, never a title. It
/// is only changed on the manifest sessions' queue, so no two changes
/// overlap. One record serves every library, since book IDs are unique.
///
/// `@unchecked Sendable`: its one stored property is a constant, and
/// `UserDefaults` is documented thread-safe.
struct ManifestOwedFields: @unchecked Sendable {
    /// The preference the record is kept under: book ID string to the owed
    /// fields' raw values.
    static let key = "manifestOwedFields"

    /// Only these details have keys in a track manifest. Other names in
    /// the JSON belong to the user, even if a new library field shares one.
    static let details: [Book.MetadataField] = [.series, .seriesNumber, .narrator]

    /// The fields that can be owed: the ones a manifest keeps.
    static let owable = Set([.title, .author] + details)

    /// Where the record is kept.
    let preferences: UserDefaults

    init(preferences: UserDefaults = TextMouthRuntime.current.preferences) {
        self.preferences = preferences
    }

    /// The whole record; empty when nothing is stored or the stored value is
    /// not the dictionary of string lists it should be.
    private var stored: [String: [String]] {
        preferences.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
    }

    /// The fields the manifest of the book `bookID` is owed. Only the ones
    /// in `owable` are ever read back; any other stored name is ignored.
    func owed(by bookID: UUID) -> Set<Book.MetadataField> {
        let names = stored[bookID.uuidString] ?? []
        return Set(names.compactMap(Book.MetadataField.init(rawValue:))).intersection(Self.owable)
    }

    /// Records `fields` as the ones the manifest of the book `bookID` is
    /// owed, replacing what was recorded for it. An empty set removes the
    /// book's entry, and the whole record is removed when no book is left.
    /// Fields outside `owable` are not stored.
    func setOwed(_ fields: Set<Book.MetadataField>, by bookID: UUID) {
        var record = stored
        let names = Book.MetadataField.ordered(fields.intersection(Self.owable)).map(\.rawValue)
        record[bookID.uuidString] = names.isEmpty ? nil : names
        if record.isEmpty {
            preferences.removeObject(forKey: Self.key)
        } else {
            preferences.set(record, forKey: Self.key)
        }
    }
}

// MARK: - Values a Manifest Holds That Are No Edit (B280)

extension ManifestOwedFields {
    /// The values of a book's fields, as digests, so that no title is kept in the preferences.
    typealias Digests = [Book.MetadataField: [String]]

    /// The preference that names, by book ID string and field, the value that the manifest holds, or may hold, though the
    /// row has a newer one from another device.
    private static let passedKey = "manifestPassedValues"
    /// The preference that names, likewise, the values that TextMouth wrote over in the manifest on this device.
    private static let replacedKey = "manifestReplacedValues"
    /// The most values written over that are kept for a field.
    private static let mostReplaced = 5

    /// The value of each field that a look passes over in the manifest of the book `bookID`: another device gave the row a
    /// newer one, and the manifest that goes with it hasn't come yet.
    func passed(in bookID: UUID) -> Digests { digests(Self.passedKey, of: bookID) }

    /// Records `values` as the ones a look passes over in the manifest of the book `bookID`.
    func setPassed(_ values: Digests, in bookID: UUID) { setDigests(Self.passedKey, values, of: bookID) }

    /// The values TextMouth wrote over in the manifest of the book `bookID` here, since another device last changed the
    /// field: the manifest another device sends can still hold one of them.
    func replaced(in bookID: UUID) -> Digests { digests(Self.replacedKey, of: bookID) }

    /// Records that TextMouth wrote `values` over `old` in the manifest of the book `bookID`.
    func noteReplaced(_ old: Book.MetadataValues, by values: Book.MetadataValues, in bookID: UUID) {
        var replaced = replaced(in: bookID)
        for (field, value) in old {
            let gone = [Self.digest(of: value)] + (replaced[field] ?? [])
            replaced[field] = Array(gone.filter { $0 != values[field].map(Self.digest) }.prefix(Self.mostReplaced))
        }
        setDigests(Self.replacedKey, replaced, of: bookID)
    }

    /// Forgets all that is recorded of the manifest of the book `bookID`.
    func forget(_ bookID: UUID) {
        if stored[bookID.uuidString] != nil { setOwed([], by: bookID) }
        for key in [Self.passedKey, Self.replacedKey] { setDigests(key, [:], of: bookID) }
    }

    /// Forgets the values written over in `fields`, which another device changed.
    func forgetReplaced(_ fields: some Sequence<Book.MetadataField>, in bookID: UUID) {
        var replaced = replaced(in: bookID)
        for field in fields { replaced[field] = nil }
        setDigests(Self.replacedKey, replaced, of: bookID)
    }

    /// `value`, a title for one, as the record names it.
    static func digest(of value: String) -> String { FingerprintHasher.md5.digestOfData(Data(value.utf8)) }

    /// What the preference `key` holds for the book `bookID`.
    private func digests(_ key: String, of bookID: UUID) -> Digests {
        let named = (preferences.dictionary(forKey: key) as? [String: [String: [String]]])?[bookID.uuidString] ?? [:]
        return Dictionary(uniqueKeysWithValues: named.compactMap { name, values in Book.MetadataField(rawValue: name).map { ($0, values) } })
    }

    /// Sets what the preference `key` holds for the book `bookID`, writing only a change.
    private func setDigests(_ key: String, _ values: Digests, of bookID: UUID) {
        guard values != digests(key, of: bookID) else { return }
        var record = preferences.dictionary(forKey: key) ?? [:]
        record[bookID.uuidString] = values.isEmpty ? nil : Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        preferences.set(record.isEmpty ? nil : record, forKey: key)
    }
}

// MARK: - Taking an Edit (FR17)

/// An edit of a book's manifest taken as the book's arrangement: already
/// committed to its record, for the library row and the open readers.
struct BookManifestEdit: Sendable {
    /// The book as its record now records it, with the new analysis.
    let committed: Book
    /// The book's content index, rebuilt from its folder of tracks through
    /// the reader's own parse.
    let index: BookContentIndex
    /// The pauses the edited manifest puts between the book's tracks.
    let pauses: ChapterPauses
    /// A transcribed audiobook's transcript text, laid over the new
    /// arrangement (FR05); nil for a book without one.
    var transcript: TranscriptText? = nil
    /// The book's places this edit moved to their tracks' new chapters,
    /// narrowed to the moves its record took (`MovedPlaces.taken(by:)`);
    /// nil when it moved none.
    var movedPlaces: MovedPlaces? = nil
    /// The title the edited manifest changes (`AudioManifest.changes(to:)`);
    /// nil leaves the book's. Always nil while the manifest is owed the
    /// row's title (`ManifestOwedFields`): the row's stands.
    let title: String?
    /// The author the edited manifest changes, likewise.
    let author: String?
    /// The series, number and narrator the edited manifest changes, without
    /// those it is owed.
    var details: Book.MetadataValues = [:]
}

/// What checking a book's manifest for an edit found.
enum BookManifestEditCheck: Sendable {
    /// manifest.json holds what it held: nothing to do.
    case unchanged
    /// The folder, or the manifest, is only in the cloud (FR02): it is left
    /// alone until it is on this Mac.
    case inCloud
    /// manifest.json is gone, or the book's folder is: there is nothing to
    /// take.
    case missing
    /// manifest.json changed but was not taken, with the problem, as an
    /// import says it, and the digest of what it held. The book keeps its
    /// headings.
    case refused(problem: String, digest: String)
    /// The edit is the book's arrangement now.
    case adopted(BookManifestEdit)
}

/// The books whose manifest is being edited in another app, each with the
/// fingerprint of its manifest.json as TextMouth last took or wrote it,
/// shared by everything that checks for an edit (FR17): the watcher of each
/// manifest, and TextMouth becoming the active app.
///
/// Every check runs on one serial queue, as storage work, as Edit Text's
/// checks do (`BookTextEditSessions`), so two checks of a book never
/// overlap, a check waits while a data-directory move or a folder edit holds
/// the storage work, and each sees the baseline the one before it left.
final class BookManifestEditSessions: Sendable {
    /// The sessions of the app's Edit Manifest commands.
    static let shared = BookManifestEditSessions()

    /// One book whose manifest is being edited.
    struct Session: Sendable {
        /// manifest.json as TextMouth last took or wrote it.
        var baseline: FileFingerprint
        /// Hears what each check found, on the checking queue.
        let report: @Sendable (UUID, BookManifestEditCheck) -> Void
    }

    /// The sessions, by book ID, guarded by the lock itself.
    private let sessions = OSAllocatedUnfairLock<[UUID: Session]>(initialState: [:])

    /// The queue every check runs on, one at a time.
    let queue = DispatchQueue(label: "com.textmouth.manifest-edits", qos: .userInitiated)

    /// The boundary checks and writes run inside, as storage work.
    let boundary: StorageBoundary

    /// The title and author the manifests are owed (`ManifestOwedFields`),
    /// only changed on `queue`.
    let owed: ManifestOwedFields

    /// Sessions checked as storage work of `boundary`: the app's, unless a
    /// test passes its own, and keeping what manifests are owed in `owed`.
    init(boundary: StorageBoundary = .shared, owed: ManifestOwedFields = ManifestOwedFields()) {
        self.boundary = boundary
        self.owed = owed
    }

    /// Starts, or starts again, the session of the book `bookID`.
    func begin(_ bookID: UUID, _ session: Session) {
        sessions.withLock { $0[bookID] = session }
    }

    /// Ends the session of the book `bookID`, if there is one.
    func end(_ bookID: UUID) {
        _ = sessions.withLock { $0.removeValue(forKey: bookID) }
    }

    /// Forgets the book `bookID`, which has gone for good, once what the queue still does for it is done.
    func forget(_ bookID: UUID) {
        end(bookID)
        queue.async { [owed] in owed.forget(bookID) }
    }

    /// Whether the book `bookID`'s manifest is being edited.
    func isEditing(_ bookID: UUID) -> Bool {
        sessions.withLock { $0[bookID] != nil }
    }

    /// The books whose manifest is being edited.
    var bookIDs: Set<UUID> {
        sessions.withLock { Set($0.keys) }
    }

    /// The baseline of the book `bookID`, while its manifest is being edited.
    func baseline(of bookID: UUID) -> FileFingerprint? {
        sessions.withLock { $0[bookID]?.baseline }
    }

    /// TextMouth wrote the book `bookID`'s manifest itself, as `written`
    /// describes it (`BookManifestFile.write`): its next check starts from
    /// it. Nothing for a book not being edited.
    func noteWritten(_ bookID: UUID, _ written: FileFingerprint) {
        sessions.withLock { all in
            guard all[bookID] != nil else { return }
            all[bookID]?.baseline = written
        }
    }

    /// Checks `book`, as the library holds it now, for an edit soon, on the
    /// checking queue.
    func scheduleCheck(of book: Book) {
        queue.async { [self] in
            check(book)
        }
    }

    /// Checks `book` for an edit now and waits for it, off the main thread,
    /// before its package is copied (FR131). Nothing for a book that isn't
    /// being edited.
    func settlePendingEdit(of book: Book) {
        guard isEditing(book.id) else { return }
        _ = queue.sync { check(book) }
    }

    /// Checks `book` for an edit as storage work, with its paths under the
    /// data directory in use, reports what it found to the session, and
    /// keeps the baseline the check leaves. Runs on the queue.
    /// - Returns: What was found; nil for a book not being edited.
    @discardableResult
    private func check(_ book: Book) -> BookManifestEditCheck? {
        let bookID = book.id
        guard let session = sessions.withLock({ $0[bookID] }) else { return nil }
        let found: BookManifestEditCheck = boundary.perform(.contentAnalysis) { _ in
            // The baseline is read again: a check that waited for a hold
            // follows the one before it.
            let baseline = sessions.withLock { $0[bookID]?.baseline } ?? session.baseline
            let current = boundary.rebasedToCurrent(book)
            let checked = Self.check(current, against: baseline, owed: owed.owed(by: bookID).union(passedFields(of: current)))
            if let next = checked.baseline {
                sessions.withLock { all in
                    guard all[bookID] != nil else { return }
                    all[bookID]?.baseline = next
                }
            }
            return checked.found
        }
        session.report(bookID, found)
        return found
    }

    /// Checks `book`'s manifest against `baseline`, the manifest as
    /// TextMouth last took or wrote it, and takes an edit found (FR17).
    ///
    /// - A manifest whose bytes are the baseline's is unchanged, whatever
    ///   its stamp says; one only in the cloud is left alone, and nothing
    ///   is downloaded.
    /// - Otherwise it is checked as an import checks one
    ///   (`AudioManifestCheck.checkedManifest(at:audioFolder:)`), against
    ///   the book's own tracks, and a manifest with a problem changes
    ///   nothing: the problem is said in the import's words, and the
    ///   baseline stays, so the user's next save is checked again.
    /// - A manifest that would make the book's tracks into sections, as a
    ///   converted DAISY book's does, is refused too: a manifest arranges
    ///   tracks and adds or removes none.
    /// - A good one rebuilds the book's headings from its folder of tracks
    ///   through the reader's own parse
    ///   (`BookContentAnalysisService.analyzeAudio`), which every track
    ///   must pass, as an import's does, and commits the new index to the
    ///   book's record (`LibraryPersistenceService.saveContentAnalysis`).
    /// - That parse reads every track, so it waits while any track is only
    ///   in the cloud (`hasTrackOnlyInCloud(_:of:isDataless:)`): the answer
    ///   is `.inCloud`, nothing is taken or downloaded, and the baseline
    ///   stays, so the next check tries again once the tracks are back.
    ///
    /// A field the manifest is owed (`owed`) is not adopted: the edit taken
    /// gives no title, or no author, for it.
    ///
    /// One debug-log line says what was taken or refused, naming the book's
    /// title, never a path. Runs off the main thread, as storage work.
    /// - Returns: What was found, and the baseline from now on when it
    ///   changed.
    static func check(
        _ book: Book,
        against baseline: FileFingerprint,
        owed: Set<Book.MetadataField> = [],
        hasher: FingerprintHasher = .md5,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> (found: BookManifestEditCheck, baseline: FileFingerprint?) {
        guard !book.tmbDirectoryName.isEmpty else { return (.missing, nil) }
        let folder = book.bookFileURL
        if isDataless(folder) {
            return (.inCloud, nil)
        }
        guard let location = AudioManifestLocation.find(in: folder) else { return (.missing, nil) }
        if isDataless(location.url) {
            return (.inCloud, nil)
        }
        // The manifest is stamped before it is read, so a save while it is
        // read differs from this stamp next time.
        guard let stamp = FileStamp(of: location.url) else { return (.missing, nil) }
        if baseline.rulesOutEdit(with: stamp, at: location.url) {
            return (.unchanged, nil)
        }
        guard let bytes = try? Data(contentsOf: location.url) else { return (.missing, nil) }
        let digest = hasher.digestOfData(bytes)
        let fingerprint = FileFingerprint(stamp: stamp, digest: digest)
        guard digest != baseline.digest else {
            // Rewritten with the same bytes: nothing was edited.
            return (.unchanged, fingerprint)
        }
        // A take reads every track, so it waits until all are on this Mac
        // (FR02): the tracks are listed with downloading off, as a look
        // lists them. Nothing is taken and the baseline stays, so the next
        // check tries again once the tracks are back. A listing that fails
        // for another reason is left to the take, which refuses it in the
        // import's words.
        do {
            let tracks = try DatalessFiles.withoutDownloading { try AudioBookParser.trackPaths(in: folder, scan: .package) }
            if hasTrackOnlyInCloud(tracks, of: book, isDataless: isDataless) { return (.inCloud, nil) }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return (.inCloud, nil)
        } catch {
            // Not a cloud matter: the take below says what is wrong.
        }
        let found = take(book, manifestAt: location, digest: digest, owed: owed)
        // Only a taken edit is the baseline from now on: a refused one
        // keeps the old, so the user's next save is checked again.
        guard case .adopted = found else { return (found, nil) }
        return (found, fingerprint)
    }

    /// Whether any track of `book` is only in the cloud: a take reads every
    /// track, so it must wait until all are on this Mac. Reads nothing of the
    /// tracks. `tracks` are those its folder lists, by their paths there
    /// (`AudioBookParser.trackPaths(in:)`). One still to be fetched from the
    /// sync folder is not listed at all, and a take without it would drop its
    /// chapter from the book's record (B223).
    static func hasTrackOnlyInCloud(_ tracks: [String], of book: Book, isDataless: (URL) -> Bool) -> Bool {
        let folder = book.bookFileURL
        return StoreFetch.isMissingFiles(book.tmbDirectory) || tracks.contains { isDataless(folder.appendingPathComponent($0)) }
    }

    // MARK: Edits Made Outside a Session (FR18)

    /// Looks at `book`'s manifest for an edit made outside Edit Manifest, in
    /// an editor opened from Finder, on another Mac, or while TextMouth was
    /// closed (FR18), and takes one found exactly as a session's check takes
    /// a save (`take(_:manifestAt:digest:)`). The user, October 14, 2026:
    /// "Would it work if I found the manafest in Finder and edited it
    /// outside Text Mouth? ... I think ither way should work".
    ///
    /// The manifest is compared with the book, never with a date or a
    /// remembered fingerprint, so an edit made anywhere is found and a
    /// manifest that matches its book is left alone, read and nothing more
    /// (`manifest(_:at:arranges:as:tracks:showingPauses:)`). Only an
    /// audiobook of tracks is looked at: one its record holds as a folder of
    /// tracks played one per heading, so a manifest edited to give sections
    /// is refused, as a session refuses it, and a converted DAISY book is
    /// passed over. Nothing is downloaded (FR02): a book whose record,
    /// folder, manifest, or any track is only in the cloud is left as it is.
    /// The look reads only the record, the small manifest, and the audio
    /// folder's listing; only a take reads the tracks. Runs off the main
    /// thread, as storage work.
    ///
    /// - Parameters:
    ///   - pauses: The pauses an open reader keeps between the book's
    ///     tracks, compared with the manifest's too; nil for a book no
    ///     reader shows yet, whose load reads its pauses afresh.
    ///   - owed: The fields the manifest is owed, and those it holds an
    ///     older value of (`ManifestOwedFields`): the row's value stands for
    ///     each, so the manifest's is neither compared nor adopted.
    ///   - isDataless: Tells a file only in the cloud; tests stand in for it.
    static func look(
        at book: Book,
        showingPauses pauses: ChapterPauses? = nil,
        owed: Set<Book.MetadataField> = [],
        hasher: FingerprintHasher = .md5,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> BookManifestEditCheck {
        guard BookManifestEditing.mayHaveTrackFolder(book) else { return .missing }
        let folder = book.bookFileURL
        guard !isDataless(folder) else { return .inCloud }
        guard let location = AudioManifestLocation.find(in: folder) else { return .missing }
        guard !isDataless(location.url) else { return .inCloud }
        // Read with downloading switched off, so a file that went to the
        // cloud meanwhile refuses the read rather than download.
        let read: (record: BookInfo, bytes: Data, tracks: [String])
        do {
            read = try DatalessFiles.withoutDownloading {
                (try BookInfo.load(from: book.tmbDirectory), try Data(contentsOf: location.url), try AudioBookParser.trackPaths(in: folder, scan: .package))
            }
        } catch where DatalessFiles.isDownloadRefusal(error) {
            return .inCloud
        } catch {
            // No record, manifest, or folder to compare: a book without a
            // record builds its index from the manifest as it loads.
            return .missing
        }
        guard let shown = read.record.contentIndex else { return .missing }
        // A talking book's sections change their names alone (FMT63): a
        // naming made on another device, or a name typed in the manifest.
        // Sections reordered or retimed by hand are not taken: the places
        // would stay behind, on other words.
        if shown.audioLayout == .segmented {
            guard let sections = (try? AudioManifest.decoded(from: read.bytes))?.segments,
                  let played = shown.restoredAudioSegments(),
                  playsTheSameAudio(sections, at: location, as: played) else { return .missing }
            guard sections.map(\.title) != played.map(\.title) else { return .unchanged }
            guard !hasTrackOnlyInCloud(read.tracks, of: book, isDataless: isDataless) else { return .inCloud }
            return ReadingNotes.whileReading(book) {
                take(book, manifestAt: location, digest: hasher.digestOfData(read.bytes), owed: owed, renamingSections: true)
            }
        }
        guard shown.audioLayout == .multiFile else { return .missing }
        if manifest(read.bytes, at: location, arranges: book, as: shown, tracks: read.tracks, showingPauses: pauses, owed: owed) {
            return .unchanged
        }
        // The take reads every track, so it waits until all are on this Mac.
        guard !hasTrackOnlyInCloud(read.tracks, of: book, isDataless: isDataless) else { return .inCloud }
        // A changed manifest makes the launch analyze every track, before
        // the statistics pass gets a chance to protect that reading.
        return ReadingNotes.whileReading(book) {
            take(book, manifestAt: location, digest: hasher.digestOfData(read.bytes), owed: owed)
        }
    }

    /// Whether the manifest `bytes`, at `location` in the audio folder whose
    /// tracks are `paths` (`AudioBookParser.trackPaths(in:)`), arranges
    /// `book` as it shows, `shown` being the index its record holds (FR18):
    /// the tracks in the same order, with the same titles, and the same group
    /// headings at the same levels, the manifest read as every load of the
    /// book reads it (`AudioTrackPlan`, `AudioBookParser.headings(of:chapterIndex:)`);
    /// the title, the author and the details the manifest gives, if any, the
    /// book's, each
    /// left out that is in `owed` (the fields the manifest is owed, whose
    /// row value stands); and,
    /// given `pauses`, the pauses an open reader keeps, the ones the manifest
    /// puts between the tracks (`ChapterPauses.betweenTracks(of:inAudioFolder:)`).
    ///
    /// A manifest that cannot be decoded matches no book: TextMouth writes
    /// none such and an import takes none, so one in a book's package is a
    /// mistake made since, which the take refuses in the import's words. A
    /// manifest giving sections matches no book of tracks either.
    static func manifest(
        _ bytes: Data,
        at location: AudioManifestLocation,
        arranges book: Book,
        as shown: BookContentIndex,
        tracks paths: [String],
        showingPauses pauses: ChapterPauses?,
        owed: Set<Book.MetadataField> = []
    ) -> Bool {
        guard let manifest = try? AudioManifest.decoded(from: bytes), (manifest.segments ?? []).isEmpty else { return false }
        let plan = AudioTrackPlan(arranging: paths.map(location.name(ofTrackAt:)), by: manifest)
        let trackPaths = plan.tracks.map { location.path(ofTrackNamed: $0.name) }
        let headings = plan.tracks.enumerated().flatMap { AudioBookParser.headings(of: $1, chapterIndex: $0) }
        let shownHeadings = shown.allHeadings
        guard shown.chapters.map(\.audioFilePath) == trackPaths.map(Optional.some),
              headings.map(\.text) == shownHeadings.map(\.text),
              headings.map(\.level) == shownHeadings.map(\.level),
              headings.map(\.chapterIndex) == shownHeadings.map(\.chapterIndex)
        else { return false }
        guard owed.isSuperset(of: manifest.changes(to: book).keys) else { return false }
        if let pauses, pauses != ChapterPauses.betweenTracks(of: shown, inAudioFolder: book.bookFileURL) {
            return false
        }
        return true
    }

    /// Whether the sections a manifest at `location` gives play, one by one,
    /// the files the record's `played` sections do, from the same starts.
    private static func playsTheSameAudio(
        _ sections: [AudioSegment], at location: AudioManifestLocation, as played: [AudioSegment]
    ) -> Bool {
        sections.count == played.count && zip(sections, played).allSatisfy { given, held in
            given.clips.count == held.clips.count && zip(given.clips, held.clips).allSatisfy {
                location.path(ofTrackNamed: $0.file) == $1.file && abs($0.startTime - $1.startTime) < 0.001
            }
        }
    }

    /// Looks at `book`'s manifest for an edit made outside a session
    /// (`look(at:showingPauses:hasher:isDataless:)`) now, on the checking
    /// queue, so it never overlaps a check or a write of the manifest, as
    /// storage work with its paths under the data directory in use, and
    /// waits for it: for a caller off the main thread, as a reader's load
    /// and the launch's look are (FR18). A book being edited in a session is
    /// left to its session, whose checks take the same edits.
    func look(at book: Book, showingPauses pauses: ChapterPauses? = nil, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> BookManifestEditCheck {
        queue.sync {
            lookOnQueue(at: book, showingPauses: pauses, isDataless: isDataless)
        }
    }

    /// Looks as `look(at:showingPauses:isDataless:)` does, soon, without
    /// waiting, and hands what was found to `report` on the checking queue:
    /// for the main thread, as TextMouth becoming active looks (FR18).
    func scheduleLook(at book: Book, showingPauses pauses: ChapterPauses?, report: @escaping @Sendable (BookManifestEditCheck) -> Void) {
        queue.async { [self] in
            report(lookOnQueue(at: book, showingPauses: pauses, isDataless: DatalessFiles.isDataless))
        }
    }

    /// The fields whose hand edits each look first keeps in the book's
    /// manifest (`BookManifestFile.keepHandEdits`): from launch until the
    /// one-time pass that does so for every book is recorded as done, so a
    /// look made before the pass reaches a book, or at a book the pass left
    /// waiting in the cloud, never takes the manifest's value over an edit
    /// made before manifests took them. Guarded by the lock.
    private struct HandEditPass: Sendable {
        var fields: Set<Book.MetadataField> = []
        var books: Set<UUID> = []
        /// A look can finish a book after the launch pass has returned.
        var recordRemaining: (@MainActor @Sendable (Set<UUID>) -> Void)?
    }

    private let handEditsKeptFirst = OSAllocatedUnfairLock(initialState: HandEditPass())

    /// Only a book still waiting can owe the migration an edit. A later
    /// outside edit of any other book must stand, even while one waits.
    func setHandEditsKeptFirst(
        _ fields: Set<Book.MetadataField>,
        for books: Set<UUID>,
        recordRemaining: (@MainActor @Sendable (Set<UUID>) -> Void)? = nil
    ) {
        handEditsKeptFirst.withLock {
            $0 = HandEditPass(fields: fields, books: books, recordRemaining: books.isEmpty ? nil : recordRemaining)
        }
    }

    /// The look of `look(at:showingPauses:isDataless:)`, on the queue.
    private func lookOnQueue(at book: Book, showingPauses pauses: ChapterPauses?, isDataless: (URL) -> Bool) -> BookManifestEditCheck {
        guard !isEditing(book.id) else { return .unchanged }
        let fields = handEditsKeptFirst.withLock { $0.books.contains(book.id) ? $0.fields : [] }
        var protected: Set<Book.MetadataField> = []
        if !fields.isEmpty {
            if BookManifestFile.keepHandEdits(fields, of: book, sessions: self, isDataless: isDataless) == .waiting {
                // A locked manifest is still readable. Never take its old
                // values over the very edits we failed to write.
                protected = book.fieldsEditedByHand.intersection(fields)
                if !protected.isDisjoint(with: [.series, .seriesNumber]) { protected.formUnion([.series, .seriesNumber]) }
            } else {
                // Forget this retry across launches too. The queue sends
                // these updates in order after the launch pass's own.
                let pass = handEditsKeptFirst.withLock { state in
                    state.books.remove(book.id)
                    let remaining = state
                    if state.books.isEmpty { state.recordRemaining = nil }
                    return remaining
                }
                if let record = pass.recordRemaining {
                    DispatchQueue.main.async { record(pass.books) }
                }
            }
        }
        // What the manifest is owed is written before the look compares, so
        // the look finds the manifest holding the row's title and author.
        settleOwedFields(of: book, isDataless: isDataless)
        return boundary.perform(.contentAnalysis) { _ in
            // Read after the settle, so a field just written is not owed.
            let current = boundary.rebasedToCurrent(book)
            let standing = owed.owed(by: book.id).union(passedFields(of: current, isDataless: isDataless)).union(protected)
            return Self.look(at: current, showingPauses: pauses, owed: standing, isDataless: isDataless)
        }
    }

    // MARK: Values That Another Device Changed (B280)

    /// The fields of `book` in which its manifest still holds the value a look passes over (`ManifestOwedFields.passed`):
    /// the row's value is newer. The others are forgotten: the manifest holds the row's value by now, or somebody edited it
    /// since. All are kept while the manifest can't be read. Storage work, on `queue`.
    private func passedFields(of book: Book, isDataless: (URL) -> Bool = DatalessFiles.isDataless) -> Set<Book.MetadataField> {
        let noted = owed.passed(in: book.id)
        guard !noted.isEmpty else { return [] }
        var still = noted
        if let given = BookManifestFile.changes(to: book, isDataless: isDataless) {
            still = noted.keepingEntries { field, value in given[field].map { [ManifestOwedFields.digest(of: $0)] } == value }
            owed.setPassed(still, in: book.id)
        }
        return Set(still.keys)
    }

    /// Notes that another device changed the row of a book, which was `before` and is `after`. The manifest here holds the
    /// old values until that device's own comes, and a look would take them for an edit, and send them to every device as
    /// the newest (B280). An edit that no look has seen yet has another value, and is still taken.
    func noteSynced(_ before: Book, _ after: Book) {
        let old = AudioManifest.rowValues(of: before), new = AudioManifest.rowValues(of: after)
        let changed = old.keepingEntries { new[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        queue.async { [self] in
            boundary.perform(.contentAnalysis) { _ in
                // One passed over before the change, and still there, is the one there now.
                let still = passedFields(of: boundary.rebasedToCurrent(before))
                var passed = owed.passed(in: before.id)
                for (field, value) in changed where !still.contains(field) { passed[field] = [ManifestOwedFields.digest(of: value)] }
                owed.setPassed(passed, in: before.id)
                owed.forgetReplaced(changed.keys, in: before.id)
            }
        }
    }

    /// Notes that files of `book` came from another device: those at `paths` in its package, or all of them. Where their
    /// manifest and the row differ, the row stands: it has what the sync says, and an edit of that manifest comes as a change
    /// of the row, from the device it was made on. A value that TextMouth wrote over on this device is written over again, so
    /// that every device gets it. A detail the row was never given is left to the look, which takes the manifest's. So is
    /// a manifest that is not among `paths`: it can hold an edit made here.
    func noteArrived(_ book: Book, at paths: [String]? = nil) {
        queue.async { [self] in
            boundary.perform(.contentAnalysis) { _ in
                let current = boundary.rebasedToCurrent(book)
                guard let changes = BookManifestFile.changes(to: current) else { return }
                if let paths {
                    let manifest = AudioManifestLocation.find(in: current.bookFileURL)?.url.standardizedFileURL.path
                    let arrived = paths.map { current.tmbDirectory.appendingPathComponent($0).standardizedFileURL.path }
                    guard arrived.contains(where: { $0 == manifest }) else { return }
                }
                let given = changes
                    .keepingEntries { !ManifestOwedFields.details.contains($0.key) || current.details[$0.key] != nil }
                    .mapValues { [ManifestOwedFields.digest(of: $0)] }
                owed.setPassed(given, in: book.id)
                let replaced = owed.replaced(in: book.id)
                let again = given.keepingEntries { field, value in replaced[field]?.contains(value[0]) == true }
                if !again.isEmpty { settleOwedFields(of: book, adding: Set(again.keys)) }
            }
        }
    }

    // MARK: Fields Owed to a Manifest (FR17)

    /// Writes into `book`'s manifest the row's current title, author and
    /// details, whichever the manifest is owed (`owed`) or is owed by this edit
    /// (`fields`), and records what it is still owed: nothing once the
    /// manifest holds the row's values (`BookManifestFile.holds(_:of:isDataless:)`),
    /// which is also so for a book whose audio is no folder of tracks. A
    /// write that fails is logged as `MANIFEST_NOT_WRITTEN`, a refusal to
    /// download aside, and leaves the fields owed. Storage work: call it
    /// only on `queue`, the one place the record is changed.
    ///
    /// - Parameters:
    ///   - book: The book, whose title and author are the row's now.
    ///   - fields: Fields an edit just changed, owed from now on even if this
    ///     write cannot put them in the manifest.
    ///   - isDataless: Tells a file only in the cloud; tests stand in for it.
    /// - Returns: Whether the manifest was written.
    @discardableResult
    func settleOwedFields(
        of book: Book,
        adding fields: Set<Book.MetadataField> = [],
        isDataless: (URL) -> Bool = DatalessFiles.isDataless
    ) -> Bool {
        boundary.perform(.contentAnalysis) { _ in
            let current = boundary.rebasedToCurrent(book)
            let owedNow = owed.owed(by: book.id).union(fields).intersection(ManifestOwedFields.owable)
            guard !owedNow.isEmpty else { return false }
            // What the write replaces, which another device's manifest can bring back (`noteArrived`).
            let old = BookManifestFile.changes(to: current, isDataless: isDataless)?.keepingEntries { owedNow.contains($0.key) } ?? [:]
            var didWrite = false
            do {
                didWrite = try BookManifestFile.keepTitleAndAuthor(
                    of: current,
                    title: owedNow.contains(.title) ? current.title : nil,
                    author: owedNow.contains(.author) ? current.author : nil,
                    details: Dictionary(uniqueKeysWithValues: ManifestOwedFields.details.filter(owedNow.contains)
                        .map { ($0, current.details[$0] ?? "") }),
                    sessions: self,
                    isDataless: isDataless
                )
            } catch {
                if !DatalessFiles.isDownloadRefusal(error) {
                    DiagnosticLog.event(.storage, "MANIFEST_NOT_WRITTEN: \(current.diagnosticTitle): \(current.loggable(error))")
                }
            }
            if didWrite { owed.noteReplaced(old, by: AudioManifest.rowValues(of: current), in: book.id) }
            owed.setOwed(BookManifestFile.holds(owedNow, of: current, isDataless: isDataless) ? [] : owedNow, by: book.id)
            return didWrite
        }
    }

    // MARK: The Take (FR17)

    /// Takes the manifest at `location`, whose bytes have the digest
    /// `digest`, as `book`'s arrangement: the one take of an edited
    /// manifest, whether a session's check found the edit (FR17) or a look
    /// found the manifest arranging the book otherwise than it shows (FR18,
    /// `look(at:showingPauses:hasher:isDataless:)`). It checks the manifest as an
    /// import does, rebuilds the book's headings through the reader's own
    /// parse, moves the book's places to their tracks, and commits all of it
    /// to the book's record, or refuses it, changing nothing, with the
    /// problem in the import's words (see `check(_:against:owed:hasher:isDataless:)`).
    /// A title, author or detail the manifest is owed (`owed`) is not adopted.
    /// With `renamingSections`, the manifest is a talking book's, whose
    /// sections keep their audio and change their names alone (FMT63): its
    /// places stay, and its title, author and details are the row's.
    /// Reads every track: runs off the main thread, as storage work.
    static func take(
        _ book: Book,
        manifestAt location: AudioManifestLocation,
        digest: String,
        owed: Set<Book.MetadataField>,
        renamingSections: Bool = false
    ) -> BookManifestEditCheck {
        let folder = book.bookFileURL

        /// Refuses the edit for `problem`, with one line saying so.
        func refuse(_ problem: String) -> BookManifestEditCheck {
            // The problem quotes the manifest and its tracks.
            book.withBookLogging { DiagnosticLog.event(.storage, "MANIFEST_EDIT_REFUSED: \(book.diagnosticTitle): \(problem)") }
            return .refused(problem: problem, digest: digest)
        }

        let manifest: AudioManifest
        do {
            manifest = try AudioManifestCheck.checkedManifest(at: location, audioFolder: folder, scan: .package)
        } catch {
            return refuse(error.localizedDescription)
        }
        guard renamingSections || (manifest.segments ?? []).isEmpty else {
            return refuse(BookManifestEditWording.sectionsGiven)
        }
        let analysis: BookContentAnalysisService.Result
        do {
            analysis = try BookContentAnalysisService.analyzeAudio(book: book, url: folder)
        } catch {
            return refuse(error.localizedDescription)
        }
        // Check the arrangement before loading the transcript. Loading can
        // rewrite content.md, which an unaccepted rename must leave alone.
        guard analysis.index.audioLayout == (renamingSections ? .segmented : .multiFile) else {
            return refuse(BookManifestEditWording.sectionsGiven)
        }
        // Compare the measured clips, including their ends. An open end in
        // the manifest stands for the file's duration. A shorter clip can
        // strand a place or shift it onto other words even at the same start.
        if renamingSections, let previous = book.storedBookInfo()?.contentIndex?.restoredAudioSegments(),
           analysis.index.restoredAudioSegments()?.map(\.clips) != previous.map(\.clips) {
            return .missing
        }
        // Lay the transcript over the accepted arrangement.
        let transcript = TranscriptTextLoader.load(for: book, audioIndex: analysis.index)
        let index = transcript.index
        // The book's places follow their tracks, committed with the
        // analysis, or not at all.
        let moved = renamingSections ? nil : movedPlaces(of: book, to: index)
        let committed: Book?
        do {
            committed = try LibraryPersistenceService.saveContentAnalysis(
                for: book,
                index: index,
                cacheFormatVersion: nil,
                movedPlaces: moved
            )
        } catch {
            return refuse(error.localizedDescription)
        }
        guard let committed else {
            // The record could not take it now (it is only in the cloud, or
            // the book moved meanwhile); the next check tries again.
            return refuse(BookTextEditWording.recordUnavailable)
        }
        DiagnosticLog.event(
            .storage,
            "MANIFEST_EDIT_ADOPTED: \(book.diagnosticTitle): \(index.chapters.count) track(s), \(index.allHeadings.count) heading(s)"
        )
        if moved != nil {
            DiagnosticLog.event(.storage, "PLACES_MOVED: \(book.diagnosticTitle): followed their tracks into the edited manifest's order")
        }
        // A field the manifest is owed keeps the row's value, and so does one it doesn't change: the row may have another by
        // now, from another device.
        var changes = renamingSections ? [:] : manifest.changes(to: book).keepingEntries { !owed.contains($0.key) }
        return .adopted(BookManifestEdit(
            committed: committed,
            index: index,
            pauses: ChapterPauses.betweenTracks(of: index, inAudioFolder: folder),
            transcript: transcript.text,
            // Narrowed to the moves the record took.
            movedPlaces: moved?.taken(by: committed),
            title: changes.removeValue(forKey: .title),
            author: changes.removeValue(forKey: .author),
            details: changes
        ))
    }

    /// The moves of `book`'s places (`Book.relocatablePlaces`) from the
    /// arrangement its record holds, which they were saved in, to `index`,
    /// the arrangement the edited manifest gives (`TrackPlaces`); nil when
    /// none moved, or the record holds no index to move them from.
    private static func movedPlaces(of book: Book, to index: BookContentIndex) -> MovedPlaces? {
        guard let old = book.storedBookInfo()?.contentIndex else { return nil }
        let original = book.relocatablePlaces
        let moved = TrackPlaces.moved(original, from: old, to: index)
        guard moved != original else { return nil }
        return MovedPlaces(bookID: book.id, original: original, moved: moved, snapshot: nil)
    }
}
