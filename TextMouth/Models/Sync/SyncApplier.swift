import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

extension SyncMerge {
    /// What the merged state `winners` does to `library`: the library as it
    /// becomes, the books another device added (their rows, for the host to
    /// give a placeholder package), the books to remove, and which keys were
    /// applied. Pure: the same registers and library always give the same
    /// answer, and applying the same registers again to the library it gave
    /// changes nothing.
    ///
    /// - Parameters:
    ///   - voices: the voices this device has; a book's voice is applied only
    ///     if it is one of them (nil: every voice counts as there). A voice
    ///     the device lacks leaves the book's own voice as it is.
    ///   - feeds: this device's subscriptions (FR56), or nil when the host has none to give yet:
    ///     no feed key is then applied, and `SyncFeedApplication.waitsForFeeds` says whether any waits.
    ///   - rules: this device's lists of rules (FR117). No key of a list that can't be read now is applied.
    ///   - audioEdition: this device's recording and saved routes, if any.
    ///   - held: the content this device holds of each book (`SyncEngine.heldContents`): the version it
    ///     uploaded or took last. A book whose winning content names another manifest is listed in
    ///     `SyncApplication.contentUpdates` (B37), and so is a book this device knows no content of.
    /// - Note: In `SyncApplication.library` the books to remove are gone and
    ///   the reading list names the books to add, whose rows the host adds,
    ///   and still those to remove, which leave it as the host removes them
    ///   (so the list is right once it has). A new book's row has no
    ///   package: its `filePath` and `tmbDirectoryName` are empty, for the
    ///   host to fill when it makes the placeholder.
    static func apply(
        _ winners: SyncRegisters, to library: Library, feeds: [Feed]? = nil, rules: SyncRuleFiles = SyncRuleFiles(),
        voices: Set<String>?,
        held: [UUID: SyncContent] = [:], awaitingConfirmation: Set<UUID> = [], feedRecords: [UUID: FeedRecord] = [:],
        audioEdition: @escaping (Book) -> AudioEditPlaces.Edition? = { _ in nil }
    ) -> SyncApplication {
        let aliases = SyncFeedAliases(winners)
        let shared = aliases.sharing(winners, with: Set((feeds ?? []).map(\.id)))
        var applier = SyncApplier(entries: shared.entries, source: library, feeds: feeds, voices: voices, held: held,
                                  feedFolders: aliases.folders)
        applier.awaitingConfirmation = awaitingConfirmation
        applier.audioEdition = audioEdition
        applier.rules.start = rules
        return applier.run(feedRecords: feedRecords)
    }

    /// Restore the view needed before a first exchange, even when offline.
    /// An existing row always takes precedence over this view of a download to come.
    static func waitingEpisodes(in winners: SyncRegisters, for local: Set<UUID>? = nil) -> [SyncEpisode: SyncEpisodeState] {
        let shared = SyncFeedAliases(winners).sharing(winners, with: local ?? [])
        let entries = shared.entries.filter { key, _ in
            guard let id = key.episode?.feedID, local?.contains(id) != false else { return false }
            return shared.entries[.feed(id, .presence)]?.value != .null
        }
        guard !entries.isEmpty else { return [:] }
        var applier = SyncApplier(entries: entries, source: Library(), feeds: nil, voices: nil, held: [:])
        applier.applyEpisodes(in: [:], restoring: true)
        return applier.feeds.waiting
    }
}

/// The work of `SyncMerge.apply`, kept in a value so each step is a small function.
private struct SyncApplier {
    let entries: [SyncKey: SyncEntry]
    let source: Library
    /// This device's subscriptions, or nil when the host gave none (FR56).
    let sourceFeeds: [Feed]?
    let voices: Set<String>?
    /// The content this device holds of each book, by book.
    let held: [UUID: SyncContent]

    /// The library as it is being made.
    var library: Library
    var plan: SyncFolderPlan
    /// Exclude held removals before selecting placeholders and scheduled
    /// web books, including returns from Recently Deleted. No key lands.
    var awaitingConfirmation: Set<UUID> = []
    var booksToAdd: [SyncNewBook] = []
    var booksToRemove: [UUID] = []
    var movesPackages = false
    var entriesToRecord: [SyncKey: JSONValue] = [:]
    var appliedKeys: Set<SyncKey> = []
    var feeds = SyncFeedApplication()
    var rules = SyncRuleApplication()
    /// The lists of rules that can be read now, as the merge leaves them.
    private var mergedRules: [SyncRules] = []
    var contentUpdates: [SyncContentUpdate] = []
    var webBooksToAdd: [Book] = []
    var sharedValueUpdates: [SyncSharedValueUpdate] = []
    var sharedValuesBefore: [SyncKey: JSONValue] = [:]
    var booksAwaitingFiles: Set<UUID> = []
    var placesInWords: [UUID: [SyncKey: JSONValue]] = [:]
    var checksumsHeldHere: Set<String> = []
    /// Ask only once per book and only when a saved time needs translation.
    var audioEdition: (Book) -> AudioEditPlaces.Edition? = { _ in nil }
    private var edition: AudioEditPlaces.Edition?
    private var lookedForEdition = false
    /// This device's subscriptions as the merge leaves them, or nil when the host gave none.
    private var mergedFeeds: [Feed]?
    /// The folders this library had before the merge.
    private let ownFolderIDs: Set<UUID>

    /// The winning entries of each book, by book.
    private let entriesOfBook: [UUID: [SyncKey: SyncEntry]]
    /// The winning entries of each feed, by feed and field.
    private let entriesOfFeed: [UUID: [SyncFeedField: SyncEntry]]
    private var entriesOfEpisode: [SyncEpisode: [SyncKey: SyncEntry]] = [:]
    /// When this device deleted the episodes that another deleted too. It keeps its own dates: with the winners' in the
    /// baseline, each record would send them as changes, and the devices would answer each other for good.
    private var ownDeletions: [SyncKey: JSONValue] = [:]

    /// All devices' receipts grouped once for the subscriptions here.
    private var seen: [String: Set<String>] = [:]

