import Foundation
import TextMouthBase

/// The containers only ffmpeg reads (FMT31, FMT32), told from a file's first
/// bytes alone, so the import names ffmpeg's demuxer itself (`-f`) and ffmpeg
/// never guesses a format from bytes it cannot trust; and whether a Windows
/// Media, RealMedia, Matroska or WebM file is copy-protected, which is refused
/// before any program runs, or holds encrypted sound beside plain, which the
/// session then passes over.
///
/// Nothing here uses an Apple audio API or decodes a sample: the bytes are
/// read with `AudioContentSniffer.firstBytes(of:upTo:from:)` or `OwnAudioBytes`
/// (bounded reads, never a download of a file only in the cloud)
/// and judged by hand. The signatures are each format's published magic
/// numbers; the ASF object identifiers are those of Microsoft's ASF
/// specification (revision 01.20.03), as the November 15 research's probe
/// reads them (`research/AUDIO-DECODERS-RESEARCH-2026-11-15.md`).
///
/// The cases from `ac3` on are another group (FMT55): the containers of the
/// audio the Mac hands to Apple's converter, afconvert, which the iPhone,
/// able to start no program, reads with the same session in the app. Only
/// `ofAppleConverted(fileAt:)` answers with one: `of(fileAt:)` never does, so
/// the Mac goes on sending such a file to afconvert, and its helper is built
/// without their demuxers (Scripts/vendor/ffmpeg/build.py, `IPHONE_DEMUXERS`).
package enum FFmpegContainer: String, CaseIterable, Equatable, Sendable {
    /// Advanced Systems Format: WMA and WMV (its header object's identifier).
    case asf
    /// Matroska or WebM (EBML's magic number, 1A 45 DF A3).
    case matroska
    /// Flash video ("FLV" and version 1).
    case flv
    /// Audio Video Interleave ("RIFF", then "AVI ").
    case avi
    /// RealMedia (".RMF"), or an old RealAudio file (".ra" and 0xFD).
    case realMedia
    /// Musepack, stream version 7 ("MP+" and version 7).
    case musepack7
    /// Musepack, stream version 8 ("MPCK").
    case musepack8
    /// Ogg whose first stream is Speex: an Ogg page whose first packet
    /// begins "Speex   ". Ogg of this kind goes to ffmpeg whatever its name,
    /// since Apple's frameworks have no Speex decoder.
    case oggSpeex
    /// Ogg of any other codec (Vorbis, Opus, FLAC). The import leaves it to
    /// afconvert (`ImportAudioConverter`), as before; ffmpeg reads it only in
    /// a file named for ffmpeg, such as an .spx that holds Vorbis; and on the
    /// iPhone, which has no afconvert (`ofAppleConverted(fileAt:)`).
    case ogg

    // MARK: The audio the Mac hands to afconvert (FMT55), the iPhone's alone

    /// A raw AC-3 stream (the sync word 0x0B77, and a stream identifier of
    /// at most `highestAC3StreamIdentifier`).
    case ac3
    /// A raw Enhanced AC-3 stream (the same sync word, and a higher stream
    /// identifier).
    case eac3
    /// MPEG audio in its own frames, of layer I, II, or III (MP1, MP2, and
    /// an MP3 named for one of them), after any ID3v2 tag.
    case mpegAudio
    /// AMR, narrowband or wideband ("#!AMR").
    case amr
    /// 3GPP or 3GPP2 (an `ftyp` box of a `3gp` or `3g2` brand).
    case threeGPP
    /// Any other MPEG-4 or QuickTime file, named for a format the import
    /// converts (a .3gp of the brand `isom`, say).
    case mpeg4
    /// Sun/NeXT AU (".snd").
    case au
    /// AIFF-C ("FORM", then "AIFC"), or AIFF named for a format the import
    /// converts.
    case aiff
    /// Core Audio Format ("caff").
    case caf
    /// Sony Wave64.
    case wave64
    /// WAVE named for a format the import converts.
    case wave
    /// FLAC named for a format the import converts.
    case flac
    /// ADTS AAC named for a format the import converts.
    case adts

    /// The name ffmpeg and ffprobe know this container's demuxer by, given
    /// with `-f` before the input.
    package var demuxer: String {
        switch self {
        case .asf: return "asf"
        case .matroska: return "matroska"
        case .flv: return "flv"
        case .avi: return "avi"
        case .realMedia: return "rm"
        case .musepack7: return "mpc"
        case .musepack8: return "mpc8"
        case .oggSpeex, .ogg: return "ogg"
        case .ac3: return "ac3"
        case .eac3: return "eac3"
        case .mpegAudio: return "mp3"
        case .amr: return "amr"
        case .threeGPP, .mpeg4: return "mov"
        case .au: return "au"
        case .aiff: return "aiff"
        case .caf: return "caf"
        case .wave64: return "w64"
        case .wave: return "wav"
        case .flac: return "flac"
        case .adts: return "aac"
        }
    }

    /// Whether this is one of the containers of the audio the Mac hands to
    /// afconvert (FMT55), which only `ofAppleConverted(fileAt:)` answers
    /// with; false for those only FFmpeg reads, `of(fileAt:)`'s. Ogg is both:
    /// it is `of(fileAt:)`'s answer, so it counts with those.
    package var isAppleConverted: Bool {
        switch self {
        case .asf, .matroska, .flv, .avi, .realMedia, .musepack7, .musepack8, .oggSpeex, .ogg:
            return false
        case .ac3, .eac3, .mpegAudio, .amr, .threeGPP, .mpeg4, .au, .aiff, .caf, .wave64, .wave, .flac, .adts:
            return true
        }
    }

    /// Whether a file of this container states how long it lasts: false for
    /// the raw streams (AC-3, Enhanced AC-3, MPEG audio, ADTS AAC, and AMR),
    /// which hold frames and no header, so that the length FFmpeg gives is
    /// its estimate from the file's size and a bit rate. Such an estimate
    /// sets a conversion's limits, but the converted file is not held to it
    /// (`FFmpegAudioConverter.convert`): it is measured instead.
    package var statesItsLength: Bool {
        switch self {
        case .ac3, .eac3, .mpegAudio, .adts, .amr: return false
        case .asf, .matroska, .flv, .avi, .realMedia, .musepack7, .musepack8, .oggSpeex, .ogg,
             .threeGPP, .mpeg4, .au, .aiff, .caf, .wave64, .wave, .flac:
            return true
        }
    }

    // MARK: - Telling Them Apart

    /// How many bytes are read to tell the container: enough for an Ogg
    /// page's header with the largest segment table (27 + 255 bytes) and the
    /// eight bytes of a Speex header's start.
    package static let windowLength = 512

    /// The container the file at `url` holds, or nil when it is none of
    /// these, cannot be read as a regular file, or is only in the cloud.
    package static func of(fileAt url: URL) -> FFmpegContainer? {
        guard let bytes = AudioContentSniffer.firstBytes(of: url, upTo: windowLength) else { return nil }
        return of(bytes)
    }

    /// The container `bytes`, a file's first bytes, begin with; nil for any
    /// other. A pure function of the bytes: none is read past their end.
    package static func of(_ bytes: [UInt8]) -> FFmpegContainer? {
        if bytes.starts(with: ASFHeader.headerObjectID) { return .asf }
        if bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) { return .matroska }
        if bytes.starts(with: Array("FLV".utf8) + [0x01]) { return .flv }
        if bytes.holds("RIFF"), bytes.holds("AVI ", at: 8) { return .avi }
        if bytes.holds(".RMF") || bytes.starts(with: Array(".ra".utf8) + [0xFD]) { return .realMedia }
        // Stream version 7 keeps its version in the low four bits of the
        // fourth byte (0x07, or 0x17 for version 7.1).
        if bytes.holds("MP+"), bytes.count > 3, bytes[3] & 0x0F == 7 { return .musepack7 } // l10n: no (a file-format signature, not interface text)
        if bytes.holds("MPCK") { return .musepack8 }
        if isOggSpeex(bytes) { return .oggSpeex }
        if bytes.holds("OggS") { return .ogg }
        return nil
    }

    /// Musepack SV8 counts samples even in the final partial packet. The
    /// demuxer's duration counts only whole packets (3.344 s of a 4.5 s
    /// file, FU124). Read the checked SH packet before the first AP.
    /// https://mutagen-specs.readthedocs.io/en/latest/mpc/sv8.html#stream-header-packet
    package static func musepack8Duration(fileAt url: URL) -> TimeInterval? {
        guard let file = OwnAudioBytes(localFile: url) else { return nil }
        return musepack8Duration(in: file)
    }

    /// Skip optional packets by size, even beyond the sniffing window.
    /// Bound both the number of reads and the bytes read from each packet.
    static func musepack8Duration(in file: OwnAudioBytes) -> TimeInterval? {
        guard file.readUpTo(at: 0, count: 4).holds("MPCK") else { return nil }
        var position = 4
        for _ in 0..<1_000 {
            // At most 36 bytes for SH: key, size, CRC, version, two
            // counts and two flag bytes. Each variable field takes up to nine.
            let bytes = file.readUpTo(at: position, count: 36)
            guard bytes.count >= 3, bytes.prefix(2).allSatisfy({ (0x41...0x5A).contains($0) }),
                  !bytes.holds("AP"), !bytes.holds("SE") else { return nil }
            var offset = 2
            /// Up to nine big-endian groups of seven bits fit in an Int.
            /// A clear high bit marks the last group.
            func number(until end: Int) -> Int? {
                var value = 0
                for _ in 0..<9 {
                    guard offset < end else { return nil }
                    let byte = bytes[offset]
                    offset += 1
                    value = value << 7 | Int(byte & 0x7F)
                    if byte & 0x80 == 0 { return value }
                }
                return nil
            }
            // Each packet's size includes its two-letter key and size field.
            guard let end = number(until: bytes.count), end >= offset, end <= file.count - position else { return nil }
            if !bytes.holds("SH") {
                position += end
                continue
            }
            guard end <= bytes.count, end - offset >= 9, let crc = bytes.bigEndian(UInt32.self, at: offset), crc != 0,
                  crc == OwnAudioCRC32.checksum(bytes, in: (offset + 4)..<end), bytes[offset + 4] == 8 else { return nil }
            offset += 5
            // The last two bytes give the rate, bands, channels and packet size.
            guard let count = number(until: end - 2), let skip = number(until: end - 2), count > skip,
                  offset == end - 2 else { return nil }
            let rates = [44_100.0, 48_000, 37_800, 32_000]
            let index = Int(bytes[offset] >> 5)
            guard index < rates.count else { return nil }
            let seconds = Double(count - skip) / rates[index]
            return AudioMediaProbe.isPlayableLength(seconds) ? seconds : nil
        }
        return nil
    }

    /// The most beginning-of-stream pages looked through for a Speex header:
    /// an Ogg file's first pages begin its streams, one each, and a Skeleton
    /// track's may come before the sound's.
    package static let maximumOpeningPages = 4

    /// Whether `bytes` begin an Ogg file one of whose first pages, those that
    /// begin its streams, holds a Speex header. An Ogg page is 27 bytes of
    /// header ("OggS", the version, the header type, whose bit 0x02 marks the
    /// beginning of a stream, the granule position, the serial number, the
    /// page number, and the checksum), then its number of segments and a
    /// table of that many lacing values, whose sum is the length of the
    /// packets that follow the table. A Speex header packet starts with
    /// "Speex" and three spaces. The walk stops at the first page that
    /// begins no stream, and never reads past `bytes`.
    package static func isOggSpeex(_ bytes: [UInt8]) -> Bool {
        var page = 0
        for _ in 0..<maximumOpeningPages {
            let segmentCountOffset = page + 26
            guard bytes.holds("OggS", at: page), segmentCountOffset < bytes.count,
                  bytes[page + 5] & 0x02 != 0 else { return false }
            let segments = Int(bytes[segmentCountOffset])
            let packets = segmentCountOffset + 1 + segments
            if segments > 0, bytes.holds("Speex   ", at: packets) { return true } // l10n: no (a file-format signature, not interface text)
            guard packets <= bytes.count else { return false }
            page = packets + bytes[(segmentCountOffset + 1)..<packets].reduce(0) { $0 + Int($1) }
        }
        return false
    }

    // MARK: - Encrypted Sound Beside Plain

    /// Which sound tracks of the file at `url` are encrypted, as the FFmpeg
    /// session is told it (`tmff_session_open`, FU05): a "1" for each that is
    /// and a "0" for each that is not, in the file's order. Nil unless the
    /// file has both, since only then can the session choose wrongly between
    /// them: FFmpeg decodes an encrypted track as it does any other.
    package static func encryptedSound(fileAt url: URL) -> String? {
        // Each header's reader finds no track in a file of another format.
        let tracks = MatroskaHeader.soundTracks(fileAt: url).encrypted + RealMediaHeader.soundTracksEncrypted(fileAt: url)
        guard tracks.contains(true), tracks.contains(false) else { return nil }
        return tracks.map { $0 ? "1" : "0" }.joined()
    }

    // MARK: - The Audio the Mac Hands to afconvert (FMT55)

    /// The container the in-app session reads the file at `url` as, when it
    /// is audio the Mac converts with afconvert: what its bytes are
    /// (`AudioContentSniffer.kind(of:)`, which reads the content as Core
    /// Audio would, past an ID3v2 tag), never what its name says, since
    /// afconvert too converts a file by what it holds. Nil for a file whose
    /// bytes are of no audio it knows, which cannot be read as a regular
    /// file, or is only in the cloud; and for a file of TextMouth's own
    /// readers, which they convert.
    ///
    /// The iPhone's import reads a file by this that neither `of(fileAt:)` nor
    /// TextMouth's own readers claim (`ImportAudioConverter.convert`). The
    /// Mac's asks it of a file whose converted copy came out short: a raw
    /// stream states no length (`statesItsLength`, B266).
    package static func ofAppleConverted(fileAt url: URL) -> FFmpegContainer? {
        let kind = AudioContentSniffer.kind(of: url)
        guard kind == .ac3 else { return ofAppleConverted(kind) }
        // AC-3 and Enhanced AC-3 share their sync word: the stream identifier
        // tells them apart, six bytes in.
        let start = AudioContentSniffer.firstBytes(of: url, upTo: ac3StreamIdentifierOffset + 1) ?? []
        return isEnhancedAC3(start) ? .eac3 : .ac3
    }

    /// The container of content `kind`, as `ofAppleConverted(fileAt:)` gives
    /// it; AC-3 for both AC-3 and Enhanced AC-3, which the bytes tell apart
    /// (`isEnhancedAC3(_:)`). A switch with no default, so that a kind the
    /// sniffer learns must be placed here too.
    package static func ofAppleConverted(_ kind: AudioContentSniffer.Kind) -> FFmpegContainer? {
        switch kind {
        case .ogg: return .ogg
        case .ac3: return .ac3
        case .caf: return .caf
        case .aifc, .aiff: return .aiff
        case .au: return .au
        case .wave64: return .wave64
        case .amr: return .amr
        case .threeGPP: return .threeGPP
        case .mpeg4: return .mpeg4
        case .wave: return .wave
        case .flac: return .flac
        case .mpegLayerI, .mpegLayerII, .mpegLayerIII: return .mpegAudio
        case .adts: return .adts
        case .ownReader, .unknown: return nil
        }
    }

    /// Where a raw AC-3 or Enhanced AC-3 stream keeps its stream identifier
    /// (`bsid`): the top five bits of its sixth byte, in both (ATSC A/52:
    /// AC-3 has the sync word, two bytes of checksum, and a byte of rate and
    /// frame size before it; Enhanced AC-3 the sync word, two bytes of
    /// stream type and frame size, and a byte of rate and channels).
    package static let ac3StreamIdentifierOffset = 5

    /// The highest stream identifier of plain AC-3: 10. A52's AC-3 writes 8
    /// (or 6); Enhanced AC-3 writes 16, and a decoder takes 11 to 16 as it.
    package static let highestAC3StreamIdentifier: UInt8 = 10

    /// Whether `bytes`, a raw AC-3 or Enhanced AC-3 stream's first bytes, are
    /// Enhanced AC-3's: its stream identifier is above
    /// `highestAC3StreamIdentifier`. False for bytes too short to hold one.
    package static func isEnhancedAC3(_ bytes: [UInt8]) -> Bool {
        guard bytes.count > ac3StreamIdentifierOffset else { return false }
        return bytes[ac3StreamIdentifierOffset] >> 3 > highestAC3StreamIdentifier
    }
}

