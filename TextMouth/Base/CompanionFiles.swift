import Foundation

/// Files that go with another file chosen beside them, which that file's import takes in itself:
/// a WebVTT or SubRip transcript with its audio (`TranscriptPairing`, FMT23), a page file with
/// its Kindle book (`KindlePageFile`, DR13), and a WavPack correction file with its audio
/// (`OwnAudioConverter.companion(of:)`).
package enum CompanionFiles {

    /// The file beside `url` with its name and the extension `ending`, spelled as given or in
    /// capitals (as a disk that tells case apart may hold it); nil when there is none there, or
    /// it is a folder, or it is only in the cloud (never downloaded). Found by the names alone:
    /// nothing is listed or read, and a symbolic link is followed to what it points to.
    package static func file(beside url: URL, withExtension ending: String) -> URL? {
        let stem = url.deletingPathExtension()
        for candidate in [ending, ending.uppercased()] {
            let beside = stem.appendingPathExtension(candidate)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: beside.path, isDirectory: &isFolder), !isFolder.boolValue,
               !DatalessFiles.isDataless(beside) {
                return beside
            }
        }
        return nil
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