    init(
        entries: [SyncKey: SyncEntry], source: Library, feeds: [Feed]?, voices: Set<String>?, held: [UUID: SyncContent],
        feedFolders: [UUID: (Date, String)] = [:]
    ) {
        self.entries = entries
        self.source = source
        sourceFeeds = feeds
        self.voices = voices
        self.held = held
        library = source
        ownFolderIDs = Set(source.folders.map(\.id))
        plan = SyncFolderPlan(library: source, entries: entries, feedFolders: feedFolders)
        var grouped: [UUID: [SyncKey: SyncEntry]] = [:]
        var groupedFeeds: [UUID: [SyncFeedField: SyncEntry]] = [:]
        for (key, entry) in entries {
            if case .feedSeen(let address, let item) = key, entry.value == .bool(true) {
                seen[address, default: []].insert(item)
            }
            if let book = key.bookID { grouped[book, default: [:]][key] = entry }
            if let episode = key.episode { entriesOfEpisode[episode, default: [:]][key] = entry }
            if case .feed(let feed, let field) = key { groupedFeeds[feed, default: [:]][field] = entry }
        }
        entriesOfBook = grouped
        entriesOfFeed = groupedFeeds
    }

    /// Applies folders, books, the reading list, the feeds, and the rules, in
    /// that order: a feed lands in a folder the folders' step has made.
    mutating func run(feedRecords: [UUID: FeedRecord]) -> SyncApplication {
        applyFolders()
        applyBooks()
        applyReadingList()
        applyFeeds()
        applyEpisodes(in: feedRecords)
        applyRules()
        return SyncApplication(
            library: library, booksToAdd: booksToAdd, booksToRemove: booksToRemove,
            movesPackages: movesPackages, entriesToRecord: entriesToRecord, appliedKeys: appliedKeys,
            feeds: feeds, rules: rules, contentUpdates: contentUpdates, webBooksToAdd: webBooksToAdd,
            sharedValueUpdates: sharedValueUpdates, sharedValuesBefore: sharedValuesBefore,
            sortPaths: plan.sortPaths, ownValues: ownValues(),
            booksAwaitingFiles: booksAwaitingFiles, placesInWords: placesInWords, checksumsHeldHere: checksumsHeldHere
        )
    }

    /// What this device holds once the merge is in it, where that is not the winner's value
    /// (`SyncApplication.ownValues`): asked of the merged library itself, so that no rule of the merge needs to
    /// be named here.
    private func ownValues() -> [SyncKey: JSONValue] {
        var merged = library
        let newBooks = booksToAdd.map(\.book) + webBooksToAdd
        merged.books += newBooks
        let newBookIDs = Set(newBooks.map(\.id)), newFeedIDs = Set(feeds.feedsToAdd.map(\.id))
        let projected = SyncProjection.of(merged, contents: [:], feeds: mergedFeeds, rules: mergedRules).values
        let own = projected.keepingEntries { key, value in
            // A baseline keeps a book's place on the list as its order key, where a projection has a number.
            if case .readingList = key { return false }
            if appliedKeys.contains(key), let winner = entries[key] {
                return !SyncValueCoding.isSame(value, winner.value, for: key)
            }
            // Under a key that did not land, a row this device had keeps what its baseline says already. A folder's row
            // that took the place of this device's own, as the two were folded, still has the options that one had: the
            // baseline takes them, so that they are not sent as a choice made now.
            return key.bookID.map(newBookIDs.contains) ?? key.feedID.map(newFeedIDs.contains)
                ?? key.folderID.map { key.isFolderOption && !ownFolderIDs.contains($0) } ?? false
        }
        // A list of rules has no value under a key where it is as every list starts out (FR117), such as an order that
        // is the standard one again since the only rule out of its place is gone.
        let untouched = appliedKeys.filter { $0.ruleList != nil && projected[$0] == nil }.compactMap { key -> (SyncKey, JSONValue)? in
            let value = SyncRules.untouched(key)
            return entries[key].flatMap { SyncValueCoding.isSame($0.value, value, for: key) ? nil : (key, value) }
        }
        return own.merging(untouched, uniquingKeysWith: { value, _ in value })
            .merging(ownDeletions, uniquingKeysWith: { value, _ in value })
    }

    // MARK: - Rules

    /// Puts the merged state in each list of rules that can be read now (FR117).
    private mutating func applyRules() {
        for list in rules.start.lists {
            let merged = list.merged(with: entries)
            appliedKeys.formUnion(merged.applied)
            mergedRules.append(merged.rules)
            if merged.rules != list { rules.changed.append(merged.rules) }
        }
    }

    // MARK: - Folders

    /// Puts the planned folders in the library, with the sort settings of the folders that moved, and then
    /// gives each its own voice, speed, and pitch (FR23), and its listening options (FU140), as the winners say.
    private mutating func applyFolders() {
        entriesToRecord.merge(plan.entriesToRecord, uniquingKeysWith: { _, new in new })
        appliedKeys.formUnion(plan.appliedKeys)
        if plan.changesFolders {
            library.folders = plan.folders
            movesPackages = true
            // A folder's sort setting is named by its path, so it follows the folder.
            library.folderSortSettings = plan.sortPaths.applying(to: source.folderSortSettings)
        }
        for index in library.folders.indices {
            let folder = library.folders[index]
            library.folders[index].playbackScope = winning(folder.playbackScope, of: .folder(folder.id))
            library.folders[index].listeningOptions = winningOptions(of: folder)
        }
    }

    /// The listening options of `folder`, a row of the merged library, with the winners' choices in them (FU140).
    ///
    /// A choice without a date, made before these traveled, is for a folder that has none of its own: another device's
    /// old choice never takes the place of this one's. In a row that took the place of this device's folder of the same
    /// name, what it has of its own is that other folder's, and the choices of the older one, whose ID it goes by, come first.
    private mutating func winningOptions(of folder: BookFolder) -> ListeningOptions? {
        var options = folder.listeningOptions
        let isOwn = ownFolderIDs.contains(folder.id)
        for field in SyncFolderOptions.here {
            guard let entry = entries[.folder(folder.id, field)] else { continue }
            let own = SyncFolderOptions.value(of: field, in: options)
            if isOwn, entry.stamp.isUndated, own != .null, own != entry.value { continue }
            if SyncFolderOptions.set(field, to: entry.value, in: &options) { appliedKeys.insert(entry.key) }
        }
        return options
    }

    /// `scope`, the voice, speed, and pitch `place` has of its own, with the winners' choices in it (FR23). A
    /// value this TextMouth can't use leaves the place's own, and is offered again.
    private mutating func winning(_ scope: PlaybackScope?, of place: PlaybackPlace) -> PlaybackScope? {
        var scope = scope
        for kind in PlaybackKind.allCases {
            guard let entry = entries[SyncPlaybackValues.key(of: place, for: kind)],
                  SyncPlaybackValues.set(kind, to: entry.value, in: &scope) else { continue }
            appliedKeys.insert(entry.key)
        }
        return scope
    }

