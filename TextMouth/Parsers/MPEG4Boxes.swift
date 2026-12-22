import Foundation

/// One box of an MPEG-4 or QuickTime file (which calls it an atom): a size,
/// a four-letter type, and the content that follows them.
package struct MPEG4Box: Equatable, Sendable {
    /// The type, each of its four bytes read as one Latin-1 character, so
    /// that QuickTime's "©nam", whose first byte is 0xA9, reads as written.
    package let type: String
    /// Where the content lies in the file. It never leaves what holds the
    /// box: a box that says it is longer is cut there (`isCut`).
    package let content: Range<Int>
    /// Whether the box says it runs past the end of what holds it.
    package let isCut: Bool
}

/// Walks the boxes of an MPEG-4 or QuickTime file by hand, for the readers
/// that open no Apple audio API: a Nero chapter list (`NeroChapterReader`),
/// what the sound tracks are coded in (`MPEG4SoundTracks`), and the title and
/// author (`MPEG4Tags`).
///
/// Only the boxes' headers are read, one at a time as they are asked for, so
/// hours of audio are stepped over without being read. Whatever the bytes
/// are, nothing here traps or loops without a bound: each size is checked
/// against what holds the box, a size smaller than its own header ends the
/// walk (Apple's frameworks refuse such a file whole, or the track that holds
/// it: measured on December 21, 2026 with AAC files), and one reading of a
/// file looks at `mostBoxes` in all.
package final class MPEG4Boxes {
    /// The most boxes one reading looks at. A book's file has under a
    /// hundred.
    package static let mostBoxes = 10_000

    /// The file, or a part of one unpacked into memory.
    package let bytes: OwnAudioBytes
    /// How many more boxes this reading may look at.
    private var boxesLeft = MPEG4Boxes.mostBoxes
    /// Whether boxes the walk never saw may hold anything: it ended because
    /// it had looked at `mostBoxes`, or a box inside another says that it runs
    /// past that one's end, so where the next would start isn't known.
    package private(set) var missesBoxes = false

    /// A walk of the boxes of `bytes`.
    package init(_ bytes: OwnAudioBytes) {
        self.bytes = bytes
    }

    /// The boxes that lie one after another in `range`, or in the whole file,
    /// each read as it is asked for. The last one is cut at the range's end
    /// when it says it is longer.
    package func boxes(in range: Range<Int>? = nil) -> some Sequence<MPEG4Box> {
        let range = range ?? 0..<bytes.count
        return sequence(state: range.lowerBound) { [self] position in
            guard let box = box(at: position, in: range) else { return nil }
            position = box.content.upperBound
            return box
        }
    }

    /// The first box reached by `path`, a type for each level down from
    /// `range` or from the file's top; nil when a level has none.
    package func first(_ path: [String], in range: Range<Int>? = nil) -> MPEG4Box? {
        var found: MPEG4Box?
        for type in path {
            guard let next = boxes(in: found?.content ?? range).first(where: { $0.type == type }) else { return nil }
            found = next
        }
        return found
    }

    /// The contents of every box reached by `path` from `range`, in the
    /// file's order: a level with several boxes of a type is followed down
    /// each of them.
    package func contents(_ path: [String], in range: Range<Int>) -> [Range<Int>] {
        path.reduce([range]) { parents, type in
            parents.flatMap { parent in boxes(in: parent).filter { $0.type == type }.map(\.content) }
        }
    }

    /// The box whose header starts at `position` of `range`, or nil when no
    /// whole header is left there, its size is smaller than its header, or
    /// this reading has looked at `mostBoxes`.
    private func box(at position: Int, in range: Range<Int>) -> MPEG4Box? {
        let room = range.upperBound - position
        guard room >= 8 else { return nil }
        guard boxesLeft > 0 else {
            missesBoxes = true
            return nil
        }
        boxesLeft -= 1
        let header = bytes.readUpTo(at: position, count: min(16, room))
        guard header.count >= 8 else { return nil }
        // A size of 1 says that a 64-bit size follows the type; 0, that the
        // box runs to the end of what holds it.
        var headerLength = 8
        var size = UInt64(BigEndianBytes.uint32(header, at: 0))
        if size == 1 {
            guard header.count == 16 else { return nil }
            headerLength = 16
            size = BigEndianBytes.uint64(header, at: 8)
        } else if size == 0 {
            size = UInt64(room)
        }
        guard size >= UInt64(headerLength) else { return nil }
        // A file's own last box may be cut, as a download that broke off leaves it.
        if size > UInt64(room), range.lowerBound > 0 { missesBoxes = true }
        return MPEG4Box(
            type: String(String.UnicodeScalarView(header[4..<8].map { Unicode.Scalar($0) })),
            content: (position + headerLength)..<(position + Int(min(size, UInt64(room)))),
            isCut: size > UInt64(room)
        )
    }
}