// MARK: - The ASF Header

/// What TextMouth reads of an ASF file's header (FMT31): only whether it is
/// copy-protected. A protected WMA or WMV file names its protection system
/// in its header, before any packet, in one of four objects:
/// - Content Encryption (Windows Media DRM version 1),
/// - Extended Content Encryption (version 7 and later),
/// - Advanced Content Encryption (Windows Media DRM for Network Devices),
///   inside the Header Extension object, or
/// - Protection System Identifier (PlayReady), inside the Header Extension
///   object too.
///
/// The header is a Header object (its identifier, its size, the number of
/// objects in it, and two reserved bytes: 30 bytes), followed by its
/// objects, each an identifier of 16 bytes and a 64-bit size that counts the
/// object's own 24 bytes; the Header Extension's objects follow 22 bytes of
/// its own fields. Every read is checked against the bytes at hand, every
/// size must cover at least its 24 bytes and end inside its parent, and the
/// walk stops at the first object that breaks either rule: a damaged header
/// is then judged by the objects before it.
package enum ASFHeader {
    /// The most of a file's header read: 16 MB. A header holds every object
    /// before the packets, a cover picture included, which is seldom more
    /// than a megabyte. A protection object past this many bytes would go
    /// unseen, and the file on to ffmpeg; no such file is known.
    package static let maximumHeaderBytes = 16 * 1_048_576

    /// The most objects walked in one header or extension, so a header of
    /// a million tiny objects costs a bounded walk.
    package static let maximumObjects = 10_000

    /// The Header object's identifier, which every ASF file begins with.
    package static let headerObjectID = guidBytes("75B22630-668E-11CF-A6D9-00AA0062CE6C")

    /// The Header Extension object's identifier, whose body holds the newer
    /// objects (metadata, and the newer protection systems').
    package static let headerExtensionID = guidBytes("5FBF03B5-A92E-11CF-8EE3-00C00C205365")

    /// The identifiers of the four objects that say the content is
    /// encrypted: Content Encryption, Extended Content Encryption, Advanced
    /// Content Encryption, and PlayReady's Protection System Identifier
    /// (review9 finding 4: without it a PlayReady file reached ffmpeg, which
    /// decodes the encrypted data as noise of the right length).
    package static let protectionObjectIDs: [[UInt8]] = [
        guidBytes("2211B3FB-BD23-11D2-B4B7-00A0C955FC6E"),
        guidBytes("298AE614-2622-4C17-B935-DAE07EE9289C"),
        guidBytes("43058533-6981-49E6-9B74-AD12CB86D58C"),
        guidBytes("9A04F079-9840-4286-AB92-E65BE0885F95"),
    ]

    /// The 16 bytes of the identifier `spelled` as the specification prints
    /// it ("75B22630-668E-11CF-A6D9-00AA0062CE6C"), in the order a file holds
    /// them: the first three groups little-endian, the last two as written.
    /// Every identifier here is a constant spelled correctly, so a malformed
    /// one yields fewer than 16 bytes, which no file's bytes can match.
    package static func guidBytes(_ spelled: String) -> [UInt8] {
        let groups = spelled.split(separator: "-").map(String.init)
        guard groups.map(\.count) == [8, 4, 4, 4, 12] else { return [] }
        /// The bytes of a group of hexadecimal digits, two digits a byte.
        func bytes(_ group: String) -> [UInt8] {
            var result: [UInt8] = []
            var digits = Substring(group)
            while digits.count >= 2 {
                guard let byte = UInt8(digits.prefix(2), radix: 16) else { return [] }
                result.append(byte)
                digits = digits.dropFirst(2)
            }
            return result
        }
        var result: [UInt8] = []
        for (position, group) in groups.enumerated() {
            let groupBytes = bytes(group)
            // The first three groups are numbers stored little-endian.
            result += position < 3 ? Array(groupBytes.reversed()) : groupBytes
        }
        return result
    }

    /// Whether the ASF file at `url` is copy-protected; false when it is not
    /// an ASF file or cannot be read. Reads the header's first 30 bytes, then
    /// the header itself, at most `maximumHeaderBytes`.
    package static func isCopyProtected(fileAt url: URL) -> Bool {
        guard let start = AudioContentSniffer.firstBytes(of: url, upTo: 30), start.count == 30,
              start.starts(with: headerObjectID) else { return false }
        let claimed = start.littleEndian(UInt64.self, at: 16) ?? 0
        let length = Int(min(claimed, UInt64(maximumHeaderBytes)))
        guard let header = AudioContentSniffer.firstBytes(of: url, upTo: length) else { return false }
        return isCopyProtected(header: header)
    }

    /// Whether `header`, the first bytes of an ASF file (its Header object,
    /// whole or in part), holds a protection object, at its top level or in
    /// its Header Extension. A pure function of the bytes.
    package static func isCopyProtected(header: [UInt8]) -> Bool {
        guard header.count >= 30, header.starts(with: headerObjectID),
              let claimed = header.littleEndian(UInt64.self, at: 16) else { return false }
        let end = Int(min(claimed, UInt64(header.count)))
        return holdsProtection(header, from: 30, to: end, nested: true)
    }

    /// Whether an object between `start` and `end` of `bytes` is a
    /// protection object; with `nested`, a Header Extension's own objects
    /// are looked through too (one level: no extension nests another).
    private static func holdsProtection(_ bytes: [UInt8], from start: Int, to end: Int, nested: Bool) -> Bool {
        var position = start
        var walked = 0
        while position + 24 <= end, walked < maximumObjects {
            walked += 1
            guard let size = bytes.littleEndian(UInt64.self, at: position + 16), size >= 24,
                  size <= UInt64(end - position) else { return false }
            let identifier = Array(bytes[position..<(position + 16)])
            if protectionObjectIDs.contains(identifier) { return true }
            let objectEnd = position + Int(size)
            // The extension's objects start after its reserved identifier
            // (16 bytes), reserved number (2), and data size (4).
            if nested, identifier == headerExtensionID, position + 24 + 22 <= objectEnd,
               holdsProtection(bytes, from: position + 24 + 22, to: objectEnd, nested: false) {
                return true
            }
            position = objectEnd
        }
        return false
    }
}