    // MARK: - Books

    /// Whether a book's removal mark stands: it is later than every other entry of the book.
    private func isRemoved(_ id: UUID) -> Bool {
        guard let mark = entries[.book(id, .presence)], mark.value == .null else { return false }
        return !(entriesOfBook[id] ?? [:]).values.contains { $0.bringsBack(from: mark) }
    }

    /// Removes the books that were removed, changes the others, and adds the books other devices made.
    private mutating func applyBooks() {
        let index = SyncFolderIndex(source.folders)
        var removed: [UUID] = []
        for position in library.books.indices {
            let book = library.books[position]
            if book.isFeedItem { continue }
            if isRemoved(book.id) {
                removed.append(book.id)
                appliedKeys.insert(.book(book.id, .presence))
                continue
            }
            let updated = apply(to: book, folderID: index.id(atPath: book.folderPath))
            if updated != book { library.books[position] = updated }
            noteContentUpdate(of: book.id)
            noteSharedValueUpdates(of: book)
        }
        booksToRemove = removed.sortedStably { $0.uuidString < $1.uuidString }
        for id in booksToRemove {
            library.removeBook(id: id)
            movesPackages = true
        }
        addNewBooks()
    }

    /// Lists the book `id`, which this device holds, when the winning content names another manifest than
    /// the one it holds (B37): another device changed the book's files. Only the manifest is compared, so a
    /// content stamped again with the same manifest (an older TextMouth does that) is no change.
    ///
    /// A book this device knows no content of (its library took a new identity, as one restored from a
    /// backup does, or the copy was never this store's) is listed too: the update starts from the version
    /// its pointer names, and a package without a pointer is left as it is.
    private mutating func noteContentUpdate(of id: UUID) {
        // The manifest's name is read first, so a book whose version stands costs no decoding.
        guard let entry = entries[.book(id, .content)],
              let manifest = entry.value["manifest"]?.stringValue, manifest != held[id]?.manifest,
              let content = SyncContent.read(entry.value, checksums: entries[.audioChecksums(id)]?.value) else { return }
        contentUpdates.append(SyncContentUpdate(bookID: id, content: content))
    }

    /// Notes the choices of how `book`, a row this device holds, is read against the winners (FU25). A value
    /// that is the book's own already is applied. One that differs, and that this device can use, is
    /// listed for the host (`SyncApplication.sharedValueUpdates`), which reads the book again where it
    /// must; its key stays unapplied until then. A value this device can't use, a removal mark, and a
    /// name this TextMouth does not know are left alone, and the book keeps its own.
    private mutating func noteSharedValueUpdates(of book: Book) {
        for shared in BookSharedValues.choices {
            let key = SyncKey.bookValue(book.id, name: shared.name)
            guard let entry = entries[key], entry.value != .null, SyncBookValues.canSync(shared, in: book) else { continue }
            let own = shared.value(book)
            if let own, SyncValueCoding.isSame(own, entry.value, for: key) {
                appliedKeys.insert(key)
            } else if shared.isUsableHere(entry.value) {
                // Keep only the value we might replace. The host need not scan the library a second time.
                sharedValuesBefore[key] = own ?? .null
                sharedValueUpdates.append(SyncSharedValueUpdate(bookID: book.id, name: shared.name, value: entry.value))
            }
        }
    }

    /// Gives `book`, the row of a book new to this device, the choices the winners hold of how it is
    /// read (FU25): nothing of the book has been read here, so its first reading uses them.
    private mutating func setSharedValues(on book: inout Book) {
        for shared in BookSharedValues.choices {
            let key = SyncKey.bookValue(book.id, name: shared.name)
            guard let entry = entries[key], entry.value != .null, shared.isUsableHere(entry.value),
                  shared.set(entry.value, &book) else { continue }
            appliedKeys.insert(key)
        }
    }

    /// Changes `book`, a row of this library, to what the winners say.
    private mutating func apply(to book: Book, folderID: UUID?) -> Book {
        var book = book
        lookedForEdition = false
        let id = book.id
        // The details and settings, each only when its value differs.
        for field in SyncBookValues.rowFields {
            guard let entry = entries[.book(id, field)], SyncBookValues.canSync(field, in: book),
                  !isOfOtherFiles(entry, than: book) else { continue }
            if field == .voice, let voice = entry.value.stringValue, let voices, !voices.contains(voice) { continue }
            let local = SyncBookValues.value(of: field, in: book)
            guard let value = field == .position ? placeHere(entry, over: local, in: book) : entry.value else { continue }
            if let local, shouldTake(value, over: local, for: entry.key) {
                guard SyncBookValues.set(field, to: value, in: &book) else { continue }
            }
            if entry.byHand, let edited = SyncBookValues.metadataField(of: field), book.handEdits?.contains(edited) != true {
                book.markEditedByHand([edited])
            }
            appliedKeys.insert(entry.key)
        }
        applyRowValues(to: &book)
        applyFolder(to: &book, folderID: folderID)
        book.bookmarks = bookmarks(in: entriesOfBook[id] ?? [:], over: book.bookmarks, of: book)
        if let mark = entries[.book(id, .presence)], mark.key.marksRemoval(mark.value) {
            // A later change brought the book back: say so, so that the removal does not stand.
            entriesToRecord[.book(id, .presence)] = .bool(true)
        } else {
            appliedKeys.insert(.book(id, .presence))
        }
        // A peer can still send its last plain position, headings and
        // publisher. Take the new numbers without putting those words
        // back into the library index. Keep a pending note for unlock.
        if book.isKnownWrapper {
            return book.withoutPrivateDetails(keepingUnknownKeys: true)
        }
        return book
    }

    /// Whether `entry` says something of other files than those of `book`, a row here, which are of the other kind, text or
    /// audio (B250). Its key is then left unapplied, and noted where something can be done for it.
    private mutating func isOfOtherFiles(_ entry: SyncEntry, than book: Book) -> Bool {
        guard entry.key.isSavedPlace || entry.key.isVoiceSetting else { return false }
        if let content = entries[.book(book.id, .content)], let isAudio = SyncValueCoding.isAudio(content: content.value),
           isAudio != book.format.isAudio {
            booksAwaitingFiles.insert(book.id)
            return true
        }
        if case .book(_, .rate) = entry.key, let speed = SyncValueCoding.double(from: entry.value) {
            // Words a minute are never as few as the times a recording plays its own speed.
            return (speed <= AudioSpeed.range.upperBound) != book.format.isAudio
        }
        guard book.format.isAudio, SyncValueCoding.isPlaceInText(entry.value, for: entry.key) else { return false }
        placesInWords[book.id, default: [:]][entry.key] = entry.value
        return true
    }

