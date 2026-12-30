import Foundation
import TextMouthBase
import TextMouthSearch

/// What starting the audio edits of a book over puts aside in its package (B208): a whole copy of the edit history beside
/// edits.json, and a copy of each sound that those edits recorded or pasted. Kept Copies lists them by track and date
/// (FR127, `PhoneKeptCopy`), also those from before it did.
///
/// Such a sound can be the only recording there is of something the listener said. So one goes only after a question of its
/// own, and never while an edit may still need it (`hold(on:in:isAwaitingVersion:)`). Nothing here changes a file, and
/// nothing is downloaded.
enum AudioEditSetAside {
    /// What a file that was put aside holds.
    enum Item: Hashable, Sendable {
        /// Share the immutable history through the file, row and question.
        /// Taking a list to put back still gives the editor its own value.
        indirect case edits(Edits)
        case sound(Sound)

        /// The edits that can be heard and put back; nil for a sound, and for edits nobody can tell apart.
        var edits: AudioEditList? {
            if case .edits(let edits) = self { edits.list } else { nil }
        }

        /// A sound can play on its own. For edits we need an identifiable
        /// base before offering either Play or Put Back.
        var canBeHeard: Bool {
            if case .sound = self { return true }
            guard let edits else { return false }
            return edits.original != nil || edits.file.checksum != nil || edits.unfinishedSave != nil
        }

        /// Why it can't be deleted now; nil where it can. Nothing needs a copy of edits.
        var hold: Hold? {
            if case .sound(let sound) = self { sound.hold } else { nil }
        }
    }

    /// Edits, as a copy of the history has them.
    struct Edits: Hashable, Sendable {
        /// The title of the track they were made in. Nil for a book of one file, and where the copy doesn't tell.
        let track: String?
        /// The edits that were put aside. Nil where the copy can't be read, or where more than one track's may be meant.
        let list: AudioEditList?
        /// Whether this TextMouth can read the copy.
        let isReadable: Bool
    }

    /// A sound that edits recorded or pasted.
    struct Sound: Hashable, Sendable {
        /// The title of the track it was first used in; nil as for edits.
        let track: String?
        /// Why it can't be deleted now; nil where it can.
        let hold: Hold?
    }

    /// What may still need a sound that was put aside. Thrown where a deletion finds it only then.
    enum Hold: Error, Hashable {
        /// An edit in Edit Audio uses it, or one that was undone there and can be redone.
        case inUse
        /// A kept list uses it, or a copy cannot be read to make sure.
        case kept
        /// Changes from another device haven't come in, or nobody can tell yet whether there are any.
        case arriving
        /// Today's edits can't be read.
        case unknown
    }

    /// A file that was put aside.
    struct Found: Sendable {
        /// Its path inside the package.
        let path: String
        /// When the edits were put aside, or the sound was recorded or pasted; nil where nothing tells.
        let date: Date?
        let item: Item
        /// The history actually read, before a row can be built from it.
        var identity: ContentFileIdentity?
    }

    // MARK: Looking

