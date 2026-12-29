import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - Fetching a Book From the Store (FR43, section 6)

extension StoreManifest.File {
    /// Only the book's actual content can override a kept-copy name.
    var reservedContent: Bool { role == "content" && PackageFileNames.isKeptCopy(path) }

    /// An earlier writer calls both a source and a loose file "content".
    /// Record the distinction only where the writer could make it. A
    /// mark alone must never make the cache, index or a kept copy travel.
    var cacheSourceMark: Bool? {
        guard StoreBackup.couldBeCacheNamedSource(path) else { return nil }
        if role == "other" { return false }
        return role == "content" ? cacheNamedSource : nil
    }

    /// Preserve that distinction across every checkpoint, including the
    /// previous digest of a download that has not yet landed.
    func pointerEntry(here: Bool, modified: Int64 = 0, digest: String? = nil) -> StorePointer.File {
        // A recovered source must stay recognizable across a failed
        // download. Mark it for another backup only once it lands.
        var mark = cacheSourceMark
        if !here, role == "content", mark == false { mark = true }
        // A file recovered under its ordinary name, or under a kept copy's (B178), also needs
        // another backup. It remains identifiable by that name while away.
        if cacheNamedSource == false, reservedContent || StoreBackup.travels(path) { mark = false }
        return StorePointer.File(path: path, sha256: digest ?? sha256, size: size, modified: modified,
                                 onThisDevice: here, reservedContent: reservedContent ? true : nil,
                                 cacheNamedSource: mark)
    }

    /// Older manifests also called a Kindle page file content. Only
    /// override the usual role for the reserved names in question.
    var isBookFile: Bool {
        if StoreBackup.couldBeCacheNamedSource(path) { return role == "content" }
        return reservedContent || StoreBackup.role(of: path) == "content"
    }

    /// A real source travels even if its path starts with content.md.
    var travels: Bool { reservedContent || cacheSourceMark == true || StoreBackup.travels(path) }

    /// Whether this is the text or the index that a device read from the book's own files, and any other can read again.
    var isReading: Bool { !travels && StoreBackup.isReadFromContent(path) }
}

extension StorePointer.File {
    /// The same narrow exception while a package has only a pointer.
    var isCacheNamedSource: Bool {
        cacheNamedSource == true && StoreBackup.couldBeCacheNamedSource(path)
    }

    /// A manifest's content exception survives being marked away. One recovered from a version that lacks it hasn't been
    /// sent since, and so is a change to send (`recoveredSource`).
    var travels: Bool { isCacheNamedSource || (cacheNamedSource != false && (reservedContent == true || StoreBackup.travels(path))) }

    /// Reconstruct the manifest role after a backup with no changes.
    var role: String {
        if cacheNamedSource == false && StoreBackup.couldBeCacheNamedSource(path) { return "other" }
        return reservedContent == true ? "content" : StoreBackup.role(of: path)
    }

    /// The blob identified by the pointer, including when its download
    /// was removed and only this digest can find its bytes again.
    var manifestEntry: StoreManifest.File {
        StoreManifest.File(
            path: path, sha256: sha256,
            blob: SyncNames.blobName(sha256: sha256, pathExtension: (path as NSString).pathExtension),
            role: role, size: size, cacheNamedSource: isCacheNamedSource ? true : nil
        )
    }
}

extension StorePointer {
    /// An old update could advance the manifest name without taking a
    /// change to this source, or a source it never had here. Let the
    /// usual update check it before any upload. Ordinary books need no
    /// record or manifest read (B141).
    func needsSourceCheck(in package: URL, source: String?) -> Bool {
        lazy var original = source ?? StoredBookRecord.sourceName(in: package)
        if files.contains(where: { file in
            file.onThisDevice && file.cacheNamedSource == nil && StoreBackup.couldBeCacheNamedSource(file.path)
                && PackageFileNames.isSource(PackageFileNames.topLevelName(file.path), of: original)
        }) { return true }
        // A row with such a name, or still a placeholder's, whose file is
        // neither here nor listed: only the manifest can say where it is.
        guard !files.isEmpty, !files.contains(where: { $0.role == "content" || PackageFileNames.isKeptCopy($0.path) }), let original,
              original == SyncPlaceholder.defaultContentName || StoreBackup.couldBeCacheNamedSource(original) else { return false }
        return !FileManager.default.fileExists(atPath: package.appendingPathComponent(original).path)
    }

    /// This pointer with each file away that it says is here and that is gone. Someone deleted it outside TextMouth, or
    /// the disk lost it: as after Remove Download, a download brings it back, and no version goes up without it (B203).
    ///
    /// What TextMouth itself deleted stays deleted (`deleted`), but not while the file that took its place is gone too.
    /// Nor does it once nothing is left of the book's own, since TextMouth never leaves a book so (B149).
    /// What TextMouth 0.6.10 and earlier replaced stays deleted too: they noted nothing, so it is noted here
    /// (`replacedUnnoted`, B235), while the pointer is still as one of them wrote it (`notesDeletions`).
    ///
    /// Every read of a pointer asks, so a book that is whole costs one look for each of its files, and no more.
    /// - Parameters:
    ///   - isGone: Whether the package certainly lacks the file at a path.
    ///   - holdsBookFile: Whether the package holds any file of the book's own, also one this pointer doesn't name, as
    ///     after Replace Existing. Asked only when one it names is gone.
    ///   - opened: The files that the book's own record says it opens (`StoredBookRecord.openedFiles`). Asked only when
    ///     a file of the book's own is gone without a note.
    ///   - isAsRecorded: Whether a file is still the one this pointer lists (`StoreBackup.isAsRecorded`). Asked only when
    ///     the book opens a new file as well.
    func markingMissingFilesAway(
        isGone: (String) -> Bool, holdsBookFile: () -> Bool, opened: () -> Set<String>, isAsRecorded: (File) -> Bool
    ) -> StorePointer {
        let missing = Set(files.indices.filter { index in
            let file = files[index]
            guard file.onThisDevice, isGone(file.path), file.travels else { return false }
            // One that TextMouth no longer sends, such as a stopped conversion's, goes with the next version.
            return file.reservedContent == true || !StoreBackup.isLeftOut(file.path)
        })
        guard !missing.isEmpty else { return self }
        let isBookless = missing.contains { files[$0].role == "content" } && !holdsBookFile()
        var pointer = self
        let unnoted = isBookless ? [] : missing.map { files[$0] }.filter { deleted?[$0.path] == nil }
        if notesDeletions != true, unnoted.contains(where: { $0.role == "content" }) {
            let replaced = replacedUnnoted(among: unnoted, opened: opened(), isGone: isGone, isAsRecorded: isAsRecorded)
            if !replaced.isEmpty { pointer.deleted = replaced.merging(deleted ?? [:]) { _, noted in noted } }
        }
        for (index, file) in files.enumerated() {
            if isBookless {
                guard file.role == "content" || missing.contains(index) else { continue }
            } else {
                guard missing.contains(index) else { continue }
                if let other = pointer.deleted?[file.path], other.isEmpty || !isGone(other) { continue }
            }
            pointer.files[index].onThisDevice = false
        }
        return pointer
    }

    /// Of the files `gone`, those that TextMouth 0.6.10 or earlier replaced, which left no note (B235), each with the path
    /// of a file that took its place, as `deleted` has them. The book itself tells, by a file that its record or index
    /// opens, that is here, and that this pointer doesn't list yet:
    /// - An edit or a conversion of audio gives the new file the old one's name, with another extension. It took the place
    ///   of one file. So it accounts for none of two that are gone, nor for another than the one noted.
    /// - Replace Existing gives any names, and leaves nothing of the old book, a transcript that doesn't fit included. So
    ///   the book opens nothing that is as this pointer lists it, and the files it no longer names went. A book with an
    ///   edited track isn't taken for such a one.
    ///
    /// That the index doesn't name a track proves nothing alone. It is made afresh from the tracks that are here, as when
    /// another one is edited, so one that was lost before is missing from it too. Nor does anything prove a replacement
    /// while a new file is gone as well: whatever it replaced may be all that any device has of it.
    private func replacedUnnoted(
        among gone: [File], opened: Set<String>, isGone: (String) -> Bool, isAsRecorded: (File) -> Bool
    ) -> [String: String] {
        /// `path` and each folder it lies in, as a record can name either. Names that differ only in capitals can be one file.
        func places(of path: String) -> [String] {
            let parts = path.lowercased().split(separator: "/")
            return parts.indices.map { parts[...$0].joined(separator: "/") }
        }
        /// `path` without its extension.
        func stem(of path: String) -> String { (path.lowercased() as NSString).deletingPathExtension }
        let listed = Set(files.flatMap { places(of: $0.path) }), names = Set(opened.map { $0.lowercased() })
        let new = opened.filter { !listed.contains($0.lowercased()) }, here = new.filter { !isGone($0) }
        let hereByStem = Dictionary(here.map { (stem(of: $0), $0) }, uniquingKeysWith: min)
        // A new file can have been edited in its turn, and the index can still name it.
        guard let first = here.min(), new.subtracting(here).allSatisfy({ hereByStem[stem(of: $0)] != nil }) else { return [:] }

        let audio = Set(BookFormat.audio.fileExtensions), noted = Set((deleted ?? [:]).values)
        let goneByStem = Dictionary(grouping: gone.filter { audio.contains(($0.path as NSString).pathExtension.lowercased()) }) { stem(of: $0.path) }
        var replaced: [String: String] = [:]
        for (stem, files) in goneByStem where files.count == 1 {
            if let new = hereByStem[stem], !noted.contains(new) { replaced[files[0].path] = new }
        }
        let isEdited = goneByStem.keys.contains { hereByStem[$0] != nil } || !noted.isDisjoint(with: new)
        guard !isEdited, !files.contains(where: { !names.isDisjoint(with: places(of: $0.path)) && isAsRecorded($0) }) else { return replaced }
        for file in gone where names.isDisjoint(with: places(of: file.path)) { replaced[file.path] = first }
        return replaced
    }