    /// Resolve a time saved on another device before the host or an open
    /// reader can use it (B213). A legacy value has no evidence for a move.
    private mutating func placeHere(_ entry: SyncEntry, over local: JSONValue?, in book: Book) -> JSONValue? {
        guard case .object(var fields) = entry.value, fields["anchor"] == nil else { return entry.value }
        // A rename from a legacy device advances only the bookmark. Its
        // identity and both numbers must still agree with the earlier mark.
        func companion(_ key: SyncKey?) -> JSONValue? {
            guard let key, let other = entries[key], other.stamp <= entry.stamp, other.value != .null else { return nil }
            return other.value
        }
        // The words of a passage that nobody recorded (FR113) need no look
        // at the recording: the reader finds them in the text it shows.
        if book.format.isAudio, let raw = companion(entry.key.passageKey),
           let words = SyncValueCoding.decode(TranscriptPassageMark.self, from: raw),
           fields["chapterIndex"] == .integer(Int64(words.chapter)),
           fields["characterOffset"] == .integer(Int64(words.cursor)) {
            fields["passage"] = raw
        }
        let named = JSONValue.object(fields)
        if let raw = companion(entry.key.audioPlaceKey) { fields["audioPlace"] = raw }
        guard let raw = fields["audioPlace"], let mark = SyncValueCoding.decode(AudioEditPlaces.Mark.self, from: raw),
              fields["chapterIndex"] == .integer(Int64(mark.at.chapter)),
              fields["characterOffset"] == .integer(Int64(mark.at.offset)) else { return named }
        if !book.format.isAudio {
            // A text won after another device had already converted these
            // words to a time (B272). Restore only that conversion. A new
            // listening place and a deliberate return to the start have none.
            guard let text = mark.text, text.at.chapter >= 0, text.at.offset >= 0 else { return entry.value }
            fields["chapterIndex"] = .integer(Int64(text.at.chapter))
            fields["characterOffset"] = .integer(Int64(text.at.offset))
            fields["globalCharacterOffset"] = text.global.map { .integer(Int64($0)) }
            fields["anchor"] = text.anchor.map { SyncValueCoding.json($0) }
            fields["audioPlace"] = nil
            fields["passage"] = nil
            let restored = JSONValue.object(fields)
            // Without a file winner the recording might still be on its way.
            if let content = entries[.book(book.id, .content)], SyncValueCoding.isAudio(content: content.value) == false {
                entriesToRecord[entry.key] = restored
            }
            return restored
        }
        let value = JSONValue.object(fields)
        // A new placeholder has nothing to play yet. Its first opening
        // checks the saved mark against the downloaded chapters.
        if book.tmbDirectoryName.isEmpty { return value }
        // The same place, including a rename, needs no inspection of the
        // package. A fresh download checks it again on opening.
        if local?["audioPlace"] == raw, local?["chapterIndex"] == fields["chapterIndex"],
           local?["characterOffset"] == fields["characterOffset"] { return value }
        if mark.file.track == nil && mark.file.book == book.md5Hash { return value }
        if !lookedForEdition {
            edition = audioEdition(book)
            lookedForEdition = true
        }
        var passage = fields["passage"].flatMap { SyncValueCoding.decode(TranscriptPassageMark.self, from: $0) }
        guard let edition, let moved = edition.moved(mark, passage: &passage) else {
            // This may be a time in a render that has yet to arrive.
            booksAwaitingFiles.insert(book.id)
            return nil
        }
        guard moved != mark else { return value }
        // A new cover, transcript or order of tracks doesn't change the
        // recording. Only a route to a different render has to wait until
        // we know which audio will be playing.
        if moved.file != mark.file, let manifest = entries[.book(book.id, .content)]?.value["manifest"]?.stringValue,
           let current = held[book.id], manifest != current.manifest {
            booksAwaitingFiles.insert(book.id)
            return nil
        }
        let here: JSONValue
        if case .bookmark = entry.key {
            // This edit happens in the wire fields, before a Bookmark
            // exists to put its old passage aside when the time moves.
            if edition.index.audioLayout == .segmented {
                // Section saves carry the new identity of a retained
                // passage even when the cursor itself did not move.
                fields["passage"] = passage.map { SyncValueCoding.json($0) }
            } else if moved.at != mark.at { fields["passage"] = nil }
            fields["chapterIndex"] = .integer(Int64(moved.at.chapter))
            fields["characterOffset"] = .integer(Int64(moved.at.offset))
            fields["audioPlace"] = SyncValueCoding.json(moved)
            here = .object(fields)
        } else {
            guard let position = SyncValueCoding.decode(ReadingPosition.self, from: value) else { return nil }
            var copy = position.followingSound(to: moved.at, in: edition.index, mark: moved)
            if edition.index.audioLayout == .segmented { copy.passage = passage }
            here = SyncValueCoding.json(copy)
        }
        // A saved route only runs forward. Two orders of the same tracks
        // can coexist, so each device keeps its own chapter in its baseline.
        if moved.file != mark.file { entriesToRecord[entry.key] = here }
        return here
    }

    /// A time and a character can have the same number. Take the evidence
    /// that belongs with that number too, without echoing it as a local edit.
    private func shouldTake(_ value: JSONValue, over local: JSONValue, for key: SyncKey) -> Bool {
        if !SyncValueCoding.isSame(local, value, for: key) { return true }
        guard key.isSavedPlace else { return false }
        // An older TextMouth here took the bookmark without its words.
        if let words = value["passage"], local["passage"] != words { return true }
        // Two moves can leave the numbers unchanged but retire the words.
        if local["passage"] != nil, let other = key.passageKey, let clear = entries[other],
           clear.value == .null, let saved = entries[key], clear.stamp <= saved.stamp { return true }
        if let mark = value["audioPlace"] { return local["audioPlace"] != mark }
        // Another device may already have restored this time to text at
        // exactly the same number. Accept its words or an explicit clear
        // made with that bookmark, never a missing field in a legacy rename.
        if let mark = local["audioPlace"], local["anchor"] == nil {
            if SyncValueCoding.isPlaceInText(value, for: key) { return true }
            if let other = key.audioPlaceKey, let clear = entries[other],
               clear.value == .null, clear.stamp == entries[key]?.stamp { return true }
            // A position has no companion. For a text without saved words
            // the winning file and the original numbers identify its reply.
            if case .book(let id, .position) = key, let source = mark["text"], source["anchor"] == nil,
               source["at"]?["chapter"] == value["chapterIndex"], source["at"]?["offset"] == value["characterOffset"],
               source["global"] == value["globalCharacterOffset"], let content = entries[.book(id, .content)],
               SyncValueCoding.isAudio(content: content.value) == false { return true }
        }
        return entriesToRecord[key] != nil && (local["audioPlace"] != nil || local["anchor"] == nil && value["anchor"] != nil)
    }

