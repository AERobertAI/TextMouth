import Foundation

/// MPEG-4 and QuickTime files built box by box (ISO 14496-12), for the tests
/// of what reads such a file by hand (`MPEG4SoundTracks`, `MPEG4Tags`,
/// `XiphAudio`), of the readers' guard, and of the iPhone's import. The files
/// of `header(...)` hold no sound, so a test that goes wrong hands a decoder
/// nothing to decode (the Ogg rule, B06); those of `file(...)` and
/// `fragmented(...)` hold what a test gives them. It needs Foundation alone,
/// so every test bundle compiles it.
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

    /// `box` with its size in the eight bytes after its type, as a box over
    /// 4 GB has it.
    static func widelySized(_ box: [UInt8]) -> [UInt8] {
        var result = words(1)
        result += box.dropFirst(4).prefix(4)
        result += words(0, UInt32(clamping: box.count + 8))
        result += box.dropFirst(8)
        return result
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
    /// preview, at full volume, with no times, duration, or picture size. Its
    /// header is of version 1 with `longTimes`, whose two dates and duration
    /// take eight bytes each, not four.
    static func track(id: UInt32, media: [UInt8], longTimes: Bool = false) -> [UInt8] {
        let start = longTimes ? words(0x0100_0007, 0, 0, 0, 0, id, 0, 0, 0) : words(7, 0, 0, id, 0, 0)
        return box("trak", box("tkhd", start, words(0, 0, 0, 0x0100_0000), unityMatrix, words(0, 0)), media)
    }

    /// A track's media box: its header, with `rate` as its time scale and
    /// `duration` in it, its handler, which says the track holds `kind`
    /// ("soun" for sound), the boxes `links`, and its sample table of the
    /// sample descriptions `entries` and the boxes `table`.
    static func media(
        _ entries: [UInt8]..., kind: String = "soun", rate: UInt32 = 48_000, duration: UInt32 = 0, links: [UInt8] = [], table: [UInt8] = []
    ) -> [UInt8] {
        let descriptions = box("stsd", words(0, UInt32(entries.count)), Array(entries.joined()))
        return box(
            "mdia", box("mdhd", words(0, 0, 0, rate, duration, 0x55c4_0000)),
            box("hdlr", words(0, 0), Array(kind.utf8), words(0, 0, 0), [0]),
            box("minf", links, box("stbl", descriptions, table))
        )
    }

    /// The sample table's boxes after the descriptions, for one chunk at
    /// `offset` in the file of `count` samples of `size` bytes, each `frames`
    /// long.
    static func oneChunk(of count: UInt32, lasting frames: UInt32, sized size: UInt32, at offset: UInt32) -> [UInt8] {
        joinedBytes(
            box("stts", words(0, 1, count, frames)), box("stsc", words(0, 1, 1, count, 1)),
            box("stsz", words(0, size, count)), box("stco", words(0, 1, offset))
        )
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
    /// and no list names, such as "SERIES", with `more` after its value.
    static func ownTag(_ name: String, _ text: String, more: [UInt8] = []) -> [UInt8] {
        box("----", box("mean", words(0), Array("com.apple.iTunes".utf8)), box("name", words(0), Array(name.utf8)),
            box("data", words(1, 0), Array(text.utf8)), more)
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

    // MARK: - Files with Sound

    /// How a file's tracks say where their sound lies: in four bytes, or in
    /// eight.
    enum ChunkIndex: String {
        case fourBytes = "stco", eightBytes = "co64"
    }

    /// One track of a file that holds its sound: its sample description, its
    /// rate, its chunks of samples, `frames` long each, and the kind of track
    /// it is.
    struct SoundTrack {
        var entry: [UInt8]
        var rate: UInt32 = 48_000
        var frames: UInt32 = 1_152
        var chunks: [[[UInt8]]]
        var kind = "soun"

        /// Its samples, one after another.
        var samples: [[UInt8]] { Array(chunks.joined()) }
    }

    /// The boxes that say a track is sound, and that it lies in the file
    /// itself: AVFoundation finds no track without the first, and no sound
    /// without the second (measured on December 23, 2026).
    private static let ownSound = box("smhd", words(0, 0)) + box("dinf", box("dref", words(0, 1), box("url ", words(1))))

    /// A file of `tracks` with their sound, the chunks of all tracks taking
    /// turns, as a film's do. The header, which ends with the boxes `rest`,
    /// comes last, as most writers leave it, or before the sound.
    static func file(_ tracks: [SoundTrack], index: ChunkIndex = .fourBytes, headerFirst: Bool = false, rest: [UInt8] = []) -> [UInt8] {
        // The chunks in their order in the file, and how far into the sound each track's start.
        var sound: [UInt8] = []
        var starts = tracks.map { _ in [Int]() }
        for turn in 0..<(tracks.map(\.chunks.count).max() ?? 0) {
            for (number, track) in tracks.enumerated() where turn < track.chunks.count {
                starts[number].append(sound.count)
                sound += track.chunks[turn].joined()
            }
        }
        /// The movie box for sound that starts `place` bytes into the file.
        func header(soundAt place: Int) -> [UInt8] {
            let boxes = tracks.enumerated().map { number, track -> [UInt8] in
                let table = sampleTable(of: track, chunksAt: starts[number].map { place + $0 }, index: index)
                let length = track.frames * UInt32(track.samples.count)
                let media = media(track.entry, kind: track.kind, rate: track.rate, duration: length, links: ownSound, table: table)
                return self.track(id: UInt32(number + 1), media: media)
            }
            return box("moov", movieHeader(nextTrack: UInt32(tracks.count + 1)), Array(boxes.joined()), rest)
        }
        let type = fileType()
        // A header is as long whatever places it names.
        let before = headerFirst ? type.count + header(soundAt: 0).count : type.count
        let movie = header(soundAt: before + 8)
        return headerFirst ? type + movie + box("mdat", sound) : type + box("mdat", sound) + movie
    }

    /// The sample table's boxes after the descriptions for `track`, whose
    /// chunks lie at `places`.
    private static func sampleTable(of track: SoundTrack, chunksAt places: [Int], index: ChunkIndex) -> [UInt8] {
        let samples = track.samples
        // A run of the chunks for each: its first chunk, the samples in it, and its description.
        let runs = track.chunks.enumerated().flatMap { words(UInt32($0.offset + 1), UInt32($0.element.count), 1) }
        let listed = places.flatMap { index == .fourBytes ? words(UInt32($0)) : words(UInt32($0 >> 32), UInt32(truncatingIfNeeded: $0)) }
        return joinedBytes(
            box("stts", words(0, 1, UInt32(samples.count), track.frames)),
            box("stsc", words(0, UInt32(track.chunks.count)), runs),
            box("stsz", words(0, 0, UInt32(samples.count)), samples.flatMap { words(UInt32($0.count)) }),
            box(index.rawValue, words(0, UInt32(places.count)), listed)
        )
    }

    /// How a fragment says what its places count from (ISO 14496-12, 8.8.7).
    enum FragmentBase: CaseIterable {
        /// From its own start, as a flag says.
        case flagged
        /// From its own start, as its first track's do without a flag.
        case unsaid
        /// From a place in the file it gives, here where its sound starts.
        case stated
    }

    /// A fragmented file of `track`: a header that lists no sound, and ends
    /// with the boxes `rest`, then a fragment for each of its chunks, whose
    /// track part follows the boxes `others` in it, which start 24 bytes into
    /// the fragment. The track's header has `longTimes` as `track(...)` does.
    static func fragmented(
        _ track: SoundTrack, base: FragmentBase = .flagged, after others: [UInt8] = [], longTimes: Bool = false, rest: [UInt8] = []
    ) -> [UInt8] {
        let empty = SoundTrack(entry: track.entry, rate: track.rate, frames: track.frames, chunks: [])
        let header = media(track.entry, rate: track.rate, links: ownSound, table: sampleTable(of: empty, chunksAt: [], index: .fourBytes))
        let defaults = box("mvex", box("trex", words(0, 1, 1, track.frames, 0, 0)))
        var file = fileType("iso5") + box("moov", movieHeader(nextTrack: 2), self.track(id: 1, media: header, longTimes: longTimes), defaults, rest)
        for (number, samples) in track.chunks.enumerated() {
            let place = file.count
            /// The fragment whose sound starts at `start` in the file.
            func fragment(soundAt start: Int) -> [UInt8] {
                let flags: UInt32 = base == .flagged ? 0x02_0000 : base == .stated ? 1 : 0
                let about = box("tfhd", words(flags, 1), base == .stated ? words(0, UInt32(start)) : [])
                let distance = base == .stated ? 0 : start - place
                let time = box("tfdt", words(0, track.frames * UInt32(track.chunks[..<number].joined().count)))
                // The run says where it starts, and each sample's size.
                let run = box("trun", words(0x201, UInt32(samples.count), UInt32(distance)), samples.flatMap { words(UInt32($0.count)) })
                return box("moof", box("mfhd", words(0, UInt32(number + 1))), others, box("traf", about, time, run))
            }
            // A fragment is as long wherever its sound starts.
            file += fragment(soundAt: place + fragment(soundAt: place).count + 8) + box("mdat", Array(samples.joined()))
        }
        return file
    }

    // MARK: - MPEG Audio

    /// Ten frames of `bytes`, an MPEG audio file, from `start` on, ten times
    /// over in ten chunks, as a track of 22,050 Hz that `entry` describes.
    /// Each takes `length` bytes, or one more where its header says so (its
    /// padding bit), and lasts `samples`. Nil when the file runs out first.
    static func mpegTrack(
        _ entry: [UInt8], of bytes: [UInt8], from start: Int, frame length: Int, lasting samples: UInt32
    ) -> SoundTrack? {
        var place = start
        var frames: [[UInt8]] = []
        while frames.count < 10, place + length + 1 < bytes.count {
            let end = place + length + Int(bytes[place + 2] >> 1 & 1)
            frames.append(Array(bytes[place..<end]))
            place = end
        }
        guard frames.count == 10 else { return nil }
        return SoundTrack(entry: entry, rate: 22_050, frames: samples, chunks: Array(repeating: frames, count: 10))
    }

    /// A frame of MPEG audio with no sound in it: its header, which says its
    /// `layer`, 1 to 3, and the version of MPEG (3 for 1, 2 for 2, and 0 for
    /// 2.5, as the header writes them), and then zeros.
    static func mpegFrame(layer: UInt8, version: UInt8 = 3) -> [UInt8] {
        [0xFF, 0xE1 | version << 3 | (4 - layer) << 1, 0x50, 0xC0] + [UInt8](repeating: 0, count: 60)
    }
}
