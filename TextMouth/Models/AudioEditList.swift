import Foundation

// MARK: - One Edit As Made

/// One edit as the list recorded it: what it changed, when, and an identity
/// of its own, so a render can tell later whether the list still holds the
/// edits it rendered (`AudioEditList.beginSave`).
struct AudioEditEntry: Codable, Hashable, Sendable, Identifiable {
    /// The entry's identity, never reused.
    let id: UUID
    /// When the edit was made.
    let madeAt: Date
    /// The change.
    let edit: AudioEdit
}

// MARK: - The Original

/// An audio file of a book as it was imported or recorded, kept in the
/// book's package so that every edit can be undone without loss (FR04): a
/// recording's take (`BookOrigin.originalTakeFileName`), or, for an imported
/// book, a copy of the file taken just before the edits were first rendered
/// into it (`AudioEditPackage.originalFile(forAudioFile:)`). How long it
/// stays is the original policy's decision (`AudioOriginalPolicy`).
struct AudioOriginal: Codable, Hashable, Sendable {
    /// Its path inside the package: "original-take.caf", or
    /// "audioEdits/originals/Interview.m4b".
    var file: String
    /// When the audio was last edited from it: when it was kept, and each
    /// time its edit list changes or is rendered. A deletion after some
    /// days counts from here.
    var lastEditedAt: Date
    /// The original timings live and expire with the original audio.
    var sections: AudioSectionHistory? = nil
}

// MARK: - A Marker

/// A marker dropped in the audio editor (FR04): a place to come back to,
/// such as a sentence to redo, with a name when the user gives it one. The
/// edit list keeps the editor's markers, so they are there again when the
/// window reopens; they follow the sound through edits, and Revert to
/// Original deletes them.
struct AudioEditMarker: Codable, Hashable, Sendable, Identifiable {
    /// Tells markers apart.
    let id: UUID
    /// Where the marker is, in seconds on the edited audio.
    var time: TimeInterval
    /// Its name; empty for none.
    var name: String
}

// MARK: - The File the Edits Are In

/// The book's audio file as an edit list describes it: its name, which file
/// of that name is meant, and how many of the list's edits its sound holds.
struct AudioEditedFile: Codable, Hashable, Sendable {
    /// Its path inside the package.
    var path: String
    /// The SHA-256 of all its bytes, which tells it from any other file of
    /// its name (B260). edits.json and the audio reach another device apart,
    /// and a backup can bring back one without the other. Its size wouldn't
    /// do, as a change of volume keeps that; nor its date, which a sync, a
    /// copy, and a backup change, and some drives keep only to two seconds.
    /// Nil when nobody has measured it, as in a list of an earlier
    /// TextMouth: then the file there is taken for the one meant.
    var checksum: String?
    /// How many of the list's entries it holds, or nil when it holds edits
    /// the list no longer has, or when nobody can tell.
    var renderedCursor: Int?
    /// When it was rendered; nil for a file no edit was ever rendered into.
    var renderedAt: Date?
    /// How the sound comes back from it to the entries it shares with the list, where it holds edits the list no longer
    /// has (B503). An earlier TextMouth leaves it out, and then nobody can tell.
    var wayBack: WayBack?

    /// The way from the file to the list's first `count` entries.
    struct WayBack: Codable, Hashable, Sendable {
        let count: Int
        let route: AudioEditorTimeMap.Route
    }
}

/// A save of the edits that isn't finished (B260): the file it puts in the
/// place of the book's audio, and the one that was there. The list notes both
/// before the first is moved, and forgets them once the book's record
/// describes the new one. TextMouth can stop at any moment between, and the
/// file that is there then says how far the save came.
struct AudioEditUnfinishedSave: Codable, Hashable, Sendable {
    /// The book's audio before the save.
    var before: AudioEditedFile
    /// The rendered audio, under another name when its format's extension is
    /// another.
    var after: AudioEditedFile
    /// How the book's bookmarks and reading position are to follow the
    /// sound; nil when nobody knew, and they stay where they are.
    var move: AudioEditPlaces.Move?
}