    /// This pointer's files, as a manifest lists them.
    var contents: StoreManifest {
        StoreManifest(
            formatVersion: SyncFormats.currentVersion, bookID: bookID, files: files.map(\.manifestEntry), madeFrom: madeFrom,
            madeWithout: madeWithout, carriedFrom: carriedFrom
        )
    }

    /// What a version made from the one this pointer names was made from (`StoreManifest.madeFrom`).
    var versionsSoFar: [String] {
        Array(([manifest] + (madeFrom ?? [])).prefix(StoreManifest.mostVersionsNamed))
    }

    /// Whether the file that `carriedFrom` names for `path` still has to go up: the version named here hasn't got it. A file of
    /// the book that stays in the place of one with another name is listed as it was before, and waits all the same.
    func hasWaiting(_ path: String) -> Bool {
        guard let waiting = carriedFrom?[path] else { return false }
        return setsBookAside && !Self.correctableFiles.contains(path)
            || !files.contains { $0.path == path && $0.sha256 == waiting.sha256 }
    }

    /// Earlier versions of the words just edited at this path (B366). If they had come from a different
    /// line of versions, add this one to that line only once its pointer actually names those words. The line of the book's
    /// own file names each version that has it, also unchanged, since somebody can have chosen it over another's there (B370).
    func textChanged(at path: String, to digest: String) -> StoreManifest.CarriedFile {
        guard let old = carriedFrom?[path] else {
            return .init(sha256: digest, versions: versionsSoFar.filter { $0 != StoreManifest.beginning })
        }
        let isNew = old.sha256 != digest || !Self.correctableFiles.contains(path)
        let versions = !hasWaiting(path) && isNew ? [manifest] + old.versions : old.versions
        return .init(sha256: digest, versions: Array(versions.prefix(StoreManifest.mostVersionsNamed)))
    }

    /// Whether a file made here stays in the place of the one that the version named here has, which was kept (FU104).
    var setsBookAside: Bool { madeWithout?.contains(manifest) == true }

    /// Has the book's own file here go on without any of the versions so far, where nothing tells what it was made from. Each
    /// device that holds one of them then keeps its file (FU104), and this one takes over no line of theirs (B370).
    mutating func setAllVersionsAside() {
        madeWithout = versionsSoFar.filter { $0 != StoreManifest.beginning }
        for file in files where file.role == "content" { carriedFrom?[file.path] = nil }
    }

    /// `versionsSoFar` of the book's one file alone (`StoreManifest.bookLine`, B370).
    var bookVersionsSoFar: [String] {
        Array(((setsBookAside ? [] : [manifest]) + contents.bookLine).prefix(StoreManifest.mostVersionsNamed))
    }

    /// Those of `versions`, which a version is made from, that its book's file was made without; nil for none.
    func madeWithout(among versions: [String]) -> [String]? {
        let named = madeWithout?.filter(versions.contains) ?? []
        return named.isEmpty ? nil : named
    }

    /// What `madeWithout` becomes as this device takes `version`, called `name`, but goes on with its own file of the book:
    /// that one, and each before it that this device never had, beside those it was made without already.
    func versionsSetAside(taking version: StoreManifest, named name: String) -> [String] {
        let seen = Set(versionsSoFar), before = version.madeFrom ?? []
        let unseen = before.firstIndex(where: seen.contains).map { before[..<$0] } ?? []
        return Array(([name] + unseen + (madeWithout ?? [])).prefix(StoreManifest.mostVersionsNamed))
    }

    /// The name that opens the book, whose files are all here, where its row's, `source`, doesn't. TextMouth was stopped
    /// after a fetch or an update ended and before the library saved the row, which names a file that is gone. Or an
    /// earlier TextMouth named the first of the book's several files: a track, any file of a DAISY book, or a half-written
    /// EPUB (B182). A file this pointer doesn't list yet, as after Replace Existing, is the book's.
    func nameMissed(by source: String?, in package: URL) -> String? {
        /// Whether the package holds the file `name`, or a folder of that name with a file in it: an update that takes a
        /// book's tracks away leaves their folder.
        func isHere(_ name: String) -> Bool {
            let item = package.appendingPathComponent(name)
            return FolderContents.isFolder(item)
                ? !FolderContents.regularFilePaths(in: item).isEmpty : FileManager.default.fileExists(atPath: item.path)
        }
        let names = contents.rowNames(in: package)
        guard let source, !names.contains(where: { PackageFileNames.isSource($0, of: source) }),
              files.contains(where: { $0.path == source && $0.role == "content" }) || !isHere(source) else { return nil }
        return names.min().flatMap { isHere($0) ? $0 : nil }
    }

    /// This pointer once the version it names lists the files that a replacement found away (`replacementVersion`): they are
    /// away here, for the next download to bring, save one that this volume can't hold.
    func listingFilesThatWaited(in package: URL) -> StorePointer {
        guard formatVersion == Self.replacementVersion else { return self }
        var pointer = self, version = contents
        let waited = unheld ?? []
        version.files += waited
        let unheld = version.split(forVolumeOf: package, holding: self).unheld
        pointer.files += waited.filter { !unheld.contains($0) }.map { $0.pointerEntry(here: false) }
        pointer.unheld = unheld.isEmpty ? nil : unheld
        pointer.formatVersion = SyncFormats.currentVersion
        return pointer
    }

    /// The entries that stay when this pointer is written anew with the files `named`, which leave them out: a file
    /// here with a reserved name, as 0.6.9 downloads a book's own without any row or record naming it. Its digest
    /// stays known, so a later version finds older bytes here, never a change made here that would go out over the
    /// newer ones. Without the mark, the next backup finds the file unlisted where the record does name it.
    func entriesToKeep(besides named: Set<String>) -> [File] {
        files.compactMap { file in
            guard file.onThisDevice, !named.contains(file.path) else { return nil }
            var entry = file
            if PackageFileNames.isKeptCopy(file.path) {
                entry.reservedContent = nil
            } else if StoreBackup.couldBeCacheNamedSource(file.path) {
                // An old writer skipped a replacement. Keep the digest
                // for comparison but let the next scan restore the source.
                entry.cacheNamedSource = false
            } else { return nil }
            return entry
        }
    }

    /// `version`, which this pointer names, as a download brings it. Where a file made here stays in the place of that
    /// version's (`madeWithout`, FU104), the update left the version's out, and kept it as a copy. Brought in now, it would be
    /// a second book in the package, and the one that the row opens; and the text or index read from it would be of a book
    /// that isn't in use. So they stay out, and what this device's book is made from stays listed for the next version. A
    /// track of that which is lost is what the download brings.
    ///
    /// An update lists each file that it takes, also one that stays away. So a file was left out if it isn't listed, or if
    /// another version's is, as here.
    func leavingOutFilesSetAside(of version: StoreManifest) -> StoreManifest {
        // Once the file made here is lost, all that it replaced counts as away, and the version's own comes after all.
        guard setsBookAside, files.contains(where: { $0.onThisDevice && $0.role == "content" }) else { return version }
        /// Whether `file` is the book's own, or was read from that.
        func isOfBook(_ file: StoreManifest.File) -> Bool {
            file.isBookFile ? !StoreBackup.couldBeCacheNamedSource(file.path) : StoreBackup.isReadFromContent(file.path)
        }
        let listed = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var version = version
        // Its line is of that file as well, and not of the one here (B370).
        for file in version.files where file.isBookFile { version.carriedFrom?[file.path] = nil }
        version.files.removeAll { file in
            isOfBook(file) && (listed[file.path].map { $0.onThisDevice && $0.sha256 != file.sha256 } ?? true)
        }
        let named = Set(version.files.map(\.path))
        version.files += files.map(\.manifestEntry).filter { isOfBook($0) && !named.contains($0.path) }
        return version
    }
}

extension StoreManifest {
    /// Tells whether this version, called `name`, and the one `pointer` names were made at the same time on two devices,
    /// neither from the other (B161): then the versions that both were made from, of which the newest is enough. Nil for
    /// an ordinary next version, and where nothing tells.
    ///
    /// A version that TextMouth 0.6.10 or earlier made says nothing, the ones made from it can't say what came before it,
    /// and none names every version of a long line. So that this one doesn't name the other proves nothing by itself.
    /// Only a version both name does, or `beginning`: the list then reaches back past the other one, and would hold it.
    /// Where the other can't say what it was made from, that is any of the versions named here.
    func fork(named name: String, from pointer: StorePointer) -> [String]? {
        guard let madeFrom, name != pointer.manifest, !madeFrom.contains(pointer.manifest) else { return nil }
        let reachesBeginning = madeFrom.contains(Self.beginning)
        guard let others = pointer.madeFrom else { return reachesBeginning ? madeFrom.filter { $0 != Self.beginning } : nil }
        guard let shared = others.first(where: { $0 == name || madeFrom.contains($0) }) else { return reachesBeginning ? [] : nil }
        return shared == Self.beginning ? [] : [shared]
    }

