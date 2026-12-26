import AVFoundation
import TextMouthParsers

extension AudiobookTags {
    /// The series and the narrator (FR110, FR114) that `asset`, an audio file
    /// AVFoundation opens, names in an ID3 tag, as an MP3 does, or under a
    /// plain name. None of these tags has a common name in AVFoundation, so
    /// every item the file has is looked at. An MPEG-4 file's are read by
    /// hand (`MPEG4Tags`). Reading tags never fails: what can't be read is
    /// passed by.
    static func details(ofAsset asset: AVAsset, author: String) async -> NamedDetails {
        var tags: [Tag] = []
        for item in (try? await asset.load(.metadata)) ?? [] {
            tags += await self.tags(of: item)
        }
        return details(of: tags, author: author)
    }

    /// The title, author, album, genre, and date that `asset` names in Vorbis
    /// comments, as a FLAC file does: AVFoundation reads the comments, but
    /// leaves them out of its common metadata (B302). As in an Ogg file, a
    /// name counts in any letter case, and the first of a name wins.
    static func vorbisComments(ofAsset asset: AVAsset) async -> OwnAudioTags {
        var values: [String: String] = [:]
        for item in (try? await asset.load(.metadata)) ?? [] where item.identifier?.rawValue.hasPrefix("vorb/") == true {
            for (name, value) in await tags(of: item) where values[name.uppercased()] == nil {
                values[name.uppercased()] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return OwnAudioTags(vorbisComments: values)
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