    /// What is put aside in the package of `book`. Reads files, so call it off the main thread.
    /// - Parameter isAwaitingVersion: Whether another device's version of the book is still to come in, as far as the sync
    ///   can tell (`SyncCenter.awaitsVersion(of:)`).
    static func found(in book: Book, isAwaitingVersion: Bool) -> [Found] {
        let package = book.tmbDirectory
        // What a link leads to may be another book's.
        guard !AudioEditPackage.holdsLink(in: package),
              FileManager.default.fileExists(atPath: AudioEditPackage.folder(in: package).path) else { return [] }
        let today = history(in: package)
        guard let copies = try? Self.copies(in: package, before: today) else { return [] }
        let sounds = (try? AudioEditPackage.allTakes(inPackage: package, in: AudioEditPackage.setAsideTakesFolder)) ?? []
        guard !copies.isEmpty || !sounds.isEmpty else { return [] }

        let title = trackTitles(of: book), isArriving = isAwaitingVersion || Self.isArriving(package)
        // The edit that first used a sound tells its track, and when it was recorded or pasted.
        var firstUses: [String: (file: String, date: Date)] = [:]
        for list in (copies.map(\.history) + [today]).compactMap(\.self).flatMap(\.files) {
            for entry in list.entries {
                guard let take = entry.edit.take else { continue }
                let sound = AudioEditPackage.setAsideCopy(ofTake: take.file).lowercased()
                if let earlier = firstUses[sound], earlier.date <= entry.madeAt { continue }
                firstUses[sound] = (list.audioFile, entry.madeAt)
            }
        }
        let references = References(today: today, histories: copies.lazy.map(\.history))
        var found = copies.map { copy in
            let track = copy.list.flatMap { title($0.audioFile) }
            let item = Edits(track: track, list: copy.list, isReadable: copy.history != nil)
            return Found(path: copy.path, date: copy.date, item: .edits(item), identity: copy.identity)
        }
        for sound in sounds {
            let use = firstUses[sound.lowercased()], hold = references.hold(on: sound, isArriving: isArriving)
            let item = Sound(track: use.flatMap { title($0.file) }, hold: hold)
            found.append(Found(path: sound, date: use?.date, item: .sound(item)))
        }
        return found
    }

    /// Why the sound at `sound`, a path inside the package at `package`, can't be deleted now, or nil where nothing can need
    /// it. Asked again as the last thing before one goes.
    ///
    /// Edits that another device made and never sent can't be known here. They name the sound among the takes in use, where
    /// this copy isn't, and that device keeps its own (FU108).
    static func hold(on sound: String, in package: URL, isAwaitingVersion: Bool) -> Hold? {
        guard let references = try? References(in: package) else { return .kept }
        if let hold = references.hold(on: sound, isArriving: isAwaitingVersion || isArriving(package)) { return hold }
        return references.stillCurrent(in: package) ? nil : .kept
    }

    /// Collect all references once for the whole listing. A history may
    /// contain several tracks even if the row can play just one of them.
    struct References {
        private let current: Set<String>?
        private let kept: Set<String>?
        private var sources: Sources?

        /// File providers needn't take the lock. Remember which lists
        /// we read and check for additions, removals and changes without
        /// decoding all of a large book's histories again for each take.
        private struct Sources: Equatable {
            let owner: FileIdentity
            let files: [URL]
            let versions: [ContentFileIdentity?]

            /// A new recording may still have only an origin record.
            init(in package: URL, copies: [URL]) throws {
                guard let owner = FileIdentity(itemAt: package), !AudioEditPackage.holdsLink(in: package) else {
                    throw AudioEditError.fileOutsidePackage
                }
                self.owner = owner
                files = [AudioEditPackage.historyURL(in: package), package.appendingPathComponent(BookOrigin.fileName)] + copies
                versions = files.map { ContentFileIdentity(of: $0) }
            }
        }

        /// Read after the histories have changed and before cleanup. Even
        /// a copy identical to today's can still be here after the next save.
        init(in package: URL) throws {
            let files = try AudioEditPackage.historyCopies(inPackage: package)
            let before = try Sources(in: package, copies: files.map(\.file))
            // Discard each history once we have collected its paths.
            self.init(today: history(in: package), histories: files.lazy.map {
                decode(bytes(of: $0.file), file: $0.file, track: $0.track)
            })
            sources = before
        }

        /// Ask this after a long read or copy, just before deletion.
        func stillCurrent(in package: URL) -> Bool {
            guard let sources, let copies = try? AudioEditPackage.historyCopies(inPackage: package) else { return false }
            return (try? Sources(in: package, copies: copies.map(\.file))) == sources
        }

        /// Nil means that no sound can be ruled out. File names may differ
        /// only in case on a volume shared with a Mac.
        init(today: AudioEditHistory?, histories: some Sequence<AudioEditHistory?>) {
            current = today.flatMap(Self.files)
            var names = Set<String>()
            for copy in histories {
                guard let files = copy.flatMap(Self.files) else { kept = nil; return }
                names.formUnion(files)
            }
            kept = names
        }

