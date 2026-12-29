import Foundation
import TextMouthBase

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
        case edits(Edits)
        case sound(Sound)

        /// The edits that can be heard and put back; nil for a sound, and for edits nobody can tell apart.
        var edits: AudioEditList? {
            if case .edits(let edits) = self { edits.list } else { nil }
        }

        /// Whether it can be heard: any sound can.
        var canBeHeard: Bool {
            if case .sound = self { true } else { edits != nil }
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
        /// Whether edits that can be put back need it.
        let isNeeded: Bool
        /// Why it can't be deleted now; nil where it can.
        let hold: Hold?
    }

    /// What may still need a sound that was put aside. Thrown where a deletion finds it only then.
    enum Hold: Error, Hashable {
        /// An edit in Edit Audio uses it, or one that was undone there and can be redone.
        case inUse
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
    }

    // MARK: Looking

    /// What is put aside in the package of `book`. Reads files, so call it off the main thread.
    /// - Parameter isAwaitingVersion: Whether another device's version of the book is still to come in, as far as the sync
    ///   can tell (`SyncCenter.awaitsVersion(of:)`).
    static func found(in book: Book, isAwaitingVersion: Bool) -> [Found] {
        let package = book.tmbDirectory
        // What a link leads to may be another book's.
        guard !AudioEditPackage.holdsLink(in: package) else { return [] }
        let today = history(in: package)
        let copies = Self.copies(in: package, before: today)
        let sounds = (try? AudioEditPackage.allTakes(inPackage: package, in: AudioEditPackage.setAsideTakesFolder)) ?? []
        guard !copies.isEmpty || !sounds.isEmpty else { return [] }

        let title = trackTitles(of: book), isArriving = isAwaitingVersion || Self.isArriving(package)
        // The edit that first used a sound tells its track, and when it was recorded or pasted.
        var firstUses: [String: (file: String, date: Date)] = [:]
        for list in (copies.map(\.history) + [today]).compactMap(\.self).flatMap(\.files) {
            for entry in list.entries {
                guard let sound = entry.edit.take.map({ AudioEditPackage.setAsideCopy(ofTake: $0.file) }) else { continue }
                if firstUses[sound] == nil { firstUses[sound] = (list.audioFile, entry.madeAt) }
            }
        }
        let needed = Set(copies.compactMap(\.list).flatMap(\.takesInUse).map(AudioEditPackage.setAsideCopy(ofTake:)))
        var found = copies.map { copy in
            let track = copy.list.flatMap { title($0.audioFile) }
            return Found(path: copy.path, date: copy.date, item: .edits(Edits(track: track, list: copy.list, isReadable: copy.history != nil)))
        }
        for sound in sounds {
            let use = firstUses[sound], hold = Self.hold(on: sound, by: today, isArriving: isArriving)
            let item = Sound(track: use.flatMap { title($0.file) }, isNeeded: needed.contains(sound), hold: hold)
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
        hold(on: sound, by: history(in: package), isArriving: isAwaitingVersion || isArriving(package))
    }

    /// The same, given `today`, the edits in use, which are nil where they can't be read.
    private static func hold(on sound: String, by today: AudioEditHistory?, isArriving: Bool) -> Hold? {
        if let today, today.takesInUse.contains(where: { AudioEditPackage.setAsideCopy(ofTake: $0) == sound }) { return .inUse }
        if isArriving { return .arriving }
        return today == nil ? .unknown : nil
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
    }

    /// The copies of the history in the package at `package`, the oldest first, given `today`, the edits in use. A copy that
    /// is the same as edits.json isn't one: a look at a damaged one makes a copy, before anything is started over.
    static func copies(in package: URL, before today: AudioEditHistory?) -> [Copy] {
        let now = bytes(of: AudioEditPackage.historyURL(in: package))
        let files = AudioEditPackage.historyCopies(inPackage: package)
            .map { (name: $0.file.lastPathComponent, date: $0.date, bytes: bytes(of: $0.file)) }
            .filter { now == nil || $0.bytes != now }
        let histories = files.map { $0.bytes.flatMap(AudioEditHistoryStore.history(in:)) }
        return files.indices.map { index in
            let next = histories[(index + 1)...].lazy.compactMap(\.self).first ?? today
            return Copy(
                path: "\(AudioEditPackage.folderName)/\(files[index].name)", date: files[index].date, history: histories[index],
                list: histories[index].flatMap { listPutAside(with: $0, before: next) }
            )
        }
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
        try? SavedFile.readWithoutDownloading(url)
    }

    /// Whether files of the package at `package`, or a newer version of it, are on their way from the sync folder.
    private static func isArriving(_ package: URL) -> Bool {
        SyncActivity.isOn && (StoreFetch.isMissingFiles(package) || StoreFetch.storedPointer(in: package)?.arriving != nil)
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

// MARK: - Words

extension KeptCopyWording {
    /// What a row of edits or of a sound is called: what it is, and the title of its track. Never the name of its file.
    static func name(_ item: AudioEditSetAside.Item) -> String {
        switch item {
        case .edits(let edits):
            guard edits.isReadable else {
                // Translators: Row in Kept Copies: a saved copy of the changes the listener made to a book's sound in Edit Audio, which was damaged. It can only be exported or deleted.
                return InterfaceText.line("keptCopy.edits.unreadable", "Audio edits that can't be read")
            }
            guard let track = edits.track else {
                // Translators: Row in Kept Copies: the changes the listener made to a book's sound in Edit Audio, kept when they started over there.
                return InterfaceText.line("keptCopy.edits", "Audio edits")
            }
            // Translators: Row in Kept Copies: the changes the listener made to one track of a book in Edit Audio, kept when they started over there. %@ is the track's title.
            return InterfaceText.line("keptCopy.edits.track", "Audio edits of “\(track)”")
        case .sound(let sound):
            guard let track = sound.track else {
                // Translators: Row in Kept Copies: a sound the listener recorded or pasted into a book in Edit Audio, kept when they started over there.
                return InterfaceText.line("keptCopy.sound", "Recorded or pasted sound")
            }
            // Translators: Row in Kept Copies: a sound the listener recorded or pasted into one track of a book in Edit Audio, kept when they started over there. %@ is the track's title.
            return InterfaceText.line("keptCopy.sound.track", "Recorded or pasted sound for “\(track)”")
        }
    }

    /// The command that lets a copy be heard, or stops it.
    static func playOrStop(isPlaying: Bool) -> String { isPlaying ? CommonWording.stop : PhoneAppWording.playButton(isPlaying: false) }

    /// What follows from deleting `copy`. For edits and sounds, that is more than that it can't be undone.
    static func deletion(_ copy: PhoneKeptCopy, isSynced: Bool) -> String {
        guard let audio = copy.audio else { return noUndo }
        // Translators: Sentence of the question before a kept copy of audio edits or of a recorded sound is deleted. %@ is a file size, such as 1.2 MB.
        var sentences = [InterfaceText.line("keptCopy.frees", "This frees \(ImportProgressWording.size(copy.bytes)) of storage.")]
        if case .sound(let sound) = audio, sound.isNeeded {
            // Translators: Sentence of the question before a recorded or pasted sound is deleted from Kept Copies. The list also has rows called "Audio edits", and one or more of them use this sound.
            sentences.append(InterfaceText.line("keptCopy.sound.isNeeded", "Without it, the audio edits in this list that use it can't be put back."))
        }
        return SentenceWording.joined(sentences + RemovalWording.syncSentences(syncIsOn: isSynced) + [noUndo])
    }

    static var putEditsBack: String {
        // Translators: Question before audio edits are put back from Kept Copies, whose Put Back button follows. "Edit Audio" is the name of the audio editor. These edits take the place of the ones there, of which a copy goes to Kept Copies.
        InterfaceText.line("keptCopy.edits.question", "Put these edits back in Edit Audio? TextMouth will keep a copy of any edits you have there now. The book won’t sound different until you save in Edit Audio.")
    }

    /// What putting edits back came to.
    static func putBack(_ outcome: AudioEditSession.PutBackOutcome) -> String {
        guard case .done(let setAside) = outcome else {
            // Translators: Put Back in Kept Copies changed nothing. "Edit Audio" is the name of the audio editor.
            return InterfaceText.line("keptCopy.edits.unchanged", "Edit Audio already has the same edits as this copy.")
        }
        // Translators: Said after Put Back in Kept Copies. "Edit Audio" is the name of the audio editor, where the listener finds the edits again.
        let done = InterfaceText.line("keptCopy.edits.putBack", "The edits are back in Edit Audio.")
        guard setAside else { return done }
        // Translators: Second sentence after Put Back in Kept Copies: the audio edits that the ones put back took the place of are a row of this list now.
        return SentenceWording.joined([done, InterfaceText.line("keptCopy.edits.setAside", "The edits that were there are now in this list.")])
    }

    static var editsDoNotFit: String {
        // Translators: Said when audio edits in Kept Copies can't be played or put back: another program or another device has changed the book's audio file since they were made.
        InterfaceText.line("keptCopy.edits.doNotFit", "These edits were made in other audio than the book has now, so they can't be used with it.")
    }

    static var soundIsMissing: String {
        // Translators: Said when audio edits in Kept Copies can't be played or put back: a sound they recorded or pasted, or the audio they were made in, isn't in the book any more.
        InterfaceText.line("keptCopy.edits.missingSound", "A sound that these edits need is no longer in the book, so they can't be used.")
    }

    /// Why a sound can't be deleted now, after its row's own words.
    static func reason(_ hold: AudioEditSetAside.Hold) -> String {
        switch hold {
        case .inUse:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound. "Edit Audio" is the name of the audio editor. The edits there use the sound, or undone ones that can be redone.
            return InterfaceText.line("keptCopy.hold.inUse", "It can't be deleted, because edits in Edit Audio still use it.")
        case .arriving:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound, while sync between devices hasn't brought all changes of the book.
            return InterfaceText.line("keptCopy.hold.arriving", "It can't be deleted yet, because changes from your other devices may still be on their way.")
        case .unknown:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound. "Edit Audio" is the name of the audio editor. What was saved there is damaged or was made by a newer version.
            return InterfaceText.line("keptCopy.hold.unknown", "It can't be deleted, because the edits in Edit Audio can't be read, and may use it.")
        }
    }
}
