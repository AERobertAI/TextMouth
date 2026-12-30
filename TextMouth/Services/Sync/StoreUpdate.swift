import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Taking Another Device's Version of a Book (B37)

/// What bringing a book this device holds to another device's version did.
struct StoreUpdateOutcome: Equatable, Sendable {
    /// The name in the package that opens the new version (`StoreManifest.nameToOpen`), which the host sets as the
    /// row's `filePath` when the book's own file changed; nil when the manifest names none, and when the package
    /// was this version already and the row names it.
    var contentPath: String?
    /// The paths brought in or removed, in order.
    var changedPaths: [String] = []
    /// Whether one of the book's own files changed, here or away: what the row says of the file is the
    /// other device's now.
    var changedContent = false
    /// Whether a file this device changed, and has not uploaded yet, was kept over the other device's: the
    /// backup then uploads the two together as the book's next version.
    var keptLocalChanges = false
    /// Whether two devices' changes left a kept copy beside the file in use, which the listener is told once (B161, B366).
    var keptBothFiles = false
    /// Of those two, whether the file in use is this device's own (FU104).
    var usesOwnFile = false
    /// TextMouth was stopped as such a file came in, before the library could retire the old text (FU109).
    var earlierReadingChange = false

    /// The files beside the book that contribute to the words the listener reads.
    var changedReadingFiles: Bool {
        changedPaths.contains { path in
            path == TextMouthPaths.pictureDescriptionsFileName || PackageFileNames.isKindlePageFile(path)
        }
    }

    /// Whether a text book's text must be read again after this update: its own file changed, or the picture
    /// descriptions or Kindle page file used to write its text changed (`MarkdownCacheService`), as Describe
    /// Pictures writes the text again where it ran. An audiobook's transcript text is written again from its
    /// transcript by `TranscriptTextLoader` once the transcript's file is not the one it was made from.
    func readsTextAgain(ofAudiobook isAudio: Bool) -> Bool {
        !isAudio && (changedContent || earlierReadingChange || changedReadingFiles)
    }
}

/// What a file of a package is on this device, as an update needs to know it.
enum StoreLocalFile: Equatable, Sendable {
    /// No file is there.
    case missing
    /// The file holds these bytes, by their SHA-256.
    case holding(sha256: String)
}

/// What an update does to a package, worked out before anything is fetched or written. Pure: the files
/// are looked at through `local`, so a test gives its own.
///
/// The rules, for each file of the new manifest (`StoreBackup.travels(_:)` says which files travel):
/// - a traveling file whose digest the pointer already names stays as it is, here or away;
/// - a changed file that is away stays away, now named by its new digest, so a freed book stays freed;
/// - a changed file this device also changed, and has not uploaded, is kept: nothing a person did here is
///   written over, and the backup uploads the result as the next version. Of the book's own file, the other
///   device's version becomes a kept copy (B161), under the same name or another (`withoutRivals`);
/// - of a version that wasn't made from the one this device holds (`StoreManifest.fork`), each file of the
///   book's own that goes for it becomes a kept copy first (B161);
/// - of the picture descriptions or the transcript that two devices each changed without the other's in view, the one
///   that isn't in use here becomes a kept copy too, whichever that is, if a person had a hand in it (B369);
/// - any other changed file is fetched, and a new file is fetched when its kind is on this device;
/// - a traveling file the new manifest dropped is removed, unless this device changed it;
/// - a file whose name changed only in capitals is one file on a volume that ignores them, as a Mac's does: it is
///   renamed, and taken as a file of the new name from then on;
/// - the device's own record is never touched;
/// - what a device reads from the book's own files (content.md, the index) comes only with a change of
///   those files that this plan takes, and only where `takesDerivedText` says so: for an audiobook, whose
///   index is the same on every device. A text book's text stays, for this device to read again.
struct StoreUpdatePlan: Equatable, Sendable {
    /// Pointer entries that stay as they are, or are known without looking at a file's time.
    var entries: [StorePointer.File] = []
    /// Files the package already holds in the new version, to be listed with their time.
    var present: [StoreManifest.File] = []
    /// Files to fetch.
    var fetch: [StoreManifest.File] = []
    /// Paths and digests to keep before taking a source an older device
    /// might have revised locally or left behind, or one that takes an
    /// ordinary file's place.
    var keepLocal: [String: String] = [:]
    /// A second writer's possible revisions to save beside our own.
    var keepIncoming: [StoreManifest.File] = []
    /// The digests of descriptions and transcripts already changed here when another version of them came (B366).
    var writtenBeforeTaking: [String: String] = [:]
    /// Whose words give way of each description and transcript that two devices wrote apart (B369). They are among those to
    /// keep until both are at hand (`keepWords(where:)`).
    var wordsApart: [String: WordsGivingWay] = [:]
    /// Whether a file of the book that two devices changed at once is among the copies to keep.
    var keepsBothFiles = false
    /// Whether it is one that this device had, which the other's takes the place of.
    var setsOwnFileAside = false
    /// Whether the file that opens the book is this device's own, though the new version names another.
    var keepsSource = false
    /// Paths to remove from the package.
    var remove: [String] = []
    /// The new version's names, by the names here, of files to rename because only their capitals differ.
    var respelled: [String: String] = [:]
    /// The old source to retire only after checking the new file.
    var replacedSource: String?
    /// Whether the plan takes another version of one of the book's own files, fetched, removed, or away.
    var changedContent = false
    /// Whether a file this device changed is kept over the new version's.
    var keptLocalChanges = false

    /// The bytes the fetch needs room for.
    var bytesToFetch: Int64 { (fetch + keepIncoming).reduce(Int64(0)) { $0 + $1.size } }

    /// Whose words give way where two devices wrote them apart.
    enum WordsGivingWay: Equatable, Sendable {
        /// The other device's: those here haven't gone up yet, and stay in use.
        case incoming
        /// Those here, which went up before the other's.
        case local
        /// Those here, which this device had sent, where an older TextMouth can have passed them over
        /// (`StoreFetch.wordsPassedOver`). Perhaps nobody wrote any apart, so they are kept without a word.
        case unclear
    }

    /// Keeps the words that give way, and tells of them, only where `isByHand` says that a person had a hand in them. Describe
    /// Pictures or Transcribe Audio can run on two devices before either has the other's result. Nobody changed those
    /// words, so the later ones simply stand, without a copy, and nobody hears of a change made twice.
    mutating func keepWords(where isByHand: (_ path: String, _ words: WordsGivingWay) -> Bool) {
        for (path, words) in wordsApart {
            if isByHand(path, words) {
                if words != .unclear { keepsBothFiles = true }
                if words == .local { setsOwnFileAside = true }
            } else {
                keepLocal[path] = nil
                keepIncoming.removeAll { $0.path == path }
            }
        }
    }

    /// Whether a person had a hand in the words of `going`, the descriptions or the transcript at `path`, that `staying`
    /// lacks: a corrected description, or a transcript that was edited, cleaned up, or brought from a file. What can't be
    /// read counts as a person's too.
    static func isByHand(_ going: Data, at path: String, missingFrom staying: Data?) -> Bool {
        if path == TextMouthPaths.transcriptFileName {
            guard let origin = try? JSONDecoder().decode(TranscriptStore.Provenance.self, from: going), origin.isOfThisLayout else { return true }
            // Nothing names a source where Transcribe Audio wrote it, and a podcast's own comes with the episode.
            return origin.isTouched || origin.source.map { $0.knownOrigin != .podcast } ?? false
        }
        guard let record = try? PictureDescriptionStore.decoded(going), record.version == PictureDescriptionRecord.currentVersion else { return true }
        let others = staying.flatMap { try? PictureDescriptionStore.decoded($0) }?.descriptionsByDigest ?? [:]
        return record.pictures.contains { $0.isEdited && others[$0.digest]?.text != $0.text }
    }

    /// Whether the recording of a talking book stays the one of this device; nil where the two devices' changes go together
    /// file by file. Its manifest.json gives each section's times in the tracks (DR30), and those are of no use with the other
    /// device's sound. So where both changed a file of it, one has it whole: whoever changed the sound, before one that only
    /// changed names, or else this device, while its change `isUnsent`.
    /// - Parameters:
    ///   - here: the paths of the book's own files that this device changed.
    ///   - there: those that the other one did.
    static func keepsRecording(here: Set<String>, there: Set<String>, isUnsent: Bool) -> Bool? {
        /// Whether the file at `path` holds the names and times, and no sound.
        func isManifest(_ path: String) -> Bool { (path as NSString).lastPathComponent == AudioManifest.fileName }
        let sound = (here: !here.allSatisfy(isManifest), there: !there.allSatisfy(isManifest))
        guard !here.isDisjoint(with: there), here.union(there).contains(where: isManifest), sound.here || sound.there else { return nil }
        return sound.here == sound.there ? isUnsent : sound.here
    }

    /// The paths of the book's own files that differ between two versions.
    static func bookFiles(changedFrom before: StoreManifest, to after: StoreManifest) -> Set<String> {
        /// The digest of each of the book's own files in `version`, by path.
        func digests(_ version: StoreManifest) -> [String: String] {
            version.files.filter(\.isBookFile).dictionaryKeepingFirst { ($0.path, $0.sha256) }
        }
        let old = digests(before), new = digests(after)
        return Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
    }

