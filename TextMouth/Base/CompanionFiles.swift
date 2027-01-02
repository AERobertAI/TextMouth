import Foundation

/// Files that go with another file chosen beside them, which that file's import takes in itself:
/// a transcript file with its audio (`TranscriptPairing`, FMT23), a page file with
/// its Kindle book (`KindlePageFile`, DR13), and a WavPack correction file with its audio
/// (`OwnAudioConverter.companion(of:)`).
package enum CompanionFiles {

    /// One name in one selection folder. Only the stem is case-folded,
    /// so separate folders on a case-sensitive disk keep their own books.
    package struct SelectionKey: Hashable {
        package let parent: String?
        package let stem: String

        /// Use the source folder from before the iPhone's scratch copy.
        /// A selection of names alone shares one unnamed folder.
        package init(_ item: URL, in folder: URL?) {
            parent = folder?.standardizedFileURL.path
            stem = CompanionFiles.caseFolded(item.deletingPathExtension().lastPathComponent)
        }
    }

    /// Match loose picks before any download. A repeated choice keeps
    /// the first copy. Distinct spellings in one folder are separate
    /// owners, so only an exact stem can choose between them.
    package static func chosenFiles(
        forItemsNamed names: [String], withExtensions endings: [String], ownerExtensions: [String],
        subsidiaryExtension: String? = nil, keepingUnmatched: Bool = false, source: (Int) -> URL?
    ) -> [Int: Int] {
        guard names.contains(where: { endings.contains(($0 as NSString).pathExtension.lowercased()) }) else { return [:] }
        var owners: [SelectionKey: [String: Int]] = [:]
        var firstOwner: [String: Int] = [:]
        var files: [(key: SelectionKey, stem: String, index: Int)] = []
        for (index, name) in names.enumerated() {
            let item = URL(fileURLWithPath: name, isDirectory: false)
            let ext = item.pathExtension.lowercased()
            let companion = endings.contains(ext)
            guard companion || ownerExtensions.contains(ext) else { continue }
            let key = SelectionKey(item, in: source(index)?.deletingLastPathComponent())
            let stem = item.deletingPathExtension().lastPathComponent
            if companion {
                files.append((key, stem, index))
            } else if owners[key]?[stem] == nil {
                owners[key, default: [:]][stem] = index
                if keepingUnmatched, let parent = key.parent, firstOwner[parent] == nil { firstOwner[parent] = index }
            }
        }

        var matches: [Int: Int] = [:]
        var taken: [Int: Set<String>] = [:]
        /// A folder can take both .vtt and .srt, but only one of each
        /// name, so exact stems choose first, wherever they stand in the
        /// selection. Keep a differently named caption nearby for the importer
        /// to explain Attach Transcript. Never guess between spellings.
        func pair(_ picks: [(key: SelectionKey, stem: String, index: Int)]) {
            for exactly in [true, false] {
                for pick in picks where (owners[pick.key]?[pick.stem] != nil) == exactly {
                    let match: Int?
                    if let choices = owners[pick.key] {
                        match = choices[pick.stem] ?? (choices.count == 1 ? choices.first?.value : nil)
                    } else {
                        match = pick.key.parent.flatMap { firstOwner[$0] }
                    }
                    guard let owner = match, taken[owner, default: []].insert(caseFolded(names[pick.index])).inserted else { continue }
                    matches[pick.index] = owner
                }
            }
        }
        // A neighbor takes precedence over a file in a subsidiary folder,
        // even when that folder's file came first in the selection.
        pair(files)
        guard let subsidiaryExtension else { return matches }
        pair(files.compactMap { file in
            guard owners[file.key] == nil, let parent = file.key.parent else { return nil }
            let folder = URL(fileURLWithPath: parent, isDirectory: true)
            guard folder.pathExtension.lowercased() == subsidiaryExtension else { return nil }
            let outer = SelectionKey(folder, in: folder.deletingLastPathComponent())
            return outer.stem == file.key.stem ? (outer, folder.deletingPathExtension().lastPathComponent, file.index) : nil
        })
        return matches
    }

    /// Prefer the source's exact stem in every spelling of the extension.
    /// On a disk that distinguishes case, a fallback needs both a unique
    /// companion and no other possible owner in this very folder. For
    /// example, a second .wv can claim a .wvc but a same-name MP3 cannot.
    /// Tests supply the names and lookup of a case-sensitive volume.
    package static func file(
        beside url: URL, withExtension ending: String, ownerExtensions: [String] = [],
        names: [String]? = nil, isThere: (URL) -> Bool = isFileHere
    ) -> URL? {
        let stem = url.deletingPathExtension()
        for spelling in extensionSpellings(ending) {
            let exact = stem.appendingPathExtension(spelling)
            if isThere(exact) { return exact }
        }

        let folder = url.deletingLastPathComponent()
        guard !ownerExtensions.isEmpty, let names = names ?? siblings(in: folder) else { return nil }
        let folded = caseFolded(stem.lastPathComponent)
        var match: String?
        for name in names where name != url.lastPathComponent {
            let item = name as NSString
            let ext = item.pathExtension.lowercased()
            guard ext == ending || ownerExtensions.contains(ext),
                  caseFolded(item.deletingPathExtension) == folded else { continue }
            // Even a cloud-only namesake makes a guess unsafe.
            guard ext == ending, match == nil else { return nil }
            match = name
        }
        guard let match else { return nil }
        let alternate = folder.appendingPathComponent(match, isDirectory: false)
        return isThere(alternate) ? alternate : nil
    }

    /// The name lookup already covered every case on the usual Mac
    /// volume. Elsewhere list just this folder, without a download.
    private static func siblings(in folder: URL) -> [String]? {
        DatalessFiles.withoutDownloading {
            // In the simulator a lookup tells capitals apart, as on an iPhone,
            // though the Mac's disk under it says that it doesn't.
            #if !targetEnvironment(simulator)
            let volume = try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            guard volume?.volumeSupportsCaseSensitiveNames != false else { return nil }
            #endif
            return try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        }
    }

    /// Each spelling of a short, lowercase ASCII extension. Preserve
    /// the two usual spellings' precedence on a case-sensitive disk.
    package static func extensionSpellings(_ ending: String) -> [String] {
        let everySpelling = ending.reduce([""]) { starts, letter in
            starts.flatMap { [$0 + letter.lowercased(), $0 + letter.uppercased()] }
        }
        // The first and last are already the all-lower and all-upper forms.
        return [ending, ending.uppercased()] + everySpelling.dropFirst().dropLast()
    }

    /// Whether `url` is a file, or a link to one, that is on this device: not a folder, and not
    /// only in the cloud (never downloaded).
    package static func isFileHere(_ url: URL) -> Bool {
        url.isExistingFile && !DatalessFiles.isDataless(url)
    }

    /// `name` as names are compared without regard to case: case-folded, as a disk that ignores
    /// case compares them. A Mac's disk takes ΟΔΟΣ for Οδος, and STRASSE for straße, though their
    /// lowercase forms differ, so lowercasing would pair fewer names than the disk does (FU53).
    /// An é written as one character or as two needs nothing more: Swift's strings, sets, and
    /// dictionaries already take the two for one.
    package static func caseFolded(_ name: String) -> String {
        name.folding(options: .caseInsensitive, locale: nil)
    }

    /// `urls`, the items chosen to import, without the companions among them (`isCompanion`)
    /// that another item chosen with them finds beside itself (`companionOf`): that item's import
    /// takes the companion in, so it is no item of its own. A companion chosen without its file,
    /// or one its file does not find, stays. The order of the rest is kept. The disk is looked at
    /// (through `companionOf`, once for each other item) only when a companion is among `urls`.
    package static func droppingCompanionsChosenWithTheirFiles(
        _ urls: [URL], isCompanion: (URL) -> Bool, companionOf: (URL) -> URL?
    ) -> [URL] {
        let companions = urls.map(isCompanion)
        guard companions.contains(true) else { return urls }
        let found = Set(zip(urls, companions).filter { !$0.1 }.compactMap { companionOf($0.0) }.map(ChosenFile.init))
        return zip(urls, companions).filter { !($0.1 && found.contains(ChosenFile($0.0))) }.map(\.0)
    }

    /// A lookup may answer another spelling on a Mac. Keep separate folders
    /// and separate files distinct, even if their names fold to one. With
    /// names alone, as before a provider's download, compare the names.
    private struct ChosenFile: Hashable {
        let parent: String
        let name: String
        let identity: FileIdentity?

        /// Look at the item itself, without opening it or following a link.
        init(_ url: URL) {
            parent = url.deletingLastPathComponent().standardizedFileURL.path
            name = caseFolded(url.lastPathComponent)
            identity = FileIdentity(itemAt: url)
        }
    }
}