// MARK: - Why Undo Stops

/// Why the list can undo no further, for the editor to say so.
enum AudioEditUndoLimit: Equatable, Sendable {
    /// It can undo: the newest applied edit is not yet part of the audio the
    /// edits start from.
    case canUndo
    /// Nothing has been edited, or every edit is undone.
    case nothingToUndo
    /// The policy deleted the original on the date given, so the edits saved
    /// before then are part of the audio and cannot be undone.
    case originalDeleted(Date)
    /// No original is kept: the policy edits in place, or an original was
    /// deleted before its book had an edit history. The edits saved so far
    /// are part of the audio and cannot be undone.
    case editedInPlace
}

// MARK: - The Edit List

/// The edits made to one audio file of a book, in order, with an undo cursor:
/// the record from which that file's audio is made (FR04).
///
/// The list is the record, and the book's audio is derived from it: the
/// original with every applied edit, rendered (`AudioEditRenderer`). The
/// first `cursor` entries are applied; the rest were undone and can be
/// redone. A new edit after an undo discards the undone tail.
///
/// While the original is kept the edits start from it, so every edit can be
/// undone. Without it they start from the audio as last rendered, which
/// already holds the first `renderedCursor` entries: those stay in the list
/// for reference, but undoing past them is impossible (`canUndo`,
/// `undoLimit`).
struct AudioEditList: Hashable, Sendable {
    /// The audio file the list edits, and which of the edits it holds.
    private(set) var file: AudioEditedFile
    /// The save under way, or the one that a stop of TextMouth cut short.
    /// While it is there, `file` is the one of its two files that is in place
    /// (`settle(on:)`, `describing(_:)`).
    private(set) var unfinishedSave: AudioEditUnfinishedSave?
    /// The audio as imported or recorded, while it is kept; nil when the
    /// policy deleted it or never kept one.
    private(set) var original: AudioOriginal?
    /// When the policy deleted the original, when it did.
    private(set) var originalDeletedAt: Date?
    /// Every edit, oldest first: the applied ones, then the undone ones.
    private(set) var entries: [AudioEditEntry]
    /// How many of `entries` are applied.
    private(set) var cursor: Int
    /// The editor's markers, at their times on the audio as the applied
    /// edits leave it, in the order they were dropped.
    private(set) var markers: [AudioEditMarker]

    /// A list for `audioFile` with no edits yet, whose original, when one is
    /// kept already (a recording's take), is `original`.
    init(audioFile: String, original: AudioOriginal? = nil) {
        file = AudioEditedFile(path: audioFile, renderedCursor: 0)
        self.original = original
        originalDeletedAt = nil
        entries = []
        cursor = 0
        markers = []
    }

    // MARK: State

    /// The audio file the list edits, by its path inside the package:
    /// "Interview.m4a" for a book of one file, "audio/Disc 2/03.mp3" for one
    /// track of a book of several. It changes only when a render or a
    /// conversion writes the file under another name.
    var audioFile: String { file.path }

    /// How many of `entries` the book's audio file holds, as last rendered:
    /// 0 before the first render, when the file is still the original. Nil
    /// when the file holds edits the list no longer has, as after a render,
    /// an undo past it, and a new edit that discarded the undone tail.
    var renderedCursor: Int? { file.renderedCursor }

    /// When the edits were last rendered into the book's audio file; nil
    /// before the first render.
    var lastRenderedAt: Date? { file.renderedAt }

    /// How many of `entries` the audio the edits start from already holds:
    /// none while the original is kept; otherwise those the book's audio
    /// holds as last rendered. A list whose file holds edits it no longer has
    /// keeps its original until a render (`canForgetOriginal`), so the
    /// fallback to `cursor`, which allows no undo, only guards a hand edit.
    var baseCursor: Int {
        original != nil ? 0 : (renderedCursor ?? cursor)
    }

    /// The applied edits, oldest first.
    var appliedEntries: ArraySlice<AudioEditEntry> {
        entries[..<cursor]
    }