    /// The plan that takes the package `pointer` describes to `manifest`.
    /// - Parameters:
    ///   - takesDerivedText: true for an audiobook, false for a text book, whose content.md stays.
    ///   - changesKind: whether the version is of the other kind, text or audio, than the book is here. What was read from
    ///     the files here is then no use, also where they are the very same, as those of a narrated EPUB that an older
    ///     TextMouth read as text (B250). A file changed here still stays, and with it the kind.
    ///   - source: the row or record can identify a protected file an older backup omitted.
    ///   - mayBeOlder: whether the bytes a path holds here, by their SHA-256, can be an older download
    ///     rather than a change made here. Asked only where an older TextMouth's pointer can't tell.
    ///   - fileNumber: which file of the volume a path leads to; nil when there is none.
    ///   - shared: where the two versions were made at the same time (`StoreManifest.fork`), the SHA-256 of each of the
    ///     book's own files in what both were made from; nil for an ordinary next version.
    ///   - told: the SHA-256 of each of the other device's files that a file made here went on in the place of before, and
    ///     that was kept and told of then (FU104).
    ///   - apart: those of the `correctableFiles` whose words here the maker of a version made at the same time never saw
    ///     (`StoreFetch.countCorrectionsAsUnsent`, B369).
    ///   - unclear: those whose words here an older TextMouth can have passed over (`StoreFetch.wordsPassedOver`).
    ///   - sectionsChanged: of a talking book, the paths of its own files that were changed here since `pointer`.
    ///   - added: the book's own files here that `pointer` doesn't list, as Replace Existing leaves the new one. Asked only
    ///     where one it lists is gone.
    ///   - local: what the file at a path is on this device.
    static func make(
        from pointer: StorePointer, to manifest: StoreManifest, takesDerivedText: Bool, changesKind: Bool = false,
        source: String? = nil,
        mayBeOlder: (_ path: String, _ sha256: String) throws -> Bool,
        fileNumber: (_ path: String) -> UInt64? = { _ in nil },
        shared: Set<String>? = nil,
        told: Set<String> = [],
        apart: Set<String> = [],
        unclear: Set<String> = [],
        sectionsChanged: Set<String> = [],
        added: () throws -> [String],
        local: (String) throws -> StoreLocalFile
    ) rethrows -> StoreUpdatePlan {
        var plan = StoreUpdatePlan()
        plan.respelled = respelled(from: pointer, to: manifest, fileNumber: fileNumber)
        // Every rule below knows such a file by its new name, which leads to it as well.
        let pointer = pointer.renaming(plan.respelled)
        let respelled = plan.respelled
        // The very files that come are no change against them: Replace Existing can have given both devices the same ones.
        let new = manifest.files.dictionaryKeepingFirst { ($0.path, StoreLocalFile.holding(sha256: $0.sha256)) }
        let keepsRecording = Self.keepsRecording(
            here: try sectionsChanged.filter { try local($0) != new[$0] }, there: bookFiles(changedFrom: pointer.contents, to: manifest),
            isUnsent: true
        )
        let (manifest, rivals) = try withoutRivals(
            of: pointer, in: manifest, seen: told.union(shared ?? []), keepsRecording: keepsRecording == true,
            added: { try added().map { respelled[$0] ?? $0 } }, local: local
        )
        if let rivals {
            plan.keepIncoming = rivals
            plan.keepsBothFiles = !rivals.isEmpty
            plan.keepsSource = true
        }
        plan.changedContent = manifest.files.contains { $0.isBookFile && plan.respelled.values.contains($0.path) }
        let old = pointer.files.dictionaryKeepingFirst { ($0.path, $0) }
        let named = Set(manifest.files.map(\.path))
        // A missing entry for a protected source need not mean Remove
        // Download. Its presence on disk calls for the replacement here,
        // even after a stop between installing it and retiring the old file.
        if let name = manifest.contentPath, StoreBackup.isOrdinarySource(name) {
            if let prior = pointer.files.first(where: { file in
                file.onThisDevice && !named.contains(file.path)
                    && (file.isCacheNamedSource || PackageFileNames.isSource(file.path, of: source))
                    && StoreBackup.isReplacedSource(file.path, by: name)
            }) {
                plan.replacedSource = prior.path
                // Changed here since it was checked: `retireSource` keeps it, and the listener is to know (B161).
                if prior.isCacheNamedSource, case .holding(let sha256) = try local(prior.path), sha256 != prior.sha256 {
                    plan.keepsBothFiles = true
                    plan.setsOwnFileAside = true
                }
            } else if let source, StoreBackup.isReplacedSource(source, by: name), !named.contains(source),
                      !pointer.files.contains(where: { PackageFileNames.isSource(PackageFileNames.topLevelName($0.path), of: source) }),
                      try local(source) != .missing {
                plan.replacedSource = source
            }
        }
        /// Whether one of the book's own files that this device changed stays, under the name the new version has for it too.
        var keepsOwnFile = false
        // Which kinds of file this device holds: a new file comes only where its kind is here.
        let holdsContent = plan.replacedSource != nil || pointer.files.contains { $0.onThisDevice && $0.role == "content" }
        let holdsAnything = pointer.files.contains(where: \.onThisDevice)
        /// The entry of a file that is not on this device, in the new version.
        func away(_ file: StoreManifest.File) -> StorePointer.File {
            file.pointerEntry(here: false)
        }
        /// The entry of a file that stays on this device as it is, listed under the new version's digest.
        func kept(_ file: StoreManifest.File) -> StorePointer.File {
            file.pointerEntry(here: true)
        }

        // 1. The files that travel.
        for file in manifest.files where file.travels {
            let known = old[file.path]
            // 0.6.9 and 0.6.10 may have taken the new manifest without
            // its source. They keep either the local digest or, after a
            // protected backup omitted the file, the remote digest and
            // a zero time. Inspect the actual file once on upgrade.
            let unchecked = file.cacheSourceMark == true && known?.cacheNamedSource == nil
            if let known, known.sha256 == file.sha256, !unchecked {
                plan.entries.append(file.pointerEntry(here: known.onThisDevice, modified: known.modified))
                // Another file took its place here and hasn't gone up. With that, the book keeps its kind (B250).
                if changesKind, file.isBookFile, known.onThisDevice, try local(file.path) != .holding(sha256: file.sha256) {
                    keepsOwnFile = true
                }
                continue
            }
            if let known, !known.onThisDevice {
                // A stopped removal may have left the old file in place.
                // Retain its digest until fetch can tell it from a later save.
                var entry = away(file)
                if try local(file.path) != .missing { entry.sha256 = known.sha256 }
                plan.entries.append(entry)
                if file.isBookFile { plan.changedContent = true }
                continue
            }
            let current = try local(file.path)
            let isUnsure = unchecked && (known?.sha256 != file.sha256 || known?.modified == 0)
            var mayBeOlderDownload = isUnsure
            if isUnsure, case .holding(let sha256) = current, sha256 != file.sha256 {
                mayBeOlderDownload = try mayBeOlder(file.path, sha256)
            }
            switch current {
            case .holding(let sha256) where sha256 == file.sha256:
                // Already the new version: an update that stopped part way goes on from here.
                plan.present.append(file)
            case .holding(let sha256) where keepsRecording == false && file.isBookFile && sha256 != known?.sha256:
                // Names alone changed here, and the other device's sound comes with times of its own. These come first, so
                // that no stop leaves the ones here beside that sound.
                plan.keepLocal[file.path] = sha256
                plan.keepsBothFiles = true
                plan.setsOwnFileAside = true
                plan.fetch.insert(file, at: 0)
                plan.changedContent = true
            case .holding(let sha256) where sha256 != known?.sha256 && !mayBeOlderDownload:
                // Changed here and not uploaded: kept, under the new version's entry, whose digest it does not
                // match, so the backup finds it and uploads it.
                // Not one both versions started from: this device replaced that one knowingly. What an older TextMouth
                // left unclear is kept too, without a word of two devices, since there may have been one.
                // A reused take name is no proof of the same sound.
                // Keep the incoming bytes beside an unsent recording.
                if AudioEditPackage.isEditSound(file.path) {
                    plan.keepIncoming.append(file)
                } else if file.isBookFile, isUnsure || known?.sha256 != file.sha256, shared?.contains(file.sha256) != true {
                    plan.keepIncoming.append(file)
                    if !isUnsure { plan.keepsBothFiles = true }
                }
                plan.entries.append(kept(file))
                plan.keptLocalChanges = true
                if StorePointer.correctableFiles.contains(file.path) {
                    // These stay in use, and the other device's words beside them (B369).
                    plan.writtenBeforeTaking[file.path] = sha256
                    plan.keepIncoming.append(file)
                    plan.wordsApart[file.path] = .incoming
                }
                if file.isBookFile { keepsOwnFile = true }
            case .missing where known == nil && !(file.isBookFile ? holdsContent : holdsAnything):
                plan.entries.append(away(file))
                if file.isBookFile { plan.changedContent = true }
            default:
                // Even a marked upload can be stale: a device new to the
                // book can have taken an older TextMouth's listing for it
                // and sent that on. As in fetch, keep differing bytes
                // before installing over them.
                if file.cacheSourceMark == true || AudioEditPackage.isEditSound(file.path), case .holding(let digest) = current {
                    plan.keepLocal[file.path] = digest
                }
                plan.fetch.append(file)
                if file.isBookFile { plan.changedContent = true }
            }
        }

        // 2. Traveling files the new version dropped go, unless this device changed them. One that is away has
        // nothing here to remove, unless a stopped removal left it: that goes too, or the next backup would
        // take it for a file added here and give it back to every device.
        // Older devices can omit a reserved source. Never turn that
        // omission into a deletion here. The next scan can back it up.
        let staying = pointer.entriesToKeep(besides: named)
        plan.entries += staying
        // A marked source that takes the place of an ordinary file can have
        // been recorded at the same moment as that file, by a device that
        // never saw it. Keep those bytes too, as where it overwrites its own.
        let displacesOrdinary = manifest.files.contains { $0.cacheSourceMark == true }
            && !manifest.files.contains { $0.role == "content" && StoreBackup.isOrdinarySource($0.path) }
        for known in pointer.files where !named.contains(known.path) && StoreBackup.travels(known.path) {
            if !known.onThisDevice, known.role == "content" { plan.changedContent = true }
            switch try local(known.path) {
            case .missing:
                break
            case .holding(let sha256) where sha256 != known.sha256:
                plan.keptLocalChanges = true
                // Words that stay went on from this device's versions, though the other one deleted the file (B369).
                if StorePointer.correctableFiles.contains(known.path) { plan.writtenBeforeTaking[known.path] = sha256 }
            default:
                if displacesOrdinary, StoreBackup.isOrdinarySource(known.path) { plan.keepLocal[known.path] = known.sha256 }
                plan.remove.append(known.path)
                if known.role == "content" { plan.changedContent = true }
            }
        }

        // 3. The book's own files that go for a version made without them (B161), and the words beside it that do (B369).
        // Not a file of the book that both versions started from: the other device replaced that one knowingly. Every device
        // that holds such a file keeps it, and of one that is away the device that made it brings back a copy, since no other
        // may have any.
        let safe = shared.map { shared in
            shared.union(manifest.files.lazy.filter(\.isBookFile).map(\.sha256))
                .union(staying.lazy.filter { $0.path != plan.replacedSource }.map(\.sha256))
        }
        let goingWords = apart.union(unclear)
        for known in pointer.files where goingWords.contains(known.path) || known.role == "content" && safe?.contains(known.sha256) == false {
            if known.onThisDevice {
                guard try local(known.path) == .holding(sha256: known.sha256) else { continue }
                plan.keepLocal[known.path] = known.sha256
            } else {
                guard pointer.madeHere == true else { continue }
                plan.keepIncoming.append(known.manifestEntry)
            }
            if known.role == "content" {
                plan.keepsBothFiles = true
                plan.setsOwnFileAside = true
            } else {
                plan.wordsApart[known.path] = apart.contains(known.path) ? .local : .unclear
            }
        }

        // 4. The record, and the text a device reads for itself.
        if changesKind, !plan.keepsSource, !keepsOwnFile { plan.changedContent = true }
        for file in manifest.files where !file.travels {
            let known = old[file.path]
            if file.path == TextMouthPaths.bookInfoFileName {
                // The device's own record: listed as it was, never fetched.
                plan.entries.append(known ?? kept(file))
            } else if let known, known.sha256 == file.sha256 {
                plan.entries.append(known)
            } else if plan.changedContent && takesDerivedText && holdsAnything && StoreBackup.isReadFromContent(file.path) {
                // The other device's reading of the book's new files comes with them.
                plan.fetch.append(file)
            } else if let known {
                plan.entries.append(known)
            } else if try local(file.path) != .missing {
                plan.entries.append(kept(file))
            }
        }
        return plan
    }

