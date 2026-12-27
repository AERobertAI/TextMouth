import Foundation

/// The tags of a file one of TextMouth's own audio readers reads: what its
/// APEv2 tag says (the tag True Audio, WavPack, and Monkey's Audio share),
/// then what an ID3v2 tag at its start or an ID3v1 tag at its end adds.
/// The converted .m4a carries them (`OwnAudioConverter`).
package struct OwnAudioTags: Equatable, Sendable {
    package var title = ""
    package var artist = ""
    package var album = ""
    package var genre = ""
    /// The year or date, as the tag writes it.
    package var date = ""
    /// A cue sheet kept inside the APEv2 tag (its `Cuesheet` item), the
    /// usual home of a whole-CD rip's track list; empty when there is none.
    package var cueSheet = ""
    /// The series, the book's number there, and the narrator (FR110, FR114),
    /// by `AudiobookTags`' rule.
    package var details = NamedDetails()

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        title: String = "",
        artist: String = "",
        album: String = "",
        genre: String = "",
        date: String = "",
        cueSheet: String = "",
        details: NamedDetails = NamedDetails()
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.date = date
        self.cueSheet = cueSheet
        self.details = details
    }

    /// What `values`, the Vorbis comments of an Ogg or a FLAC file by their
    /// names in capitals, give. The artist is ARTIST, else PERFORMER. The
    /// details, whose names can come twice, are left to `AudiobookTags`.
    package init(vorbisComments values: [String: String]) {
        self.init(
            title: values["TITLE"] ?? "",
            artist: values["ARTIST"].flatMap { $0.isEmpty ? nil : $0 } ?? values["PERFORMER"] ?? "",
            album: values["ALBUM"] ?? "", genre: values["GENRE"] ?? "", date: values["DATE"] ?? ""
        )
    }

    /// Lowercase fields in a CAF information chunk or a report from FFmpeg.
    package init(fields: [String: String]) {
        title = fields["title"] ?? ""
        artist = fields["artist"] ?? fields["author"] ?? fields["album_artist"] ?? ""
        album = fields["album"] ?? ""
        genre = fields["genre"] ?? ""
        date = fields["date"] ?? fields["year"] ?? ""
        details = AudiobookTags.details(of: fields, author: artist)
    }

    /// Whether no tag gave anything.
    package var isEmpty: Bool { self == OwnAudioTags() }

    /// The tags with every field still empty filled from `other`.
    package func filling(from other: OwnAudioTags) -> OwnAudioTags {
        var merged = self
        if merged.title.isEmpty { merged.title = other.title }
        if merged.artist.isEmpty { merged.artist = other.artist }
        if merged.album.isEmpty { merged.album = other.album }
        if merged.genre.isEmpty { merged.genre = other.genre }
        if merged.date.isEmpty { merged.date = other.date }
        if merged.cueSheet.isEmpty { merged.cueSheet = other.cueSheet }
        merged.details = merged.details.filling(from: other.details)
        return merged
    }
}