    /// The applied edits the audio the edits start from does not hold yet:
    /// what a preview or a render applies over it.
    var entriesOverBase: ArraySlice<AudioEditEntry> {
        entries[min(baseCursor, cursor)..<cursor]
    }

    /// Whether an edit can be undone: the newest applied one is not part of
    /// the audio the edits start from.
    var canUndo: Bool {
        cursor > baseCursor
    }

    /// Whether an undone edit can be redone.
    var canRedo: Bool {
        cursor < entries.count
    }

    /// The edit an undo would undo, for the Edit menu's "Undo Cut 2.5
    /// Seconds"; nil when none can be undone.
    var nextUndo: AudioEditEntry? {
        canUndo ? entries[cursor - 1] : nil
    }

    /// The edit a redo would redo; nil when none can be redone.
    var nextRedo: AudioEditEntry? {
        canRedo ? entries[cursor] : nil
    }

    /// Whether the book's audio file holds exactly the applied edits, so
    /// nothing waits to be rendered.
    var holdsAppliedEdits: Bool {
        renderedCursor == cursor
    }

    /// Whether the book's audio file holds exactly the applied edits, and the
    /// save that put them there is finished, so nothing waits to be saved.
    var isRendered: Bool {
        holdsAppliedEdits && !isSavedOnlyInFile
    }

    /// Whether the rendered audio of an unfinished save is in place, while
    /// the book's record may still describe the audio before it: its length,
    /// its chapters, and the places in it.
    var isSavedOnlyInFile: Bool {
        guard let after = unfinishedSave?.after else { return false }
        return file.path == after.path && file.checksum == after.checksum
    }

    /// Whether finishing an unfinished save needs only the book's record: its
    /// rendered audio is in place and holds every applied edit, so that
    /// nothing would be rendered.
    var needsOnlyItsRecord: Bool {
        isSavedOnlyInFile && holdsAppliedEdits
    }

    /// The file whose place the rendered audio of an unfinished save took
    /// under another name, by its path; it may still be there. Nil when there
    /// is none.
    var replacedFile: String? {
        guard isSavedOnlyInFile, let before = unfinishedSave?.before.path, before != file.path else { return nil }
        return before
    }

    /// Whether the edits can go on from the book's audio file, whose bytes
    /// have the checksum `checksum`: it is the one the list means, and how
    /// many of the edits it holds is known. With any other file the edits
    /// would be made twice, or at the wrong places (B260).
    func continues(from checksum: String) -> Bool {
        renderedCursor != nil && (file.checksum ?? checksum) == checksum
    }

    /// Why undo stops, or `.canUndo` when it doesn't. When edits are applied
    /// but none can be undone, the audio the edits start from already holds
    /// them, which only happens without an original: one the policy deleted,
    /// or none ever kept.
    var undoLimit: AudioEditUndoLimit {
        if canUndo { return .canUndo }
        if cursor == 0 { return .nothingToUndo }
        if let originalDeletedAt { return .originalDeleted(originalDeletedAt) }
        return .editedInPlace
    }

    /// Whether the original may be deleted now without losing anything the
    /// list can still reach: only when the book's audio holds exactly the
    /// applied edits. Then the audio as rendered becomes the start of every
    /// later edit; any other time, an undone edit or one not yet rendered
    /// could only be made again from the original. Nor while a save isn't
    /// finished, as the file it was to replace may be the book's again.
    var canForgetOriginal: Bool {
        original != nil && isRendered && unfinishedSave == nil
    }

    /// Every take the edits that can still be applied use: those from the
    /// audio the edits start from onward, applied or undone. A take used only
    /// by edits the base audio already holds is no longer needed. While a
    /// save isn't finished, either of its files may turn out to be the base.
    var takesInUse: Set<String> {
        let bases = [baseCursor, unfinishedSave?.before.renderedCursor, unfinishedSave?.after.renderedCursor, entries.count]
        return Set(entries[(bases.compactMap(\.self).min() ?? 0)...].compactMap { $0.edit.take?.file })
    }

    /// Every take an edit of the list names, whether or not one can still
    /// use it.
    var takesNamed: Set<String> {
        Set(entries.compactMap { $0.edit.take?.file })
    }