    /// `manifest` as this device takes it where both devices replaced the same file of the book, and this one hasn't sent
    /// its own yet (B161). Under one name the file changed here simply stays. But Replace Existing and an audio edit can
    /// give the new file another name, and the package would hold two books, of which only one opens.
    ///
    /// So this device's file stays in use here too. The other's are left out, and are the second answer, to be kept
    /// beside it, except any that this device has under another name, and the `seen` ones: replaced knowingly (`shared`,
    /// as in `make`), or kept already (`told`). The files that went for them stay listed, as they were made to go for a
    /// file that isn't taken. The next backup sends what is in use here to every device.
    ///
    /// An audiobook of which both still have some track takes the other's new tracks as before: all of them play. Of a
    /// talking book that `keepsRecording`, it takes none.
    /// - Returns: `manifest` as it is, and nil, where the two versions don't meet so.
    private static func withoutRivals(
        of pointer: StorePointer, in manifest: StoreManifest, seen: Set<String>, keepsRecording: Bool,
        added: () throws -> [String], local: (String) throws -> StoreLocalFile
    ) rethrows -> (manifest: StoreManifest, rivals: [StoreManifest.File]?) {
        let own = pointer.files.filter { $0.role == "content" }
        if keepsRecording {
            var taken = manifest
            taken.files = manifest.files.filter { !$0.isBookFile } + own.map(\.manifestEntry)
            let digests = seen.union(own.map(\.sha256))
            return (taken, manifest.files.filter { $0.isBookFile && !digests.contains($0.sha256) })
        }
        let incoming = Dictionary(manifest.files.lazy.filter(\.isBookFile).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        // The files both devices changed: replaced here, or changed here and replaced there. A content.md.* file has
        // rules of its own (`retireSource`).
        var replacedHere: Set<String> = [], isReplacedThere = false
        for file in own where file.onThisDevice && incoming[file.path]?.sha256 != file.sha256 {
            switch try local(file.path) {
            case .missing: replacedHere.insert(file.path)
            case .holding(let sha256):
                if sha256 != file.sha256, incoming[file.path] == nil, !StoreBackup.couldBeCacheNamedSource(file.path) {
                    isReplacedThere = true
                }
            }
        }
        // Replace Existing takes a whole audiobook away here, with the tracks that the new version left as they were. The
        // first one that is still here tells otherwise, and none is read where every name of the new version is known.
        let known = Set(own.map(\.path)), here = own.filter(\.onThisDevice)
        if !here.isEmpty, incoming.keys.contains(where: { !known.contains($0) }),
           try here.allSatisfy({ try local($0.path) == .missing }) {
            replacedHere.formUnion(here.map(\.path))
        }
        // A pointer that lists no file of the book's own can come of a replaced content.md.* file, whose entry
        // Replace Existing doesn't hand on.
        var new: [String] = []
        if !replacedHere.isEmpty || own.isEmpty {
            let listed = Set(pointer.files.map(\.path))
            new = try added().filter { !listed.contains($0) && !StoreBackup.couldBeCacheNamedSource($0) }
        }
        guard isReplacedThere || !new.isEmpty else { return (manifest, nil) }
        let sharesFiles = own.contains { incoming[$0.path] != nil && !replacedHere.contains($0.path) }
        let rivals = try manifest.files.filter { file in
            guard file.isBookFile else { return false }
            if known.contains(file.path) { return !new.isEmpty && replacedHere.contains(file.path) }
            return try !sharesFiles && local(file.path) != .holding(sha256: file.sha256)
        }
        guard !rivals.isEmpty else { return (manifest, nil) }

        var taken = manifest
        let left = Set(rivals.map(\.path))
        taken.files.removeAll { left.contains($0.path) }
        let listed = Set(taken.files.map(\.path))
        taken.files += own.filter { !listed.contains($0.path) && (!sharesFiles || left.contains($0.path)) }.map(\.manifestEntry)
        var digests = seen.union(own.map(\.sha256))
        for path in new { if case .holding(let sha256) = try local(path) { digests.insert(sha256) } }
        return (taken, rivals.filter { !digests.contains($0.sha256) })
    }

    /// The names of `manifest` that lead to a file `pointer` lists under another name, by that name. Only a volume that
    /// ignores capitals has such a file. Taken for two, its old name would be a file the new version dropped, whose
    /// removal deletes the one file there is, here and, by the next backup, on every device.
    private static func respelled(
        from pointer: StorePointer, to manifest: StoreManifest, fileNumber: (_ path: String) -> UInt64?
    ) -> [String: String] {
        let known = Set(pointer.files.map(\.path)), named = Set(manifest.files.map(\.path))
        let dropped = known.subtracting(named), added = named.subtracting(known)
        // Nearly every version keeps the names it had, and then no file is looked at.
        guard !dropped.isEmpty, !added.isEmpty else { return [:] }
        let new = Dictionary(added.compactMap { path in fileNumber(path).map { ($0, path) } }, uniquingKeysWith: min)
        guard !new.isEmpty else { return [:] }
        return Dictionary(uniqueKeysWithValues: dropped.compactMap { path in
            fileNumber(path).flatMap { new[$0] }.map { (path, $0) }
        })
    }
}

extension StorePointer {
    /// Files a listener can correct whose drafts can return with a third device's book (B366).
    static let correctableFiles: Set<String> = [
        TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.transcriptFileName,
    ]

    /// The incoming version's history, with that of any correction this device still has to send.
    /// An unsent correction has already given up its pointer entry, but its bytes stay in the package (B366).
    func carryingFiles(into manifest: StoreManifest, writtenBeforeTaking: [String: String] = [:]) -> [String: StoreManifest.CarriedFile]? {
        var next = manifest.carriedFrom ?? [:]
        for (path, file) in carriedFrom ?? [:] {
            // An older writer can leave the words untouched but drop the optional key.
            let unchanged = Self.correctableFiles.contains(path) && next[path] == nil
                && manifest.files.contains { $0.path == path && $0.sha256 == file.sha256 }
            if hasWaiting(path) || unchanged { next[path] = file }
        }
        // Taking another writer's version after this change tells us nothing of whose text is newer.
        for (path, digest) in writtenBeforeTaking { next[path] = textChanged(at: path, to: digest) }
        return next.isEmpty ? nil : next
    }

    /// This pointer as though its version, made from `base`, had not gone up yet, where `manifest`, which another device made
    /// from `base` at the same time and which won, left a file as it was in `base` (FU20). What was changed, added, or
    /// deleted here since then stays so, as any change made here does, and goes up with the next version. The later version
    /// was made without it, and not against it. A file that both changed is still the later one's (B161).
    ///
    /// Of a book's own files, those with a new name stay only where the other device changed none, or the package would
    /// hold two books. A file that is away has nothing here to send, and says nothing of the others. Only where it is a new
    /// one of the book's own does the whole version give way, since the book it went on from comes back with what belongs
    /// to that, and this one as a copy. Nothing comes back for a track that the later version dropped, which an update that
    /// was stopped can have taken out already. A book with a content.md.* source is left to the other rules. The files of a
    /// talking book, which `hasSections`, count as one where `StoreUpdatePlan.keepsRecording` says so.
    func countingAsUnsent(since base: StoreManifest, wonBy manifest: StoreManifest, hasSections: Bool) -> StorePointer {
        func byPath(_ files: [StoreManifest.File]) -> [String: StoreManifest.File] {
            files.filter(\.travels).dictionaryKeepingFirst { ($0.path, $0) }
        }
        let before = byPath(base.files), theirs = byPath(manifest.files), here = Set(files.map(\.path))
        guard !here.union(before.keys).union(theirs.keys).contains(where: StoreBackup.couldBeCacheNamedSource) else { return self }
        let keepsRecording = !hasSections ? nil : StoreUpdatePlan.keepsRecording(
            here: StoreUpdatePlan.bookFiles(changedFrom: base, to: contents),
            there: StoreUpdatePlan.bookFiles(changedFrom: base, to: manifest), isUnsent: false
        )
        /// Whether the other device left the file at `path` as it was, or without one.
        func isLeftAlone(_ path: String) -> Bool {
            if let keepsRecording, StoreBackup.role(of: path) == "content" { return keepsRecording }
            return theirs[path]?.sha256 == before[path]?.sha256
        }
        let leftBook = theirs.values.allSatisfy { !$0.isBookFile || isLeftAlone($0.path) }
        guard !leftBook || files.allSatisfy({
            $0.onThisDevice || $0.role != "content" || $0.sha256 == before[$0.path]?.sha256 || !isLeftAlone($0.path)
        }) else { return self }

        var pointer = self
        pointer.files = files.compactMap { file -> File? in
            guard file.onThisDevice, file.travels, isLeftAlone(file.path), file.sha256 != before[file.path]?.sha256 else { return file }
            // With no time, it is read by the next backup. One added here isn't listed, and is found by that.
            return before[file.path]?.pointerEntry(here: true) ?? (file.role == "content" && !leftBook ? file : nil)
        }
        for file in before.values where !here.contains(file.path) && isLeftAlone(file.path) && (!file.isBookFile || leftBook) {
            pointer.files.append(file.pointerEntry(here: true))
            pointer.deleted = (pointer.deleted ?? [:]).merging([file.path: ""]) { noted, _ in noted }
        }
        pointer.files.sortStably { $0.path < $1.path }
        return pointer
    }

    /// Lists `file`, which an update brought, as in place. The line that the version named here has for its own isn't of it.
    mutating func land(_ file: File) {
        carriedFrom?[file.path] = nil
        if file.role == "content", !files.contains(where: { $0.path == file.path }) {
            let landed = arriving?.landed ?? []
            arriving?.landed = landed + [file.path]
        }
        files.removeAll { $0.path == file.path }
        files.append(file)
        arriving?.files.removeAll { $0.path == file.path }
    }

    /// This pointer with each file `names` has a new name for listed under it.
    func renaming(_ names: [String: String]) -> StorePointer {
        var pointer = self
        for index in files.indices { pointer.files[index].path = names[files[index].path] ?? files[index].path }
        return pointer
    }
}

extension StoreFetch {
    /// Hands the pointer checked by the replacement to the package at `new` that takes its place under
    /// the same ID (Replace Existing, and a reload from an address, which is one). The new package then
    /// names the version the old one held, so the backup finds its files changed and uploads them as the
    /// book's next version; without a pointer the new copy would never travel.
    ///
    /// The new package is whole, so it lists no file away and always has its record. What only the sync folder has, and the
    /// new copy doesn't stand in for, waits in `unheld` (`StorePointer.replacementVersion`). A package with no
    /// pointer hands nothing on. A failed write must stop the replacement or the new copy would go untracked.
    ///
    /// The old files' times stay behind: a new file with an old one's name, size and time would pass for it, and
    /// never go up. So the first backup reads every file of the new copy (B142): about a second for each gigabyte,
    /// less than half of what the import's own checksum has just taken (measured on an M3).
    static func carryPointer(_ pointer: StorePointer?, to new: URL) throws {
        guard var carried = pointer else { return }
        carried.recording?.isReplaced = true
        // What a stopped update brought is another device's, which nobody here has seen, and comes as that.
        let landed = carried.arriving?.landed ?? []
        carried.files.removeAll { landed.contains($0.path) }
        carried.arriving = nil
        carried.keptBothUsingOwnFile = nil
        carried.readingFilesChanged = nil
        // Those that waited already, as the book is replaced once more before a sync, go on waiting.
        let waiting = (carried.formatVersion == StorePointer.replacementVersion ? carried.unheld ?? [] : [])
            + carried.files.filter { !isReplaced($0) && $0.travels && isSafePackagePath($0.path) }.map(\.manifestEntry)
        carried.unheld = waiting.isEmpty ? nil : waiting
        if carried.files.isEmpty || !waiting.isEmpty { carried.formatVersion = StorePointer.replacementVersion }
        carried.files = carried.files.compactMap { file in
            // A replacement can have a different name. Claiming the old
            // source was still here let a racing update reinstall it and
            // switch the row back before the first upload (B141).
            if StoreBackup.couldBeCacheNamedSource(file.path),
               !Self.isSafePackagePath(file.path) || !FileManager.default.fileExists(atPath: new.appendingPathComponent(file.path).path) {
                return nil
            }
            guard isReplaced(file) else { return nil }
            var entry = file
            // After Remove Download, or a stopped fetch, the new copy stands
            // in for the book's own files, and each keeps its entry, here
            // now. Without it, another device's version taken before the
            // first backup would bring the old file back: marked away, as the
            // book's file once more (FU76), or as a copy kept beside the new
            // one, as though both devices had changed the book (FU80).
            entry.onThisDevice = true
            entry.modified = 0
            return entry
        }
        if !carried.files.contains(where: { $0.path == TextMouthPaths.bookInfoFileName }) {
            carried.files.append(StorePointer.File(path: TextMouthPaths.bookInfoFileName, sha256: "", size: 0, modified: 0, onThisDevice: true))
        }
        try Self.write(carried, in: new)
    }

    /// Whether a replacement can carry `pointer`, which the old package held, without taking a file from the other devices
    /// that the new copy doesn't replace.
    ///
    /// Remove Download leaves the book's own file or tracks away. The new copy supplies those, but its first backup would
    /// drop any other missing file from every device, even a whole originals folder that the package's listing cannot show
    /// (B125, FU76). A placeholder whose manifest hasn't supplied its files yet proves nothing of them either.
    static func canCarry(_ pointer: StorePointer) -> Bool {
        !pointer.manifest.isEmpty && !pointer.files.isEmpty && pointer.files.allSatisfy(isReplaced)
    }

    /// Whether a replacement stands in for `file` of the old copy: one that was here, or one of the book's own that is away.
    private static func isReplaced(_ file: StorePointer.File) -> Bool {
        if file.onThisDevice { return true }
        guard isSafePackagePath(file.path), file.role == "content" else { return false }
        // Only a source named like a kept copy has this exception (B135). A bad flag must never turn a transcript or
        // an actual dated safety copy into content.
        return file.reservedContent != true || (PackageFileNames.isKeptCopy(file.path) && !isNamedAsKeptHere(file.path))
    }

    /// Does what `carryPointer` does for a new package that holds all it will hold: whatever it lacks of what it stands in
    /// for was replaced with it, and goes from the other devices too.
    static func handOn(_ pointer: StorePointer, to new: URL) throws {
        try carryPointer(pointer, to: new)
        noteDeleted(pointer.files.filter(isReplaced).map(\.path), in: new)
    }