private extension OwnAudioBytes {
    /// Open once for a walk over a local file's headers. A look at a cloud
    /// placeholder must never start a download.
    convenience init?(localFile url: URL) {
        guard !DatalessFiles.isDataless(url) else { return nil }
        self.init(path: url.path)
    }
}

private extension [Bool] {
    /// Of a file's sound tracks, each `true` when it is encrypted: whether
    /// there are any, and none is plain. Such a file is copy-protected.
    var areAllEncrypted: Bool { !isEmpty && !contains(false) }
}

// MARK: - The RealMedia Header

/// A protected RealAudio stream names its encryption in its Media
/// Properties (MDPR) MIME type. The Properties flag PN_SAVE_ENABLED
/// controls saving a stream and says nothing about encryption.
package enum RealMediaHeader {
    /// Whether the RealMedia file at `url` is encrypted. As in Matroska, a
    /// plain sound track can still be read even if another stream is
    /// protected.
    package static func isCopyProtected(fileAt url: URL) -> Bool {
        soundTracksEncrypted(fileAt: url).areAllEncrypted
    }

    /// Whether each sound track of the RealMedia file at `url` is encrypted,
    /// in the file's order; none for any other file, and for one whose
    /// objects are damaged. Walks the RMFF objects up to the packets.
    fileprivate static func soundTracksEncrypted(fileAt url: URL) -> [Bool] {
        guard let file = OwnAudioBytes(localFile: url),
              file.readUpTo(at: 0, count: 4).holds(".RMF") else { return [] }
        var position = 0
        var tracks: [Bool] = []
        // Each length includes the ten-byte object header. Limit the walk
        // even when a file has thousands of tiny objects before its packets.
        for _ in 0..<10_000 {
            if position == file.count { return tracks }
            let header = file.readUpTo(at: position, count: 10)
            if header.holds("DATA") { return tracks }
            guard header.count == 10, let size = header.bigEndian(UInt32.self, at: 4),
                  size >= 10, Int(size) <= file.count - position else { return [] }
            if header.holds("MDPR") {
                guard header.bigEndian(UInt16.self, at: 8) == 0,
                      let type = mimeType(in: file, at: position, size: Int(size)) else { return [] }
                if type.hasPrefix("audio/") { tracks.append(type == "audio/x-pn-realaudio-encrypted") }
            }
            position += Int(size)
        }
        return []
    }

    /// In an MDPR v0 the stream number and seven 32-bit fields end at
    /// byte 40. Two byte-counted strings follow, then a 32-bit length and
    /// codec data. Never take a MIME type from the name or a later object.
    private static func mimeType(in file: OwnAudioBytes, at start: Int, size: Int) -> String? {
        guard size >= 46 else { return nil }
        let fields = file.readUpTo(at: start + 40, count: min(size - 40, 2 * 256 + 4))
        guard let nameLength = fields.first else { return nil }
        let typeAt = 2 + Int(nameLength)
        guard typeAt <= fields.count else { return nil }
        let end = typeAt + Int(fields[typeAt - 1])
        guard let extra = fields.bigEndian(UInt32.self, at: end),
              Int(extra) <= size - 40 - end - 4 else { return nil }
        return String(decoding: fields[typeAt..<end], as: UTF8.self).lowercased()
    }
}