/// Reads the tags of a file by hand, from its first and last bytes, with
/// every bound checked: an APEv2 tag at the end, an ID3v2 tag at the start,
/// and an ID3v1 tag at the end. A tag that is damaged, or larger than
/// `maximumTagBytes`, reads as no tag.
package enum OwnAudioTagReader {
    /// The most bytes of one tag that are read. Text items come to a few
    /// kilobytes; a tag past this holds pictures, which TextMouth does not
    /// carry over, and is passed by.
    package static let maximumTagBytes = 4 * 1_048_576
    /// The longest value kept of one text field, in bytes; a cue sheet may
    /// run to `maximumCueSheetBytes`.
    package static let maximumFieldBytes = 4_096
    package static let maximumCueSheetBytes = 1_048_576
    /// The length of an ID3v1 tag, and of an APEv2 tag's footer or header.
    package static let id3v1Length = 128
    package static let apeFooterLength = 32

    /// The tags of `bytes`: the APEv2 tag's, then the ID3v2 tag's, then
    /// the ID3v1 tag's, each filling only what the ones before left empty.
    package static func read(_ bytes: OwnAudioBytes) -> OwnAudioTags {
        apeTags(of: bytes).filling(from: id3v2Tags(of: bytes)).filling(from: id3v1Tags(of: bytes))
    }

    // MARK: - APEv2

    /// The APEv2 tag at the end of `bytes`, before an ID3v1 tag when there
    /// is one. Its footer names the tag's size and item count; each item is
    /// its value's length, its flags, its key (ASCII, ended by a zero byte),
    /// and its value. Only UTF-8 text items are kept.
    package static func apeTags(of bytes: OwnAudioBytes) -> OwnAudioTags {
        var tags = OwnAudioTags()
        var end = bytes.count
        if bytes.readUpTo(at: end - id3v1Length, count: 3).holds("TAG") {
            end -= id3v1Length
        }
        let footer = bytes.readUpTo(at: end - apeFooterLength, count: apeFooterLength)
        guard footer.count == apeFooterLength, footer.holds("APETAGEX"),
              let size = OwnAudioLittleEndian.uint32(footer, 12),
              let itemCount = OwnAudioLittleEndian.uint32(footer, 16) else { return tags }
        // The size counts the items and the footer, not the header.
        let length = Int(size)
        guard length >= apeFooterLength, length <= maximumTagBytes, length <= end else { return tags }
        let items = bytes.readUpTo(at: end - length, count: length - apeFooterLength)
        guard items.count == length - apeFooterLength else { return tags }

        var position = 0
        var seen = 0
        // Every text by its key, for the details; one of several values is the text of each.
        var texts: [AudiobookTags.Tag] = []
        // Every item takes at least nine bytes, so the bytes bound the loop.
        while seen < itemCount, let valueLength = OwnAudioLittleEndian.uint32(items, position),
              let flags = OwnAudioLittleEndian.uint32(items, position + 4) {
            seen += 1
            let keyStart = position + 8
            guard let keyEnd = items[keyStart...].firstIndex(of: 0) else { break }
            let valueStart = keyEnd + 1
            guard Int(valueLength) <= items.count - valueStart else { break }
            let valueEnd = valueStart + Int(valueLength)
            // Bits 1 and 2 of the flags give the value's kind: 0 is UTF-8 text.
            if (flags >> 1) & 3 == 0 {
                let key = String(decoding: items[keyStart..<keyEnd], as: UTF8.self).lowercased()
                store(text(items[valueStart..<valueEnd], limit: limit(forKey: key)), forKey: key, in: &tags)
                texts += items[valueStart..<valueEnd].prefix(maximumFieldBytes).split(separator: 0)
                    .map { (key, String(decoding: $0, as: UTF8.self)) }
            }
            position = valueEnd
        }
        tags.details = AudiobookTags.details(of: texts, author: tags.artist)
        return tags
    }

    /// The most bytes kept of the value of the APEv2 item `key`.
    private static func limit(forKey key: String) -> Int {
        key == "cuesheet" ? maximumCueSheetBytes : maximumFieldBytes
    }

    /// Puts `value` into the field of `tags` the APEv2 key `key`, in
    /// lowercase, names; other keys are passed by.
    private static func store(_ value: String, forKey key: String, in tags: inout OwnAudioTags) {
        switch key {
        case "title": tags.title = value
        case "artist": tags.artist = value
        case "album": tags.album = value
        case "genre": tags.genre = value
        case "year", "date": tags.date = value
        case "cuesheet": tags.cueSheet = value
        default: break
        }
    }

    /// `bytes` as UTF-8 text, at most `limit` bytes of it: an APEv2 value
    /// of several strings is joined by zero bytes, of which the first
    /// string is kept, trimmed of white space.
    private static func text(_ bytes: ArraySlice<UInt8>, limit: Int) -> String {
        let first = bytes.prefix(limit).prefix { $0 != 0 }
        return String(decoding: first, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - ID3v1

    /// The ID3v1 tag in the last 128 bytes of `bytes`: fixed fields of
    /// Latin-1 text, padded with zero bytes or spaces.
    package static func id3v1Tags(of bytes: OwnAudioBytes) -> OwnAudioTags {
        var tags = OwnAudioTags()
        let tag = bytes.readUpTo(at: bytes.count - id3v1Length, count: id3v1Length)
        guard tag.count == id3v1Length, tag.holds("TAG") else { return tags }
        tags.title = latin1(tag[3..<33])
        tags.artist = latin1(tag[33..<63])
        tags.album = latin1(tag[63..<93])
        tags.date = latin1(tag[93..<97])
        return tags
    }

    /// `bytes` as Latin-1 text up to its first zero byte, trimmed.
    private static func latin1(_ bytes: ArraySlice<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.prefix { $0 != 0 }.map { Unicode.Scalar($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - ID3v2

    /// The field of the tags that the ID3v2 text frame `identifier` names,
    /// in versions 2.3 and 2.4 (four letters) and 2.2 (three); nil for
    /// every other frame.
    private static func field(forFrame identifier: String) -> WritableKeyPath<OwnAudioTags, String>? {
        switch identifier {
        case "TIT2", "TT2": return \.title
        case "TPE1", "TP1": return \.artist
        case "TALB", "TAL": return \.album
        case "TCON", "TCO": return \.genre
        case "TDRC", "TYER", "TYE": return \.date
        default: return nil
        }
    }

    /// The texts that the ID3v2 frame `identifier` with `content` holds for
    /// the details (`AudiobookTags`), under the name other formats give them:
    /// composers, genres, a movement's name or number, or what its writer
    /// named (`TXXX`), such as SERIES. None for every other frame.
    ///
    /// Not private: AVFoundation gives a movement's frames as bytes alone
    /// (`AudiobookTags.filling(_:from:)`).
    package static func detailTags(forFrame identifier: String, holding content: ArraySlice<UInt8>) -> [AudiobookTags.Tag] {
        var texts = id3v2Texts(content)
        let name: String
        switch identifier {
        case "TCOM", "TCM": name = "composer"
        case "TCON", "TCO": name = "genre"
        case "MVNM", "MVN": name = "movementname"
        case "MVIN", "MVI": name = "movement"
        case "TXXX", "TXX": name = texts.isEmpty ? "" : texts.removeFirst()
        default: return []
        }
        return texts.map { (name, $0) }
    }

    /// The ID3v2 tag at the start of `bytes` (versions 2.2, 2.3, and 2.4):
    /// the title, artist, album, genre, and year frames, and those the
    /// details are in (`detailTags(forFrame:holding:)`). A tag that is
    /// compressed or encrypted as a whole, or written with
    /// unsynchronisation, reads as no tag: its text could not be trusted.
    package static func id3v2Tags(of bytes: OwnAudioBytes) -> OwnAudioTags {
        var tags = OwnAudioTags()
        let head = bytes.readUpTo(at: 0, count: 10)
        let total = ID3v2Header.leadingLength(in: head)
        guard total > 10, head[3] >= 2, head[3] <= 4, head[5] & 0xC0 == 0 else { return tags }
        let version = Int(head[3])
        // The footer of a 2.4 tag repeats the header and holds no frames.
        let bodyLength = min(total - 10 - (head[5] & 0x10 != 0 ? 10 : 0), maximumTagBytes)
        let body = bytes.readUpTo(at: 10, count: bodyLength)
        var texts: [AudiobookTags.Tag] = []
        _ = visitFrames(in: body, version: version) { identifier, content, _ in
            if let field = field(forFrame: identifier), tags[keyPath: field].isEmpty {
                tags[keyPath: field] = id3v2Texts(content).first ?? ""
            }
            texts += detailTags(forFrame: identifier, holding: content)
        }
        tags.details = AudiobookTags.details(of: texts, author: tags.artist)
        // A genre written as a number in parentheses names ID3v1's list, which is not kept.
        if tags.genre.hasPrefix("("), let close = tags.genre.firstIndex(of: ")") {
            tags.genre = String(tags.genre[tags.genre.index(after: close)...])
        }
        if !tags.genre.isEmpty, tags.genre.allSatisfy(\.isNumber) { tags.genre = "" }
        return tags
    }

    /// An MP3's first chunk for a transcript's second digest (FU108).
    /// Leave out only descriptive frames and zero padding. Chapter times,
    /// the iTunSMPB delay in a comment, unknown frames and every sound
    /// byte still count. A partial or unfamiliar tag proves nothing.
    static func mp3ForTranscript(_ chunk: Data) -> Data? {
        let head = Array(chunk.prefix(10))
        let total = ID3v2Header.length(in: head, at: 0) ?? 0
        guard total <= maximumTagBytes, total < chunk.count else { return nil }
        let sound = Array(chunk.dropFirst(total).prefix(AudioContentSniffer.frameSearchLength))
        guard AudioContentSniffer.mpegLayer(startingAt: sound) == 3,
              AudioContentSniffer.kind(of: sound) == .mpegLayerIII else { return nil }
        if total == 0 { return chunk }  // An MP3 can have just a trailing ID3v1 tag.
        guard (2...4).contains(head[3]), head[5] == 0 else { return nil }

        let body = Array(chunk.prefix(total).dropFirst(10))
        var kept = Data(head)
        var valid = true
        let end = visitFrames(in: body, version: Int(head[3])) { identifier, content, header in
            // A tolerant tag reader can mask the top bit of a bad 2.4
            // length. A transcript needs unambiguous frame boundaries.
            if head[3] == 4, body[(header + 4)..<(header + 8)].contains(where: { $0 >= 128 }) { valid = false }
            let flagged = head[3] != 2 && (body[header + 8] != 0 || body[header + 9] != 0)
            if flagged || !describesBook(identifier, content: content) {
                kept.append(contentsOf: body[header..<content.endIndex])
            }
        }
        guard valid, body.dropFirst(end).allSatisfy({ $0 == 0 }) else { return nil }
        // Keep the original extent of the tag. A trailing tag check must
        // find the MP3 frames at the position the header names.
        kept.append(Data(repeating: 0, count: total - kept.count))
        kept.append(chunk.dropFirst(total))
        return kept
    }

    /// TextMouth writes the narrator and series as custom text (TXXX).
    /// Keep any such frame whose name or encoding we don't recognise.
    private static func describesBook(_ identifier: String, content: ArraySlice<UInt8>) -> Bool {
        switch identifier {
        case "TXXX", "TXX":
            guard let encoding = content.first, encoding <= 3,
                  let tag = detailTags(forFrame: identifier, holding: content).first else { return false }
            return AudiobookTags.namesBookDetail(tag.name)
        case "TCOM", "TCM", "TPE2", "TP2", "TRCK", "TRK", "APIC", "PIC", "MVNM", "MVN", "MVIN", "MVI":
            return true
        default:
            return field(forFrame: identifier) != nil
        }
    }

    /// Visit each complete frame by name, content and header offset. Return
    /// the first byte of padding or of a frame whose length cannot be read.
    private static func visitFrames(
        in body: [UInt8], version: Int, _ visit: (String, ArraySlice<UInt8>, Int) -> Void
    ) -> Int {
        let idLength = version == 2 ? 3 : 4
        let headerLength = version == 2 ? 6 : 10
        var position = 0
        // Every frame takes at least its header, so the bytes bound the loop.
        while position <= body.count - headerLength, body[position] != 0 {
            let identifier = String(decoding: body[position..<position + idLength], as: UTF8.self)
            let sizeBytes = body[(position + idLength)..<(position + idLength + (version == 2 ? 3 : 4))]
            // 2.4 sizes are four 7-bit bytes; 2.2 and 2.3 sizes are plain big-endian numbers.
            let size = sizeBytes.reduce(0) { version == 4 ? ($0 << 7) | Int($1 & 0x7F) : ($0 << 8) | Int($1) }
            let start = position + headerLength
            guard size > 0, size <= body.count - start else { break }
            visit(identifier, body[start..<start + size], position)
            position = start + size
        }
        return position
    }

    /// The texts of an ID3v2 text frame's `content`: a byte naming the
    /// encoding (0 Latin-1, 1 UTF-16 with a byte order mark, 2 UTF-16
    /// big-endian, 3 UTF-8), then the texts, a zero character between them,
    /// of which at most `maximumFieldBytes` are read. Most frames hold one.
    private static func id3v2Texts(_ content: ArraySlice<UInt8>) -> [String] {
        guard let encoding = content.first else { return [] }
        let raw = content.dropFirst().prefix(maximumFieldBytes)
        let decoded: String
        switch encoding {
        case 0: decoded = String(String.UnicodeScalarView(raw.map { Unicode.Scalar($0) }))
        case 1: decoded = String(decoding: utf16Units(raw, bigEndianWithoutMark: false), as: UTF16.self)
        case 2: decoded = String(decoding: utf16Units(raw, bigEndianWithoutMark: true), as: UTF16.self)
        default: decoded = String(decoding: raw, as: UTF8.self)
        }
        // Each text of a UTF-16 frame begins with a byte order mark of its own.
        return decoded.split(separator: "\0", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        }
    }

    /// The UTF-16 code units of `bytes`: in the order its byte order mark
    /// gives (the mark itself dropped), or, without a mark, big-endian when
    /// `bigEndianWithoutMark` and little-endian otherwise.
    private static func utf16Units(_ bytes: ArraySlice<UInt8>, bigEndianWithoutMark: Bool) -> [UInt16] {
        var raw = Array(bytes)
        var bigEndian = bigEndianWithoutMark
        if raw.count >= 2, (raw[0] == 0xFF && raw[1] == 0xFE) || (raw[0] == 0xFE && raw[1] == 0xFF) {
            bigEndian = raw[0] == 0xFE
            raw.removeFirst(2)
        }
        return stride(from: 0, to: raw.count - 1, by: 2).map { index in
            bigEndian ? UInt16(raw[index]) << 8 | UInt16(raw[index + 1]) : UInt16(raw[index + 1]) << 8 | UInt16(raw[index])
        }
    }
}