    // MARK: Changes

    /// Records `edit`, made at `date`, as the newest applied edit, after
    /// discarding any undone edits, and returns its entry. The original, when
    /// kept, counts as edited at `date`.
    /// - Parameters:
    ///   - checksum: The checksum of the audio file the edit was made
    ///     on, which a list that names none yet keeps.
    ///   - route: The way from the book's file to the audio the edit was made
    ///     on, kept when the file holds one of the edits discarded.
    @discardableResult
    mutating func record(
        _ edit: AudioEdit, id: UUID = UUID(), at date: Date, madeOn checksum: String? = nil, along route: AudioEditorTimeMap.Route? = nil
    ) -> AudioEditEntry {
        discardUndoneEdits(leaving: route)
        if file.checksum == nil { file.checksum = checksum }
        let entry = AudioEditEntry(id: id, madeAt: date, edit: edit)
        entries.append(entry)
        cursor += 1
        noteEdited(at: date)
        return entry
    }

    /// Discards the undone edits. A file holding one of them is left holding
    /// edits the list no longer has, and `route` leads from it to those left,
    /// unless the book's record still describes the file before it.
    private mutating func discardUndoneEdits(leaving route: AudioEditorTimeMap.Route?) {
        entries.removeSubrange(cursor...)
        let count = cursor, wayBack = unfinishedSave == nil ? route.map { AudioEditedFile.WayBack(count: count, route: $0) } : nil
        func forgetting(_ file: AudioEditedFile) -> AudioEditedFile {
            guard let held = file.renderedCursor ?? file.wayBack?.count, held > count else { return file }
            var file = file
            (file.renderedCursor, file.wayBack) = (nil, wayBack)
            return file
        }
        file = forgetting(file)
        if let save = unfinishedSave {
            unfinishedSave?.before = forgetting(save.before)
            unfinishedSave?.after = forgetting(save.after)
        }
    }

    /// Undoes the newest applied edit, at `date`, and returns it; nil, with
    /// nothing changed, when none can be undone (`canUndo`).
    @discardableResult
    mutating func undo(at date: Date) -> AudioEditEntry? {
        guard canUndo else { return nil }
        cursor -= 1
        noteEdited(at: date)
        return entries[cursor]
    }

    /// Redoes the oldest undone edit, at `date`, and returns it; nil, with
    /// nothing changed, when none was undone.
    @discardableResult
    mutating func redo(at date: Date) -> AudioEditEntry? {
        guard canRedo else { return nil }
        cursor += 1
        noteEdited(at: date)
        return entries[cursor - 1]
    }

    /// Notes, at `date`, that a save is about to put `rendered` in the place
    /// of the book's audio file, whose bytes have the checksum `replaced`
    /// (B260). It is written before the file moves; the list goes on saying
    /// what the file there now holds.
    ///
    /// `rendered` holds the edits `entryIDs` names: the identities of the
    /// applied entries, oldest first, when the render began. The list may
    /// have changed while it ran; then the file holds edits the list no
    /// longer has. `move` says how the book's places are to follow.
    mutating func beginSave(
        putting rendered: AudioEditedFile,
        holding entryIDs: [UUID],
        over replaced: String,
        moving move: AudioEditPlaces.Move? = nil,
        at date: Date
    ) {
        // Another file than the one the list means may hold anything.
        if !continues(from: replaced) { file.renderedCursor = nil }
        if file.checksum != replaced { file.wayBack = nil }
        file.checksum = replaced
        var rendered = rendered
        rendered.renderedAt = date
        rendered.renderedCursor = entries.map(\.id).starts(with: entryIDs) ? entryIDs.count : nil
        unfinishedSave = AudioEditUnfinishedSave(before: file, after: rendered, move: move)
        noteEdited(at: date)
    }

    /// Whether only its checksum tells which file of an unfinished save is in
    /// place, as both have one name. Of two names, the book's record says
    /// which file is the book's (`describing(_:)`).
    var needsChecksum: Bool {
        unfinishedSave.map { $0.before.path == $0.after.path } ?? false
    }