// MARK: - The AVI Header

/// Microsoft's AVI RIFF layout stores each stream's format in its own
/// strl list inside hdrl. Only an auds stream uses a WAVE header (B362).
package enum AVIHeader {
    /// The three levels of the header. Never descend into movi, the film
    /// itself, or the later AVIX segments of a long OpenDML file.
    private enum Level { case file, headers, stream }

    /// The valid-bit fields to change in a copy. Check all sound streams
    /// since FFmpeg chooses which to play after reading their headers.
    package static func headerChanges(fileAt url: URL) -> [AudioHeaderChange] {
        guard let file = OwnAudioBytes(localFile: url), let start = try? file.read(at: 0, count: 12),
              start.holds("RIFF"), start.holds("AVI ", at: 8),
              let size = start.littleEndian(UInt32.self, at: 4), size == 0 || size >= 4 else { return [] }
        var changes: [AudioHeaderChange] = []
        // One budget for the whole walk, including every stream list.
        var remaining = 10_000

        /// Read only a chunk header and its first four bytes. Sizes leave
        /// out both the header and the pad byte after an odd payload.
        func walk(_ range: Range<Int>, level: Level) {
            var position = range.lowerBound
            var isSound = false
            while remaining > 0, range.upperBound - position >= 8 {
                remaining -= 1
                let header = file.readUpTo(at: position, count: min(12, range.upperBound - position))
                let body = position + 8
                guard let length = header.littleEndian(UInt32.self, at: 4), Int(length) <= range.upperBound - body else { return }
                let end = body + Int(length)
                position = end + Int(length & 1)
                switch level {
                case .file:
                    // A film whose size was left open can still have
                    // later RIFF segments. Only the first header counts.
                    if header.holds("RIFF") || (length >= 4 && header.holds("LIST") && header.holds("movi", at: 8)) { return }
                    if length >= 4, header.holds("LIST"), header.holds("hdrl", at: 8) {
                        walk((body + 4)..<end, level: .headers)
                        return
                    }
                case .headers:
                    if length >= 4, header.holds("LIST"), header.holds("strl", at: 8) {
                        walk((body + 4)..<end, level: .stream)
                    }
                case .stream:
                    if header.holds("strh") {
                        isSound = length >= 4 && header.holds("auds", at: 8)
                    } else if header.holds("strf") {
                        let count = Int(WaveHeader.formatLength)
                        if isSound, Int(length) >= count, let format = try? file.read(at: body, count: count),
                           let change = WaveHeader.embeddedDepthChange(format, at: body) {
                            changes.append(change)
                        }
                        return
                    }
                }
            }
        }

        // An unfinished recording can leave the size zero or lose its
        // end. FFmpeg still plays the sound it has. Require complete
        // header lists, but never require all of the movie data.
        let end = size == 0 ? file.count : min(file.count, 8 + Int(size))
        walk(12..<end, level: .file)
        return changes
    }
}