    /// Gives `book` the values the winners hold that its row alone holds: the series, its number there, and
    /// the narrator (FR110, FR114), each with the note that a person typed it, and how much of its
    /// formatted text shows at once (FR95). A value of the row that this TextMouth can't read stays as it
    /// is, and so does the book's own where the winner is no text.
    private mutating func applyRowValues(to book: inout Book) {
        for shared in BookSharedValues.rowValues where SyncBookValues.canSync(shared, in: book) {
            let key = SyncKey.bookValue(book.id, name: shared.name)
            guard let entry = entries[key] else { continue }
            // An empty register retires an earlier public detail. It
            // must not override the original inside the protected file.
            if shared.detail != nil, book.isProtectedForDisplay {
                if entry.value == shared.clearedDetail { appliedKeys.insert(key) }
                continue
            }
            // An old hand-typed credit can stand alone. Reading the file
            // on a different device must not add names beside it (B396).
            // Where the store put a file's own credit over the typed one,
            // the row still notes the edit, but that credit's names belong.
            if shared.detail == .author, !entry.byHand, book.handEdits?.contains(.author) == true,
               entries[.book(book.id, .author)]?.byHand != false, entry.value != shared.clearedDetail { continue }
            guard shared.value(book) == entry.value || shared.set(entry.value, &book) else { continue }
            // The primary author's register alone carries its edit note.
            if let detail = shared.detail, detail != .author, entry.byHand, !book.details.editedByHand.contains(detail) {
                book.markEditedByHand([detail])
            }
            appliedKeys.insert(key)
        }
    }

    /// Moves `book` to the folder the winners and the folder plan say.
    private mutating func applyFolder(to book: inout Book, folderID: UUID?) {
        var target = folderID
        let entry = entries[.book(book.id, .folder)]
        if let entry {
            switch entry.value {
            case .null: target = nil
            case .string:
                // A folder nothing knows leaves the book where it is.
                guard let named = SyncValueCoding.uuid(from: entry.value), plan.knows(named) else { return }
                target = named
            default: return
            }
        } else if target == nil {
            return
        }
        let path = plan.path(landingOf: target)
        if book.folderPath != path {
            book.folderPath = path
            movesPackages = true
        }
        if let entry { appliedKeys.insert(entry.key) }
    }

    /// Adds, changes, and removes the bookmarks of `book` as the winners say.
    private mutating func bookmarks(
        in group: [SyncKey: SyncEntry], over original: [Bookmark], of book: Book? = nil
    ) -> [Bookmark] {
        var marks = original
        var changed = false
        var removedIDs = Set<UUID>()
        // Where each bookmark of the row is, found once for all the entries.
        var positions: [UUID: Int] = [:]
        for (place, bookmark) in marks.enumerated() { positions[bookmark.id] = place }
        for (key, entry) in group {
            let bookmarkID: UUID
            switch key {
            case .bookmark(_, let id), .feedBookmark(_, let id): bookmarkID = id
            default: continue
            }
            let position = positions[bookmarkID]
            if let position, marks[position].hasUnreadableLocation { continue }
            if let book, isOfOtherFiles(entry, than: book) { continue }
            appliedKeys.insert(key)
            if entry.value == .null {
                if position != nil { removedIDs.insert(bookmarkID); changed = true }
                continue
            }
            let local = position.map { SyncValueCoding.json(SyncBookmarkValue(marks[$0])) }
            // Episodes have no shared file or companion keys. Their place is self-contained.
            let resolved = if let book { placeHere(entry, over: local, in: book) } else { Optional(entry.value) }
            guard let here = resolved,
                  let value = SyncValueCoding.decode(SyncBookmarkValue.self, from: here) else {
                appliedKeys.remove(key)
                continue
            }
            if let position {
                // Only a bookmark that differs is replaced, keeping the keys it holds that this version does not know.
                if let local, shouldTake(here, over: local, for: key) {
                    var bookmark = marks[position]
                    bookmark.chapterIndex = value.chapterIndex
                    bookmark.characterOffset = value.characterOffset
                    bookmark.label = value.label
                    bookmark.dateCreated = value.dateCreated
                    bookmark.anchor = value.anchor
                    bookmark.audioPlace = value.audioPlace
                    bookmark.passage = value.passage
                    marks[position] = bookmark
                    changed = true
                }
            } else {
                marks.append(value.bookmark(id: bookmarkID, number: 0))
                changed = true
            }
        }
        guard changed else { return original }
        marks.removeAll { removedIDs.contains($0.id) }
        marks.numberByDate()
        return marks
    }

    // MARK: - New books

