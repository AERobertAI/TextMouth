import AVFoundation
import TextMouthParsers

extension AudiobookTags {
    /// Read the metadata once to fill the common fields missing from a
    /// FLAC file (B302) and gather the series and narrators (FR110, FR114).
    /// The first Vorbis comment of each name wins for the common fields.
    /// Keep repeats for narrators and resolve them with the author known.
    static func filling(_ common: OwnAudioTags, from asset: AVAsset) async -> OwnAudioTags {
        var tags: [Tag] = []
        var comments: [String: String] = [:]
        for item in (try? await asset.load(.metadata)) ?? [] {
            // A book can have two more comments for every chapter.
            // The chapter reader handles their times and names separately.
            let identifier = item.identifier?.rawValue ?? ""
            if identifier.lowercased().hasPrefix("vorb/chapter") { continue }
            let fields = await self.tags(of: item)
            tags += fields
            guard identifier.hasPrefix("vorb/") else { continue }
            for (name, value) in fields {
                let key = name.uppercased()
                if comments[key] == nil { comments[key] = value.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        var result = common.filling(from: OwnAudioTags(vorbisComments: comments))
        result.details = details(of: tags, author: result.artist)
        return result
    }

    /// The text tags `item` holds, by the name its own format gives them. An
    /// item's identifier is its key space and that name, "id3/TCOM".
    private static func tags(of item: AVMetadataItem) async -> [Tag] {
        guard let identifier = item.identifier?.rawValue, let slash = identifier.firstIndex(of: "/") else { return [] }
        let name = String(identifier[identifier.index(after: slash)...])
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
        default: return [(name, value)]
        }
    }
}