// MARK: - The Matroska Header

/// What TextMouth reads of a Matroska or WebM file's header: which sound
/// is encrypted (B19) and which has a WAVE format to correct (B362).
/// The format is the Matroska specification,
/// RFC 9559 (Matroska Media Container Format, 2024), whose elements are
/// EBML, RFC 8794 (Extensible Binary Meta Language, 2020): the identifiers,
/// variable-size integers, and "unknown size" below are its. It puts an
/// encrypted track's mark in its track entry:
/// Segment > Tracks > TrackEntry > ContentEncodings > ContentEncoding >
/// ContentEncryption, which counts only when the ContentEncoding's
/// ContentEncodingType (0x5033, default 0) is 1 (encryption; 0 is
/// compression, and a ContentEncryption beside it MUST be ignored), and
/// whose ContentEncAlgo is 0 for "not encrypted" and 1 to 5 for DES, 3DES,
/// Twofish, Blowfish, and AES. (A ContentCompression, which many good files
/// carry to strip headers, is no mark.)
///
/// The file is a tree of EBML elements: an identifier of 1 to 4 bytes (its
/// first byte's leading zeros give its length, and its marker bit is kept),
/// a size of 1 to 8 bytes (the same, with the marker bit taken off; all
/// ones means "unknown"), then the body. The walk reads each top-level
/// element's header alone and skips its body by its size, so a large file
/// costs a few small reads. When Tracks follows the first Cluster, the
/// SeekHead gives its position even if the Cluster's size is unknown.
/// Every read is checked against the bytes at hand, every size must end inside its
/// parent, and the counts and sizes walked are bounded, so a damaged or
/// hostile header costs a bounded walk and is judged by what came before it.
///
/// Only audio tracks (TrackType 2) count, and the file is protected only
/// when it has one and every audio track is encrypted: a good file, whose
/// picture is encrypted and whose sound is not, or which has a plain sound
/// track beside an encrypted one, must never be called protected. A file
/// that names none of this is not protected.
package enum MatroskaHeader {
    /// The identifiers (marker bits kept) of the elements the walk names.
    private enum ID {
        static let ebml: UInt32 = 0x1A45_DFA3
        static let segment: UInt32 = 0x1853_8067
        static let seekHead: UInt32 = 0x114D_9B74
        static let seek: UInt32 = 0x4DBB
        static let seekID: UInt32 = 0x53AB
        static let seekPosition: UInt32 = 0x53AC
        static let cluster: UInt32 = 0x1F43_B675
        static let tracks: UInt32 = 0x1654_AE6B
        static let trackEntry: UInt32 = 0xAE
        static let trackType: UInt32 = 0x83
        static let codecID: UInt32 = 0x86
        static let codecPrivate: UInt32 = 0x63A2
        static let contentEncodings: UInt32 = 0x6D80
        static let contentEncoding: UInt32 = 0x6240
        static let contentEncodingScope: UInt32 = 0x5032
        static let contentEncodingType: UInt32 = 0x5033
        static let contentEncryption: UInt32 = 0x5035
        static let contentEncAlgo: UInt32 = 0x47E1
    }

    /// TrackType's value for an audio track.
    private static let audioTrackType: UInt64 = 2

    /// The most top-level elements stepped over before Tracks is found.
    package static let maximumTopLevelElements = 1_000

    /// The most of a Tracks element read: 4 MB, far more than any file's
    /// track entries hold (a track's codec private data is the large part).
    package static let maximumTracksBytes = 4 * 1_048_576

    /// The most elements walked inside one parent, so a body of a million
    /// tiny elements costs a bounded walk.
    package static let maximumElements = 10_000

    /// An element's header: its identifier, where its body starts (from the
    /// header's own start), and the body's size (nil when it is "unknown").
    private struct Header {
        var id: UInt32
        var bodyStart: Int
        var size: UInt64?
    }

    /// An element inside bytes at hand: its identifier and its body's range.
    private struct Element {
        var id: UInt32
        var start: Int
        var end: Int
    }

    /// Read the two facts needed before conversion together. A late track
    /// list can take a walk through the index to find.
    package struct SoundTracks: Sendable {
        /// One flag per sound track, in the order of the file.
        fileprivate let encrypted: [Bool]
        /// The WAVE fields to change in a copy of the file.
        package let headerChanges: [AudioHeaderChange]
        /// Only a file whose every sound track is encrypted is refused.
        package var isCopyProtected: Bool { encrypted.areAllEncrypted }
        /// The result for another format or a file with no readable tracks.
        fileprivate static let empty = SoundTracks(encrypted: [], headerChanges: [])
    }

    /// Whether the Matroska or WebM file at `url` is encrypted; false when
    /// it is not such a file or cannot be read. Reads the headers of the
    /// elements before Tracks, and Tracks whole (`maximumTracksBytes`).
    package static func isCopyProtected(fileAt url: URL) -> Bool {
        soundTracks(fileAt: url).isCopyProtected
    }

    /// Whether `bytes`, a file's bytes, whole or in part, hold an encrypted
    /// sound: the same walk over bytes at hand (the form the tests use).
    package static func isCopyProtected(bytes: [UInt8]) -> Bool {
        soundTracks(in: OwnAudioBytes(bytes)).isCopyProtected
    }

    /// The sound tracks of the Matroska or WebM file at `url`.
    package static func soundTracks(fileAt url: URL) -> SoundTracks {
        OwnAudioBytes(localFile: url).map(soundTracks(in:)) ?? .empty
    }

    /// The A_MS/ACM mapping stores the same WAVEFORMATEXTENSIBLE as AVI
    /// inside CodecPrivate. Its valid bits decide the sample width even
    /// when Matroska's own BitDepth says 32 (B362). Leave protected or
    /// transformed private data alone.
    private static func soundTracks(listedIn tracks: [UInt8], at offset: Int) -> SoundTracks {
        var encrypted: [Bool] = []
        var changes: [AudioHeaderChange] = []
        let length = Int(WaveHeader.formatLength)
        for entry in elements(in: tracks, from: 0, to: tracks.count) where entry.id == ID.trackEntry {
            let fields = elements(in: tracks, from: entry.start, to: entry.end)
            let type = fields.first { $0.id == ID.trackType }.flatMap { unsigned(tracks, $0) }
            guard type == audioTrackType else { continue }
            let state = encoding(of: fields, in: tracks)
            encrypted.append(state.encrypted)
            guard state.plainHeader, let codec = fields.first(where: { $0.id == ID.codecID }),
                  tracks[codec.start..<codec.end].elementsEqual("A_MS/ACM".utf8),
                  let data = fields.first(where: { $0.id == ID.codecPrivate }), data.end - data.start >= length else { continue }
            let format = Array(tracks[data.start..<(data.start + length)])
            if let change = WaveHeader.embeddedDepthChange(format, at: offset + data.start) {
                changes.append(change)
            }
        }
        return SoundTracks(encrypted: encrypted, headerChanges: changes)
    }

    /// Find the bounded Tracks body without reading any cluster body.
    private static func soundTracks(in file: OwnAudioBytes) -> SoundTracks {
        /// The header of the element that starts at `offset`, nil when the
        /// bytes there are no element's header.
        func headerAt(_ offset: Int) -> Header? {
            Self.header(in: file.readUpTo(at: offset, count: 12), at: 0)
        }
        // The EBML header comes first, then the Segment that holds the rest.
        guard let first = headerAt(0), first.id == ID.ebml, let firstSize = first.size,
              firstSize < UInt64(maximumTracksBytes) else { return .empty }
        let segmentAt = first.bodyStart + Int(firstSize)
        guard let segment = headerAt(segmentAt), segment.id == ID.segment else { return .empty }
        let start = segmentAt + segment.bodyStart
        let end = start + Int(min(segment.size ?? UInt64.max, UInt64(file.count - start)))
        var position = start
        var indexes: [Range<Int>] = []
        var sawCluster = false
        walk: for _ in 0..<maximumTopLevelElements {
            guard position < end, let element = headerAt(position), element.bodyStart <= end - position else { return .empty }
            let bodyAt = position + element.bodyStart
            // Open the index only for a late track list. Check its segment-relative
            // offset before adding it, and the actual ID before following it.
            if element.id == ID.cluster, !sawCluster {
                sawCluster = true
                for range in indexes {
                    let bytes = file.readUpTo(at: range.lowerBound, count: range.count)
                    guard let offset = tracksPosition(in: bytes), offset < UInt64(end - start),
                          offset >= UInt64(bodyAt - start) + (element.size ?? 0),
                          headerAt(start + Int(offset))?.id == ID.tracks else { continue }
                    position = start + Int(offset)
                    continue walk
                }
            }
            guard let size = element.size, size <= UInt64(end - bodyAt) else { return .empty }
            position = bodyAt + Int(size)
            // At most two SeekHeads are allowed, even in a very long recording.
            if element.id == ID.seekHead, indexes.count < 2, size <= UInt64(maximumTracksBytes) {
                indexes.append(bodyAt..<position)
            }
            if element.id == ID.tracks {
                guard size <= UInt64(maximumTracksBytes),
                      let body = try? file.read(at: bodyAt, count: Int(size)) else { return .empty }
                return soundTracks(listedIn: body, at: bodyAt)
            }
        }
        return .empty
    }

    /// SeekID is the four-byte Tracks identifier. Only its own Seek
    /// entry's SeekPosition names the track list (RFC 9559 §§5.1.1, 16).
    private static func tracksPosition(in index: [UInt8]) -> UInt64? {
        for entry in elements(in: index, from: 0, to: index.count) where entry.id == ID.seek {
            let fields = elements(in: index, from: entry.start, to: entry.end)
            guard let id = fields.first(where: { $0.id == ID.seekID }), id.end - id.start == 4,
                  unsigned(index, id) == UInt64(ID.tracks),
                  let offset = fields.first(where: { $0.id == ID.seekPosition }) else { continue }
            return unsigned(index, offset)
        }
        return nil
    }

    /// The ContentEncodingType's value for encryption (0, its default, is compression).
    private static let encryptionEncodingType: UInt64 = 1

    /// Encryption requires type 1 with a nonzero algorithm. Never rewrite
    /// an encrypted track or a transformed CodecPrivate. Compression of
    /// just the blocks (scope 1, the default) leaves that header plain.
    private static func encoding(of fields: [Element], in bytes: [UInt8]) -> (encrypted: Bool, plainHeader: Bool) {
        var plainHeader = true
        for encodings in fields where encodings.id == ID.contentEncodings {
            for encoding in elements(in: bytes, from: encodings.start, to: encodings.end) where encoding.id == ID.contentEncoding {
                let parts = elements(in: bytes, from: encoding.start, to: encoding.end)
                if let scope = parts.first(where: { $0.id == ID.contentEncodingScope }),
                   (unsigned(bytes, scope) ?? 2) & 2 != 0 { plainHeader = false }
                let type = parts.first { $0.id == ID.contentEncodingType }.flatMap { unsigned(bytes, $0) } ?? 0
                guard type == encryptionEncodingType else { continue }
                for part in parts where part.id == ID.contentEncryption {
                    let algorithm = elements(in: bytes, from: part.start, to: part.end)
                        .first { $0.id == ID.contentEncAlgo }.flatMap { unsigned(bytes, $0) }
                    if let algorithm, algorithm != 0 { return (true, false) }
                }
            }
        }
        return (false, plainHeader)
    }

    /// The elements, in order, between `start` and `end` of `bytes`, at most
    /// `maximumElements`. The walk stops at the first element whose header
    /// is broken, whose size is unknown, or whose body runs past `end`.
    private static func elements(in bytes: [UInt8], from start: Int, to end: Int) -> [Element] {
        var found: [Element] = []
        var position = start
        while position < end, found.count < maximumElements {
            let window = Array(bytes[position..<min(end, position + 12)])
            guard let head = header(in: window, at: 0), let size = head.size,
                  size <= UInt64(end - position - head.bodyStart) else { break }
            let bodyStart = position + head.bodyStart
            found.append(Element(id: head.id, start: bodyStart, end: bodyStart + Int(size)))
            position = bodyStart + Int(size)
        }
        return found
    }

    /// The element header at `offset` of `bytes`: an identifier of 1 to 4
    /// bytes, then a size of 1 to 8; nil when either is cut short or its
    /// first byte (0, or too many zeros) gives no such length.
    private static func header(in bytes: [UInt8], at offset: Int) -> Header? {
        guard offset < bytes.count else { return nil }
        let idLength = bytes[offset].leadingZeroBitCount + 1
        guard idLength <= 4, offset + idLength < bytes.count else { return nil }
        let id = bytes[offset..<(offset + idLength)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let sizeAt = offset + idLength
        let sizeLength = bytes[sizeAt].leadingZeroBitCount + 1
        guard sizeLength <= 8, sizeAt + sizeLength <= bytes.count else { return nil }
        // The size's marker bit is taken off; every other bit set is "unknown".
        var size = UInt64(bytes[sizeAt] & (0xFF >> UInt8(sizeLength)))
        for byte in bytes[(sizeAt + 1)..<(sizeAt + sizeLength)] { size = size << 8 | UInt64(byte) }
        let unknown = size == (UInt64(1) << UInt64(7 * sizeLength)) - 1
        return Header(id: id, bodyStart: sizeAt + sizeLength - offset, size: unknown ? nil : size)
    }

    /// The big-endian unsigned number an element's body holds (up to eight
    /// bytes; nil for an empty or longer body).
    private static func unsigned(_ bytes: [UInt8], _ element: Element) -> UInt64? {
        let length = element.end - element.start
        guard length > 0, length <= 8 else { return nil }
        return bytes[element.start..<element.end].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }
}