    /// Makes a row for each live book that another device added and this library lacks.
    private mutating func addNewBooks() {
        // A row with a future bookmark already owns its ID and package.
        // A placeholder for it would duplicate the row on the next save.
        let known = Set(source.books.map(\.id)).union(source.unreadableBookIDs)
        let ownHashes = Set(source.books.filter { !$0.isFeedItem }.map(\.md5Hash))
        // A candidate with the keys and records applying it made, which count only if it is offered.
        var candidates: [(new: SyncNewBook, keys: Set<SyncKey>, records: [SyncKey: JSONValue])] = []
        // The books reloaded from the web on a schedule, which come without files (FR69).
        var webCandidates: [(book: Book, keys: Set<SyncKey>, records: [SyncKey: JSONValue])] = []
        for (id, group) in entriesOfBook where !known.contains(id) && !awaitingConfirmation.contains(id) {
            guard let presence = group[.book(id, .presence)], presence.value != .null || !isRemoved(id) else { continue }
            if let source = scheduledSource(in: group, of: id) {
                // Its files are in no backup, or no longer follow it: this device fetches the address itself.
                var made = applyAside(to: Book(
                    id: id, title: "", format: .html, filePath: "", md5Hash: Self.webPlaceholderHash(of: id),
                    dateAdded: Date(timeIntervalSince1970: TimeInterval(presence.stamp.wall) / 1000)
                ))
                made.book.webSource?.awaitsFirstLoad = true
                // A row needs a name until its page is fetched: its address's host.
                if made.book.title.isEmpty { made.book.title = source.address.host ?? source.address.absoluteString }
                webCandidates.append(made)
                continue
            }
            guard let contentEntry = group[.book(id, .content)],
                  let content = SyncContent.read(contentEntry.value, checksums: group[.audioChecksums(id)]?.value) else { continue }
            // A book this library has under another ID (imported on both devices) stays one book here.
            if !content.md5Hash.isEmpty, ownHashes.contains(content.md5Hash) {
                checksumsHeldHere.insert(content.md5Hash)
                continue
            }
            let made = applyAside(to: Book(
                id: id, title: "", format: content.format, filePath: "", md5Hash: content.md5Hash, audioImportHash: content.audioImportHash,
                dateAdded: content.dateAdded, totalWordCount: content.totalWordCount, audioDuration: content.audioDuration
            ))
            candidates.append((SyncNewBook(book: made.book, content: content), made.keys.union([.book(id, .content)]), made.records))
        }
        // Oldest first, so every device adds them in one order; of two that are one book (the same
        // file, imported on two devices) the older is offered and the other is left out.
        var seenHashes = Set<String>()
        let offered = candidates
            .sortedStably { ($0.new.content.dateAdded, $0.new.book.id.uuidString) < ($1.new.content.dateAdded, $1.new.book.id.uuidString) }
            .filter { $0.new.content.md5Hash.isEmpty || seenHashes.insert($0.new.content.md5Hash).inserted }
        // A copy that was left out is no book of this library: none of its keys is applied.
        for candidate in offered { keepNoted(candidate.keys, candidate.records) }
        booksToAdd = offered.map { $0.new }
        // A web address this library already holds a book of stays one book here, as a feed's address stays
        // one feed; of two new books of one address the older, then the lower ID, is added, on every device.
        // Siblings in an archive have one address but separate books.
        var seenBooks = Set(source.books.compactMap { $0.webSource?.bookKey })
        let offeredWeb = webCandidates
            .sortedStably { ($0.book.dateAdded, $0.book.id.uuidString) < ($1.book.dateAdded, $1.book.id.uuidString) }
            .filter { candidate in candidate.book.webSource.map { seenBooks.insert($0.bookKey).inserted } ?? false }
        for candidate in offeredWeb { keepNoted(candidate.keys, candidate.records) }
        webBooksToAdd = offeredWeb.map(\.book)
        if !booksToAdd.isEmpty || !webBooksToAdd.isEmpty { movesPackages = true }
    }

    /// Applies the winning entries to `book`, a candidate for the library (`addNewBooks`), and gives it the
    /// shared values the winners hold (`setSharedValues(on:)`, FU25), so its first reading here uses them.
    /// The keys and records this notes are set aside rather than noted: they count only if the candidate is
    /// offered (`keepNoted`), and what was noted before is as it was.
    private mutating func applyAside(to book: Book) -> (book: Book, keys: Set<SyncKey>, records: [SyncKey: JSONValue]) {
        let notedKeys = appliedKeys, notedRecords = entriesToRecord
        appliedKeys = []
        entriesToRecord = [:]
        var applied = apply(to: book, folderID: nil)
        setSharedValues(on: &applied)
        let made = (book: applied, keys: appliedKeys, records: entriesToRecord)
        appliedKeys = notedKeys
        entriesToRecord = notedRecords
        return made
    }

    /// Notes the keys and records that applying an offered candidate set aside (`applyAside(to:)`).
    private mutating func keepNoted(_ keys: Set<SyncKey>, _ records: [SyncKey: JSONValue]) {
        appliedKeys.formUnion(keys)
        entriesToRecord.merge(records, uniquingKeysWith: { _, new in new })
    }

    /// The `source` of the book `id` among its winning entries `group`, when it says the book is reloaded
    /// from the web on a schedule (FR69): such a book's files stay off the backup, so a device lacking it
    /// makes its row from the registers alone, whether or not an earlier copy of it was ever uploaded.
    private func scheduledSource(in group: [SyncKey: SyncEntry], of id: UUID) -> SyncSourceValue? {
        guard let entry = group[.book(id, .source)],
              let source = SyncValueCoding.decode(SyncSourceValue.self, from: entry.value),
              let hours = source.reload, WebSource.reloadHoursRange.contains(hours) else { return nil }
        return source
    }

    /// The checksum a book not fetched from its web address yet is listed under (FR69): one of its own, since
    /// the library lists one book for each checksum (`Library.addBook`) and its real one is known only once it
    /// is fetched, when the copy's takes its place.
    static func webPlaceholderHash(of id: UUID) -> String {
        "web-" + id.uuidString.lowercased() // l10n: no (a stored placeholder checksum)
    }

    // MARK: - The reading list

    /// Orders the reading list by the winners' keys, and sets its options. The episodes and articles on it
    /// are this device's own and no key names them, so each stays behind the book it stood behind.
    private mutating func applyReadingList() {
        // Never replace a future representation with the shorter list
        // this version understands or acknowledge its order (B119).
        guard source.readingList.unreadable.isEmpty else { return }
        // A book to remove keeps its place until the host removes it, which takes it off the list as well. It can have to
        // wait, as an open book does: gone from the list before it goes, it would be sent as taken off the list here.
        let leaving = booksToRemove.filter(source.readingList.contains)
        let present = Set(library.books.filter { !$0.isFeedItem }.map(\.id)).union(booksToAdd.map(\.book.id)).union(leaving)
        var keyed: [SyncOrderKey.SortKey: UUID] = [:]
        var withEntry = Set<UUID>()
        for (key, entry) in entries {
            guard case .readingList(let book) = key, present.contains(book) else { continue }
            appliedKeys.insert(key)
            withEntry.insert(book)
            if let order = entry.value.stringValue {
                keyed[SyncOrderKey.SortKey(key: order, id: book.uuidString)] = book
            }
        }
        // Books the winners place, in key order; then this library's own, which they say nothing of.
        var order = keyed.keys.sorted().compactMap { keyed[$0] }
        order += source.readingList.bookIDs.filter { present.contains($0) && !withEntry.contains($0) }

        var list = ReadingList(
            bookIDs: withFeedItemsInPlace(order),
            continuation: option(.continuation).flatMap { $0.stringValue.flatMap(ReadingList.Continuation.init(rawValue:)) } ?? source.readingList.continuation,
            skipsFinished: option(.skipsFinished).flatMap(flag(in:)) ?? source.readingList.skipsFinished,
            removesFinished: option(.removesFinished).flatMap(flag(in:)) ?? source.readingList.removesFinished
        )
        list.unknownKeys = source.readingList.unknownKeys
        list.playbackScope = winning(source.readingList.playbackScope, of: .readingList)
        library.readingList = list
    }