    /// The update was not made now, with the package as it was: there is no room, the network is one that
    /// nothing unasked downloads on, or the book came into use while its files arrived. A later sync tries again.
    struct UpdateDeferred: Error, Equatable {}

    /// What two versions made at the same time on two devices were both made from.
    ///
    /// `files` is the SHA-256 of each of the book's own files there: whoever made the other version had seen those, and
    /// none that came after. Where it was made without that version's (FU104), they are those of the one before. `base` is
    /// the one version both began with, empty for a book that each device sent for the first time; nil where nothing tells
    /// which it is, or it can't be read. Its name still tells where this device's own changes began.
    private typealias Fork = (files: Set<String>, base: StoreManifest?, name: String?)

    /// The fork between `manifest`, called `name`, and the version `pointer` names, where there is one
    /// (`StoreManifest.fork`). Nil for an ordinary next version, for which nothing more is read.
    private func beforeFork(to manifest: StoreManifest, named name: String, from pointer: StorePointer) async throws -> Fork? {
        let (manifest, pointer) = try await reachingBack(manifest, named: name, from: pointer)
        guard let versions = manifest.fork(named: name, from: pointer) else { return nil }
        // Without one of them, each file that goes is kept, one too many rather than too few.
        let known = try await readableManifests(named: versions, of: pointer.bookID)
        let nothing = StoreManifest(formatVersion: SyncFormats.currentVersion, bookID: pointer.bookID, files: [])
        return (
            try await bookFiles(ofVersions: versions.compactMap(manifest.newestSeen(from:)), of: pointer.bookID),
            versions.count > 1 || known.count < versions.count ? nil : known.first ?? nothing,
            versions.first
        )
    }

    /// `manifest`, called `name`, and `pointer`, each with as many of the versions it was made from as it takes to find where
    /// the two meet. A version names only the newest of them (`StoreManifest.mostVersionsNamed`), and a device can be further
    /// behind than that: without the rest, what it had sent would go unseen, as for an ordinary next version. The oldest one
    /// named says what came before it, since no version ever leaves the store.
    private func reachingBack(
        _ manifest: StoreManifest, named name: String, from pointer: StorePointer
    ) async throws -> (StoreManifest, StorePointer) {
        /// The versions before the oldest of `names`, where that list ended at its limit; none where nothing tells.
        func before(_ names: [String]) async throws -> [String] {
            guard names.count >= StoreManifest.mostVersionsNamed, let oldest = names.last else { return [] }
            return try await readableManifests(named: [oldest], of: pointer.bookID).first?.madeFrom?.filter { !names.contains($0) } ?? []
        }
        var (manifest, pointer) = (manifest, pointer)
        while let theirs = manifest.madeFrom, let ours = pointer.madeFrom,
              !theirs.contains(pointer.manifest), !ours.contains(name), Set(theirs).isDisjoint(with: ours) {
            let earlier = (theirs: try await before(theirs), ours: try await before(ours))
            if earlier.theirs.isEmpty, earlier.ours.isEmpty { break }
            manifest.madeFrom = theirs + earlier.theirs
            pointer.madeFrom = ours + earlier.ours
        }
        return (manifest, pointer)
    }

    /// The book's file in `manifest`, which won over the version `pointer` names, where the file here went on from it and the
    /// other side has left it alone since (B370). Where a third device's version came in between, the two versions can have
    /// parted, at `fork`, long before the files did. Then both files pass for changed, though only this one was.
    ///
    /// Nil in any doubt, and the later version wins as ever (B161): where a version that would tell can't be read, or was made
    /// without the one before it (FU104). Mostly a changed file alone stays in the place of another device's, so somebody can
    /// have gone back to this one on purpose. So it is where the file listed here can be of another version than the one
    /// named: a stopped update left it, or it is in the place of another device's itself.
    private func earlierBook(in manifest: StoreManifest, from pointer: StorePointer, since fork: Fork) async throws -> StoreManifest.File? {
        guard let own = manifest.bookFile, let here = pointer.contents.bookFile, here.sha256 != own.sha256,
              pointer.files.allSatisfy({ $0.onThisDevice || $0.role != "content" }),
              ![own.path, here.path].contains(where: StoreBackup.couldBeCacheNamedSource),
              pointer.arriving == nil, !pointer.setsBookAside, !manifest.setsBookAside else { return nil }
        let ours = Set(pointer.bookVersionsSoFar), theirs = manifest.bookLine
        guard let last = theirs.firstIndex(where: ours.contains), theirs[last] != fork.name else { return nil }
        // The oldest first, which alone tells where both devices did change the book.
        for name in theirs[...last].reversed() {
            guard let version = try await readableManifests(named: [name], of: pointer.bookID).first,
                  version.bookFile == own, !version.setsBookAside else { return nil }
        }
        return own
    }

    /// Of the picture descriptions and the transcript, tells which words went on from the others where this device and the
    /// maker of `manifest` both changed them. The file's own history says so, or the book's where it has none.
    ///
    /// - The other's, from those here: the newest version of its history that this device knows holds what is here. That is
    ///   an ordinary change, and takes their place. This is asked first, since someone can have gone back to a draft on
    ///   purpose.
    /// - Those here, from the other device's: that one can send a draft again with a third device's book, even though this
    ///   device has already corrected it (B366). The exact bytes are looked for under that name in this device's versions
    ///   after the fork. A match counts the correction as unsent, as in FU20, without saying that either book was made from
    ///   the other. A version before the fork proves nothing: that wording, too, can have been put back on purpose.
    /// - Else neither did, or a version that would tell can't be read. Then each was written apart (B369).
    ///
    /// Somebody can also have put back the words of before the fork, as Undo Cleanup does. FU20 takes those for words left
    /// alone, so that a third device would bring back the ones they replaced. Their history tells: by the first rule where the
    /// replaced ones are here, and by the second where they were put back. If the other device has those very words as well,
    /// no file differs that could go up from here. The pointer then names the replaced ones as though they still waited, and
    /// the next version says that they are older (`StoreBackup.back`).
    /// - Parameter pointer: `old`, as FU20 left it.
    /// - Returns: The files that were written apart, and whose words here went up already. Whatever goes of them is kept. Words
    ///   still to go up aren't among them, since they stay.
    private func countCorrectionsAsUnsent(
        in pointer: inout StorePointer, from old: StorePointer, at package: URL, since fork: Fork?, wonBy manifest: StoreManifest
    ) async throws -> Set<String> {
        // What both devices have seen. Whoever made an ordinary next version had seen all that this device had.
        let seen = fork.map { [$0.name].compactMap(\.self) + ($0.base?.madeFrom ?? []) } ?? old.versionsSoFar
        var present: Set<String>?, read: [String: [StoreManifest.File]] = [:], apart: Set<String> = []
        /// The first file at `path` in the versions `names` whose digest `isWanted`. Only the manifests are read, one at a
        /// time, and only until it is found.
        func find(at path: String, in names: [String], where isWanted: (_ sha256: String) -> Bool) async throws -> StoreManifest.File? {
            for name in names {
                if read[name] == nil {
                    if present == nil { present = Set(try folder.access.list(folder.bookFolder(old.bookID)).map(\.name)) }
                    let version = present?.contains(name) == true ? try await readableManifest(named: name, of: old.bookID) : nil
                    read[name] = version?.files.filter { StorePointer.correctableFiles.contains($0.path) } ?? []
                }
                if let file = read[name]?.first(where: { $0.path == path && isWanted($0.sha256) }) { return file }
            }
            return nil
        }
        for path in StorePointer.correctableFiles {
            guard let here = old.files.first(where: { $0.path == path }) else { continue }
            let own = old.carriedFrom?[path]
            // Words that wait to go up with another device's book aren't those the pointer lists.
            let waiting = own.flatMap { $0.sha256 == here.sha256 ? nil : $0 }
            let common = Set(seen + [StoreManifest.beginning] + (fork?.base?.carriedFrom?[path]?.versions ?? []))
            /// Those of a history's versions that only its own device had seen.
            func unshared(_ versions: [String]?) -> [String] { Array((versions ?? []).prefix { !common.contains($0) }) }
            /// Notes `words` and where they came from in the pointer, for the next version to say.
            func note(_ words: StoreManifest.CarriedFile) {
                pointer.carriedFrom = (pointer.carriedFrom ?? [:]).merging([path: words]) { _, new in new }
            }

            let drafts = unshared(own?.versions ?? old.madeFrom)
            let isChanged = here.sha256 != fork?.base?.files.first { $0.path == path }?.sha256
            guard waiting != nil || (fork != nil && (isChanged || !drafts.isEmpty)) else { continue }
            // The words' history from here on: the version that had them, and those they went on from.
            let history = waiting ?? .init(sha256: here.sha256, versions: Array(([old.manifest] + drafts).prefix(StoreManifest.mostVersionsNamed)))
            let theirs = manifest.files.first { $0.path == path }, entry = pointer.files.firstIndex { $0.path == path }
            /// The version of this device's that the other's words went on from, if it held the words of `history`.
            func lastSeen() async throws -> StoreManifest.File? {
                let known = Set(old.versionsSoFar + history.versions)
                let last = unshared(manifest.carriedFrom?[path]?.versions ?? manifest.madeFrom).first(where: known.contains)
                return try await find(at: path, in: [last].compactMap(\.self)) { $0 == history.sha256 }
            }
            guard let entry, waiting != nil || pointer.files[entry].sha256 == here.sha256 else {
                if let entry, try await lastSeen() != nil {
                    // The other device put its words back over the ones here.
                    pointer.files[entry] = here
                } else {
                    // FU20 has already set this file aside to send with the new book.
                    note(history)
                }
                continue
            }
            if theirs?.sha256 == here.sha256 {
                let told = manifest.carriedFrom?[path]?.versions ?? [], untold = drafts.filter { !told.contains($0) }
                if waiting == nil, here.onThisDevice, let replaced = try await find(at: path, in: untold, where: { $0 != here.sha256 }) {
                    // They were put back here over others. With no time, the next backup looks at them.
                    pointer.files[entry].modified = 0
                    note(.init(sha256: replaced.sha256, versions: history.versions))
                }
                continue
            }
            if let theirs {
                // The very words that wait here, from a device that had them too. The plan finds them in place.
                if theirs.sha256 == waiting?.sha256, try Self.localFile(at: path, in: package) == .holding(sha256: theirs.sha256) { continue }
                if let draft = try await lastSeen() {
                    // The correction takes the place of a draft that waits here, unless that has been changed again.
                    if waiting != nil { pointer.files[entry] = draft.pointerEntry(here: true) }
                    continue
                }
                if here.onThisDevice, try await find(at: path, in: drafts, where: { $0 == theirs.sha256 }) != nil {
                    pointer.files[entry] = theirs.pointerEntry(here: true)
                    note(history)
                    continue
                }
            }
            if waiting == nil, isChanged { apart.insert(path) }
        }
        return apart
    }

    /// Of the picture descriptions and the transcript in the version `pointer` names, which this device made, those that
    /// TextMouth 0.6.17 or earlier can have passed over on the way to `manifest` (B369). It keeps words of its own that it
    /// hadn't sent yet, drops the ones that come without a copy, and says neither. Only the version right after this
    /// device's can have done so to its words, since whoever went on from that one had it before them. Words that an older
    /// TextMouth's version had already aren't among them: it knew those, and changed them on purpose. What can't be read
    /// tells nothing, and a copy too many is better than one too few.
    private func wordsPassedOver(from pointer: StorePointer, to manifest: StoreManifest) async throws -> Set<String> {
        guard pointer.madeHere == true else { return [] }
        /// The paths of those of `words` that `version` hasn't got.
        func missing(_ words: [StorePointer.File], in version: StoreManifest) -> Set<String> {
            Set(words.filter { word in !version.files.contains { $0.path == word.path && $0.sha256 == word.sha256 } }.map(\.path))
        }
        let going = missing(pointer.files.filter { StorePointer.correctableFiles.contains($0.path) }, in: manifest)
        guard !going.isEmpty else { return [] }
        var next: StoreManifest? = manifest
        if let line = manifest.madeFrom, let index = line.firstIndex(of: pointer.manifest), index > 0 {
            next = try await readableManifests(named: [line[index - 1]], of: pointer.bookID).first
        }
        guard next?.carriedFrom == nil else { return [] }
        // Back to the version that brought each of them.
        var passedOver: Set<String> = [], words = pointer.files.filter { going.contains($0.path) }
        for name in pointer.madeFrom ?? [] where !words.isEmpty {
            guard let version = try await readableManifests(named: [name], of: pointer.bookID).first else { break }
            passedOver.formUnion(missing(words, in: version))
            words.removeAll { version.carriedFrom == nil || passedOver.contains($0.path) }
        }
        return passedOver.union(words.map(\.path))
    }

