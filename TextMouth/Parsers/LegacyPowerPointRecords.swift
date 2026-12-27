import Foundation

// MARK: - Record Numbers

/// The numbers of the records the legacy PowerPoint reader acts on: those
/// of the PowerPoint Document stream ([MS-PPT] 2.13.24) and, inside a
/// slide's drawing, those of Office drawings ([MS-ODRAW] 2.2). Every other
/// record is passed over by its length.
package enum PPTRecordType {
    // The document and its lists.
    package static let document = 0x03E8
    package static let documentAtom = 0x03E9
    package static let slide = 0x03EE
    package static let slideAtom = 0x03EF
    package static let notes = 0x03F0
    package static let environment = 0x03F2
    package static let mainMaster = 0x03F8
    package static let slidePersistAtom = 0x03F3
    package static let slideShowSlideInfoAtom = 0x03F9
    package static let drawing = 0x040C
    package static let placeholderAtom = 0x0BC3
    /// What a slide shows as its footer (`HeadersFootersAtom` and the strings
    /// after it), in the document's record for every slide, and in a slide's
    /// own for that slide.
    static let headersFooters = 0x0FD9
    static let headersFootersAtom = 0x0FDA
    static let string = 0x0FBA
    package static let slideListWithText = 0x0FF0
    package static let userEditAtom = 0x0FF5
    package static let persistDirectoryAtom = 0x1772

    // Text.
    package static let outlineTextRefAtom = 0x0F9E
    package static let textHeaderAtom = 0x0F9F
    package static let textCharsAtom = 0x0FA0
    package static let styleTextPropAtom = 0x0FA1
    package static let textMasterStyleAtom = 0x0FA3
    package static let textBytesAtom = 0x0FA8
    // PowerPoint 2000's extra styles, inside a named binary tag.
    static let documentInfoList = 0x07D0
    static let styleTextProp9Atom = 0x0FAC
    static let outlineTextProps9 = 0x0FAE
    static let outlineTextPropsHeader9Atom = 0x0FAF
    static let progTags = 0x1388
    static let progBinaryTag = 0x138A
    static let binaryTagData = 0x138B
    /// The records that put a field (a slide number, a date, a header, a
    /// footer) at one character of the text before them.
    package static let fieldAtoms: Set<Int> = [0x0FD8, 0x0FF7, 0x0FF8, 0x0FF9, 0x0FFA, 0x1015]

    // Office drawings.
    package static let drawingContainer = 0xF002
    package static let groupContainer = 0xF003
    package static let shapeContainer = 0xF004
    package static let shape = 0xF00A
    package static let shapeProperties = 0xF00B
    package static let clientTextbox = 0xF00D
    package static let childAnchor = 0xF00F
    package static let clientData = 0xF011
    package static let tertiaryShapeProperties = 0xF122
}

// MARK: - One Record

/// One record of a PowerPoint Document stream or of an Office drawing: both
/// begin with the same 8-byte header. The data is known to lie inside the
/// range the record was read from.
package struct PPTRecord: Equatable, Sendable {
    /// The low 4 bits of the header: 0xF for a container of records.
    package let version: Int
    /// The next 12 bits, whose meaning depends on the record.
    package let instance: Int
    /// The record's number (`PPTRecordType`).
    package let type: Int
    /// The offset of the record's data, right after its header.
    package let dataOffset: Int
    /// The length of the data in bytes.
    package let length: Int

    /// The data's bytes as a range of the stream.
    package var dataRange: Range<Int> { dataOffset..<dataOffset + length }
    /// The offset of the record that follows this one.
    package var nextOffset: Int { dataOffset + length }
}

// MARK: - The Stream of Records