    /// `order`, the reading list's books once the merge is applied, with the feed items this device's list
    /// holds: each behind the last book before it on that list that `order` has, or at the top with none.
    private func withFeedItemsInPlace(_ order: [UUID]) -> [UUID] {
        let feedItems = Set(source.books.filter(\.isFeedItem).map(\.id)).union(source.feedShelf.rows.map(\.id))
        // Include an episode awaiting the outcome of a file removal.
        let localOnly = feedItems.union(source.hiddenReadingListIDs)
        return source.readingList.keeping(localOnly, in: order)
    }

    /// The winning value of a reading list option, noting that it was applied.
    private mutating func option(_ option: SyncListOption) -> JSONValue? {
        guard let entry = entries[.readingListOption(option)] else { return nil }
        // Acknowledge only a value we can apply. Otherwise the next
        // record would overwrite the new choice with our old default.
        switch option {
        case .continuation:
            guard entry.value.stringValue.flatMap(ReadingList.Continuation.init(rawValue:)) != nil else { return nil }
        case .skipsFinished, .removesFinished:
            guard flag(in: entry.value) != nil else { return nil }
        case .speechPlayback, .audioPlayback:
            // `winning(_:of:)` takes these.
            return nil
        }
        appliedKeys.insert(entry.key)
        return entry.value
    }

    /// The flag a value holds, or nil for any other value.
    private func flag(in value: JSONValue) -> Bool? {
        if case .bool(let flag) = value { return flag }
        return nil
    }

    // MARK: - Feeds (FR56)

    /// Changes this device's feeds as the winners say, removes the ones another
    /// device deleted, and adds the ones another device subscribed to. With no
    /// feeds from the host nothing is applied, and the application says whether
    /// any feed key waits.
    private mutating func applyFeeds() {
        guard let sourceFeeds else {
            feeds.waitsForFeeds = !entriesOfFeed.isEmpty || !seen.isEmpty || !entriesOfEpisode.isEmpty
            return
        }
        var removed: [UUID] = []
        // This device's feeds as the merge leaves them, which the new ones are measured against.
        var staying: [Feed] = []
        for feed in sourceFeeds {
            let group = entriesOfFeed[feed.id] ?? [:]
            if isFeedRemoved(group) {
                removed.append(feed.id)
                feeds.startFeeds[feed.id] = feed
                appliedKeys.insert(.feed(feed.id, .presence))
                continue
            }
            var updated = apply(group, to: feed)
            takeReceipts(into: &updated)
            if updated != feed {
                feeds.feedsToChange.append(updated)
                feeds.startFeeds[feed.id] = feed
            }
            staying.append(updated)
        }
        feeds.feedsToRemove = removed.sortedStably { $0.uuidString < $1.uuidString }
        feeds.feedsToChange.sortStably { $0.id.uuidString < $1.id.uuidString }
        addNewFeeds(besides: staying, known: Set(sourceFeeds.map(\.id)))
        mergedFeeds = staying + feeds.feedsToAdd
    }

    /// Apply only to the surviving subscriptions. A book's UUID is local to
    /// its download. Its link is stable across deletion and re-download.
    mutating func applyEpisodes(in records: [UUID: FeedRecord], restoring: Bool = false) {
        guard !entriesOfEpisode.isEmpty, restoring || mergedFeeds != nil else { return }
        let live = Set((mergedFeeds ?? []).map(\.id))
        var marks: [SyncEpisode: SyncEpisodeMark] = [:]
        for (episode, group) in entriesOfEpisode where restoring || live.contains(episode.feedID) {
            let deletion = SyncKey.feedItem(episode, .deleted)
            if let entry = group[deletion], let date = SyncValueCoding.date(from: entry.value) {
                appliedKeys.insert(deletion)
                marks[episode] = .deleted(date)
                continue
            }
            let played = SyncKey.feedItem(episode, .played)
            if let value = group[played]?.value, value == .null || SyncValueCoding.date(from: value) != nil {
                appliedKeys.insert(played)
                marks[episode] = .setPlayedDate(SyncValueCoding.date(from: value))
            }
        }

        // Match marked listings once per affected feed. The main actor then
        // needs neither a search per mark nor a scan of untouched feeds.
        for feedID in Set(marks.keys.map(\.feedID)) {
            guard let record = records[feedID] else { continue }
            for item in record.items {
                let episode = SyncEpisode(feedID: feedID, itemID: item.id)
                guard let mark = marks[episode] else { continue }
                if let deleted = item.deletedDate {
                    if case .deleted = mark { ownDeletions[.feedItem(episode, .deleted)] = SyncValueCoding.json(date: deleted) }
                    continue
                }
                if case .setPlayedDate(let date) = mark {
                    marks[episode] = nil
                    if SyncValueCoding.json(date: date) == SyncValueCoding.json(date: item.playedDate) { continue }
                }
                feeds.edits[feedID, default: []].append(SyncEpisodeEdit(itemID: item.id, wasPlayed: item.playedDate, mark: mark))
            }
        }
        for (episode, mark) in marks { feeds.waiting[episode, default: SyncEpisodeState()].mark = mark }

        // The index and the shelf are equally good homes for a saved place.
        for index in library.books.indices where library.books[index].isFeedItem {
            if let row = episodeRow(library.books[index], live: live) { library.books[index] = row }
        }
        var shelf = library.feedShelf
        shelf.changeRows { row in
            if let updated = episodeRow(row, live: live) { row = updated }
        }
        library.feedShelf = shelf
        for (episode, group) in entriesOfEpisode where (restoring || live.contains(episode.feedID)) && feeds.rows[episode] == nil {
            if case .deleted = marks[episode] { continue }
            let key = SyncKey.feedItem(episode, .position)
            if let value = group[key]?.value, let place = SyncValueCoding.decode(ReadingPosition.self, from: value) {
                feeds.waiting[episode, default: SyncEpisodeState()].position = place
                appliedKeys.insert(key)
            }
            let saved = bookmarks(in: group, over: [])
            if !saved.isEmpty { feeds.waiting[episode, default: SyncEpisodeState()].bookmarks = saved }
        }
    }