    /// The newest version, from `version` back, that this one's own file of the book was made with: `version` itself, unless
    /// that is one of `madeWithout`. Nil where the list ends before.
    func newestSeen(from version: String) -> String? {
        let setAside = Set(madeWithout ?? [])
        guard setAside.contains(version) else { return version }
        return madeFrom?.drop { $0 != version }.first { !setAside.contains($0) }
    }

    /// Whether the book's own file stayed in the place of the one that the version before this has (FU104).
    var setsBookAside: Bool { madeFrom?.first.map { madeWithout?.contains($0) == true } == true }

    /// The book's one file; nil for a book of several, such as an audiobook's tracks, or with none here.
    var bookFile: File? {
        let own = files.filter(\.isBookFile)
        return own.count == 1 ? own[0] : nil
    }

    /// The versions that `bookFile` went on from, the newest first: its own line where a device kept it as another device's
    /// version came (`carriedFrom`, B370), else this version's, but for those it was made without. Nothing says this of one
    /// file among several.
    var bookLine: [String] {
        guard let bookFile else { return [] }
        return carriedFrom?[bookFile.path]?.versions
            ?? madeFrom?.filter { $0 != Self.beginning && madeWithout?.contains($0) != true } ?? []
    }

    /// The first of the book's own files, by path.
    var contentPath: String? { bookPaths().min() }

    /// What a library row can name to open the book: one of its own files at the top of the package, or the folder there
    /// that holds them, as an audiobook's tracks or an RTFD document's files lie in one. Of a DAISY book kept as loose
    /// files, only a file that stands for the whole book.
    /// - Parameter package: The package that holds these files, or is to hold them.
    func rowNames(in package: URL) -> Set<String> {
        let names = Set(bookPaths(in: package).map(PackageFileNames.topLevelName))
        let entries = names.filter(DAISYParser.isPackageEntryName)
        return entries.isEmpty ? names : entries
    }

    /// The one of the `rowNames` that the book's row names in the package at `package` after a fetch or an update: the one
    /// that the device which made this version opens (`opens`), or the first where it doesn't say.
    func nameToOpen(in package: URL) -> String? {
        let names = rowNames(in: package)
        return names.first { $0 == opens } ?? names.min()
    }

    /// This version as the volume of `package` can hold it, and the files that it can't. A Mac's volume usually ignores
    /// capitals, and an iPhone's doesn't, so two files of a book can have one name on the Mac. Written one over the other,
    /// each would pass for a change to the other, or for its deletion, on every device (B176). Of such files the one that
    /// `pointer` says is here is taken, else the one that opens the book, else the first.
    func split(forVolumeOf package: URL, holding pointer: StorePointer) -> (held: StoreManifest, unheld: [File]) {
        let sameName = Dictionary(grouping: files) { $0.path.folding(options: .caseInsensitive, locale: nil) }
        // Hardly any book has such names, and then the volume isn't asked.
        guard sameName.count < files.count,
              (try? package.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames != true
        else { return (self, []) }
        let here = Set(pointer.files.lazy.filter(\.onThisDevice).map(\.path)), opening = nameToOpen(in: package)
        let taken = Set(sameName.values.compactMap { files in
            (files.first { here.contains($0.path) } ?? files.first { $0.path == opening } ?? files.first)?.path
        })
        var held = self
        held.files.removeAll { !taken.contains($0.path) }
        return (held, files.filter { !taken.contains($0.path) })
    }

    /// The paths of the book's own files. Older backups marked a Kindle page file as content too, and Harbour.apnx sorts
    /// before Harbour.mobi: both are fetched, but a row never names the pages. Nor does it name the half-written EPUB
    /// that a stopped save left beside the book (B182), which what it holds tells best, once it is in `package`.
    private func bookPaths(in package: URL? = nil) -> [String] {
        let paths = files.filter { $0.role == "content" && !PackageFileNames.isKindlePageFile($0.path) }.map(\.path)
        return EPUBParser.withoutStrays(paths, in: package)
    }
}

/// Brings a book's files from the store into its package on this device:
/// the placeholder a device makes for a book it lacks (its record and a
/// pointer naming a manifest) becomes the whole book. Each blob is fetched
/// into `Staging/`, checked against its SHA-256 and size, and only then
/// moved in, so a package never holds a half file; the device's own record
/// stays as it is.
struct StoreFetch: Sendable {
    /// The folder fetched from.
    let folder: SyncFolder
    /// The store's ID, for pointers this device writes.
    let storeID: UUID
    /// This device's `Staging/`.
    let staging: URL
    /// How long one blob may take to arrive (section 7).
    var perFile: Duration = .seconds(60)
    /// The SHA-256 of a file already in the package. A test saves over the
    /// file here, after it was read.
    var digestOfLeftover: @Sendable (URL) throws -> String = { try FileDigest.sha256(of: $0) }

    /// The moments at which another program can save a file that an update replaces or removes, or a stop can come (B350):
    /// after the last look at it, once it has a private name, and before it gets its own back.
    enum Step { case lookedAt, setAside, puttingBack }
    #if DEBUG
    /// What a test does at such a moment, with the file's place in the package.
    var atStep: @Sendable (Step, URL) -> Void = { _, _ in }
    #endif
    /// Tells a test that `step` is reached for the file at `place`. In a release build this does nothing.
    func reached(_ step: Step, _ place: URL) {
        #if DEBUG
        atStep(step, place)
        #endif
    }

    // MARK: Placeholders

    /// A pointer for a book none of whose files are on this device: what a
    /// placeholder holds, with every file `onThisDevice: false`.
    static func placeholderPointer(storeID: UUID, manifestName: String, manifest: StoreManifest) -> StorePointer {
        StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: manifest.bookID,
            manifest: manifestName, uploaded: manifestName,
            files: manifest.files.map { $0.pointerEntry(here: false) }, madeFrom: manifest.madeFrom, madeWithout: manifest.madeWithout,
            carriedFrom: manifest.carriedFrom
        )
    }

    /// The bytes of the pointer in the package at `package`, or nil where it has none, or none that can be read now. A
    /// folder that is dataless is not downloaded to look for it.
    private static func pointerData(in package: URL) -> Data? {
        DatalessFiles.withoutDownloading { try? Data(contentsOf: package.appendingPathComponent(StorePointer.fileName)) }
    }

    /// The pointer as the file in the package at `package` has it, or nil for a book that has none.
    static func storedPointer(in package: URL) -> StorePointer? {
        pointerData(in: package).flatMap { try? SyncFormats.decodePointer($0) }
    }

    /// Whether the package at `package` has a pointer that is damaged, as a power cut can leave it (FU80). One that a later
    /// TextMouth wrote isn't.
    static func isPointerDamaged(in package: URL) -> Bool {
        guard let data = pointerData(in: package) else { return false }
        do { _ = try SyncFormats.decodePointer(data) } catch SyncProblem.damaged { return true } catch {}
        return false
    }

    /// The pointer in the package at `package`, or nil for a book that has none, corrected for what is there: a kept
    /// copy is no file of the book, and a file that is gone is away (`StorePointer.markingMissingFilesAway`).
    static func pointer(in package: URL) -> StorePointer? { correctedPointer(in: package)?.pointer }

    /// Whether files of the book at `package`, some or all, are away because they went missing outside TextMouth, and no
    /// download has begun to bring them back. Not so for a book Remove Download freed, one never fetched, a download
    /// that stopped part way, or a package that can't be read.
    static func wereFilesDeleted(in package: URL) -> Bool { correctedPointer(in: package)?.filesWereDeleted == true }

    /// What `pointer(in:)` answers, and whether its last correction, for missing files, changed it.
    private static func correctedPointer(in package: URL) -> (pointer: StorePointer, filesWereDeleted: Bool)? {
        guard var pointer = storedPointer(in: package) else { return nil }
        // An older upload or interrupted fetch can list a kept text as
        // away. It must neither block the next backup nor require a download.
        // A book's own file that 0.6.9 downloaded keeps its entry, though its
        // row may not name it: with no digest known, those bytes would pass
        // for a change made here, and go out over a newer version.
        lazy var source = StoredBookRecord.sourceName(in: package)
        pointer.files.removeAll { file in
            file.reservedContent != true && isNamedAsKeptHere(file.path)
                && PackageFileNames.isKeptCopy(file.path, source: source)
        }
        let corrected = pointer.markingMissingFilesAway(
            isGone: { isGone($0, in: package) },
            holdsBookFile: { DatalessFiles.withoutDownloading { StoreBackup.holdsBookFile(package) } },
            opened: { StoredBookRecord.openedFiles(in: package) },
            isAsRecorded: { file in
                DatalessFiles.withoutDownloading { StoreBackup.isAsRecorded(package.appendingPathComponent(file.path), by: file) }
            }
        )
        return (corrected, corrected.files != pointer.files)
    }