    /// Those of the versions `names` of the book `bookID` that can be read. One that is damaged, that a later TextMouth
    /// wrote, or that isn't in the folder, may never be, and the book isn't to wait for it for ever.
    private func readableManifests(named names: [String], of bookID: UUID) async throws -> [StoreManifest] {
        let present = Set(try folder.access.list(folder.bookFolder(bookID)).map(\.name))
        var manifests: [StoreManifest] = []
        for name in names where present.contains(name) {
            if let manifest = try await readableManifest(named: name, of: bookID) { manifests.append(manifest) }
        }
        return manifests
    }

    /// The version `name` of the book `bookID`, which is in the folder, or nil where it is damaged or a later TextMouth's.
    private func readableManifest(named name: String, of bookID: UUID) async throws -> StoreManifest? {
        do {
            return try await storedManifest(named: name, of: bookID)
        } catch SyncProblem.damaged, SyncProblem.laterVersion { return nil }
    }

    /// Where `manifest` was made with the version `pointer` names seen, but its book's file without it
    /// (`StoreManifest.madeWithout`), the SHA-256 of each of the book's own files in the newest version that both files go
    /// back to, as `beforeFork` gives them for a fork (FU104). Nil for any other version.
    private func filesBeforeSetAside(by manifest: StoreManifest, from pointer: StorePointer) async throws -> Set<String>? {
        guard manifest.madeWithout?.contains(pointer.manifest) == true else { return nil }
        // Where it can't be read, one file too many is kept rather than one too few.
        return try await bookFiles(ofVersions: [manifest.newestSeen(from: pointer.manifest)].compactMap(\.self), of: pointer.bookID)
    }

    /// The SHA-256 of each of the book's own files in those of `versions` of the book `bookID` that can be read.
    private func bookFiles(ofVersions versions: [String], of bookID: UUID) async throws -> Set<String> {
        Set(try await readableManifests(named: versions, of: bookID).flatMap(\.files).lazy.filter(\.isBookFile).map(\.sha256))
    }

    /// Those of the book's own files that `pointer` lists as here, and that the package at `package` lacks or holds with
    /// other bytes: changed on this device. One with the size and the time it is listed with isn't read.
    static func changedBookFiles(_ pointer: StorePointer, in package: URL) throws -> [StorePointer.File] {
        try pointer.files.filter { file in
            guard file.role == "content", file.onThisDevice,
                  !StoreBackup.isAsRecorded(package.appendingPathComponent(file.path), by: file) else { return false }
            return try localFile(at: file.path, in: package) != .holding(sha256: file.sha256)
        }
    }

    /// `pointer` once it says what the package at `package` holds, where TextMouth was stopped between two steps and it
    /// doesn't yet (B236). Without this, what TextMouth itself put there would pass for a change that a person made.
    ///
    /// - A file of another device's version that came in and isn't listed yet is known by its bytes. Any other bytes
    ///   there are a person's.
    /// - A version made here that was recorded counts once `manifestName`, the version to take, is that one or was made
    ///   from it: then it was recorded for certain, and what the package holds is that version or was changed since. In
    ///   any other case it may never have been, and nothing changes.
    private func afterStop(_ pointer: StorePointer, in package: URL, for manifestName: String) async throws -> StorePointer {
        var pointer = pointer
        if let arrival = pointer.arriving, !arrival.files.isEmpty {
            for file in arrival.files where try Self.localFile(at: file.path, in: package) == .holding(sha256: file.sha256) {
                guard pointer.files.first(where: { $0.path == file.path })?.sha256 != file.sha256 else { continue }
                pointer.land(file)
            }
            pointer.arriving?.files = []
            try Self.write(pointer, in: package)
        }
        guard let own = pointer.recording, own.manifest != pointer.manifest else { return pointer }
        if own.manifest != manifestName {
            guard try await storedManifest(named: manifestName, of: pointer.bookID).madeFrom?.contains(own.manifest) == true else { return pointer }
        }
        guard let manifest = try await readableManifests(named: [own.manifest], of: pointer.bookID).first else { return pointer }
        // What `SyncCenter.finishUpload` was about to do. No file has a time, so the next backup reads each.
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
        let result = StoreBackupResult(manifestName: own.manifest, manifest: manifest, bytesCopied: 0, uploadNames: [], modified: [:])
        if own.isReplaced == true {
            try backup.handOn(result, bookID: pointer.bookID, to: package)
        } else {
            try backup.markUploaded(package: package, bookID: pointer.bookID, result: result)
        }
        return Self.pointer(in: package) ?? pointer
    }

    /// `pointer` as it was before an update that was stopped, or put off, brought some of the book's own files under new
    /// names, where a file that the book had before is changed here. With both, the package would hold two books, of which
    /// only one opens. So what came goes again, and the two versions meet as though none of it had come
    /// (`StoreUpdatePlan.withoutRivals`).
    /// - Throws: `UpdateDeferred` while the book is in use.
    private func takingBackLanded(
        _ pointer: StorePointer, in package: URL, mayReplace: @Sendable () async -> Bool
    ) async throws -> StorePointer {
        guard let names = pointer.arriving?.landed else { return pointer }
        let landed = pointer.files.filter { names.contains($0.path) }
        var before = pointer
        before.files.removeAll(where: landed.contains)
        guard try !Self.changedBookFiles(before, in: package).isEmpty else { return pointer }
        guard await mayReplace() else { throw UpdateDeferred() }
        try Self.requirePackage(package, holding: pointer)
        // They are to come once more. So those that a stop leaves here are found again (`afterStop`).
        before.arriving?.files = landed
        before.arriving?.landed = nil
        try Self.write(before, in: package)
        for file in landed {
            let date = Self.modified(package.appendingPathComponent(file.path))
            guard try Self.localFile(at: file.path, in: package) == .holding(sha256: file.sha256) else { continue }
            try remove(file.path, dated: date, of: pointer.manifest, from: package)
        }
        return before
    }

    /// Makes the package at `package` the book `bookID`'s, which uses it too, where its pointer names a book that has left it
    /// (B328). The sync goes by the pointer, so it passed by the book that stayed. The pointer then names the version of
    /// `bookID` that the package holds: the `newest` where that is `held` too, as this device made it, else the one that its
    /// files tell (`versionHere`). From there an update brings the newest, as for any book.
    ///
    /// The pointer is written last, and no file changes. After a stop it still names the former book, and the next sync
    /// begins again.
    ///
    /// The package can hold more than that version: what was done in it since went up as the former book's, if at all.
    /// - A file with other bytes counts as changed here. It gets no time, so the next backup reads it and sends it.
    /// - A file that is gone counts as away, and a download brings it back. Another device's version of the former book can
    ///   have taken it, while this book has it there still. But an audio edit or a conversion is for every book of the
    ///   package, and gives the new file the old one's name with another extension: the old one was replaced.
    /// - One of the book's own files that is changed or replaced can be one that another device gave the former book. Unless
    ///   that was surely done here (`isChangeMadeHere`), the book goes on without any of its versions so far: each device
    ///   that holds one keeps its files beside the new ones, and says so (FU104). So does this one, with those that the
    ///   newest version has, since all the others may have the book away.
    /// - Parameter held: the version that this device counts as held, or nil where nothing vouches for it, as after Stop
    ///   Syncing.
    /// - Throws: `UpdateDeferred` while a file is away that only the former book's folder has, which a download brings by the
    ///   pointer as it is, and while a file to keep may not be fetched.
    func handOver(
        _ package: URL, to bookID: UUID, holding held: String?, newest: String,
        mayFetch: @Sendable (_ bytes: Int64) -> Bool = { _ in true }, mayReplace: @Sendable () async -> Bool = { true }
    ) async throws {
        // Only the former book's copy can tell what a power cut left of a file from a change (B174).
        try await restoreRemnants(in: package, mayFetch: mayFetch, mayReplace: mayReplace)
        guard let former = Self.pointer(in: package) else { throw PackageGone() }
        let known = former.files.dictionaryKeepingFirst { ($0.path, $0) }
        let version = try await held == newest ? newest
            : versionHere(of: bookID, newest: newest, holding: Self.marksHere(in: package, listed: known), isListed: true)
        let (manifest, unheld) = try await storedManifest(named: version, of: bookID).split(forVolumeOf: package, holding: former)
        let digests = manifest.files.dictionaryKeepingFirst { ($0.path, $0.sha256) }
        guard former.files.allSatisfy({ $0.onThisDevice || !$0.travels || $0.sha256 == digests[$0.path] }) else { throw UpdateDeferred() }

        /// What an edited or converted track keeps of its path; nil for a file that is no audio.
        func track(_ path: String) -> String? {
            let path = path as NSString
            return BookFormat.audio.fileExtensions.contains(path.pathExtension.lowercased()) ? path.deletingPathExtension : nil
        }
        let newTracks = Dictionary(
            former.files.filter { digests[$0.path] == nil }.compactMap { file in track(file.path).map { ($0, file.path) } },
            uniquingKeysWith: min
        )
        var deleted = former.deleted ?? [:]
        for file in manifest.files where known[file.path] == nil && Self.isGone(file.path, in: package) {
            deleted[file.path] = track(file.path).flatMap { newTracks[$0] }
        }
        let files = manifest.files.map { file in
            if let known = known[file.path], known.sha256 == file.sha256 {
                return file.pointerEntry(here: known.onThisDevice, modified: known.modified)
            }
            return file.pointerEntry(here: !file.travels || deleted[file.path] != nil || !Self.isGone(file.path, in: package))
        }
        var pointer = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: bookID, manifest: version, uploaded: version,
            files: files, deleted: deleted, madeFrom: manifest.madeFrom, madeWithout: manifest.madeWithout,
            carriedFrom: manifest.carriedFrom,
            // Who made that version isn't known here, and a kept copy too many is better than one too few (B161).
            madeHere: true, unheld: unheld.isEmpty ? nil : unheld
        )
        let changed = try Self.changedBookFiles(pointer, in: package)
        if !changed.isEmpty, try await !isChangeMadeHere(to: manifest, in: former) {
            pointer.setAllVersionsAside()
            // The newest version's other files are kept by the update to it that follows.
            let latest = Set(try await storedManifest(named: newest, of: bookID).files.map(\.sha256))
            let replaced = changed.map(\.manifestEntry).filter { latest.contains($0.sha256) }
            if !replaced.isEmpty {
                guard mayFetch(replaced.reduce(0) { $0 + $1.size }) else { throw UpdateDeferred() }
                try await keepCopies(of: replaced, from: newest, of: bookID, in: package, holding: former)
                pointer.keptBothUsingOwnFile = true
            }
        }

        // A download begun while the version was read goes by the pointer as it is.
        guard await mayReplace() else { throw UpdateDeferred() }
        try Self.requirePackage(package, holding: former)
        try Self.write(pointer, in: package)
        DiagnosticLog.event(.storage, "SYNC_RUN: a package whose pointer named a book that has left it is the other book's now") // l10n: no (debug log text)
    }

