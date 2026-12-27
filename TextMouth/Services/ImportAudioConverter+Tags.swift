import Foundation
import TextMouthBase
import TextMouthParsers

extension OggHeaderReader.Tags {
    /// Ogg comments already read beside the chapters. No decoder opens the source for its tags.
    var bookTags: OwnAudioTags {
        OwnAudioTags(title: title, artist: artist, album: album, genre: genre, date: date, details: details)
    }
}

extension ImportAudioConverter {
    /// Read the same tags and chapter lists on both platforms, without opening the source with Apple
    /// frameworks. On the Mac, afinfo's markers take precedence, and inspect has already read Ogg.
    static func convertedMetadata(
        of source: URL, as container: FFmpegContainer?
    ) -> (tags: OwnAudioTags, chapters: [NeroChapterReader.Chapter]) {
        switch container {
        case .ogg:
            if let tags = OggHeaderReader.read(at: source)?.tags { return (tags.bookTags, tags.chapters) }
        case .caf:
            if let file = CAFMarkerReader.read(at: source) {
                return (file.tags, AudioMarkerList.chapters(of: file.markers, sampleRate: file.sampleRate))
            }
        case .aiff:
            if let file = AIFFMarkerReader.read(at: source) {
                return (file.tags, AudioMarkerList.chapters(of: file.markers, sampleRate: file.sampleRate))
            }
        case .mpeg4, .threeGPP, nil:
            if let movie = MPEG4Tags(at: source) { return (movie.tags, NeroChapterReader.chaptersToKeep(of: source)) }
        default:
            break
        }
        // Raw streams can carry an ID3 tag before the first frame, even if it hid the codec from the sniff.
        return (OwnAudioBytes(path: source.path).map(OwnAudioTagReader.read) ?? OwnAudioTags(), [])
    }

    /// Adds the book's tags only to an already converted .m4a (FU121). Work on a sibling clone on APFS,
    /// a copy on other volumes. A full disk or an unfamiliar header costs no audio. Only the last rename
    /// replaces the file, so the converted audio remains usable even when writing the tags fails.
    static func keepTags(
        _ tags: OwnAudioTags, in file: URL,
        copyingBy copyItem: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    ) {
        let items = iTunesItems(for: tags)
        guard !items.isEmpty else { return }
        let copy = temporaryURL(beside: file)
        do {
            // A copy can fail after creating its destination.
            defer { try? FileManager.default.removeItem(at: copy) }
            try copyItem(file, copy)
            guard try copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try appendItems(items, to: copy)
            // Also catches a header hidden by an unexpected box running to the end of the file.
            guard let movie = MPEG4Tags(at: copy), !movie.tags.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            try SavedFile.renameReplacing(copy, file)
        } catch {
            DiagnosticLog.event(.storage, "AUDIO_TAGS_NOT_KEPT: \(error.logSummary)")
        }
    }

    /// The fields of OwnAudioConverter.metadataItems as iTunes data boxes. Each name is four Latin-1
    /// bytes. A value starts with its type (1 for UTF-8, 21 for signed integers) and four locale bytes.
    private static func iTunesItems(for tags: OwnAudioTags) -> Data {
        var items = Data()
        /// Adds one item and its data box. All fields here are bounded by the source readers.
        func append(_ name: String, type: UInt8, bytes: Data) {
            items.append(boxSize(24 + bytes.count))
            items.append(contentsOf: name.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
            items.append(boxSize(16 + bytes.count))
            items.append(contentsOf: "data".utf8)
            items.append(contentsOf: [0, 0, 0, type, 0, 0, 0, 0])
            items.append(bytes)
        }
        let texts = [("©nam", tags.title), ("©ART", tags.artist), ("©alb", tags.album),
                     ("©gen", tags.genre), ("©day", tags.date)]
        for (name, value) in texts where !value.isEmpty { append(name, type: 1, bytes: Data(value.utf8)) }
        for (name, value) in OwnAudioConverter.detailFields(for: tags.details) {
            if let number = value as? NSNumber {
                let bytes = name == "stik" ? Data([number.uint8Value]) : withUnsafeBytes(of: number.int16Value.bigEndian) { Data($0) }
                append(name, type: 21, bytes: bytes)
            } else if let text = value as? NSString {
                append(name, type: 1, bytes: Data((text as String).utf8))
            }
        }
        return items
    }

    /// A four-byte box size, most significant byte first. Callers bound the new size before writing.
    private static func boxSize(_ count: Int) -> Data {
        withUnsafeBytes(of: UInt32(clamping: count).bigEndian) { Data($0) }
    }

    /// Both writers end the movie header with udta/meta/ilst, containing the priming and padding of
    /// the audio (iTunSMPB). AVMutableMovie drops that item when it rewrites the header, changing the
    /// start of AAC. Extend just this list and its four sizes, leaving the samples and their offsets alone.
    private static func appendItems(_ items: Data, to file: URL) throws {
        guard let bytes = OwnAudioBytes(path: file.path) else { throw CocoaError(.fileReadUnknown) }
        let boxes = MPEG4Boxes(bytes)
        guard let movie = boxes.first(["moov"]), movie.content.count < Int(UInt32.max),
              let user = boxes.first(["udta"], in: movie.content),
              let meta = boxes.first(["meta"], in: user.content), meta.content.count >= 4,
              let list = boxes.first(["ilst"], in: meta.content.dropFirst(4)),
              UInt32(exactly: movie.content.count + 8 + items.count) != nil else { throw CocoaError(.fileReadCorruptFile) }
        let start = movie.content.lowerBound - 8, end = movie.content.upperBound
        let enclosing = [movie, user, meta, list]
        for box in enclosing {
            // Accept only complete, ordinary eight-byte headers and a list ending at the movie's end.
            let header = try bytes.read(at: box.content.lowerBound - 8, count: 8)
            guard !box.isCut, box.content.upperBound == end,
                  BigEndianBytes.uint32(header, at: 0) == box.content.count + 8,
                  header.suffix(4).elementsEqual(box.type.utf8) else { throw CocoaError(.fileReadCorruptFile) }
        }

        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        /// Writes one change to the private copy.
        func write(_ data: Data, at offset: Int) throws {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
        }
        // AVAssetWriter ends its file here. afconvert usually leaves a free box for the header to grow into.
        var shift = 0
        if end != bytes.count {
            if let free = boxes.first(["free"], in: end..<bytes.count),
               free.content.lowerBound - 8 == end, !free.isCut, free.content.count >= items.count {
                try write(boxSize(free.content.count + 8 - items.count) + Data("free".utf8), at: end + items.count)
            } else {
                // No room. Put just the movie header at the end in small pieces. The old header becomes padding.
                shift = bytes.count - start
                for offset in stride(from: start, to: end, by: 65_536) {
                    try write(Data(bytes.read(at: offset, count: min(end - offset, 65_536))), at: offset + shift)
                }
                try write(Data("free".utf8), at: start + 4)
            }
        }
        try write(items, at: end + shift)
        for box in enclosing {
            try write(boxSize(box.content.count + 8 + items.count), at: box.content.lowerBound - 8 + shift)
        }
        try handle.close()
    }
}