    /// Takes the file of an unfinished save that has the checksum `checksum`
    /// for the one in place. One that is neither of the two, or can't be
    /// read (nil), holds edits nobody can tell. The save stays noted: the
    /// other file may still be on its way from another device.
    mutating func settle(on checksum: String?) {
        guard needsChecksum, let save = unfinishedSave else { return }
        if checksum == save.after.checksum {
            file = save.after
        } else if checksum == save.before.checksum {
            file = save.before
        } else {
            file = AudioEditedFile(path: file.path, checksum: checksum, renderedAt: save.after.renderedAt)
        }
    }

    /// The list as it describes the file at `path`, when that is one of the
    /// two names of an unfinished save; otherwise nil. The book's record
    /// names its audio, so whoever asks by that name is told of that file.
    func describing(_ path: String) -> AudioEditList? {
        guard let save = unfinishedSave, !needsChecksum,
              let named = [save.before, save.after].first(where: { $0.path == path }) else { return nil }
        var list = self
        list.file = named
        return list
    }

    /// Forgets the save once the book's record describes its file. While the
    /// file before is in place there is nothing to finish.
    mutating func finishSave() {
        if isSavedOnlyInFile { unfinishedSave = nil }
    }

    /// In the private copy only, attach the measured timing to the same
    /// save as the new audio. A policy without an original keeps no baseline.
    mutating func keepSections(_ history: AudioSectionHistory, move: AudioEditPlaces.Move) throws {
        guard isSavedOnlyInFile else { throw AudioEditError.sectionTiming }
        if original != nil {
            var timings = history
            guard let checksum = original?.sections?.originalChecksum ?? unfinishedSave?.before.checksum
            else { throw AudioEditError.sectionTiming }
            timings.originalChecksum = checksum
            original?.sections = timings
        }
        unfinishedSave?.move = move
    }

    /// Forgets a save that failed before its file was in place.
    mutating func withdrawSave() {
        if !isSavedOnlyInFile { unfinishedSave = nil }
    }

    /// Follows the audio file to `path`, its path inside the package once the
    /// library's conversion wrote it in a format of another extension, as an
    /// Ogg book's file becomes an .m4a one: the same sound in other bytes.
    mutating func renameFile(to path: String) {
        file = AudioEditedFile(path: path, renderedCursor: renderedCursor, renderedAt: lastRenderedAt, wayBack: file.wayBack)
        unfinishedSave = nil
    }

    // MARK: Edits That Were Set Aside

    /// Whether the list holds anything of the listener's: an edit, one that was undone too, or a marker.
    var hasEdits: Bool {
        !entries.isEmpty || !markers.isEmpty
    }

    /// The list, a copy of which was set aside, as it goes on over the audio file at `path`, whose bytes have the checksum
    /// `checksum` (FR127). `today` is the list in use for that file, if there is one.
    ///
    /// Where that is the very file the list was saved in, it goes on as it was. Any other holds edits that this list doesn't
    /// know, so its own wait to be saved, over their original. The file still counts as edited if `today` says so, since the
    /// checksum of a book of tracks is made of the edited ones (`BookFileReading.editedTracks`). A list of an earlier
    /// TextMouth names no checksum. Only its original can still be identified in that case.
    ///
    /// Each edit and each marker gets an identity of its own. The copy stays, and by them it is told which of its lists was
    /// set aside (`AudioEditSetAside`).
    func goingOn(in path: String, holding checksum: String, over today: AudioEditList? = nil, at date: Date = Date()) -> AudioEditList {
        var list = describing(path) ?? self
        list.settle(on: checksum)
        list.unfinishedSave = nil
        if list.file.checksum != nil, list.continues(from: checksum) {
            list.file.path = path
        } else if let today, today.renderedCursor == 0, original != nil, today.original?.file == original?.file {
            // Both start from one original, and the file is that.
            list.file = today.file
        } else {
            let editedAt = today.flatMap { $0.renderedCursor == 0 ? nil : $0.lastRenderedAt }
            list.file = AudioEditedFile(path: path, checksum: checksum, renderedAt: editedAt)
        }
        // The times of a book's sections are those of its last save.
        if let today, let sections = today.original?.sections, today.original?.file == original?.file {
            list.original?.sections = sections
        }
        list.entries = entries.map { AudioEditEntry(id: UUID(), madeAt: $0.madeAt, edit: $0.edit) }
        list.markers = markers.map { AudioEditMarker(id: UUID(), time: $0.time, name: $0.name) }
        list.noteEdited(at: date)
        return list
    }