    /// A fetch can finish before the library replaces its placeholder
    /// name. In that interval the manifest, via its checkpoint, is the
    /// only evidence of the book's actual file. Never consult sync state
    /// for an ordinary local row.
    static func sourceName(in package: URL, recorded: String?) -> String? {
        guard recorded == nil || recorded == SyncPlaceholder.defaultContentName else { return recorded }
        // As it is stored: the corrected one can ask what the package holds, which asks here.
        let file = storedPointer(in: package)?.files.first { $0.reservedContent == true || $0.isCacheNamedSource }
        guard let file else { return recorded }
        let name = PackageFileNames.topLevelName(file.path)
        return file.isCacheNamedSource || PackageFileNames.isKeptCopy(name) ? name : recorded
    }

    /// Whether the package at `package` certainly lacks the file at `path`. One look is enough for a file that is there,
    /// as nearly all of a book's are, and it can have thousands.
    static func isGone(_ path: String, in package: URL) -> Bool {
        let isHere = DatalessFiles.withoutDownloading { access(package.path + "/" + path, F_OK) == 0 }
        return !isHere && MaintenanceFileAccess.live.isGone(package.appendingPathComponent(path))
    }

    /// What TextMouth deleted in each package, by the package's path, as `StorePointer.deleted` has it, until the book's
    /// next copy begins. The pointer has it too, but not for a file that only the copy on its way up lists, and a pointer
    /// read before the deletion can be written after it (B38).
    private static let justDeleted = OSAllocatedUnfairLock<[String: [String: String]]>(initialState: [:])

    /// Notes that TextMouth itself deleted the files at `paths` in the package at `package`, which it calls right after,
    /// wherever it does so. Only a file noted here goes from the listener's other devices too, with the book's next
    /// version (B203). A stop before the note leaves one that comes back. A file that is still there isn't noted.
    /// - Parameter other: The path of the file that took their place, if one did, and that of any file they had replaced.
    static func noteDeleted(_ paths: [String], replacedBy other: String = "", in package: URL) {
        let gone = Set(paths.filter { isGone($0, in: package) })
        guard !gone.isEmpty else { return }
        justDeleted.withLock { noted in
            let key = package.standardizedFileURL.path, pointer = storedPointer(in: package)
            let notes = (pointer?.deleted ?? [:])
                .merging(noted[key] ?? [:]) { _, new in new }
                .mapValues { gone.contains($0) ? other : $0 }
                .merging(gone.map { ($0, other) }) { _, new in new }
            noted[key] = notes
            if let pointer, pointer.recording != nil || pointer.files.contains(where: { notes[$0.path] != nil }) {
                try? write(pointer, in: package, noting: &noted)
            }
        }
    }

    /// Forgets each deletion noted in the package at `package` whose file is there again. Its files are about to be listed
    /// for a new copy, and from then on such a file can go missing like any other.
    static func forgetUndoneDeletions(in package: URL) {
        justDeleted.withLock { noted in
            noted[package.standardizedFileURL.path] = nil
            guard let pointer = storedPointer(in: package), let deleted = pointer.deleted,
                  !deleted.keys.allSatisfy({ isGone($0, in: package) }) else { return }
            try? write(pointer, in: package, noting: &noted)
        }
    }

    /// Notes that the version called `manifest`, made from the files of the package at `package`, is about to become the
    /// book's newest (`StorePointer.recording`). A stop before `StoreBackup.markUploaded` then leaves a pointer that says
    /// whose version that is (`afterStop`).
    static func noteRecording(_ manifest: String, in package: URL) throws {
        try justDeleted.withLock { noted in
            guard var pointer = storedPointer(in: package), pointer.manifest != manifest else { return }
            pointer.recording = StorePointer.Recording(manifest: manifest)
            try write(pointer, in: package, noting: &noted)
        }
    }

    /// Finish just the notice the host gave. Another update, replacement or deletion may already have
    /// changed this package, so read the pointer again under the same lock as every other writer (FU109).
    static func reportedKeptFiles(in package: URL, bookID: UUID, storeID: UUID, manifest: String) throws {
        try justDeleted.withLock { noted in
            guard var pointer = storedPointer(in: package), pointer.storeID == storeID, pointer.bookID == bookID,
                  pointer.manifest == manifest, pointer.keptBothUsingOwnFile != nil else { return }
            pointer.keptBothUsingOwnFile = nil
            try write(pointer, in: package, noting: &noted)
        }
    }

    /// Writes `pointer` atomically in the package at `package`, with what TextMouth has deleted there meanwhile. It lists
    /// what is there now, or was read by `pointer(in:)`, which has noted what an older TextMouth replaced: from here on a
    /// file that goes without a note is lost (`StorePointer.notesDeletions`). A pointer written again as it was stored,
    /// for a new note alone, says no more than it did.
    /// - Parameter knowsDeletions: false for a pointer that takes the place of a damaged one, with which the notes went.
    static func write(_ pointer: StorePointer, in package: URL, knowsDeletions: Bool = true) throws {
        var pointer = pointer
        pointer.notesDeletions = knowsDeletions ? true : nil
        try justDeleted.withLock { [pointer] in try write(pointer, in: package, noting: &$0) }
    }

    /// Does what `write(_:in:)` says, one pointer at a time. A deletion stays noted while the pointer lists the file as
    /// here and it is gone: one that another version brought back, or that was made again, can go missing like any other.
    ///
    /// While a version made here is being recorded, the pointer doesn't list that one's files yet. After a stop there it does
    /// so only at the next sync (`afterStop`), and TextMouth can be quit before. So any file that is gone stays noted, or one
    /// that was replaced meanwhile would pass for lost, and come back in the place of the new one (B236).
    private static func write(_ pointer: StorePointer, in package: URL, noting noted: inout [String: [String: String]]) throws {
        let key = package.standardizedFileURL.path
        noted[key] = noted[key]?.filter { isGone($0.key, in: package) }
        var pointer = pointer
        var deleted = (pointer.deleted ?? [:]).merging(noted[key] ?? [:]) { _, new in new }
        if !deleted.isEmpty {
            let here = Set(pointer.files.lazy.filter(\.onThisDevice).map(\.path))
            deleted = deleted.filter { (pointer.recording != nil || here.contains($0.key)) && isGone($0.key, in: package) }
        }
        pointer.deleted = deleted.isEmpty ? nil : deleted
        try SavedFile.write(SyncFormats.encode(pointer), to: package.appendingPathComponent(StorePointer.fileName))
    }

    /// Whether the package at `package` is a placeholder or partly one: its pointer lists no files yet (a
    /// placeholder made from a row alone, whose files the manifest names), or some file of it is away.
    static func isMissingFiles(_ package: URL) -> Bool {
        guard let pointer = pointer(in: package) else { return false }
        return pointer.files.isEmpty || pointer.files.contains { !$0.onThisDevice }
    }

    /// How many of `packages` are missing files (`isMissingFiles(_:)`): the books whose files are only in the sync
    /// folder, in whole or in part, which Stop Syncing's question counts (FR46). Reads each pointer, and nothing more.
    static func countMissingFiles(in packages: [URL]) -> Int {
        packages.reduce(0) { count, package in isMissingFiles(package) ? count + 1 : count }
    }

    /// The bytes of the files not on this device, from the pointer's sizes: what a fetch needs room for. Nil
    /// when the pointer lists no files yet, since only the manifest knows them.
    static func bytesToFetch(_ package: URL) -> Int64? {
        guard let pointer = pointer(in: package), !pointer.files.isEmpty else { return nil }
        return pointer.files.filter { !$0.onThisDevice }.reduce(Int64(0)) { $0 + $1.size }
    }

