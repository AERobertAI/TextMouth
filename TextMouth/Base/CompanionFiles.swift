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

    /// The file beside `url` with its name and the extension `ending`, a short one, in any mix
    /// of small and capital letters (as a disk that tells case apart may hold it, B91); nil when
    /// there is none there. Found by the names alone: nothing is listed or read.
    ///
    /// - Parameter isThere: whether a candidate is such a file (`isFileHere`); a test answers as
    ///   a disk that tells case apart would.
    package static func file(
        beside url: URL, withExtension ending: String, isThere: (URL) -> Bool = isFileHere
    ) -> URL? {
        let stem = url.deletingPathExtension()
        return extensionSpellings(ending).lazy.map { stem.appendingPathExtension($0) }.first(where: isThere)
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
        // The companions the other items find, as case-folded paths: a disk that ignores case may
        // store a name in another case than the lookup spells it.
        let found = Set(zip(urls, companions).filter { !$0.1 }.compactMap { companionOf($0.0) }.map(key))
        return zip(urls, companions).filter { !($0.1 && found.contains(key($0.0))) }.map(\.0)
    }

    /// The path `url` is compared by: standardized, and case-folded as a disk that ignores case
    /// compares names (`caseFolded(_:)`).
    private static func key(_ url: URL) -> String {
        caseFolded(url.standardizedFileURL.path)
    }
}