/// A PowerPoint Document stream read record by record with bounds-checked
/// reads. A header is 2 bytes of version and instance, 2 of record number,
/// and 4 of data length; a container's data is records again.
package struct PPTRecordStream: Sendable {
    /// The stream's bytes.
    package let bytes: OLEBytes

    /// The length of a record's header.
    package static let headerLength = 8

    /// The record whose header starts at `offset`, which must end with its
    /// data inside `limit` (the end of the container it is in, or of the
    /// stream); nil when fewer bytes than a header are left before `limit`.
    /// - Throws: `OLEDamage` when the record's data runs past `limit`.
    package func record(at offset: Int, limit: Int) throws -> PPTRecord? {
        guard offset >= 0, limit <= bytes.count, offset <= limit else {
            throw OLEDamage(reason: "a record at \(offset) is outside its container")
        }
        guard limit - offset >= Self.headerLength else { return nil }
        let versionAndInstance = try bytes.u16(offset)
        let length = try bytes.u32(offset + 4)
        guard length <= limit - offset - Self.headerLength else {
            throw OLEDamage(reason: "the record at \(offset) runs past the end of its container")
        }
        return PPTRecord(
            version: versionAndInstance & 0x000F, instance: versionAndInstance >> 4,
            type: try bytes.u16(offset + 2), dataOffset: offset + Self.headerLength, length: length
        )
    }

    /// The records that lie one after another in `range`: the children of a
    /// container whose data `range` is. A child that runs past the range
    /// ends the list there, so the children before it are still read.
    ///
    /// The records are walked, never gathered: a record with no data is 8
    /// bytes in the file and 40 as a `PPTRecord`, so a list of the records
    /// of a 256 MB stream could take more than a gigabyte.
    package func records(in range: Range<Int>) -> PPTRecordSequence {
        PPTRecordSequence(stream: self, range: range)
    }

    /// Only the paired name and data of a PowerPoint 2000 tag contain
    /// these records ([MS-PPT] 2.4.23.5 and 2.7.18). Other tags may hold
    /// arbitrary bytes, even if they look like a list of records.
    func extraStyles(in container: PPTRecord) -> PPTRecordSequence? {
        for tags in records(in: container.dataRange) where tags.type == PPTRecordType.progTags {
            for tag in records(in: tags.dataRange) where tag.type == PPTRecordType.progBinaryTag {
                var pair = records(in: tag.dataRange).makeIterator()
                guard let name = pair.next(), name.type == PPTRecordType.string, name.length == 14,
                      (try? bytes.utf16Units(at: name.dataOffset, count: 7)) == Array("___PPT9".utf16),
                      let data = pair.next(), data.type == PPTRecordType.binaryTagData else { continue }
                return records(in: data.dataRange)
            }
        }
        return nil
    }

    /// The record at `offset` in the whole stream when it has the number
    /// `type`, or nil.
    package func record(at offset: Int, ofType type: Int) -> PPTRecord? {
        guard let record = try? self.record(at: offset, limit: bytes.count), record.type == type else { return nil }
        return record
    }
}

// MARK: - Records One After Another

/// The records that lie one after another in a range of a stream
/// (`PPTRecordStream.records(in:)`), each read when it is asked for. Walking
/// the sequence again reads the records again, from the range's start.
package struct PPTRecordSequence: Sequence, Sendable {
    /// The stream the records are in.
    package let stream: PPTRecordStream
    /// The range the records lie in.
    package let range: Range<Int>

    /// Reads one record after another until one does not fit the range.
    package struct Iterator: IteratorProtocol {
        fileprivate let stream: PPTRecordStream
        fileprivate let end: Int
        /// The offset of the next record's header.
        fileprivate var offset: Int

        package mutating func next() -> PPTRecord? {
            guard let record = try? stream.record(at: offset, limit: end) else { return nil }
            offset = record.nextOffset
            return record
        }
    }

    package func makeIterator() -> Iterator {
        Iterator(stream: stream, end: range.upperBound, offset: range.lowerBound)
    }

    /// The first record, or nil when the range holds none.
    package var first: PPTRecord? {
        var iterator = makeIterator()
        return iterator.next()
    }
}

// MARK: - The Persist Directory