    /// Whether the list and `other` give the same track, audio, undone edits, and markers. Identities and dates don't count, as
    /// `goingOn` changes them. Without an original, both must start from the same file.
    func isSameState(as other: AudioEditList) -> Bool {
        audioFile == other.audioFile && entries.map(\.edit) == other.entries.map(\.edit) && cursor == other.cursor
            && markers.map(\.time) == other.markers.map(\.time) && markers.map(\.name) == other.markers.map(\.name)
            && original?.file == other.original?.file
            && (original != nil || file.checksum == other.file.checksum && renderedCursor == other.renderedCursor)
    }

    /// Whether nobody has saved since the list was `known`, here or on another device (B503): the file in place and the
    /// original are the same. A checksum measured since doesn't count. Nor does an original kept since, while the file holds
    /// none of the edits and so has the same sound: a save keeps one before it renders, and may then have failed (B512).
    func hasSameAudio(as known: AudioEditList) -> Bool {
        file.path == known.file.path && file.renderedAt == known.file.renderedAt
            && (known.file.checksum ?? file.checksum) == file.checksum
            && (original?.file == known.original?.file || (known.original == nil && renderedCursor == 0))
    }

    /// Whether nobody has changed the sound since the list was `known`: nobody has saved, and the edits made and undone are
    /// the same. Markers don't count.
    func isUnchanged(since known: AudioEditList) -> Bool {
        hasSameAudio(as: known) && renderedCursor == known.renderedCursor && cursor == known.cursor
            && entries.elementsEqual(known.entries) { $0.id == $1.id }
    }

    /// How the sound moved on its way into the file in place, from the audio that the book's record may still describe: along
    /// the route noted while the save that put the file there isn't finished (B260), otherwise not at all.
    var wayIntoFile: AudioEditorTimeMap.Route? {
        isSavedOnlyInFile ? unfinishedSave?.move?.route : .init()
    }

    /// The list with each take its edits use in the file that `path` gives for it.
    func movingTakes(to path: (String) -> String) -> AudioEditList {
        var list = self
        list.entries = entries.map { AudioEditEntry(id: $0.id, madeAt: $0.madeAt, edit: $0.edit.movingTake(to: path)) }
        return list
    }

    // MARK: Markers and the Original

    /// Keeps `markers` as the editor's markers, at their times on the audio
    /// as the applied edits leave it now.
    mutating func setMarkers(_ markers: [AudioEditMarker]) {
        self.markers = markers
    }

    /// Keeps `original` as the audio the edits start from: a copy of the
    /// book's file taken just before the edits are first rendered into it.
    mutating func keepOriginal(_ original: AudioOriginal) {
        self.original = original
        originalDeletedAt = nil
    }

    /// Forgets the original, which the policy deleted at `date`: from now on
    /// the edits start from the book's audio as last rendered. Only allowed
    /// when `canForgetOriginal`; otherwise nothing changes and the result is
    /// false.
    @discardableResult
    mutating func forgetOriginal(at date: Date) -> Bool {
        guard canForgetOriginal else { return false }
        original = nil
        originalDeletedAt = date
        return true
    }

    /// Counts the original, when one is kept, as edited at `date`: the
    /// policy's days count from the last change.
    private mutating func noteEdited(at date: Date) {
        original?.lastEditedAt = date
    }
}

// MARK: - edits.json

