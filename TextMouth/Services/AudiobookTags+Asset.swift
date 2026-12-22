import AVFoundation
import TextMouthParsers

extension AudiobookTags {
    /// The series and the narrator (FR110, FR114) that `asset`, an audio file
    /// AVFoundation opens, names, by the one rule of
    /// `details(of:author:fileExtension:)`. None of these tags has a common
    /// name in AVFoundation, so every item the file has is looked at.
    /// Reading tags never fails: what can't be read is passed by.
    static func details(ofAsset asset: AVAsset, author: String, fileExtension: String) async -> NamedDetails {
        var tags: [Tag] = []
        for item in (try? await asset.load(.metadata)) ?? [] {
            tags += await self.tags(of: item)
        }
        return details(of: tags, author: author, fileExtension: fileExtension)
    }

    /// The text tags `item` holds, by the name its own format gives them. An
    /// item's identifier is its key space and that name, "itsk/%A9nrt".
    private static func tags(of item: AVMetadataItem) async -> [Tag] {
        guard let identifier = item.identifier?.rawValue, let slash = identifier.firstIndex(of: "/") else { return [] }
        let name = identifier[identifier.index(after: slash)...].replacingOccurrences(of: "%A9", with: "©")
        if identifier.hasPrefix("id3/MV"), let content = try? await item.load(.dataValue) {
            // A movement's frames, which AVFoundation gives as bytes alone.
            return OwnAudioTagReader.detailTags(forFrame: name, holding: ArraySlice(content))
        }
        guard let value = try? await item.load(.stringValue) else { return [] }
        switch name {
        case "TXXX", "TXX":
            // A text its writer named, in the item's info.
            let info = (try? await item.load(.extraAttributes))?[.info] as? String
            return info.map { [($0, value)] } ?? []
        case "TCOM", "TCM": return [("composer", value)]
        case "TCON", "TCO": return [("genre", value)]
        // iTunes' own free names: "com.apple.iTunes.SERIES".
        default: return [(name.replacingOccurrences(of: "com.apple.iTunes.", with: ""), value)]
        }
    }
}