        /// Undo can need the file before the first save as well as takes.
        /// An unfamiliar path can alias any of them. Don't guess which.
        private static func files(_ history: AudioEditHistory) -> Set<String>? {
            let takes = history.takesInUse, originals = history.files.compactMap { $0.original?.file }
            guard takes.allSatisfy(AudioEditPackage.isTake), originals.allSatisfy(AudioEditPackage.isOriginal),
                  history.files.allSatisfy({ list in
                      list.original != nil || list.renderedCursor.map { $0 <= list.cursor } == true
                  }) else { return nil }
            return Set(takes.map(key)).union(originals.map(key))
        }

        /// Map both locations of a take to its live path. Originals keep
        /// their subdirectories, since track files can share a name.
        private static func key(_ path: String) -> String {
            let path = path.lowercased()
            guard path.hasPrefix(AudioEditPackage.setAsideTakesFolder.lowercased() + "/") else { return path }
            return AudioEditPackage.takesFolder.lowercased() + "/" + (path as NSString).lastPathComponent
        }

        /// Absence is proved only by a history that can be read.
        func currentNeeds(_ path: String) -> Bool {
            current?.contains(Self.key(path)) != false
        }

        /// A damaged or future copy can need every file.
        func keptNeeds(_ path: String) -> Bool {
            kept?.contains(Self.key(path)) != false
        }

        /// FU108 also applies to copies only this device has. A local
        /// current edit needs its live take, a kept edit its kept one.
        /// Never drop the only working copy from either location.
        func permitsSyncRemoval(of path: String, in package: URL, retiring: URL? = nil) -> Bool {
            guard current != nil, kept != nil else { return false }
            // A recording can have an original before its first edit.
            // A damaged or cloud-only origin cannot release that take.
            if path == BookOrigin.originalTakeFileName, !StoreFetch.isGone(BookOrigin.fileName, in: package) {
                guard !FileImportService.isSymbolicLink(package.appendingPathComponent(BookOrigin.fileName)),
                      let record = try? BookOrigin.load(fromPackage: package), record.originalTake == nil else { return false }
            }
            let live = currentNeeds(path), saved = keptNeeds(path)
            guard live || saved else { return true }
            if AudioEditPackage.isOriginal(path) { return false }
            let isLive = AudioEditPackage.isTake(path)
            if isLive ? live : saved { return false }
            return AudioEditPackage.hasBothCopies(of: path, in: package, retiring: retiring)
        }

        /// Prefer a known current use to a less specific reason to wait.
        func hold(on sound: String, isArriving: Bool) -> Hold? {
            let name = Self.key(sound)
            if current?.contains(name) == true { return .inUse }
            if isArriving { return .arriving }
            if current == nil { return .unknown }
            return keptNeeds(sound) ? .kept : nil
        }
    }

    // MARK: Copies of the History

    /// A copy of the edit history, and the edits that were put aside with it.
    struct Copy {
        /// Its path inside the package.
        let path: String
        let date: Date?
        /// All it holds; nil where it can't be read.
        let history: AudioEditHistory?
        /// The edits that were put aside; nil as in `Edits`.
        let list: AudioEditList?
        /// A legacy multi-track copy may lose its meaning if another
        /// history changes. Never depend on it as the sole backup.
        let identifiesTrack: Bool
        let identity: ContentFileIdentity?
    }

    /// A valid but different JSON file cannot tell us the former track
    /// or release its sounds. Older copies have no digest in their name.
    private static func decode(_ data: Data?, file: URL, track: Int?) -> AudioEditHistory? {
        guard let data else { return nil }
        if let track, !file.lastPathComponent.hasPrefix(AudioEditPackage.historyFileName + AudioEditPackage.marker(for: data, track: track)) {
            return nil
        }
        return AudioEditHistoryStore.history(in: data)
    }