    /// Writes the damaged pointer of the package at `package`, the book `bookID`'s, anew (FU80). The sync passed a book
    /// without a pointer by, so no change of it went up from here, or came in, any more.
    ///
    /// The files tell which version the package holds (`versionHere`), and the update to the `newest` goes on from that, as
    /// for any book. No file changes here. One with other bytes counts as changed on this device, and goes up. One that is
    /// gone counts as away, and is deleted nowhere, unless it is the book's own and the book's record opens a new one in its
    /// place (`StorePointer.replacedUnnoted`).
    ///
    /// Nothing tells what a changed file of the book's own was made from. So the book goes on without any of its versions so
    /// far, and each device that holds one keeps its files beside the new ones (FU104).
    /// - Throws: `UpdateDeferred` where the book came into use meanwhile, or words to keep may not be fetched.
    func mendPointer(
        in package: URL, of bookID: UUID, newest: String,
        mayFetch: @Sendable (_ bytes: Int64) -> Bool = { _ in true }, mayReplace: @Sendable () async -> Bool = { true }
    ) async throws {
        // While this can't be read, nothing can be mended, and no sync is to read the whole book in vain.
        let latest = try await storedManifest(named: newest, of: bookID), line = [newest] + (latest.madeFrom ?? [])
        // From before the files are read, so that a save made meanwhile is found.
        let dates = try StoreBackup.files(of: package).dictionaryKeepingFirst { ($0.path, Self.modified($0.url)) }
        let here = try Self.marksHere(in: package, listed: [:]), all = here.own.union(here.others)
        let version = try await versionHere(of: bookID, newest: newest, holding: here, isListed: false)
        let whole = try await storedManifest(named: version, of: bookID)
        /// The pointer for the files of `manifest`, whoever made that version (B161).
        func pointer(for manifest: StoreManifest) -> StorePointer {
            var pointer = Self.placeholderPointer(storeID: storeID, manifestName: version, manifest: manifest)
            for (index, file) in pointer.files.enumerated() {
                pointer.files[index].onThisDevice = file.role == "content" || !Self.isGone(file.path, in: package)
                // A file as this version has it has just been read. Any other gets no time of its own, so the next backup
                // reads it, but a little later one, so that what the same power cut left of it can be told from a change
                // (`StoreBackup.canBeRemnant`).
                let isWhole = !all.isDisjoint(with: StoreBackup.travelingVersion([file.manifestEntry]))
                pointer.files[index].modified = isWhole ? dates[file.path] ?? 0 : Self.modified(package.appendingPathComponent(file.path)) + 1
            }
            pointer.madeHere = true
            return pointer
        }
        let (manifest, unheld) = whole.split(forVolumeOf: package, holding: pointer(for: whole))
        var mended = pointer(for: manifest)
        mended.unheld = unheld.isEmpty ? nil : unheld
        // TextMouth can also have been stopped as files of another version came in. Each is listed as what it is, as the
        // update does itself. Else it would go up as a change made here, over the versions that followed that one.
        var strays = all.subtracting(StoreBackup.travelingVersion(whole.files))
        if !strays.isEmpty {
            var came = whole
            came.files = try await readableManifests(named: line, of: bookID).flatMap(\.files).filter { file in
                StoreBackup.travelingVersion([file]).contains { strays.remove($0) != nil }
            }
            // By the file, not its name, whose capitals that version can have changed.
            let numbers = Set(came.files.compactMap { Self.fileNumber($0.path, in: package) })
            mended.files.removeAll { Self.fileNumber($0.path, in: package).map(numbers.contains) == true }
            for file in pointer(for: came).files { mended.land(file) }
        }
        if !here.own.isSubset(of: Self.marks(mended.files.map(\.manifestEntry), own: true)) {
            mended.setAllVersionsAside()
        }
        // Nor does anything tell which words those here went on from: another device can have sent the version's meanwhile. So
        // what a person wrote in these, and those here lack, stays beside them. Nobody is told, since mostly these are the
        // very words that were corrected here (B369). Where the newest version has others, the update to it keeps those.
        for file in mended.files where StorePointer.correctableFiles.contains(file.path) && file.onThisDevice {
            guard latest.files.contains(where: { $0.path == file.path && $0.sha256 == file.sha256 }),
                  all.isDisjoint(with: StoreBackup.travelingVersion([file.manifestEntry])) else { continue }
            guard mayFetch(file.size) else { throw UpdateDeferred() }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let staged: URL
            // A damaged copy leaves nothing to keep. Waiting for a whole one, the book might never sync again.
            do { staged = try await stage(file.manifestEntry, from: folder.bookFolder(bookID)) } catch SyncProblem.damaged { continue }
            defer { try? FileManager.default.removeItem(at: staged) }
            guard Self.isPointerDamaged(in: package) else { throw UpdateDeferred() }
            let place = package.appendingPathComponent(file.path)
            // What the same power cut left of them is no other wording (B174).
            let isLeft = try StoreBackup.canBeRemnant(place, size: file.size, modified: file.modified) && StoreBackup.isRemnant(place, of: staged)
            if try !isLeft && StoreUpdatePlan.isByHand(Data(contentsOf: staged), at: file.path, missingFrom: Data(contentsOf: place)) {
                try keep(staged, digest: file.sha256, as: KeptCopyNote(path: file.path, version: version), in: package)
            }
        }
        guard await mayReplace(), Self.isPointerDamaged(in: package) else { throw UpdateDeferred() }
        try Self.write(mended, in: package, knowsDeletions: false)
        DiagnosticLog.event(.storage, "SYNC_RUN: the damaged pointer of a package was written anew from its files") // l10n: no (debug log text)
    }

    /// Whether what the package whose pointer is `former` holds of the book's own files was surely made on this device, and
    /// from the ones that `version` of the other book has. It was where the former book's version has those as well, or
    /// where this device made that version from one that has them. Who made any version before that, nothing tells.
    private func isChangeMadeHere(to version: StoreManifest, in former: StorePointer) async throws -> Bool {
        // TextMouth was stopped as another device's files came in, and some of them can be in place. Or the pointer says
        // itself that the file here wasn't made from its version's: it goes on in the place of another device's (FU104), or
        // came with the package from a book before this one, and hasn't gone up since.
        guard former.arriving == nil, !former.setsBookAside else { return false }
        let own = Self.marks(version.files, own: true)
        if Self.marks(former.files.map(\.manifestEntry), own: true) == own { return true }
        guard former.madeHere == true, let before = former.madeFrom?.first else { return false }
        return try await readableManifests(named: [before], of: former.bookID).contains { Self.marks($0.files, own: true) == own }
    }

    /// The book's own files among `files`, or the others that travel, each by its path and its bytes.
    private static func marks(_ files: [StoreManifest.File], own: Bool) -> Set<String> {
        Set(StoreBackup.travelingVersion(files.filter { $0.isBookFile == own }))
    }

    /// The traveling files of the package at `package`, by their paths and their bytes: the book's own, and the others.
    /// `listed` are the files of the package's pointer, by path. One that is as listed isn't read, and those that are away
    /// count as here.
    private static func marksHere(
        in package: URL, listed: [String: StorePointer.File]
    ) throws -> (own: Set<String>, others: Set<String>) {
        var files = listed.values.filter { !$0.onThisDevice }.map(\.manifestEntry)
        for file in try StoreBackup.files(of: package) where file.travels {
            let digest = listed[file.path].flatMap { StoreBackup.isAsRecorded(file.url, by: $0) ? $0.sha256 : nil }
            files.append(file.entry(digest: try digest ?? FileDigest.sha256(of: file.url), blob: "", size: 0))
        }
        return (marks(files, own: true), marks(files, own: false))
    }

    /// The version of the book `bookID` that a package with the files `here` holds, as they tell: the one they differ from
    /// least, first in the book's own files, then in the others that travel. Of two as near it isn't the later one, so that
    /// what that one changed still counts as another device's change. Nor is it one that lost to another device's: the
    /// device that made that has sent its files again since, and they would count as known here. Nor one made from the
    /// `newest`: TextMouth was stopped before it recorded that, and what it changed is still to be sent.
    ///
    /// The version noted as held can't decide it. One is noted, too, when it comes for a package without a pointer, and none
    /// of its files does. The older ones there would then go up over the newer.
    ///
    /// Where no pointer lists the files (`isListed`), one of them can be left from an update that was stopped: the newest
    /// version lacks it, and another has it. Taken for the newest, the package would never get the rest. So a version that
    /// has such a file comes first, and from that one the update goes on. And of two as near it is the later one, where the
    /// book's own files are those of both: a file that a power cut damaged is most likely one that has just gone up (FU80).
    private func versionHere(
        of bookID: UUID, newest: String, holding here: (own: Set<String>, others: Set<String>), isListed: Bool
    ) async throws -> String {
        // The newest first, then what it was made from, then any that lost to another device's.
        let latest = try await storedManifest(named: newest, of: bookID), line = [newest] + (latest.madeFrom ?? [])
        let files = here.own.union(here.others)
        let lacked = isListed ? [] : files.subtracting(StoreBackup.travelingVersion(latest.files))
        let stored = Set(try folder.access.list(folder.bookFolder(bookID)).map(\.name))
            .filter { $0.hasSuffix(SyncNames.manifestName(sha256: "")) }
        var nearest = (name: newest, distance: (Int.max, Int.max, Int.max))
        for name in line.filter(stored.contains) + stored.subtracting(line).sorted() {
            guard let version = try await readableManifest(named: name, of: bookID), version.madeFrom?.contains(newest) != true else { continue }
            let own = Self.marks(version.files, own: true), others = Self.marks(version.files, own: false)
            let distance = (
                lacked.isDisjoint(with: own.union(others)) ? 1 : 0,
                here.own.symmetricDifference(own).count, here.others.symmetricDifference(others).count
            )
            // As near is enough for an older version that led to the newest, but not for one that lost.
            let isNearer = line.contains(name) && (isListed || distance.1 > 0) ? distance <= nearest.distance : distance < nearest.distance
            if isNearer { nearest = (name, distance) }
            if distance.1 == 0, distance.2 == 0 { break }
        }
        return nearest.name
    }

    /// The paths of the book's own files in the package at `package`, whether or not a pointer lists them. None for a
    /// package that holds a link: none of it is ever sent, so nothing in it stands against another device's file.
    private static func contentPaths(of package: URL, source: String?) throws -> [String] {
        do {
            return try StoreBackup.files(of: package, source: source).filter { $0.role == "content" }.map(\.path)
        } catch SyncProblem.damaged { return [] }
    }

    /// Only files the manifest changes need inspection. A destructive
    /// decision needs the bytes, even for a same-size save in the same
    /// millisecond. A failed read leaves the update for a later sync, and so
    /// does a file that can't be looked at: taken for missing, a dropped one
    /// would stay, and go back to every device as one added here.
    private static func localFile(at path: String, in package: URL) throws -> StoreLocalFile {
        let url = package.appendingPathComponent(path)
        if MaintenanceFileAccess.live.isGone(url) { return .missing }
        return .holding(sha256: try FileDigest.sha256(of: url))
    }

