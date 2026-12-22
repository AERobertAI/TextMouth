import Foundation

/// MPEG-4 and QuickTime files built box by box (ISO 14496-12), for the tests
/// of what reads such a file by hand (`MPEG4SoundTracks`, `MPEG4Tags`,
/// `XiphAudio`), of the readers' guard, and of the iPhone's import. The files
/// of `header(...)` hold no sound, so a test that goes wrong hands a decoder
/// nothing to decode (the Ogg rule, B06). It needs Foundation alone, so every
/// test bundle compiles it.
enum MPEG4TestFile {
    // MARK: - Boxes

    /// Four-byte numbers, most significant byte first, as the boxes hold them.
    static func words(_ values: UInt32...) -> [UInt8] {
        values.flatMap { value in (0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    }

    /// A box: its size (`size` when a test says a wrong one), its type of
    /// four Latin-1 characters, and `contents`.
    static func box(_ type: String, _ contents: [UInt8]..., size: UInt32? = nil) -> [UInt8] {
        let content = Array(contents.joined())
        return words(size ?? UInt32(clamping: content.count + 8)) + type.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } + content
    }

    /// A file's type box, which names its brand.
    static func fileType(_ brand: String = "isom") -> [UInt8] {
        box("ftyp", Array(brand.utf8), words(512), Array("isomiso2mp41".utf8))
    }

    // MARK: - Tracks

    /// The identity matrix of a movie's or a track's header.
    private static let unityMatrix = words(0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000)

    /// A movie header, version 0: a time scale of 1,000, the movie's
    /// `duration` in it, the normal rate and volume, and `nextTrack` as the
    /// next free track ID.
    static func movieHeader(duration: UInt32 = 0, nextTrack: UInt32) -> [UInt8] {
        box("mvhd", words(0, 0, 0, 1_000, duration, 0x0001_0000, 0x0100_0000, 0, 0), unityMatrix, words(0, 0, 0, 0, 0, 0, nextTrack))
    }

    /// A track of ID `id` holding `media`: enabled, in the movie and its
    /// preview, at full volume, with no times, duration, or picture size.
    static func track(id: UInt32, media: [UInt8]) -> [UInt8] {
        box("trak", box("tkhd", words(7, 0, 0, id, 0, 0, 0, 0, 0, 0x0100_0000), unityMatrix, words(0, 0)), media)
    }

    /// A track's media box: its header, with `rate` as its time scale and
    /// `duration` in it, its handler, which says the track holds `kind`
    /// ("soun" for sound), and its sample table of the sample descriptions
    /// `entries` and the boxes `table`.
    static func media(_ entries: [UInt8]..., kind: String = "soun", rate: UInt32 = 48_000, duration: UInt32 = 0, table: [UInt8] = []) -> [UInt8] {
        let descriptions = box("stsd", words(0, UInt32(entries.count)), Array(entries.joined()))
        return box(
            "mdia", box("mdhd", words(0, 0, 0, rate, duration, 0x55c4_0000)),
            box("hdlr", words(0, 0), Array(kind.utf8), words(0, 0, 0), [0]),
            box("minf", box("stbl", descriptions, table))
        )
    }

    /// The sample table's boxes after the descriptions, for one chunk at
    /// `offset` in the file of `count` samples of `size` bytes, each `frames`
    /// long.
    static func oneChunk(of count: UInt32, lasting frames: UInt32, sized size: UInt32, at offset: UInt32) -> [UInt8] {
        box("stts", words(0, 1, count, frames)) + box("stsc", words(0, 1, 1, count, 1))
            + box("stsz", words(0, size, count)) + box("stco", words(0, 1, offset))
    }

    // MARK: - Sample Descriptions

    /// A sound's sample description of the type `code`: mono, 16 bits, at
    /// `rate`, with its codec's own boxes `config`.
    static func sound(_ code: String, rate: UInt32 = 48_000, config: [UInt8] = []) -> [UInt8] {
        box(code, words(0, 1, 0, 0, 0x0001_0010, 0, rate << 16), config)
    }

    /// Opus, with its configuration box: one channel, the frames to skip at
    /// the start, and the rate.
    static func opus(rate: UInt32 = 48_000) -> [UInt8] {
        sound("Opus", rate: rate, config: box("dOps", [0, 1, 1, 56], words(rate), [0, 0, 0]))
    }

    /// Sound that names its codec by the MPEG-4 object type `object` (0x40
    /// for AAC), in the descriptors of its `esds` box: the elementary
    /// stream's (tag 3), around the decoder's configuration (tag 4).
    static func mp4a(object: UInt8 = 0x40, rate: UInt32 = 48_000) -> [UInt8] {
        sound("mp4a", rate: rate, config: box("esds", words(0), descriptors(object: object)))
    }

    /// The descriptors of an `esds` box for the object type `object`.
    static func descriptors(object: UInt8) -> [UInt8] {
        let decoder: [UInt8] = [4, 13, object, 0x15, 0, 0, 0] + words(0, 0)
        return [3, UInt8(clamping: 3 + decoder.count), 0, 1, 0] + decoder
    }

    /// Apple Lossless of `bits` bits a sample, with its configuration box.
    static func appleLossless(bits: UInt8, rate: UInt32 = 48_000) -> [UInt8] {
        sound("alac", rate: rate, config: box("alac", words(0, 4_096), [0, bits, 40, 10, 14, 1, 0, 255], words(0, 0, rate)))
    }

    /// A movie's user data, for the end of `movie(_:duration:rest:)`, with a
    /// Nero chapter list (`chpl`) of `chapters`, each a title of at most 255
    /// bytes and its start in seconds, and then the boxes `others`.
    static func userData(chapters: [(title: String, start: Double)], _ others: [UInt8] = []) -> [UInt8] {
        let entries = chapters.flatMap { chapter -> [UInt8] in
            // A start is a count of 100-nanosecond ticks, in eight bytes.
            let ticks = UInt64(chapter.start * 10_000_000)
            return words(UInt32(truncatingIfNeeded: ticks >> 32), UInt32(truncatingIfNeeded: ticks))
                + [UInt8(clamping: chapter.title.utf8.count)] + Array(chapter.title.utf8)
        }
        return box("udta", box("chpl", words(0), [UInt8(clamping: chapters.count)], entries), others)
    }

    // MARK: - Tags

    /// `text` as QuickTime writes it into a movie's user data under `name`:
    /// after its length and its language, two bytes each.
    static func quickTimeText(_ name: String, _ text: String) -> [UInt8] {
        box(name, [0, UInt8(clamping: text.utf8.count), 0x55, 0xC4], Array(text.utf8))
    }

    /// `text` as an item of iTunes' list, under `name`.
    static func iTunesTag(_ name: String, _ text: String) -> [UInt8] {
        iTunesTag(name, Array(text.utf8), type: 1)
    }

    /// An item of iTunes' list named `name`: `value`, of the type `type` (1
    /// for UTF-8), in no language.
    static func iTunesTag(_ name: String, _ value: [UInt8], type: UInt32) -> [UInt8] {
        box(name, box("data", words(type, 0), value))
    }

    /// `text` as an item of iTunes' list under `name`, which its writer chose
    /// and no list names, such as "SERIES".
    static func ownTag(_ name: String, _ text: String) -> [UInt8] {
        box("----", box("mean", words(0), Array("com.apple.iTunes".utf8)), box("name", words(0), Array(name.utf8)),
            box("data", words(1, 0), Array(text.utf8)))
    }

    /// The box of a movie's user data that holds iTunes' list of `tags`:
    /// MPEG-4's starts with a version and flags, QuickTime's (`plain`)
    /// doesn't.
    static func iTunesList(_ tags: [[UInt8]], plain: Bool = false) -> [UInt8] {
        let handler = box("hdlr", words(0, 0), Array("mdirappl".utf8), words(0, 0), [0])
        return box("meta", plain ? [] : words(0), handler, box("ilst", Array(tags.joined())))
    }

    // MARK: - Whole Files

    /// A movie box of `duration` thousandths of a second, with a sound track
    /// for each sample description of `tracks`, and then the boxes `rest`.
    static func movie(_ tracks: [[UInt8]], duration: UInt32 = 0, rest: [UInt8] = []) -> [UInt8] {
        let boxes = tracks.enumerated().map { track(id: UInt32($0.offset + 1), media: media($0.element)) }
        return box("moov", movieHeader(duration: duration, nextTrack: UInt32(tracks.count + 1)), Array(boxes.joined()), rest)
    }

    /// A file of a type box and a movie box alone, with a sound track for
    /// each sample description of `tracks`, and no sound.
    static func header(_ tracks: [UInt8]..., brand: String = "M4A ") -> [UInt8] {
        fileType(brand) + movie(tracks)
    }
}