    /// The copies of the history in the package at `package`, the oldest first, given `today`, the edits in use. A copy that
    /// is the same as edits.json isn't one: a look at a damaged one makes a copy, before anything is started over.
    static func copies(in package: URL, before today: AudioEditHistory?) throws -> [Copy] {
        let files = try AudioEditPackage.historyCopies(inPackage: package)
        guard !files.isEmpty else { return [] }
        let now = bytes(of: AudioEditPackage.historyURL(in: package))
        // Work backwards so even a long run of unreadable files needs
        // only one pass. Retain no array of the raw history bytes.
        var next = today, result: [Copy] = []
        for (file, date, track) in files.reversed() {
            let identity = ContentFileIdentity(of: file), data = bytes(of: file)
            let history = decode(data, file: file, track: track)
            if let now, data == now, track == nil || history != nil { continue }
            let list = history.flatMap { history -> AudioEditList? in
                guard let track else { return listPutAside(with: history, before: next) }
                return history.files.indices.contains(track) ? history.files[track] : nil
            }
            let path = "\(AudioEditPackage.folderName)/\(file.lastPathComponent)"
            result.append(Copy(path: path, date: date, history: history, list: list,
                               identifiesTrack: track != nil || history?.files.count == 1, identity: identity))
            if let history { next = history }
        }
        return result.reversed()
    }

    /// The list that was put aside when `history`, a copy, was made. If more than one has edits, it is the one of which `next`,
    /// the next state of the history, has none; nil where that leaves none or several.
    private static func listPutAside(with history: AudioEditHistory, before next: AudioEditHistory?) -> AudioEditList? {
        let lists = history.files.filter(\.hasEdits)
        guard lists.count > 1 else { return lists.first }
        guard let next else { return nil }
        let staying = Set(next.files.flatMap(identities(of:)))
        let gone = lists.filter { staying.isDisjoint(with: identities(of: $0)) }
        return gone.count == 1 ? gone.first : nil
    }

    /// What tells the edits and the markers of `list` from all others.
    private static func identities(of list: AudioEditList) -> [UUID] {
        list.entries.map(\.id) + list.markers.map(\.id)
    }

    // MARK: Helpers

    /// The edits in use in the package at `package`; none where there is no edits.json. Nil where it can't be read, or is
    /// still to come from another device.
    private static func history(in package: URL) -> AudioEditHistory? {
        switch SavedFile.read(AudioEditPackage.historyURL(in: package), using: SavedFile.readWithoutDownloading) {
        case .contents(let bytes): return AudioEditHistoryStore.history(in: bytes)
        case .missing: return AudioEditHistoryStore.isStillToBeFetched(in: package) ? nil : AudioEditHistory()
        case .inCloud, .unreadable: return nil
        }
    }

    /// The bytes of the file at `url`; nil where they can't be read here.
    private static func bytes(of url: URL) -> Data? {
        guard !FileImportService.isSymbolicLink(url), OriginalFileStamp(of: url) != nil else { return nil }
        return try? SavedFile.readWithoutDownloading(url)
    }

    /// Whether files of the package at `package`, or a newer version of it, are on their way from the sync folder.
    static func isArriving(_ package: URL) -> Bool {
        // A stopped sync can still have a newer history in transit. A
        // damaged or later pointer can't tell us which files are missing.
        guard let pointer = StoreFetch.storedPointer(in: package) else {
            return !StoreFetch.isGone(StorePointer.fileName, in: package)
        }
        return pointer.arriving != nil || StoreFetch.isMissingFiles(package)
    }

    /// Gives the title of an audio file of `book` by its path inside the package: its chapter's, or else the file's own name,
    /// as Edit Audio lists them; nil for a book of one file.
    private static func trackTitles(of book: Book) -> (String) -> String? {
        let tracks = try? AudioEditorTracks.of(book)
        guard tracks != .oneFile else { return { _ in nil } }
        var titles: [String: String] = [:]
        if case .tracks(let tracks) = tracks { for track in tracks { titles[track.path] = track.title } }
        return { titles[$0] ?? (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }
}
