import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// The files other apps send, which iOS puts in the app's Inbox
/// (`Documents/Inbox`), from their arrival until the library has them (B274).
///
/// A file stays in the Inbox while it is imported, since only a scratch copy
/// of it is. Whatever ends the import, a failure, Cancel Import or TextMouth's
/// closing, the file is still here, to be tried again or removed. Two things
/// remove it: the library having all it holds, and the listener.
///
/// A value type over a folder it is given, so the Mac's tests decide every
/// case. It names the files to remove and removes none itself.
struct PhoneSentFiles {
    /// A file in the Inbox that the library doesn't have.
    struct Kept: Identifiable, Equatable, Sendable {
        let url: URL
        /// What it takes on this device.
        let bytes: Int64
        /// Its name with the extension: the Inbox holds one file of a name.
        var id: String { url.lastPathComponent }
    }

    /// A file handed over, and what is known of its import.
    private struct Item {
        let file: URL
        /// The path of its scratch copy.
        let copyPath: String
        /// Whether the library tells how its import ended, as of a book and
        /// of each volume of an archive. Of a part of another file's book, a
        /// playlist's track, a transcript or a page file, it tells nothing.
        let isBook: Bool
        /// Whether the library has all it holds; nil until its import ends.
        var cameIn: Bool?
        /// The books needed at cleanup, with the path each import read them from: a folder's are reported separately.
        var required: [(path: String, books: [UUID])] = []
        /// Whether only files in it were told of, as of a folder of several
        /// books: Cancel Import may have left others out.
        var isToldOfInParts = false
        /// Whether it stays though the library has its book, for what came
        /// beside it (`leaveOut(companionsOf:withItsBook:)`).
        var isLeftOut = false

        /// A folder can report many books separately. Keep the IDs even across a failed save.
        mutating func note(_ source: URL, wholeIn books: [UUID]?) {
            isToldOfInParts = isToldOfInParts || source.standardizedFileURL.path != copyPath
            cameIn = books != nil && (cameIn ?? true)
            if let books { required.append((source.path, books)) }
        }

        /// Whether the library still has every book needed. Replace Existing lists the new copy under the old one's ID,
        /// so a lone book is also known by the path it came from, in `importedPaths`. What the new copy brought and
        /// lost to the old one, as a transcript in an archive, has the file left out already (`isLeftOut`).
        func isStillWhole(stillListed: (UUID) -> Bool, importedPaths: Set<String>) -> Bool {
            !required.isEmpty && required.allSatisfy { path, books in
                !books.isEmpty && (books.allSatisfy(stillListed) || (books.count == 1 && importedPaths.contains(path)))
            }
        }
    }

    /// Files sent together, from the hand-over of their copies on.
    private struct Batch {
        /// The files, in the order they were sent.
        var items: [Item]
        /// What Cancel Import cancels of them.
        let cancellation: ImportCancellation
        /// A list left out before handoff can still need a shared track on retry.
        let allCopied: Bool
    }

    /// The Inbox; nil without one, when nothing counts as sent.
    let inbox: URL?
    /// The files handed over since the last `settle()`.
    private var batches: [Batch] = []

    /// The files of `inbox`, none handed over yet.
    init(inbox: URL?) {
        self.inbox = inbox
    }

    // MARK: Looking

    /// Whether `url` is the app's own copy, in its Inbox. A file opened in
    /// place is another app's, and is never touched.
    func isSent(_ url: URL) -> Bool {
        inbox.map { PhoneImportCopyPlan.isInside(url, folder: $0) } ?? false
    }

