import Foundation

/// Files that go with another file chosen beside them, which that file's import takes in itself:
/// a WebVTT or SubRip transcript with its audio (`TranscriptPairing`, FMT23), and a page file with
/// its Kindle book (`KindlePageFile`, DR13).
package enum CompanionFiles {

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
        // The companions the other items find, as lowercase paths: a disk that ignores case may
        // store a name in another case than the lookup spells it.
        let found = Set(zip(urls, companions).filter { !$0.1 }.compactMap { companionOf($0.0) }.map(key))
        return zip(urls, companions).filter { !($0.1 && found.contains(key($0.0))) }.map(\.0)
    }

    /// The path `url` is compared by: standardized, in lowercase.
    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.path.lowercased()
    }
}