/// Where each of a presentation's objects (its document record, every slide,
/// every notes page) is in the PowerPoint Document stream, by the object's
/// persist identifier ([MS-PPT] 2.1.2).
///
/// PowerPoint saves a change by appending: each save adds the changed
/// objects, a directory of their new offsets, and a UserEditAtom that names
/// that directory and the edit before it. The newest edit is named by the
/// Current User stream. Reading the edits from newest to oldest and keeping
/// the first offset met for each identifier gives every object's live copy.
///
/// Each edit of a real file has a directory of its own, so the directories
/// together are shorter than the stream. A hostile file's hundred thousand
/// edits can all name one long directory, or directories that lie inside
/// one another, and reading each would take hours that no cancelling ends;
/// so the directories read are held to the stream's length together, and
/// the chain of edits ends at the directory that would pass it.
package struct PPTPersistDirectory: Equatable, Sendable {
    /// The offset in the stream of each object, by persist identifier.
    package let offsets: [Int: Int]
    /// The persist identifier of the document record.
    package let documentIdentifier: Int

    /// The most edits followed: a presentation saved "fast" a thousand times
    /// has a thousand, and a loop is caught by the offsets seen.
    private static let maximumEdits = 100_000

    /// The first number of a Current User stream's atom when the
    /// presentation is encrypted ([MS-PPT] 2.3.2).
    private static let encryptedHeaderToken = 0xF3D1_C4DF

    /// The directory of the presentation in `stream`, whose newest edit the
    /// Current User stream `currentUser` names. Without that stream (some
    /// programs leave it out), the newest edit is the last UserEditAtom at
    /// the top level of the document stream.
    /// - Throws: `PasswordProtectedDocument` for an encrypted presentation,
    ///   and `OLEDamage` when no edit or no document record can be found.
    package static func read(from stream: PPTRecordStream, currentUser: OLEBytes?) throws -> PPTPersistDirectory {
        var editOffset: Int?
        if let currentUser, currentUser.count >= 20 {
            // The atom: an 8-byte header, its size, the token, then the offset.
            guard try currentUser.u32(12) != encryptedHeaderToken else { throw PasswordProtectedDocument() }
            editOffset = try currentUser.u32(16)
        }
        // The fallback, also for an offset that does not hold an edit.
        if editOffset.flatMap({ stream.record(at: $0, ofType: PPTRecordType.userEditAtom) }) == nil {
            editOffset = nil
            for record in stream.records(in: 0..<stream.bytes.count) where record.type == PPTRecordType.userEditAtom {
                editOffset = record.dataOffset - PPTRecordStream.headerLength
            }
        }

        var offsets: [Int: Int] = [:]
        var documentIdentifier: Int?
        var seen: Set<Int> = []
        // How many bytes of directories may still be read.
        var directoryBytesLeft = stream.bytes.count
        while let offset = editOffset, offset != 0, seen.count < maximumEdits, seen.insert(offset).inserted,
              let edit = stream.record(at: offset, ofType: PPTRecordType.userEditAtom), edit.length >= 28 {
            // An edit with a thirteenth field names the encryption's record:
            // everything but the edits and the directories is encrypted.
            guard edit.length < 32 else { throw PasswordProtectedDocument() }
            let bytes = stream.bytes
            if documentIdentifier == nil { documentIdentifier = try bytes.u32(edit.dataOffset + 16) }
            if let directory = stream.record(at: try bytes.u32(edit.dataOffset + 12), ofType: PPTRecordType.persistDirectoryAtom) {
                // A directory past what the stream can hold of them: the
                // edits from here back are not followed.
                guard directory.length <= directoryBytesLeft else { break }
                directoryBytesLeft -= directory.length
                try addEntries(of: directory, in: bytes, to: &offsets)
            }
            editOffset = try bytes.u32(edit.dataOffset + 8)
        }
        guard let documentIdentifier else { throw OLEDamage(reason: "the presentation has no edit record") }
        return PPTPersistDirectory(offsets: offsets, documentIdentifier: documentIdentifier)
    }

    /// Adds the entries of one directory record to `offsets`, keeping the
    /// offsets already there (they come from newer edits). An entry is a
    /// number whose low 20 bits are the first identifier and whose high 12
    /// bits count the offsets that follow, one for each identifier from it.
    private static func addEntries(of directory: PPTRecord, in bytes: OLEBytes, to offsets: inout [Int: Int]) throws {
        var position = directory.dataOffset
        let end = directory.nextOffset
        while end - position >= 4 {
            let entry = try bytes.u32(position)
            position += 4
            let firstIdentifier = entry & 0x000F_FFFF
            let count = min(entry >> 20, (end - position) / 4)
            for index in 0..<count {
                let identifier = firstIdentifier + index
                if offsets[identifier] == nil { offsets[identifier] = try bytes.u32(position + index * 4) }
            }
            position += count * 4
        }
    }
}