    /// Those of `urls` that were sent and are still in the Inbox.
    func stillHere(_ urls: [URL]) -> [URL] {
        urls.filter { isSent($0) && FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The files of the Inbox named `names` that are still there.
    func files(named names: [String]) -> [URL] {
        guard let inbox else { return [] }
        return stillHere(names.map { inbox.appendingPathComponent($0) })
    }

    /// The files handed over whose fate `settle()` has yet to decide.
    var underWay: [URL] { batches.flatMap { $0.items.map(\.file) } }

    /// Everything in `inbox`, by name, with its size. It reads the disk, so
    /// it is called off the main thread.
    static func list(in inbox: URL?) -> [Kept] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        return contents(of: inbox, fetching: Array(keys)).map { url in
            let values = try? url.resourceValues(forKeys: keys)
            let isFolder = values?.isDirectory == true
            return Kept(url: url, bytes: isFolder ? PublicationFolder.byteCount(of: url) : Int64(values?.fileSize ?? 0))
        }
        .sortedStably { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    /// What `inbox` holds, hidden files too, which nothing else would ever show.
    private static func contents(of inbox: URL?, fetching keys: [URLResourceKey] = []) -> [URL] {
        inbox.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: keys) } ?? []
    }

    // MARK: Following an Import

    /// Notes that `files`, sent together, were copied to `copies`, in the same
    /// order, which are now handed to the library: `books` of them as books of
    /// their own or as an archive's later volumes, each of which the library
    /// tells of. `cancellation` is what Cancel Import cancels of that import.
    mutating func handOver(_ files: [URL], copiedTo copies: [URL], books: [URL], cancellation: ImportCancellation, allCopied: Bool = true) {
        guard files.contains(where: isSent) else { return }
        let bookSet = Set(books)
        let items = files.mapPairs(with: copies) { file, copy in
            Item(file: file, copyPath: copy.standardizedFileURL.path, isBook: bookSet.contains(copy))
        }
        batches.append(Batch(items: items, cancellation: cancellation, allCopied: allCopied))
    }

    /// Notes how the import of `source` ended, a scratch copy or a file in
    /// one: `books` holds the IDs that account for it, nil on failure. One failure among a
    /// folder's files counts for the folder.
    /// - Returns: The sent file it was copied from; nil for any other.
    mutating func ended(_ source: URL, wholeIn books: [UUID]?) -> URL? {
        let path = source.standardizedFileURL.path
        for batch in batches.indices.reversed() {
            guard let place = batches[batch].items.firstIndex(where: {
                Library.isPath(path, inTreeAt: $0.copyPath)
            }) else { continue }
            batches[batch].items[place].note(source, wholeIn: books)
            let file = batches[batch].items[place].file
            return isSent(file) ? file : nil
        }
        return nil
    }

    /// Notes that the transcripts, page file or correction file copied beside `source`, the scratch copy of a book that
    /// the library has, are in no book (B281): the listener discarded the new copy they came in with, or the older
    /// copy's transcript was kept. They stay, and with `withItsBook` the files of that book do too, which they are of
    /// no use without. An archive holds its companions inside it, so it stays with all its volumes even when
    /// the listener kept the recording. A single recording without companions goes as ever.
    /// - Returns: The sent files that stay so, which no alert told of.
    mutating func leaveOut(companionsOf source: URL, withItsBook: Bool) -> [URL] {
        let copy = source.standardizedFileURL
        let folder = copy.deletingLastPathComponent().path + "/"
        let isArchive = ArchiveInspection.isArchiveOrCompressedFile(named: copy.lastPathComponent)
        for batch in batches.indices.reversed() {
            let items = batches[batch].items
            let together = items.indices.filter { items[$0].copyPath.hasPrefix(folder) }
            guard !together.isEmpty else { continue }
            let companions = together.filter { !items[$0].isBook && items[$0].cameIn == nil && Self.goesWithABook(items[$0].copyPath) }
            // Each archive has its own scratch folder, shared only with its later volumes.
            let holdsArchive = isArchive && together.contains { items[$0].copyPath == copy.path }
            guard holdsArchive || !companions.isEmpty else { return [] }
            let staying = withItsBook || holdsArchive ? together : companions
            for place in staying { batches[batch].items[place].isLeftOut = true }
            return staying.map { items[$0].file }.filter(isSent)
        }
        return []
    }

    /// Whether the file at `path`, by its extension, is one a book only takes along: a transcript, a Kindle book's page
    /// file, or a WavPack file's correction. A playlist's track is not, since the library's own copy has its sound.
    private static func goesWithABook(_ path: String) -> Bool {
        let ending = (path as NSString).pathExtension.lowercased()
        return TimedTextFormat.cueFileFormat(forExtension: ending) != nil || ending == KindlePageFile.fileExtension
            || ending == OwnAudioFormat.wavPack.companionExtension
    }

    /// Forgets the files handed over, whose imports are all over.
    ///
    /// Nothing tells of a file that came in as part of another's book. It
    /// shares the fate of the books sent with it, and stays unless every one
    /// of them came in. A book nothing told of stays: its import was
    /// cancelled, or a question about it. Of a file sent again the last
    /// import decides.
    /// - Parameter stillListed: Checks the current library, after duplicate questions and any removals (B311).
    /// - Parameter importedPaths: Where the books listed now were imported from (`Book.sourceFilePath`).
    /// - Parameter save: Puts the library's index with its new books on the
    ///   disk, and says whether it could; asked only if a file may go.
    /// - Returns: The files the library has, which can be removed, and the
    ///   books that stay though no alert told of them. Nil, with nothing
    ///   forgotten, while the index can't be written.
    mutating func settle(
        stillListed: (UUID) -> Bool, importedPaths: Set<String>, saving save: () -> Bool
    ) -> (whole: [URL], untold: [URL])? {
        // By name, since iOS and a listing of the Inbox spell one path in two ways.
        var fates: [String: (file: URL, isWhole: Bool, isUntold: Bool)] = [:]
        for batch in batches {
            let isCancelled = batch.cancellation.isCancelled
            /// A missing book or a folder interrupted partway through stays without a prior alert.
            func howEnded(_ item: Item) -> Bool? {
                guard item.cameIn == true else { return item.cameIn }
                guard !(isCancelled && item.isToldOfInParts),
                      item.isStillWhole(stillListed: stillListed, importedPaths: importedPaths) else { return nil }
                return true
            }
            let books = batch.items.filter(\.isBook)
            let allCameIn = batch.allCopied && !isCancelled && !books.isEmpty && books.allSatisfy { howEnded($0) == true }
            for item in batch.items where isSent(item.file) {
                let end = howEnded(item)
                let companion = !item.isBook && item.cameIn == nil
                fates[item.file.lastPathComponent] = (
                    item.file, !item.isLeftOut && (end ?? (allCameIn && companion)), !item.isLeftOut && end == nil && item.isBook
                )
            }
        }
        let whole = fates.values.filter(\.isWhole).map(\.file)
        guard whole.isEmpty || save() else { return nil }
        batches = []
        return (whole, fates.values.filter(\.isUntold).map(\.file))
    }

    // MARK: Volumes

    /// `files`, sent or sent again, with the other volumes of their RAR archives that the Inbox already holds (B281):
    /// volumes sent one by one come together there, since each on its own could only fail. Of each set the first
    /// volume and those that follow it without a gap are taken, also while an import of them that began without
    /// `files` is still under way: it can only fail, and the last import decides at settlement. A file that is no
    /// volume, and a volume whose first is not there, adds nothing. It reads the Inbox's names only.
    static func withVolumes(_ files: [URL], in inbox: URL?) -> [URL] {
        volumeSelection(files, in: inbox).files
    }

    /// The files to copy, and any name to restore only on a scratch copy.
    /// Keep the Inbox URL throughout so settlement never drops a different file.
    static func volumeSelection(_ files: [URL], in inbox: URL?) -> (files: [URL], names: [URL: String]) {
        /// Whether `url` lies in the Inbox.
        func isInInbox(_ url: URL) -> Bool { inbox.map { PhoneImportCopyPlan.isInside(url, folder: $0) } ?? false }
        let volumes = files.filter {
            (RARVolumeNames.isFirstVolume($0.lastPathComponent) || RARVolumeNames.isLaterVolume($0.lastPathComponent))
                && isInInbox($0)
        }
        guard !volumes.isEmpty else { return (files, [:]) }
        var held = contents(of: inbox).dictionaryKeepingFirst { (CompanionFiles.caseFolded($0.lastPathComponent), $0) }
        var taken = Set(files.map { CompanionFiles.caseFolded($0.lastPathComponent) })
        let names = retryNames(of: volumes, held: held, taken: taken)
        for (file, name) in names { held[CompanionFiles.caseFolded(name)] = file }
        var all = files
        /// Adds `file` unless it is among them already.
        func take(_ file: URL) {
            if taken.insert(CompanionFiles.caseFolded(file.lastPathComponent)).inserted { all.append(file) }
        }
        for volume in volumes {
            let name = names[volume] ?? volume.lastPathComponent
            let firstNames = RARVolumeNames.isLaterVolume(name) ? RARVolumeNames.firstNames(ofSetWith: name) : [name]
            guard let first = firstNames.firstResult({ held[CompanionFiles.caseFolded($0)] }) else { continue }
            let later = RARVolumeNames.laterVolumes(after: names[first] ?? first.lastPathComponent, stoppingAtGap: true) {
                held[CompanionFiles.caseFolded($0)]
            }
            guard !later.isEmpty || RARVolumeNames.isLaterVolume(name) else { continue }
            take(first)
            later.forEach { take($0.item) }
        }
        return (all, names)
    }

    /// iOS appends "-1", "-2" and so on when a volume arrives again.
    /// A literal set wins. Only replace an unselected earlier copy that
    /// still has a partner, and only when the new copy is unambiguous.
    private static func retryNames(
        of volumes: [URL], held: [String: URL], taken: Set<String>, checkingHeaders: Bool = false
    ) -> [URL: String] {
        /// A later volume wants its first. A first wants its next volume.
        func hasPartner(_ name: String) -> Bool {
            if RARVolumeNames.isLaterVolume(name) {
                return RARVolumeNames.firstNames(ofSetWith: name).contains { held[CompanionFiles.caseFolded($0)] != nil }
            }
            guard let next = RARVolumeNames.next(after: name, byParts: RARVolumeNames.isPartName(name)) else { return false }
            return held[CompanionFiles.caseFolded(next)] != nil
        }
        var retries: [String: [URL]] = [:]
        for file in volumes {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let dash = stem.lastIndex(of: "-"), dash != stem.startIndex else { continue }
            let suffix = stem[stem.index(after: dash)...]
            guard !suffix.isEmpty, suffix.first != "0", suffix.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
            let key = CompanionFiles.caseFolded(String(stem[..<dash]) + "." + file.pathExtension)
            guard let old = held[key], !taken.contains(key), !hasPartner(file.lastPathComponent) else { continue }
            // A conventional set is settled by its names. Numbered files without
            // ".part" need the header check on Try Again before any name changes.
            if checkingHeaders {
                guard !hasPartner(old.lastPathComponent) else { continue }
            } else if !hasPartner(old.lastPathComponent) { continue }
            retries[key, default: []].append(file)
        }
        var names: [URL: String] = [:]
        for (key, files) in retries where files.count == 1 {
            if let file = files.first { names[file] = held[key]?.lastPathComponent }
        }
        return names
    }

    // MARK: Trying Again

    /// `files`, to be imported again, with what else of `inbox` their import
    /// takes in: a playlist's tracks, a book's page file, an archive's later
    /// volumes. Each stayed as a file of its own, and without them the import
    /// could only fail again. The names to restore on the copies come from
    /// checking the files' headers, so this runs off the main thread.
    static func withCompanions(_ files: [URL], in inbox: URL?) -> (files: [URL], names: [URL: String]) {
        let names = Set(files.map(\.lastPathComponent))
        let others = contents(of: inbox).filter { !names.contains($0.lastPathComponent) }
        /// Those of `urls` that would be imported as books of their own.
        func books(among urls: [URL]) -> Set<URL> {
            let copies = PhoneImportCopyPlan.bookCopies(urls, cancellation: ImportCancellation())
            return Set(LibraryViewModel.bookSources(copies).books)
        }
        let all = files + others
        var companions = books(among: others).subtracting(books(among: all))
        var restored: [URL: String] = [:]
        // A volume sent alone can be tried again after its partners
        // arrive. Check their local headers here, off the main thread.
        if files.contains(where: { $0.pathExtension.lowercased() == "rar" }) {
            let selected = Set(files)
            let sets = (try? PhoneImportCopyPlan.numberedSets(in: all, from: all)) ?? []
            for set in sets where !selected.isDisjoint(with: set) { companions.formUnion(set) }

            // Prefer a set that already works. A resent "Book 2-1.rar" may
            // replace Book 2 only if its own header fits beside Book 1.
            let unmatched = selected.subtracting(sets.joined()).filter { $0.pathExtension.lowercased() == "rar" }
            let held = all.grouped { CompanionFiles.caseFolded($0.lastPathComponent) }
                .compactMapValues { $0.count == 1 ? $0.first : nil }
            let retries = retryNames(
                of: Array(unmatched), held: held, taken: Set(names.map(CompanionFiles.caseFolded)), checkingHeaders: true)
            if !retries.isEmpty {
                let displaced = Set(retries.values.compactMap { held[CompanionFiles.caseFolded($0)] })
                let available = all.filter { !displaced.contains($0) }
                let checked = try? PhoneImportCopyPlan.numberedSets(in: available, from: available, renaming: retries)
                for set in checked ?? [] where set.contains(where: { retries[$0] != nil }) {
                    companions.formUnion(set)
                    for file in set {
                        guard let name = retries[file], let earlier = held[CompanionFiles.caseFolded(name)] else { continue }
                        companions.remove(earlier)
                        restored[file] = name
                    }
                }
            }
        }
        return (files + others.filter(companions.contains), restored)
    }
}