/// A list is written with its file, its original, its entries, its
/// cursors, and its markers when it has any, so a list without markers is
/// written exactly as before they were kept. So are the checksum of its file
/// and an unfinished save, which an earlier TextMouth passes over: it drops
/// the first when it writes the list, and refuses a history with the second
/// (`AudioEditHistory.layout(of:)`). Reading one checks that the
/// cursors lie within the entries: a list that fails is damaged, never
/// repaired, since a wrong cursor would apply edits the user undid.
extension AudioEditList: Codable {
    private enum CodingKeys: String, CodingKey {
        case audioFile, audioChecksum, original, originalDeletedAt, entries, cursor, renderedCursor, lastRenderedAt, wayBack, markers
        case unfinishedSave
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        file = AudioEditedFile(
            path: try container.decode(String.self, forKey: .audioFile),
            checksum: try container.decodeIfPresent(String.self, forKey: .audioChecksum),
            renderedCursor: try container.decodeIfPresent(Int.self, forKey: .renderedCursor),
            renderedAt: try container.decodeIfPresent(Date.self, forKey: .lastRenderedAt),
            wayBack: try container.decodeIfPresent(AudioEditedFile.WayBack.self, forKey: .wayBack)
        )
        unfinishedSave = try container.decodeIfPresent(AudioEditUnfinishedSave.self, forKey: .unfinishedSave)
        original = try container.decodeIfPresent(AudioOriginal.self, forKey: .original)
        originalDeletedAt = try container.decodeIfPresent(Date.self, forKey: .originalDeletedAt)
        entries = try container.decode([AudioEditEntry].self, forKey: .entries)
        cursor = try container.decode(Int.self, forKey: .cursor)
        markers = try container.decodeIfPresent([AudioEditMarker].self, forKey: .markers) ?? []
        guard (0...entries.count).contains(cursor) else {
            throw DecodingError.dataCorruptedError(
                forKey: .cursor,
                in: container,
                debugDescription: "cursor \(cursor) is outside 0 to \(entries.count)" // l10n: no (a decoding error's debug text, English like a parser's damage reasons)
            )
        }
        let files = [file, unfinishedSave?.before, unfinishedSave?.after].compactMap(\.self)
        let rendered = files.flatMap { [$0.renderedCursor, $0.wayBack?.count] }.compactMap(\.self)
        if let outside = rendered.first(where: { !(0...entries.count).contains($0) }) {
            throw DecodingError.dataCorruptedError(
                forKey: .renderedCursor,
                in: container,
                debugDescription: "renderedCursor \(outside) is outside 0 to \(entries.count)" // l10n: no (a decoding error's debug text, English like a parser's damage reasons)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(audioFile, forKey: .audioFile)
        try container.encodeIfPresent(file.checksum, forKey: .audioChecksum)
        try container.encodeIfPresent(original, forKey: .original)
        try container.encodeIfPresent(originalDeletedAt, forKey: .originalDeletedAt)
        try container.encode(entries, forKey: .entries)
        try container.encode(cursor, forKey: .cursor)
        try container.encodeIfPresent(renderedCursor, forKey: .renderedCursor)
        try container.encodeIfPresent(lastRenderedAt, forKey: .lastRenderedAt)
        try container.encodeIfPresent(file.wayBack, forKey: .wayBack)
        if !markers.isEmpty {
            try container.encode(markers, forKey: .markers)
        }
        try container.encodeIfPresent(unfinishedSave, forKey: .unfinishedSave)
    }
}

// MARK: - A Book's Edit History

/// Everything a book's package records about edits to its audio (FR04): one
/// edit list for each audio file edited, and the book's own original policy.
/// The package keeps it as edits.json in its audioEdits folder
/// (`AudioEditHistoryStore`).
struct AudioEditHistory: Codable, Equatable, Sendable {
    /// The layout of edits.json this version of TextMouth writes and reads.
    /// A history of another layout, as a later TextMouth on another Mac
    /// sharing the library could write, is left as it is and not read.
    static let currentVersion = 1
    /// The layout of a history in which a save isn't finished
    /// (`AudioEditUnfinishedSave`), and otherwise the same. An earlier
    /// TextMouth would pass over the note, take the edits for waiting, and
    /// make them again in the audio that has them; it leaves a history of
    /// another layout alone, with the audio and the takes (B260). The save
    /// that finishes, seconds later as a rule, brings back `currentVersion`.
    static let unfinishedSaveVersion = 2