    /// Which file of its volume `path` in `package` leads to, or nil where there is none. On a volume that ignores capitals
    /// two spellings lead to one.
    private static func fileNumber(_ path: String, in package: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: package.appendingPathComponent(path).path)
        return (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    /// Gives the file at `old` in `package` the name `new`, which differs in capitals only, and so each folder on its
    /// way. Nothing moves, and both names lead to the file throughout, so a stop part way loses nothing.
    private static func respell(_ old: String, as new: String, in package: URL) throws {
        var old = old, new = new
        while !old.isEmpty, !new.isEmpty {
            if old != new, rename(package.appendingPathComponent(old).path, package.appendingPathComponent(new).path) != 0 {
                throw POSIXError(errno: errno)
            }
            old = (old as NSString).deletingLastPathComponent
            new = (new as NSString).deletingLastPathComponent
        }
    }

    /// Whether the file at `url` can be an older download. No blob ever
    /// leaves the store, so bytes missing from it were made here and never
    /// sent. Only a protected file proves nothing that way: an older
    /// TextMouth kept it back for its password (B141).
    private func mayBeOlderDownload(_ url: URL, digest: String, in bookFolder: URL) throws -> Bool {
        if StoreBackup.isProtected(url) { return true }
        let blob = SyncNames.blobName(sha256: digest, pathExtension: url.pathExtension)
        return try folder.access.list(bookFolder).contains { $0.name == blob }
    }

    /// Retire a former source only after its replacement has landed.
    /// The checked digest tells an ordinary old edition from a local
    /// revision. An unchecked pointer could still hide a revision even
    /// when the file agrees with its digest (B141).
    private func retireSource(
        _ source: String?, of pointer: StorePointer, in package: URL, replacedBy manifest: StoreManifest
    ) throws -> String? {
        guard let source, let name = manifest.contentPath,
              let new = manifest.files.first(where: { $0.path == name }),
              try Self.localFile(at: name, in: package) == .holding(sha256: new.sha256) else { return nil }
        let old = package.appendingPathComponent(source), date = Self.modified(old)
        guard case .holding(let digest) = try Self.localFile(at: source, in: package) else { return source }
        let checked = pointer.files.first { $0.path == source && $0.isCacheNamedSource }
        if digest != checked?.sha256, digest != new.sha256 {
            try keep(old, digest: digest, as: KeptCopyNote(path: source, version: pointer.manifest), in: package)
        }
        guard try FileDigest.sha256(of: old) == digest else { throw UpdateDeferred() }
        try remove(source, dated: date, of: pointer.manifest, from: package)
        return source
    }

    /// Moves the checked file `staged` in as `file`, as `moveIn` does, over the one there.
    ///
    /// Any program can save over that one until the very moment it goes (B350). So the two are exchanged in one step, and
    /// only then does the date of the old one, which has a private name by now, say whether it may go. One that was saved
    /// meanwhile gets its place back, and the update waits.
    /// - Parameters:
    ///   - date: the old file's date from before its bytes were read for the plan; nil where that asks for none.
    ///   - version: the version that the package holds.
    /// - Returns: The new file's date from before it had its place, so that the next backup finds a save that comes later.
    private func install(
        _ staged: URL, as file: StoreManifest.File, over date: Int64?, of version: String, in package: URL
    ) throws -> Int64 {
        let place = package.appendingPathComponent(file.path)
        // Nothing takes the place of a locked file, and `moveIn` says so. Where a volume can't exchange files, the new one
        // takes the other's place unasked, as it always did.
        guard let date, try Self.localDestination(file.path, in: package).file != nil,
              !SavedFile.isLocked(place), SavedFile.canSwapItems(at: place) else {
            try Self.moveIn(staged, to: file.path, in: package)
            return Self.modified(place)
        }
        try SavedFile.flushAllToDisk(at: staged)
        let beside = try Self.readied(staged, for: place), arrived = Self.modified(beside)
        reached(.lookedAt, place)
        if let failure = SavedFile.swapItems(beside, place) {
            try? FileManager.default.removeItem(at: beside)
            // The next update finds out what became of a file that is gone.
            throw failure == ENOENT ? UpdateDeferred() as Error : POSIXError(errno: failure)
        }
        reached(.setAside, place)
        guard Self.modified(beside) == date else { try putBack(beside, to: file.path, of: version, for: file.sha256, in: package) }
        try FileManager.default.removeItem(at: beside)
        return arrived
    }

    /// Removes the file at `path` from `package`, unless another program has saved it since its date was `date` (B350): as in
    /// `install`, it is looked at once more when it has a private name.
    private func remove(_ path: String, dated date: Int64?, of version: String, from package: URL) throws {
        let place = package.appendingPathComponent(path)
        let beside = place.deletingLastPathComponent().appendingPathComponent(SavedFile.temporaryName())
        reached(.lookedAt, place)
        try FileManager.default.moveItem(at: place, to: beside)
        reached(.setAside, place)
        guard date == nil || Self.modified(beside) == date else { try putBack(beside, to: path, of: version, in: package) }
        // The sound's own date says nothing about a history written by
        // an older app since the plan. Fail closed even on a read error.
        if AudioEditPackage.isEditSound(path) {
            let now = try? AudioEditSetAside.References(in: package)
            guard now?.permitsSyncRemoval(of: path, in: package, retiring: beside) == true,
                  now?.stillCurrent(in: package) == true else {
                try putBack(beside, to: path, of: version, in: package)
            }
        }
        try FileManager.default.removeItem(at: beside)
    }

    /// Gives the file at `beside`, which another program saved just before it got that private name, its place at `path` back,
    /// and puts the update off. If someone has saved there again, one of the two has the place, and the other becomes a kept
    /// copy.
    /// - Parameter digest: the SHA-256 of the new file, where that has taken the place.
    private func putBack(_ beside: URL, to path: String, of version: String, for digest: String? = nil, in package: URL) throws -> Never {
        let place = package.appendingPathComponent(path)
        reached(.puttingBack, place)
        // This replaces nothing.
        if (try? FileManager.default.moveItem(at: beside, to: place)) != nil { throw UpdateDeferred() }
        if digest != nil { _ = SavedFile.swapItems(beside, place) }
        // The private name is now that of the new file, which the store has too, or of one of the two saves.
        let found = try FileDigest.sha256(of: beside)
        if found != digest { try keep(beside, digest: found, as: KeptCopyNote(path: path, version: version), in: package) }
        try FileManager.default.removeItem(at: beside)
        throw UpdateDeferred()
    }

    /// Brings the book at `package`, which this device holds in whole or in part, to the version the
    /// manifest `manifestName` describes (B37), as `StoreUpdatePlan` says. Only the files that differ are
    /// fetched.
    ///
    /// The pointer is the common ground: it names the version the files came from, a recorded one, with each
    /// file's digest and the time it had then (`StoreBackup.back(up:)` moves it only once a copy is recorded).
    /// A file that is not as the pointer says is this device's own change, and is kept; any other file that
    /// differs from the new version takes it. This holds whatever the baseline says this device holds: a
    /// library restored from a backup knows none, and its files are the version its pointers name.
    ///
    /// Every blob is fetched into `Staging/` and checked first; nothing in the package changes until all of
    /// them are here. Then the files move in, each named by its new digest in the pointer as it lands, the
    /// dropped ones go, and the pointer is written last naming the new manifest. A stop in between leaves a
    /// pointer that still names the old manifest and says what each file holds, so the next call goes on
    /// from there, whichever version it brings; the pointer never names a version the package does not hold.
    /// Only where the book was changed here since does it begin again (`takingBackLanded`).
    ///
    /// - Parameters:
    ///   - takesDerivedText: true for an audiobook, whose index comes with its files; false for a text
    ///     book, which this device reads again from its own old text.
    ///   - changesKind: whether the version is of the other kind, text or audio, than the book's row (B250).
    ///   - openedByOthers: the names in the package of the files, or folders of tracks, that its other books open. One that
    ///     this version has nothing at stays, for the version tells only of its own book (B342). While it is away the update
    ///     waits, since only the pointer as it is can bring it back.
    ///   - mayFetch: asked with the bytes to fetch, when there are any, and before with those of each doubtful file
    ///     (`restoreRemnants`); false defers the update.
    ///   - mayReplace: asked last, once every blob is here and before anything in the package changes, since a
    ///     person may have opened the book, or begun to download it, while the manifest and the files arrived
    ///     (`SyncLibraryHost.isBookBusyForSync`); false leaves the package as it was and defers the update.
    ///
    /// Where another device made its version without the one this device holds, or with a change here not sent yet, the
    /// two are both kept (`StoreUpdateOutcome.keptBothFiles`, B161, B369). So they are where it made its version with this
    /// one seen, but went on with a file of its own that it had changed before (FU104).
    /// - Throws: `SyncProblem.notASyncFolder` for a package with no pointer (a copy this store does not
    ///   track), `.anotherStore`, `.offline`, `.notDownloaded`, `.folderBusy`, `.damaged`, `.laterVersion`, or `UpdateDeferred`.
    func update(
        package: URL, to manifestName: String, takesDerivedText: Bool, changesKind: Bool = false,
        source: String? = nil, openedByOthers: [String] = [],
        mayFetch: @Sendable (_ bytes: Int64) -> Bool = { _ in true },
        mayReplace: @Sendable () async -> Bool = { true }
    ) async throws -> StoreUpdateOutcome {
        guard var pointer = Self.pointer(in: package) else { throw SyncProblem.notASyncFolder }
        if pointer.storeID != storeID { throw SyncProblem.anotherStore }
        pointer = try await afterStop(learningFiles(of: pointer, in: package), in: package, for: manifestName)
        pointer = try await takingBackLanded(pointer, in: package, mayReplace: mayReplace)
        // The package is this version already: a placeholder made for it, an update that ended before its key
        // landed, or a book of a library restored from a backup, which knows no version of its books and is asked
        // about every one. Nothing is read, since reading a manifest can download it.
        // An old pointer can name this very manifest without its bytes.
        if pointer.manifest == manifestName, !pointer.needsSourceCheck(in: package, source: source) {
            let name = pointer.nameMissed(by: source, in: package)
            let isTurned = changesKind && StoreBackup.isTurned(package, holding: pointer, isAudio: takesDerivedText, source: source)
            // The final pointer can be on disk before the host has announced the kept copy (FU109).
            return StoreUpdateOutcome(
                contentPath: name, changedContent: name != nil || isTurned,
                keptBothFiles: pointer.keptBothUsingOwnFile != nil, usesOwnFile: pointer.keptBothUsingOwnFile == true,
                earlierReadingChange: pointer.readingFilesChanged == true
            )
        }
        let original = source ?? StoredBookRecord.sourceName(in: package)
        let incoming = try await readManifest(named: manifestName, for: pointer, in: package, source: original)
        let manifest = incoming.manifest
        var outcome = StoreUpdateOutcome()
        // Only a bare placeholder has no earlier paths to reconcile.
        // A stopped first fetch can have installed its first file before
        // recording it, leaving every entry marked away.
        if pointer.files.isEmpty {
            // A version with none of the book's own files deletes none (`readManifest`). Here only the version the
            // placeholder was made for tells which they are, and the pointer is about to forget it (B38).
            var own: [StoreManifest.File] = []
            if manifest.contentPath == nil, pointer.manifest != manifestName {
                own = try await readManifest(named: pointer.manifest, for: pointer, in: package, source: original)
                    .manifest.files.filter(\.isBookFile)
            }
            // A download begun while the manifest was read owns the pointer now.
            guard await mayReplace() else { throw UpdateDeferred() }
            try Self.requirePackage(package, holding: pointer)
            pointer.manifest = manifestName
            pointer.uploaded = nil
            pointer.keptBothUsingOwnFile = nil
            pointer.readingFilesChanged = nil
            pointer.files = own.map { $0.pointerEntry(here: false) }
            pointer.madeFrom = manifest.madeFrom
            pointer.madeWithout = manifest.madeWithout
            pointer.carriedFrom = manifest.carriedFrom
            pointer.madeHere = nil
            try Self.write(pointer, in: package)
            outcome.contentPath = manifest.nameToOpen(in: package)
            outcome.changedContent = true
            return outcome
        }

        let names = Set(manifest.files.map { PackageFileNames.topLevelName($0.path) })
        let left = openedByOthers.filter { other in !names.contains { PackageFileNames.isSource($0, of: other) } }
        /// Whether the file at `path` is one that another book of the package opens and that this version has nothing for.
        func isLeft(_ path: String) -> Bool {
            left.contains { PackageFileNames.isSource(PackageFileNames.topLevelName(path), of: $0) }
        }
        guard !pointer.files.contains(where: { !$0.onThisDevice && isLeft($0.path) }) else { throw UpdateDeferred() }

        let fork = try await beforeFork(to: manifest, named: manifestName, from: pointer)
        let setAside = try await filesBeforeSetAside(by: manifest, from: pointer)
        let shared = fork?.files ?? setAside
        // Until this device's own file has gone up, each version that comes has the other device's again. It was kept and
        // told of with the first.
        let told = pointer.setsBookAside ? try await bookFiles(ofVersions: [pointer.manifest], of: pointer.bookID) : []
        let unclear = try await wordsPassedOver(from: pointer, to: manifest)
        // What a power cut left of a file is no change made here (B174).
        try await restoreRemnants(in: package, mayFetch: mayFetch, mayReplace: mayReplace)
        pointer = Self.pointer(in: package) ?? pointer
        // What counts as unsent does so for this version alone. If the update is put off or stopped, another version can
        // come first, made with all of it seen. So the package's own pointer says what was sent until the last write.
        let stored = pointer
        /// Whether this is a talking book, whose manifest.json gives each section's times in the tracks (DR30).
        let hasSections = DatalessFiles.withoutDownloading {
            original.flatMap { AudioManifest.read(inAudioFolder: package.appendingPathComponent($0)) }?.manifest.segments?.isEmpty == false
        }
        /// The new version's file of the book, where the one here went on from it (B370).
        var earlier: StoreManifest.File?
        if let fork, var base = fork.base {
            earlier = try await earlierBook(in: manifest, from: stored, since: fork)
            // Where one of the two files went on from the other, both devices began with that other one, not with `base`'s.
            let began = earlier != nil ? manifest : manifest.bookLine.contains(stored.manifest) ? stored.contents : base
            base.files = base.files.filter { !$0.isBookFile } + began.files.filter(\.isBookFile)
            pointer = stored.countingAsUnsent(since: base, wonBy: manifest, hasSections: hasSections)
        }
        let apart = try await countCorrectionsAsUnsent(in: &pointer, from: stored, at: package, since: fork, wonBy: manifest)

        /// Each file's date from before its bytes were read for the plan: a
        /// save made meanwhile leaves a later one for the next backup to find.
        var seen: [String: Int64] = [:]
        let bookFolder = folder.bookFolder(pointer.bookID)
        /// Repeated after the fetch because another writer can save a
        /// file while its replacement or another track is in transit.
        func currentPlan() throws -> StoreUpdatePlan {
            /// What each file was found to be: its bytes are read once, however many of the plan's rules ask.
            var looked: [String: StoreLocalFile] = [:]
            var plan = try StoreUpdatePlan.make(
                from: pointer, to: manifest, takesDerivedText: takesDerivedText, changesKind: changesKind, source: original,
                mayBeOlder: { path, digest in
                    try mayBeOlderDownload(package.appendingPathComponent(path), digest: digest, in: bookFolder)
                },
                fileNumber: { Self.fileNumber($0, in: package) },
                shared: shared, told: told, apart: apart, unclear: unclear,
                sectionsChanged: hasSections ? Set(try Self.changedBookFiles(pointer, in: package).map(\.path)) : [],
                added: { try Self.contentPaths(of: package, source: original) }
            ) { path in
                if let found = looked[path] { return found }
                let url = package.appendingPathComponent(path)
                seen[path] = Self.modified(url)
                var found = try Self.localFile(at: path, in: package)
                if let known = pointer.files.first(where: { $0.path == path }), StoreBackup.isEmptied(url, size: known.size) {
                    // One that a power cut emptied stands for the file it was, and goes with it (B174). It gets no date, so
                    // the next backup finds it where it stays.
                    seen[path] = nil
                    found = .holding(sha256: known.sha256)
                }
                looked[path] = found
                return found
            }
            // An earlier file of the book is passed over without a word, but not without a copy.
            plan.keepIncoming += incoming.conflicts + [earlier].compactMap(\.self)
            plan.remove.removeAll(where: isLeft)
            // Of a file to keep that a power cut emptied (B174), the store still has the bytes.
            if shared != nil {
                for known in pointer.files where plan.keepLocal[known.path] == known.sha256
                    && StoreBackup.isEmptied(package.appendingPathComponent(known.path), size: known.size) {
                    plan.keepLocal[known.path] = nil
                    plan.keepIncoming.append(known.manifestEntry)
                }
            }
            return plan
        }
        /// Puts the update off when the file at `path` was saved again since its bytes were read for the plan (B263): by an
        /// editor that opened after `mayReplace` was asked, or on the Mac by any program. The next update finds the save.
        func requireUnchanged(_ path: String) throws {
            if let date = seen[path], date != Self.modified(package.appendingPathComponent(path)) { throw UpdateDeferred() }
        }
        var plan = try currentPlan()
        if !plan.fetch.isEmpty || !plan.keepIncoming.isEmpty, !mayFetch(plan.bytesToFetch) { throw UpdateDeferred() }

        // Every blob first, so a fetch that fails leaves the book exactly as it was.
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var staged: [(file: StoreManifest.File, url: URL)] = []
        // Also clean up if a pointer write fails between two files.
        defer {
            for item in staged { try? FileManager.default.removeItem(at: item.url) }
        }
        // A damaged text or index is left out, as `fetch` leaves it (B275).
        var damaged: [StoreManifest.File] = []
        for file in plan.fetch {
            try Task.checkCancellation()
            if let url = try await stageUnlessDamagedReading(file, from: bookFolder) {
                staged.append((file, url))
            } else {
                damaged.append(file)
            }
        }
        let arriving = staged
        for file in plan.keepIncoming {
            try Task.checkCancellation()
            staged.append((file, try await stage(file, from: bookFolder)))
        }
        guard await mayReplace() else { throw UpdateDeferred() }
        let writer = try Self.lockAudio(in: package, changing: arriving.map(\.file.path) + plan.remove)
        defer { if let writer { close(writer) } }
        try Self.requirePackage(package, holding: stored)
        guard try currentPlan() == plan else { throw UpdateDeferred() }

        // Of words written apart, both are at hand now: those here in the package, unless only the sync folder had them.
        let toKeep = staged.dropFirst(arriving.count)
        plan.keepWords { path, words in
            let here = package.appendingPathComponent(path)
            let going = toKeep.first { $0.file.path == path }?.url ?? here
            let staying = words == .incoming ? here : arriving.first { $0.file.path == path }?.url
            guard let bytes = try? Data(contentsOf: going) else { return true }
            return StoreUpdatePlan.isByHand(bytes, at: path, missingFrom: staying.flatMap { try? Data(contentsOf: $0) })
        }
        // Preserve every disputed revision before the first install or
        // pointer write. A failed copy is safe to retry by its digest.
        for item in toKeep where plan.keepIncoming.contains(item.file) {
            // One that this device made and freed comes back from the version it holds.
            let isOwn = stored.files.contains { $0.path == item.file.path && $0.sha256 == item.file.sha256 }
            let version = isOwn ? pointer.manifest : manifestName
            try keep(item.url, digest: item.file.sha256, as: KeptCopyNote(path: item.file.path, version: version), in: package)
        }
        for (path, digest) in plan.keepLocal {
            try keep(package.appendingPathComponent(path), digest: digest, as: KeptCopyNote(path: path, version: pointer.manifest), in: package)
        }

        for (old, new) in plan.respelled { try Self.respell(old, as: new, in: package) }
        // All of them before the first one changes: reading the others, and keeping copies, can have taken a while.
        for path in arriving.map(\.file.path) + plan.remove { try requireUnchanged(path) }

        // The files move in one at a time, the pointer following each: a stop between two leaves a pointer that
        // says what every file holds, so a file that came in is never taken for this device's own change by the
        // next update, which may bring yet another version. The pointer names the old manifest until the end. It says
        // first which files come, for a stop between a file and the pointer that follows it (B236).
        var following = stored.renaming(plan.respelled)
        let keepsBothFiles = plan.keepsBothFiles || pointer.arriving?.keptBothFiles == true
        // It says so of the text as well. A file in place by the time of a stop is no change to the next update, and the
        // book went on without its new picture descriptions (FU109).
        outcome.changedPaths = plan.fetch.map(\.path) + plan.remove
        outcome.earlierReadingChange = pointer.arriving != nil && pointer.readingFilesChanged == true
        following.readingFilesChanged = outcome.changedReadingFiles || outcome.earlierReadingChange ? true : nil
        if !outcome.changedPaths.isEmpty || keepsBothFiles {
            following.arriving = StorePointer.Arrival(
                files: arriving.map { $0.file.pointerEntry(here: true) }, keptBothFiles: keepsBothFiles ? true : nil,
                landed: following.arriving?.landed
            )
            try Self.write(following, in: package)
        }
        var here = plan.present.map { $0.pointerEntry(here: true, modified: seen[$0.path] ?? 0) }
        for item in arriving {
            try requireUnchanged(item.file.path)
            let arrived = try install(item.url, as: item.file, over: seen[item.file.path], of: pointer.manifest, in: package)
            let entry = item.file.pointerEntry(here: true, modified: arrived)
            here.append(entry)
            following.land(entry)
            try Self.write(following, in: package)
        }
        // Then the dropped ones go, and the pointer names the new version last.
        // Keep the old manifest on failure so a leftover file cannot
        // look like a new local addition on the next backup.
        // Finish every history change first. Under the same lock as a
        // Put Back, ask the histories that actually stayed, including
        // this device's unreadable copies, about each sound (FU108).
        let sounds = plan.remove.filter(AudioEditPackage.isEditSound)
        for path in plan.remove where !AudioEditPackage.isEditSound(path) {
            try requireUnchanged(path)
            try remove(path, dated: seen[path], of: pointer.manifest, from: package)
        }
        if !sounds.isEmpty {
            let references = try AudioEditSetAside.References(in: package)
            let held = Set(sounds.filter { !references.permitsSyncRemoval(of: $0, in: package) })
            for path in sounds where !held.contains(path) {
                try requireUnchanged(path)
                try remove(path, dated: seen[path], of: pointer.manifest, from: package)
            }
            if !held.isEmpty {
                plan.keptLocalChanges = true
                outcome.changedPaths.removeAll(where: held.contains)
            }
        }
        try Self.removeIndex(damaged: damaged, in: package)
        let retired = try retireSource(plan.replacedSource, of: pointer, in: package, replacedBy: manifest)
        // No words of this device wait where others have just come in: somebody had put back the ones they went on from.
        for path in arriving.map(\.file.path) + plan.present.map(\.path) { pointer.carriedFrom?[path] = nil }
        pointer.carriedFrom = pointer.carryingFiles(into: manifest, writtenBeforeTaking: plan.writtenBeforeTaking)
        pointer.files = (plan.entries + here).sortedStably { $0.path < $1.path }
        if let retired { pointer.files.removeAll { $0.path == retired } }
        // Where a file made here stays in the place of one of this version's, the next version says so (FU104). So it does
        // where one stays that an earlier version was made without, though this one brought no other.
        let others = plan.keepsBothFiles ? plan.keepIncoming.filter { $0 != earlier && manifest.files.contains($0) } : []
        let goesWithout = try others.contains(where: \.isBookFile)
            || (pointer.madeWithout != nil && !Self.changedBookFiles(pointer, in: package).isEmpty)
        // The book's own file that stays went on from this device's versions, and not from the one that came (B370). One that
        // waited to go up before this has its line already.
        if !plan.changedContent, let known = stored.contents.bookFile,
           goesWithout || !manifest.files.contains(where: { $0.isBookFile && $0.sha256 == known.sha256 }),
           case let own = try Self.contentPaths(of: package, source: original), own.count == 1, !stored.hasWaiting(own[0]) {
            let line = StoreManifest.CarriedFile(sha256: known.sha256, versions: stored.bookVersionsSoFar)
            pointer.carriedFrom = (pointer.carriedFrom ?? [:]).merging([own[0]: line]) { _, new in new }
        }
        pointer.madeWithout = goesWithout ? pointer.versionsSetAside(taking: manifest, named: manifestName) : manifest.madeWithout
        pointer.manifest = manifestName
        pointer.uploaded = manifestName
        pointer.madeFrom = manifest.madeFrom
        pointer.madeHere = nil
        pointer.recording = nil
        pointer.arriving = nil
        // A copy kept before this version came, which the listener hasn't heard of yet, is told of with it (FU109).
        outcome.keptBothFiles = keepsBothFiles || pointer.keptBothUsingOwnFile != nil
        outcome.usesOwnFile = keepsBothFiles ? !others.isEmpty && !plan.setsOwnFileAside : pointer.keptBothUsingOwnFile == true
        pointer.keptBothUsingOwnFile = outcome.keptBothFiles ? outcome.usesOwnFile : nil
        // If saving the row fails, the package alone knows that the old text no longer fits this version.
        pointer.readingFilesChanged = following.readingFilesChanged
        outcome.changedPaths = (outcome.changedPaths + [retired].compactMap { $0 }).sorted()
        pointer.unheld = incoming.unheld
        pointer.formatVersion = SyncFormats.currentVersion
        try Self.write(pointer, in: package)

        let name = manifest.nameToOpen(in: package)
        // The row goes on naming the file that took that one's place here.
        let isReplacedHere = name.map { pointer.deleted?[$0] != nil && Self.isGone($0, in: package) } ?? false
        outcome.contentPath = plan.keepsSource || isReplacedHere ? original : name
        outcome.changedContent = plan.changedContent || retired != nil
        outcome.keptLocalChanges = plan.keptLocalChanges || plan.keepsSource
        return outcome
    }
}