    /// A manifest or pointer must name a file by plain relative components.
    /// Only then can its top-level name tell a book file from an edit.
    static func isSafePackagePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !path.isEmpty, !path.hasPrefix("/"), !parts.contains(""), !parts.contains("."), !parts.contains("..") else { return false }
        // The pointer is the device's own record of the book: no manifest may write over it.
        return path != StorePointer.fileName && parts.last != StorePointer.fileName
    }

    /// Whether a manifest's file may be fetched: a safe path, a digest,
    /// and a blob named `<digest>.<ext>` in the form the backup makes.
    static func isSafe(_ file: StoreManifest.File) -> Bool {
        guard isSafePackagePath(file.path) else { return false }
        guard SyncNames.isDigest(file.sha256), file.blob.hasPrefix(file.sha256 + "."), file.size >= 0 else { return false }
        let ext = String(file.blob.dropFirst(file.sha256.count + 1))
        return SyncNames.blobName(sha256: file.sha256, pathExtension: ext) == file.blob
    }

    // MARK: Fetching

    /// Remove Download marks a file away before removing it. After a stop
    /// the bytes left there may be the backed-up file or a later local save.
    private enum Destination: Equatable {
        case install, changedHere
        /// The file's date from before its bytes were read, as `StoreBackup.back(up:)` takes it: a save made
        /// meanwhile leaves a later one, which the next backup finds changed.
        case present(modified: Int64)
        case keepBeforeInstalling(String)

        /// Whether to fetch, subject to a second check after the download.
        var needsDownload: Bool {
            switch self {
            case .install, .keepBeforeInstalling: return true
            case .present, .changedHere: return false
            }
        }
    }

    /// Inspect the package and every existing component without following
    /// links. Only the final installation can make a missing subfolder.
    /// A missing package stays gone, even after a download has started.
    static func localDestination(
        _ path: String, in package: URL, creatingFolders: Bool = false
    ) throws -> (url: URL, file: stat?) {
        let url = package.appendingPathComponent(path)
        /// Name the file the listener was trying to download.
        func unreadable() -> BookCloudError { .provider(SyncWording.fetchUnreadableLocal(url.lastPathComponent)) }
        var parent = package
        var item = stat()
        // Each component's parent must be a real folder, starting with
        // the package itself. Split on the same byte as the file system.
        for component in path.utf8.split(separator: UInt8(ascii: "/")) {
            if lstat(parent.path, &item) == 0 {
                guard item.st_mode & S_IFMT == S_IFDIR else { throw unreadable() }
            } else {
                guard errno == ENOENT else { throw unreadable() }
                guard parent != package else { throw PackageGone() }
                guard creatingFolders else { return (url, nil) }
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
            }
            parent.appendPathComponent(String(decoding: component, as: UTF8.self), isDirectory: true)
        }
        guard lstat(url.path, &item) == 0 else {
            guard errno == ENOENT else { throw unreadable() }
            return (url, nil)
        }
        guard item.st_mode & S_IFMT == S_IFREG else { throw unreadable() }
        return (url, item)
    }

    /// A placeholder or interrupted download may lack the previous
    /// digest. A blob with the same bytes could be an earlier version,
    /// another file with the same extension, or a local edit restoring an
    /// older version. Keep a copy before installing in that case. Never
    /// publish a possible old download as a fresh edit on every device.
    private func destination(
        _ package: URL, for file: StoreManifest.File, replacing previous: String?, in bookFolder: URL,
        listed: inout Set<String>?
    ) throws -> Destination {
        let (url, found) = try Self.localDestination(file.path, in: package)
        guard let item = found else { return .install }
        let modified = Self.modified(url)
        if file.role == "record" { return .present(modified: modified) }
        // An older copy can lack owner read permission. Restore just that
        // bit on our own single file, never through a link. Its bytes still
        // decide whether it was edited since Remove Download (B127).
        if item.st_mode & S_IRUSR == 0, item.st_uid == geteuid(), item.st_nlink == 1 {
            _ = lchmod(url.path, item.st_mode & ~S_IFMT | S_IRUSR)
        }
        guard let digest = try? digestOfLeftover(url) else {
            throw BookCloudError.provider(SyncWording.fetchUnreadableLocal(url.lastPathComponent))
        }
        if digest == file.sha256 { return .present(modified: modified) }
        // One that a power cut emptied is no change (B174).
        if StoreBackup.isEmptied(url, size: file.size) { return .install }
        // An older update could keep this device's digest under the
        // incoming manifest's name, even for a revision made here. That
        // digest is no proof we can discard these bytes (B141).
        if file.role == "content", StoreBackup.couldBeCacheNamedSource(file.path) {
            return .keepBeforeInstalling(digest)
        }
        // Sync never edits a take in place. Save the previous bytes
        // even when this device saw their version before the download.
        if digest == previous { return AudioEditPackage.isEditSound(file.path) ? .keepBeforeInstalling(digest) : .install }
        // A book with many interrupted tracks needs just one listing.
        if listed == nil { listed = Set(try folder.access.list(bookFolder).map(\.name)) }
        let blob = SyncNames.blobName(sha256: digest, pathExtension: url.pathExtension)
        return listed?.contains(blob) == true ? .keepBeforeInstalling(digest) : .changedHere
    }

    /// Keep a possible local edit at the package top, where Replace
    /// Existing carries it and Remove Download leaves it. Never overwrite
    /// a different copy or proceed after a failed copy, even on a retry.
    /// Of a file that holds nothing there is nothing to keep (B174).
    /// - Parameter note: what the file was called and which version it was of, for Kept Copies (FU104).
    func keep(_ url: URL, digest: String, as note: KeptCopyNote, in package: URL) throws {
        guard try !StoreBackup.isRemnant(url) else { return }
        let name = PackageFileNames.keptDownloadPrefix + digest
        let copy = package.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: copy.path) {
            // One that an older TextMouth kept, or a file system lost the name of: these are the same bytes.
            if KeptCopyNote(on: copy) == nil { note.write(on: copy) }
        } else {
            // Publish a complete copy only. A stop during a copy to the
            // final name could leave a partial file blocking every retry.
            let temporary = staging.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try FileManager.default.copyItem(at: url, to: temporary)
            guard try FileDigest.sha256(of: temporary) == digest else { throw UpdateDeferred() }
            note.write(on: temporary)
            // The file it was made from goes next, and a power cut must not leave this name over no bytes (B174).
            try SavedFile.flushAllToDisk(at: temporary)
            // copyItem preserves the old download's date. This name has
            // only a digest, so record when we kept it on the copy itself.
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: temporary.path)
            try FileManager.default.moveItem(at: temporary, to: copy)
        }
        guard try FileDigest.sha256(of: copy) == digest,
              try FileDigest.sha256(of: url) == digest else { throw UpdateDeferred() }
    }

    /// Fetches each of `files`, which the version `manifest` of the book `bookID` has, and keeps it as a copy beside what the
    /// package at `package` has in use, for as long as `pointer` is the pointer there.
    func keepCopies(
        of files: [StoreManifest.File], from manifest: String, of bookID: UUID, in package: URL, holding pointer: StorePointer
    ) async throws {
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        for file in files {
            try Task.checkCancellation()
            let staged = try await stage(file, from: folder.bookFolder(bookID))
            defer { try? FileManager.default.removeItem(at: staged) }
            try Self.requirePackage(package, holding: pointer)
            try keep(staged, digest: file.sha256, as: KeptCopyNote(path: file.path, version: manifest), in: package)
        }
    }

    /// Fetches the files of the package at `package` that aren't here yet.
    ///
    /// `progress` is told, after each file, how many files and bytes are here, and the totals, which the
    /// manifest gives even for a placeholder whose pointer lists no files. Throws a
    /// `SyncProblem`: `.offline`, `.notDownloaded` at the limit, `.folderBusy` for a file held busy past
    /// it (B54), `.damaged` for a blob that doesn't match its name (none of it reaches the package),
    /// `.anotherStore` for a pointer of another store. A cancelled task stops between files;
    /// what was moved in stays, and the pointer says so, so the next fetch goes on from there.
    ///
    /// A damaged text or index that was only read from the book's files keeps nothing back (B275): the pointer doesn't
    /// list it, and the book is read here when it is opened. `missesEditedText(in:)` tells whether a person's edit went
    /// with it.
    ///
    /// Every file is written at its manifest `path`, so the book's content has the name it had where it was
    /// backed up. Returns the name that opens the book (`StoreManifest.nameToOpen`), which the host sets as the
    /// row's `filePath` (`SyncLibraryHost.syncDidFetch`). Returns nil when TextMouth has replaced that file here: the
    /// row already names the new one, which goes up with the next version (B235).
    @discardableResult
    func fetch(
        package: URL,
        progress: @Sendable (_ completedFiles: Int, _ completedBytes: Int64, _ totalFiles: Int, _ totalBytes: Int64) -> Void = { _, _, _, _ in }
    ) async throws -> String? {
        guard var pointer = Self.pointer(in: package) else { throw SyncProblem.notASyncFolder }
        if pointer.storeID != storeID { throw SyncProblem.anotherStore }
        let bookFolder = folder.bookFolder(pointer.bookID)
        let incoming = try await readManifest(named: pointer.manifest, for: pointer, in: package)
        let manifest = pointer.leavingOutFilesSetAside(of: incoming.manifest)
        try Self.requirePackage(package, holding: pointer)
        // A failed download or copy must leave the old pointer in
        // charge. It is what tells a retry that the two versions differ.
        // This makes the staging folder, too, for what comes below.
        try await keepCopies(of: incoming.conflicts, from: pointer.manifest, of: pointer.bookID, in: package, holding: pointer)

        // The pointer lists every file of the manifest before the first is fetched, each `onThisDevice: false` until it
        // lands, so a fetch that stops part way (Stop, Cancel, offline, a damaged file) always reads as missing files:
        // the book is not taken for whole, and the next fetch goes on from there.
        // A file counts as here only when what the pointer recorded for it is the manifest's own digest: a book edited on
        // another device (the same path, new bytes) is not taken for whole because the old text is there.
        let hereAlready = Set(pointer.files.filter { entry in
            entry.onThisDevice && !(entry.modified == 0 && entry.cacheNamedSource == nil && StoreBackup.couldBeCacheNamedSource(entry.path))
                && manifest.files.contains { $0.path == entry.path && $0.sha256 == entry.sha256 }
        }.map(\.path))
        // What a stopped update has brought already stays listed for the one that goes on (B350).
        let named = Set(manifest.files.map(\.path)), landed = Set(pointer.arriving?.landed ?? []).subtracting(named)
        let unlisted = pointer.entriesToKeep(besides: named.union(landed)) + pointer.files.filter { $0.onThisDevice && landed.contains($0.path) }
        pointer.files = manifest.files.map { file in
            let here = hereAlready.contains(file.path)
            let known = pointer.files.first { $0.path == file.path }
            // Keep the previous digest until the file lands, except
            // for a checked source. Its differing bytes are always kept
            // on installation. Marking a stale digest as checked here
            // would put it back in charge after a failed fetch (B141).
            let previous = file.cacheSourceMark == true ? nil : known?.sha256
            return file.pointerEntry(here: here, modified: known?.modified ?? 0, digest: previous)
        }
        // Counted before the entries join that no progress tells of.
        let here = pointer.files.filter(\.onThisDevice)
        pointer.files += unlisted
        // A placeholder made from a row alone doesn't know these yet.
        pointer.madeFrom = manifest.madeFrom
        // Where what waited to go up is lost, this brings the version's file. Nobody has put that back.
        for file in pointer.files where !file.onThisDevice && pointer.hasWaiting(file.path) { pointer.carriedFrom?[file.path] = nil }
        pointer.carriedFrom = pointer.carryingFiles(into: manifest)
        // A track changed here stays in use while the missing ones come, so the next version still says what it was made
        // without (FU104).
        if try pointer.madeWithout == nil || Self.changedBookFiles(pointer, in: package).isEmpty { pointer.madeWithout = manifest.madeWithout }
        pointer.unheld = incoming.unheld
        pointer.formatVersion = SyncFormats.currentVersion
        // From here the package holds this version's files. Taken for the one recorded before a stop (`afterStop`), they
        // would go up over that one's.
        pointer.recording = nil
        try Self.write(pointer, in: package)

        let totalBytes = manifest.files.reduce(Int64(0)) { $0 + $1.size }
        var completedFiles = here.count
        var completedBytes = here.reduce(Int64(0)) { $0 + $1.size }
        var listed: Set<String>?
        for file in manifest.files {
            try Task.checkCancellation()
            let existing = pointer.files.firstIndex { $0.path == file.path }
            if let existing, pointer.files[existing].onThisDevice { continue }
            let destination = package.appendingPathComponent(file.path)
            let previous = existing.map { pointer.files[$0].sha256 }
            var state = try self.destination(package, for: file, replacing: previous, in: bookFolder, listed: &listed)
            /// Whether a file changed here can be what a power cut left of it, which only its copy tells (B174).
            func isDoubtful() throws -> Bool {
                try state == .changedHere
                    && StoreBackup.canBeRemnant(destination, size: file.size, modified: existing.map { pointer.files[$0].modified } ?? 0)
            }
            if try state.needsDownload || isDoubtful() {
                guard let staged = try await stageUnlessDamagedReading(file, from: bookFolder) else {
                    try Self.requirePackage(package, holding: pointer)
                    try Self.removeIndex(damaged: [file], in: package)
                    pointer.files.removeAll { $0.path == file.path }
                    try Self.write(pointer, in: package)
                    completedFiles += 1
                    completedBytes += file.size
                    progress(completedFiles, completedBytes, manifest.files.count, totalBytes)
                    continue
                }
                defer { try? FileManager.default.removeItem(at: staged) }
                // A download may have taken minutes. Recheck before replacing anything.
                let writer = try Self.lockAudio(in: package, changing: [file.path])
                defer { if let writer { close(writer) } }
                try Self.requirePackage(package, holding: pointer)
                state = try self.destination(package, for: file, replacing: previous, in: bookFolder, listed: &listed)
                if try isDoubtful(), try StoreBackup.isRemnant(destination, of: staged) { state = .install }
                if case .keepBeforeInstalling(let digest) = state {
                    // Nothing tells which version that was. It isn't the one arriving, whose files can be kept too.
                    try keep(destination, digest: digest, as: KeptCopyNote(path: file.path, version: "before " + pointer.manifest), in: package) // l10n: no (no person reads it)
                }
                if state.needsDownload { try Self.moveIn(staged, to: file.path, in: package) }
            } else {
                // Even a file already here advances the pointer after the
                // previous progress callback returned control to the host.
                try Self.requirePackage(package, holding: pointer)
            }
            let modified: Int64
            switch state {
            case .present(let seen): modified = seen
            case .install, .keepBeforeInstalling: modified = Self.modified(destination)
            // Like StoreUpdatePlan, keep the manifest digest but no matching
            // time for a local edit. The next backup must hash it even at the same size.
            case .changedHere:
                modified = 0
                // Whoever wrote words here while these were away never saw them. They stay beside those here (B369). A damaged
                // copy leaves nothing to keep, and the book must not stay away for it.
                if StorePointer.correctableFiles.contains(file.path) || AudioEditPackage.isEditSound(file.path) {
                    do {
                        try await keepCopies(of: [file], from: pointer.manifest, of: pointer.bookID, in: package, holding: pointer)
                    } catch SyncProblem.damaged {}
                }
            }
            let entry = file.pointerEntry(here: true, modified: modified)
            if let existing { pointer.files[existing] = entry } else { pointer.files.append(entry) }
            // The pointer follows each file, so a stop leaves the next fetch where this one was.
            try Self.write(pointer, in: package)
            completedFiles += 1
            completedBytes += file.size
            progress(completedFiles, completedBytes, manifest.files.count, totalBytes)
        }
        Self.excludeFromBackup(package)
        return manifest.nameToOpen(in: package).flatMap { Self.isGone($0, in: package) ? nil : $0 }
    }

    /// What is known of changes a person made with Edit Text that a version of a book brings in its text alone.
    private enum EditInTextAlone { case none, made(EditedText), unknown }

    /// The changes that the version `pointer` names, of the book at `package`, brings in its text and in nothing else.
    /// Since 0.6.10 they travel in a file of their own (`EditedTextTravel`), and an audiobook's are in its transcript.
    ///
    /// The record that went up with the text tells. Of one that can't be read, nothing is known.
    private func editInTextAlone(of pointer: StorePointer, in package: URL) async throws -> EditInTextAlone {
        let files = try await readManifest(named: pointer.manifest, for: pointer, in: package).manifest.files
        let bringing = [EditedTextTravel.fileName, PackageFileNames.transcriptFileName]
        guard files.contains(where: { $0.path == PackageFileNames.contentMarkdownFileName }),
              !files.contains(where: { bringing.contains($0.path) }),
              let record = files.first(where: { $0.path == TextMouthPaths.bookInfoFileName }) else { return .none }
        guard let staged = try? await stage(record, from: folder.bookFolder(pointer.bookID)) else { return .unknown }
        defer { try? FileManager.default.removeItem(at: staged) }
        guard let info = try? BookInfo.decodeRecordFile(Data(contentsOf: staged)) else { return .unknown }
        return info.state.editedText.map(EditInTextAlone.made) ?? .none
    }

    /// Whether the book at `package`, which `fetch` has just brought, came without its text (B275), and that text held, or
    /// may have held, changes a person made that nothing else of the version brings.
    func missesEditedText(in package: URL) async throws -> Bool {
        guard let pointer = Self.pointer(in: package),
              !pointer.files.contains(where: { $0.path == PackageFileNames.contentMarkdownFileName }) else { return false }
        if case .none = try await editInTextAlone(of: pointer, in: package) { return false }
        return true
    }

    /// Has the changes a person made to the text of the book at `package`, which `fetch` has just brought, travel in their
    /// own file from here on, where a TextMouth before 0.6.10 sent them in the text alone. This device's first reading of
    /// the book would otherwise put the text of the book's own file in their place, and send that with its next version.
    /// Only for a book that this device has never read: the text of one it has may be its own.
    func bringEditInTextAlone(in package: URL) async throws {
        guard let pointer = Self.pointer(in: package),
              pointer.files.contains(where: { $0.path == PackageFileNames.contentMarkdownFileName && $0.onThisDevice }),
              case .made(let edit) = try await editInTextAlone(of: pointer, in: package) else { return }
        let bytes = try Data(contentsOf: package.appendingPathComponent(PackageFileNames.contentMarkdownFileName))
        // The other devices write the text as it is, so it must give the bytes of the digest it travels with.
        guard FingerprintHasher.md5.digestOfData(bytes) == edit.cacheDigest, let text = ContentMarkdown.exactText(of: bytes) else { return }
        try Self.requirePackage(package, holding: pointer)
        try EditedTextTravel.write(EditedTextEnvelope(takenAt: edit.takenAt, digest: edit.cacheDigest, text: text), in: package)
    }

    // MARK: The steps a fetch and an update share

    /// Edit Audio and Kept Copies use this same package lock. Take it
    /// only for the synchronous check and install, never over a download.
    /// An update that finds an editor writing can try again later.
    static func lockAudio(in package: URL, changing paths: [String]) throws -> Int32? {
        guard paths.contains(where: {
            $0.hasPrefix(AudioEditPackage.folderName + "/") || $0 == BookOrigin.originalTakeFileName || $0 == BookOrigin.fileName
        }) else { return nil }
        do { return try AudioEditHistoryStore.lockPackage(package, bookFile: package.lastPathComponent) }
        catch AudioEditError.missingAudio { throw PackageGone() }
        catch { throw UpdateDeferred() }
    }

    /// The package went away while its files arrived: the book was deleted, or moved to another folder. The work
    /// stops there, and a book that moved goes on at its new place the next time it is fetched or updated.
    struct PackageGone: Error {}

    /// After waiting, a directory at the old path can belong to a
    /// different book, or hold a newer pointer. Leave either alone.
    static func requirePackage(_ package: URL, holding pointer: StorePointer) throws {
        // The pointer may be written before the first book file.
        _ = try localDestination(StorePointer.fileName, in: package)
        guard let stored = storedPointer(in: package) else { throw PackageGone() }
        /// Whether `current` is the pointer in hand, whatever TextMouth deleted meanwhile, which `write` keeps, and
        /// whichever TextMouth wrote it.
        func isInHand(_ current: StorePointer?) -> Bool {
            var current = current
            current?.deleted = pointer.deleted
            current?.notesDeletions = pointer.notesDeletions
            return current == pointer
        }
        // As it is stored first, for which no file is looked at.
        guard isInHand(stored) || isInHand(Self.pointer(in: package)) else { throw UpdateDeferred() }
    }

    /// Puts back each file of the book at `package` that a power cut cut short, or left zeros in, before it passes for a
    /// change made here and goes up over the good copies (B174). One that holds nothing at all is told without this
    /// (`StoreBackup.isEmptied`).
    ///
    /// Such a file isn't as the pointer has it, though no newer, and it shows where blocks were lost
    /// (`StoreBackup.canBeRemnant`). A change can look the same, so the store's own copy decides (`StoreBackup.isRemnant`).
    /// - Parameters:
    ///   - mayFetch: asked with a file's bytes before its copy is fetched.
    ///   - mayReplace: asked once the copy is here, since a person may have opened the book meanwhile.
    /// - Throws: `UpdateDeferred` while a doubtful file can't be compared, or the book is in use: it must not go up yet.
    ///   `SyncProblem.damaged` when its copy is no good either, which no later sync changes.
    func restoreRemnants(
        in package: URL, mayFetch: @Sendable (_ bytes: Int64) -> Bool, mayReplace: @Sendable () async -> Bool
    ) async throws {
        // A book that another sync folder knew has no good copy in this one.
        guard var pointer = Self.pointer(in: package), pointer.storeID == storeID else { return }
        // The files of a book replaced before it was downloaded are to be known before it goes up (B255).
        pointer = try await deferringUnlessDamaged { try await learningFiles(of: pointer, in: package) }
        // A time of 0 marks a file put here on purpose, as by Replace Existing.
        for (index, known) in pointer.files.enumerated() where known.onThisDevice && known.travels && known.modified != 0 {
            let url = package.appendingPathComponent(known.path)
            /// Asked again once the copy is here: the file may have been saved or deleted meanwhile.
            func isDoubtful() throws -> Bool {
                try FileManager.default.fileExists(atPath: url.path)
                    && StoreBackup.canBeRemnant(url, size: known.size, modified: known.modified)
            }
            guard !StoreBackup.isAsRecorded(url, by: known), try isDoubtful(),
                  !StoreBackup.isEmptied(url, size: known.size), try FileDigest.sha256(of: url) != known.sha256 else { continue }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            guard mayFetch(known.size) else { throw UpdateDeferred() }
            let staged = try await deferringUnlessDamaged { [pointer] in
                try await stage(known.manifestEntry, from: folder.bookFolder(pointer.bookID))
            }
            defer { try? FileManager.default.removeItem(at: staged) }
            guard await mayReplace() else { throw UpdateDeferred() }
            // Repair can replace an edit or take just as a fetch can.
            let writer = try Self.lockAudio(in: package, changing: [known.path])
            defer { if let writer { close(writer) } }
            try Self.requirePackage(package, holding: pointer)
            guard try isDoubtful(), try StoreBackup.isRemnant(url, of: staged) else { continue }
            try Self.moveIn(staged, to: known.path, in: package)
            pointer.files[index].modified = Self.modified(url)
            try Self.write(pointer, in: package)
            DiagnosticLog.event(.storage, "SYNC_BACKUP: a file of a book was cut short, and is whole again") // l10n: no (debug log text)
        }
    }

    /// What `read` reads of the sync folder. A book whose copy there is damaged is passed by for this launch, as after any
    /// other error, since each sync would download it again. Whatever else goes wrong, a later sync tries again.
    private func deferringUnlessDamaged<Value>(_ read: () async throws -> Value) async throws -> Value {
        do { return try await read() } catch {
            if case SyncProblem.damaged = error { throw error }
            throw UpdateDeferred()
        }
    }

    /// `pointer`, that of the package at `package`, once it says what a replacement took the place of, where the book had
    /// never been downloaded here (`StorePointer.replacementVersion`): the version it names tells. Every other pointer is
    /// returned as it is, and nothing is read.
    func learningFiles(of pointer: StorePointer, in package: URL) async throws -> StorePointer {
        guard pointer.formatVersion == StorePointer.replacementVersion, pointer.unheld == nil,
              !pointer.files.contains(where: \.travels) else { return pointer }
        let manifest = try await storedManifest(named: pointer.manifest, of: pointer.bookID)
        try Self.requirePackage(package, holding: pointer)
        try Self.handOn(Self.placeholderPointer(storeID: storeID, manifestName: pointer.manifest, manifest: manifest), to: package)
        return Self.pointer(in: package) ?? pointer
    }

    /// Reads the manifest `name` of the book `bookID` from the folder and checks it. The manifest's name is
    /// the digest of its bytes, so a damaged or swapped file is refused (`.damaged`), and every path and blob
    /// name in it is checked (`isSafe`) before anything is written or read. One that a later TextMouth wrote is
    /// whole, but not for this one to read (`.laterVersion`).
    func storedManifest(named name: String, of bookID: UUID) async throws -> StoreManifest {
        let data = try await folder.access.read(folder.bookFolder(bookID).appendingPathComponent(name), within: perFile)
        guard StoreBackup.manifestName(for: data) == name else { throw SyncProblem.damaged(file: name) }
        let manifest = try SyncFormats.decodeManifest(data, named: name)
        guard manifest.bookID == bookID else { throw SyncProblem.damaged(file: name) }
        if let unsafe = manifest.files.first(where: { !Self.isSafe($0) }) { throw SyncProblem.damaged(file: unsafe.path) }
        return manifest
    }

    /// Reads the manifest `name` of the book from the folder (`storedManifest`), and settles what an older TextMouth
    /// left unclear in it.
    /// An older writer may have sent a real revision or a stale download.
    /// Return every disputed blob separately so it can be kept before
    /// the caller commits to restoring the known version. So are the files that this volume can't hold (`split`), nil for
    /// none.
    func readManifest(
        named name: String, for pointer: StorePointer, in package: URL, source recorded: String? = nil
    ) async throws -> (manifest: StoreManifest, conflicts: [StoreManifest.File], unheld: [StoreManifest.File]?) {
        // Validate the whole legacy manifest first. Neither an update nor
        // a full fetch should read, restore or track a local safety copy.
        var manifest = try await storedManifest(named: name, of: pointer.bookID)
        // 0.6.9 could label the recorded source "other". The local
        // record resolves that ambiguity where one is available.
        // It calls the safety copies it doesn't know content, too, on a
        // device someone went back to it on: those are told by their names.
        lazy var source = recorded ?? StoredBookRecord.sourceName(in: package)
        lazy var known = Dictionary(pointer.files.map { ($0.path, $0) },
                                    uniquingKeysWith: { first, _ in first })
        // It also sent the temporary file of a save it was stopped in.
        manifest.files.removeAll { SaveTemporaryNames.isTemporary(($0.path as NSString).lastPathComponent) }
        let listed = manifest.files
        // The names of the book's own files, a folder's just once.
        lazy var sources = Set(listed.lazy.filter { file in
            file.role == "content" && !PackageFileNames.isKindlePageFile(file.path) && !Self.isNamedAsKeptHere(file.path)
        }.map { PackageFileNames.topLevelName($0.path) })
        // An older TextMouth that took a replacement leaves the former
        // file in its package, and goes on listing it beside the new one.
        lazy var listsReplacement = sources.count == 2 && sources.contains(where: StoreBackup.isOrdinarySource)
        // A checked replacement can be away, or the row can still have
        // its placeholder name after a stop. The pointer then tells us
        // which ordinary name the last backup had to put back.
        lazy var replacement = pointer.files.first { file in
            (file.cacheNamedSource == false || PackageFileNames.isSource(file.path, of: source))
                && StoreBackup.isOrdinarySource(file.path)
        }
        // Replace Existing carries the old pointer into a package with
        // a new source. Until the first backup that source is here but
        // unlisted. A peer can have revised the old name in the meantime.
        lazy var hasReplacement: Bool = {
            guard !pointer.files.isEmpty, let source, StoreBackup.isOrdinarySource(source),
                  Self.isSafePackagePath(source), known[source] == nil else { return false }
            return FileManager.default.fileExists(atPath: package.appendingPathComponent(source).path)
        }()
        var conflicts: [StoreManifest.File] = []
        manifest.files = try manifest.files.compactMap { file in
            if file.role == "content", StoreBackup.couldBeCacheNamedSource(file.path) {
                let isUnmarked = file.cacheSourceMark == nil
                // Neither the book to open nor a second copy of it.
                if isUnmarked, listsReplacement { return nil }
                if hasReplacement, StoreBackup.isReplacedSource(file.path, by: source) {
                    // Save the peer's version without giving the book two
                    // sources or pointing its row away from the replacement.
                    conflicts.append(file)
                    return nil
                }
                // A marked source is the book its writer holds, even where
                // it took the place of an ordinary file.
                guard isUnmarked else { return file }
                // The same race can end after our upload. An old writer
                // lists just the former name, so dropping the ordinary one
                // as a deletion would leave no book. Keep its checked entry
                // even after Remove Download, and restore it on the next backup.
                if sources.count == 1, let prior = replacement, StoreBackup.isReplacedSource(file.path, by: prior.path) {
                    if prior.sha256 != file.sha256 { conflicts.append(file) }
                    return try Self.recoveredSource(prior)
                }
                // The version's only book file is the book, also on a
                // device that never had it: an older protected backup
                // can have left it out until its password was removed.
                let prior = known[file.path]
                guard sources.count == 1 || prior?.isCacheNamedSource == true
                        || PackageFileNames.isSource(PackageFileNames.topLevelName(file.path), of: source) else { return file }
                // A checked pointer wins over an older writer. A pointer
                // from that writer is itself suspect: take the manifest
                // and preserve any differing local file on installation.
                if let prior, prior.cacheNamedSource != nil, prior.sha256 != file.sha256 {
                    conflicts.append(file)
                    return try Self.source(file, knownAs: prior)
                }
                var own = file
                own.cacheNamedSource = true
                return own
            }
            guard PackageFileNames.isKeptCopy(file.path) else { return file }
            let isRecorded = !PackageFileNames.isKeptCopy(file.path, source: source)
            if file.role == "content" { return isRecorded || !Self.isNamedAsKeptHere(file.path) ? file : nil }
            guard isRecorded else { return nil }
            return try Self.source(file, knownAs: known[file.path])
        }
        // A protected book's old backup can omit the source altogether.
        // Never drop the only reference to its blob after Remove Download.
        // An ordinary replacement naming its own source still takes over.
        if !manifest.files.contains(where: { $0.role == "content" }) {
            for prior in known.values where !prior.onThisDevice && prior.isCacheNamedSource {
                guard !manifest.files.contains(where: { $0.path == prior.path }) else { continue }
                manifest.files.append(try Self.recoveredSource(prior))
            }
        }
        // The same omission can arrive after a replacement has been
        // uploaded, or from a device whose package lost the book's files,
        // tracks as well. A version that lists none of them is no evidence
        // that any should be deleted.
        if sources.isEmpty {
            for prior in pointer.files where prior.role == "content" {
                // One named like a kept copy that is here stays without this (`entriesToKeep`). Away, it is known by nothing
                // but this digest (B178).
                guard StoreBackup.travels(prior.path) || (prior.reservedContent == true && !prior.onThisDevice),
                      !manifest.files.contains(where: { $0.path == prior.path }) else { continue }
                manifest.files.append(try Self.recoveredSource(prior))
            }
        }
        // A TextMouth before 0.6.11 sends a file that a power cut emptied as a change. The one known here stays in its
        // place, and the next backup sends it again (B174).
        for (index, file) in manifest.files.enumerated() where file.size == 0 && file.travels {
            guard let prior = known[file.path], prior.size > 0 else { continue }
            manifest.files[index] = try Self.recoveredSource(prior)
            manifest.files[index].role = file.role
        }
        let (held, unheld) = manifest.split(forVolumeOf: package, holding: pointer)
        return (held, conflicts, unheld.isEmpty ? nil : unheld)
    }

    /// Older versions can list stale bytes of a book with a reserved
    /// name. Leave a local copy in place for the next backup. A file
    /// that is away keeps its digest. With no prior copy, take the one
    /// the manifest lists.
    private static func source(_ file: StoreManifest.File, knownAs known: StorePointer.File?) throws -> StoreManifest.File? {
        if let known {
            guard !known.onThisDevice else { return nil }
            return try recoveredSource(known)
        }
        var own = file
        own.role = "content"
        return own
    }

    /// This digest came from the pointer, so check it just like an
    /// incoming entry. The manifest still lacks these bytes. False in
    /// this in-memory entry asks the next backup to put them back (B141).
    private static func recoveredSource(_ prior: StorePointer.File) throws -> StoreManifest.File {
        var own = prior.manifestEntry
        guard isSafe(own) else { throw SyncProblem.damaged(file: own.path) }
        own.role = "content"
        if prior.isCacheNamedSource || prior.reservedContent == true || StoreBackup.travels(prior.path) { own.cacheNamedSource = false }
        return own
    }

    /// Whether `path` is exactly what TextMouth calls a safety copy: the marker, then the time it was kept
    /// (`LibraryIndexQuarantine.copyURL`), as in "bookInfo.json.edited-20261220T081530Z", with "-2" for the second
    /// of one second, or a kept download's digest. A book's own file with such a beginning goes on otherwise: no
    /// file without an extension is imported.
    static func isNamedAsKeptHere(_ path: String) -> Bool {
        PackageFileNames.isKeptDownload(path)
            || path.range(of: #"\.edited-\d{8}T\d{6}Z(-\d+)?$"#, options: .regularExpression) != nil
    }

    /// Fetches the blob of `file` from `bookFolder` into `Staging/` and checks it against the manifest's size
    /// and SHA-256. A blob that doesn't match is `.damaged`, and what came of it goes at once: every later sync can ask
    /// for it again, and the copies would fill the disk until the next launch.
    func stage(_ file: StoreManifest.File, from bookFolder: URL) async throws -> URL {
        let staged = staging.appendingPathComponent(UUID().uuidString.lowercased())
        try await folder.access.fetch(bookFolder.appendingPathComponent(file.blob), to: staged, within: perFile)
        let size = (try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
        guard size == file.size, try FileDigest.sha256(of: staged) == file.sha256 else {
            try? FileManager.default.removeItem(at: staged)
            throw SyncProblem.damaged(file: file.blob)
        }
        return staged
    }

    /// Fetches the blob of `file` as `stage` does, but returns nil for a text or an index read from the book's own files
    /// (`isReading`) whose copy in the sync folder is damaged (B275). No device may have those bytes any more, since each
    /// reads the book for itself, and the book must not stay away for them.
    func stageUnlessDamagedReading(_ file: StoreManifest.File, from bookFolder: URL) async throws -> URL? {
        do {
            return try await stage(file, from: bookFolder)
        } catch SyncProblem.damaged where file.isReading {
            // Log only the kind of derived file, never a name from the manifest.
            let kind = file.path == PackageFileNames.contentIndexFileName ? "index" : "text" // l10n: no (debug log text)
            DiagnosticLog.event(.storage, "SYNC_RUN: a book's \(kind) is damaged in the sync folder. The book is read here") // l10n: no (debug log text)
            return nil
        }
    }

    /// Removes the index of the book at `package` when `damaged`, the readings that didn't come, name it: an index still
    /// here describes the files of an earlier version, which nothing checks in an audiobook. The next opening makes one.
    /// An older text stays, since it holds the words that the places saved here are found by.
    static func removeIndex(damaged: [StoreManifest.File], in package: URL) throws {
        let index = package.appendingPathComponent(PackageFileNames.contentIndexFileName)
        guard damaged.contains(where: { $0.path == PackageFileNames.contentIndexFileName }),
              FileManager.default.fileExists(atPath: index.path) else { return }
        try FileManager.default.removeItem(at: index)
    }

    /// Moves the checked file `staged` to `path` in `package`: over the old version in one step, so the book
    /// never has a half file under its name, or into place where there was none. It is on the disk first, or a power
    /// cut could leave the name over no bytes, which the next backup would take for a change made here (B174).
    ///
    /// A package that is gone stays gone (`PackageGone`). Made again, it would hold files no list shows, until the
    /// next launch took them for a book and brought the deleted one back.
    static func moveIn(_ staged: URL, to path: String, in package: URL) throws {
        try SavedFile.flushAllToDisk(at: staged)
        let (destination, item) = try localDestination(path, in: package, creatingFolders: true)
        guard let item, item.st_nlink > 1 else { return try SavedFile.moveReplacing(staged, destination) }

        // moveReplacing makes the old file writable. With another hard link,
        // replace just this name in the package.
        let ready = try readied(staged, for: destination)
        defer { try? FileManager.default.removeItem(at: ready) }
        try SavedFile.renameReplacing(ready, destination)
    }

    /// Moves `staged` to a private name beside the file at `destination`, whose tags and creation date it takes from a copy of
    /// the metadata: that file itself isn't touched. A backup, a sync, and a move of the library leave such a name out
    /// (`SaveTemporaryNames`), so what a stop leaves there is no file of the book's.
    static func readied(_ staged: URL, for destination: URL) throws -> URL {
        let ready = destination.deletingLastPathComponent().appendingPathComponent(SavedFile.temporaryName())
        let flags = copyfile_flags_t(COPYFILE_METADATA | COPYFILE_EXCL | COPYFILE_NOFOLLOW)
        do {
            guard copyfile(destination.path, ready.path, nil, flags) == 0 else { throw POSIXError(errno: errno) }
            try SavedFile.moveReplacing(staged, ready)
            return ready
        } catch {
            try? FileManager.default.removeItem(at: ready)
            throw error
        }
    }

    /// A file's modification time in milliseconds, as a pointer records it; 0 when it can't be told.
    static func modified(_ url: URL) -> Int64 {
        // A URL remembers the date it was last asked for, even once a
        // download has put another file in that place.
        var url = url
        url.removeAllCachedResourceValues()
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return date.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    /// Leaves a fetched package out of iCloud Backup on the iPhone, as `ImportScratchSpace`
    /// does for its folder: the books are in the sync folder, and a device backup of them
    /// would hold them twice. Does nothing on the Mac.
    private static func excludeFromBackup(_ package: URL) {
        #if os(iOS)
        var url = package
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }
}