    /// The layout this history is written in.
    private(set) var version: Int
    /// This book's own original policy, which wins over the global setting
    /// for every original the book keeps; nil follows the global setting.
    var policyOverride: AudioOriginalPolicy?
    /// The global original setting of the device that last saved edits of
    /// this book's audio, as it was then (FU29). The history travels with
    /// the book to the listener's other devices, each with a setting of its
    /// own; without this the shortest of them would delete the originals
    /// everywhere. A book with no policy of its own follows this one on
    /// every device, and the device's setting only while it is nil: a book
    /// last edited before it was kept, or by an earlier TextMouth, which
    /// ignores the key and drops it when it writes the history.
    var policyAtLastEdit: AudioOriginalPolicy?
    /// One list for each audio file edited, in the order they were first
    /// edited.
    private(set) var files: [AudioEditList] {
        didSet { version = Self.layout(of: files) }
    }

    /// The layout a history of `files` is written in.
    private static func layout(of files: [AudioEditList]) -> Int {
        files.contains { $0.unfinishedSave != nil } ? unfinishedSaveVersion : currentVersion
    }

    /// A history holding `files`, under the book's own `policyOverride`,
    /// last edited under the setting `policyAtLastEdit`.
    init(policyOverride: AudioOriginalPolicy? = nil, policyAtLastEdit: AudioOriginalPolicy? = nil, files: [AudioEditList] = []) {
        version = Self.layout(of: files)
        self.policyOverride = policyOverride
        self.policyAtLastEdit = policyAtLastEdit
        self.files = files
    }

    /// The list of `audioFile`, or nil when it was never edited. A save that
    /// isn't finished can have given the file another name; its list answers
    /// to both, each time as it describes that file.
    func list(for audioFile: String) -> AudioEditList? {
        index(of: audioFile).map { files[$0].describing(audioFile) ?? files[$0] }
    }

    /// Where the list of `audioFile` is in `files`.
    func index(of audioFile: String) -> Int? {
        files.firstIndex { $0.audioFile == audioFile } ?? files.firstIndex { $0.describing(audioFile) != nil }
    }

    /// The list of `audioFile`, or a new one with no edits when it was never
    /// edited.
    func listOrNew(for audioFile: String) -> AudioEditList {
        list(for: audioFile) ?? AudioEditList(audioFile: audioFile)
    }

    /// Puts `list` in place of the list of the same file, or adds it.
    mutating func setList(_ list: AudioEditList) {
        if let index = index(of: list.audioFile) {
            files[index] = list
        } else {
            files.append(list)
        }
    }

    /// Takes the list of `audioFile` out, when there is one, so its edits
    /// begin again from the audio as it is.
    mutating func removeList(for audioFile: String) {
        index(of: audioFile).map { _ = files.remove(at: $0) }
    }

    /// Has the list of `old` follow that file to `new`, its path once it was
    /// converted, unless a list of `new` is there already.
    mutating func renameFile(_ old: String, to new: String) {
        guard list(for: new) == nil, let index = index(of: old), var list = list(for: old) else { return }
        list.renameFile(to: new)
        files[index] = list
    }

    /// The policy this book's originals are kept under: its own, or else
    /// the setting its audio was last edited under (`policyAtLastEdit`), or
    /// else `global`, this device's setting.
    func effectivePolicy(global: AudioOriginalPolicy) -> AudioOriginalPolicy {
        AudioOriginalPolicy.effective(own: policyOverride, atLastEdit: policyAtLastEdit, global: global)
    }

    /// Every take any list can still use (`AudioEditList.takesInUse`).
    var takesInUse: Set<String> {
        files.reduce(into: Set<String>()) { $0.formUnion($1.takesInUse) }
    }

    /// Every take any list names (`AudioEditList.takesNamed`).
    var takesNamed: Set<String> {
        files.reduce(into: Set<String>()) { $0.formUnion($1.takesNamed) }
    }
}