    /// A local episode never takes the other device's title, files or download state.
    private mutating func episodeRow(_ book: Book, live: Set<UUID>) -> Book? {
        guard let link = book.feedLink, live.contains(link.feedID) else { return nil }
        let episode = SyncEpisode(feedID: link.feedID, itemID: link.itemID)
        guard let group = entriesOfEpisode[episode], feeds.rows[episode] == nil else { return nil }
        feeds.rows[episode] = book.id
        guard !library.feedShelf.indexesLeftAlone.contains(link.feedID) else { return nil }
        if case .deleted = feeds.waiting[episode]?.mark { return nil }
        var row = book
        let key = SyncKey.feedItem(episode, .position)
        if let value = group[key]?.value, value != .null, SyncBookValues.canSync(.position, in: row),
           let local = SyncBookValues.value(of: .position, in: row),
           !shouldTake(value, over: local, for: key) || SyncBookValues.set(.position, to: value, in: &row) {
            appliedKeys.insert(key)
        }
        row.bookmarks = bookmarks(in: group, over: book.bookmarks)
        return row == book ? nil : row
    }

    /// Take receipts even for a subscription this device already had.
    private mutating func takeReceipts(into feed: inout Feed) {
        guard !seen.isEmpty else { return }
        let address = feed.receiptAddress
        guard let items = seen[address] else { return }
        feed.rememberItems(items)
        for item in items { appliedKeys.insert(.feedSeen(address: address, item: item)) }
    }

    /// Whether a feed's removal mark stands: it is later than every other entry of the feed.
    private func isFeedRemoved(_ group: [SyncFeedField: SyncEntry]) -> Bool {
        guard let mark = group[.presence], mark.value == .null else { return false }
        return !group.values.contains { $0.key != mark.key && $0.stamp > mark.stamp }
    }

    /// `feed`, a subscription of this device, with the winners' values of its
    /// synced fields, each only where it differs, and its folder where the
    /// folder plan lands it.
    private mutating func apply(_ group: [SyncFeedField: SyncEntry], to feed: Feed) -> Feed {
        var feed = feed
        for field in SyncFeedValues.feedFields where SyncFeedValues.canSync(field, in: feed) {
            guard let entry = group[field] else { continue }
            let local = SyncFeedValues.value(of: field, in: feed)
            if !SyncValueCoding.isSame(local, entry.value, for: entry.key) {
                // A value this TextMouth can't hold leaves the feed's own, and is offered again.
                guard SyncFeedValues.set(field, to: entry.value, in: &feed) else { continue }
            }
            appliedKeys.insert(entry.key)
        }
        applyFolder(group[.folder], to: &feed)
        if let mark = group[.presence], mark.key.marksRemoval(mark.value) {
            // A later change brought the feed back: say so, so that the removal does not stand.
            entriesToRecord[.feed(feed.id, .presence)] = .bool(true)
        } else if group[.presence] != nil {
            appliedKeys.insert(.feed(feed.id, .presence))
        }
        if let subscribed = group[.subscribed] { appliedKeys.insert(subscribed.key) }
        return feed
    }

    /// Moves `feed` to the folder its winning entry names, or, with none, after
    /// its own folder where that was folded into another: a feed lists its
    /// episodes in the folder the plan gives it (`SyncFolderPlan.feedFolder`).
    /// A folder removed elsewhere leaves the feed without one, never in the
    /// folder above it; a folder not arrived yet leaves the feed where it is,
    /// its entry unapplied.
    private mutating func applyFolder(_ entry: SyncEntry?, to feed: inout Feed) {
        let named = entry.flatMap { SyncValueCoding.uuid(from: $0.value) }
        guard let target = plan.feedFolder(named ?? feed.folderID) else { return }
        feed.folderID = target
        if let entry, named != nil { appliedKeys.insert(entry.key) }
    }

    /// Add each missing subscription once its address, date and folder arrive.
    /// A removed folder leaves the feed without one. Distinct feeds with
    /// matching titles get separate names from the folder plan. If two still
    /// name the same folder ID, the second waits because a folder lists one feed.
    /// Keep a local subscription to the same address, otherwise take the
    /// earliest subscription and break a tie by ID.
    /// - Parameters:
    ///   - local: this device's feeds as the merge leaves them.
    ///   - known: the IDs of every feed this device has, the removed ones among them.
    private mutating func addNewFeeds(besides local: [Feed], known: Set<UUID>) {
        // A candidate with the keys it applies, and whether a later change brought it back from a removal.
        var candidates: [(feed: Feed, keys: Set<SyncKey>, revives: Bool)] = []
        for (id, group) in entriesOfFeed where !known.contains(id) {
            guard let presence = group[.presence], !isFeedRemoved(group),
                  let folderValue = group[.folder], let named = SyncValueCoding.uuid(from: folderValue.value),
                  let folderID = plan.feedFolder(named) else { continue }
            guard let feed = SyncFeedValues.makeFeed(id: id, values: group.mapValues(\.value), folderID: folderID) else { continue }
            var keys = Set(group.values.map(\.key))
            // A value this TextMouth can't hold (a later TextMouth's choice) is not applied.
            for field in SyncFeedValues.feedFields where field != .address {
                guard let entry = group[field] else { continue }
                var probe = feed
                if !SyncFeedValues.set(field, to: entry.value, in: &probe) { keys.remove(entry.key) }
            }
            let revives = presence.value == .null
            if revives { keys.remove(presence.key) }
            candidates.append((feed, keys, revives))
        }
        var seen = Set(local.map { FeedAddress.comparisonKey($0.feedURL) })
        var usedFolders = Set(local.map(\.folderID))
        let offered = candidates
            .sortedStably { ($0.feed.subscribedDate, $0.feed.id.uuidString) < ($1.feed.subscribedDate, $1.feed.id.uuidString) }
            .filter { candidate in
                guard !usedFolders.contains(candidate.feed.folderID),
                      seen.insert(FeedAddress.comparisonKey(candidate.feed.feedURL)).inserted else { return false }
                usedFolders.insert(candidate.feed.folderID)
                return true
            }
        // A copy that was left out is no feed of this device: none of its keys is applied.
        for candidate in offered {
            appliedKeys.formUnion(candidate.keys)
            // A later change brought the feed back: say so, so that the removal does not stand.
            if candidate.revives { entriesToRecord[.feed(candidate.feed.id, .presence)] = .bool(true) }
        }
        for candidate in offered {
            var feed = candidate.feed
            takeReceipts(into: &feed)
            feeds.feedsToAdd.append(feed)
        }
    }
}
