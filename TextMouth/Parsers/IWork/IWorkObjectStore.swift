import Foundation

// MARK: - An Object

/// One object of a Keynote, Numbers, or Pages document: its type's number
/// in the app's registry, and its payload, a protobuf message.
package struct IWorkObject {
    /// The type's number, which says what message the payload is.
    package let type: Int
    /// The payload's bytes, a slice of its file's unpacked bytes.
    package let payload: ArraySlice<UInt8>

    /// The payload, read.
    package var message: IWorkMessage { IWorkMessage(payload) }
}

// MARK: - The Type Numbers the Reader Knows

/// The registry numbers of the messages the reader follows
/// (research/IWORK-READING-2026-11-28.md lists each with its fields). The
/// numbers below 100 belong to one app each: 1 is Keynote's document and
/// Numbers' document, and 2 is Keynote's show and Numbers' sheet.
package enum IWorkType {
    /// Pages' document, `TP.DocumentArchive`.
    package static let pagesDocument = 10_000
    /// `TP.SectionArchive`, a section of its body, and
    /// `TP.PageMasterArchive`, the headers and footers of some of its pages.
    package static let section = 10_011
    package static let pageMaster = 10_143
    /// Keynote's and Numbers' document.
    package static let document = 1
    /// Keynote's show, `KN.ShowArchive`, and Numbers' sheet, `TN.SheetArchive`.
    package static let showOrSheet = 2
    /// `KN.SlideNodeArchive` and `KN.SlideArchive`.
    package static let slideNode = 4
    package static let slide: Set<Int> = [5, 6]
    /// `KN.PlaceholderArchive` (7 and 12), a text box with a role.
    package static let placeholder: Set<Int> = [7, 12]
    /// `KN.NoteArchive`.
    package static let note = 15
    /// `TSWP.StorageArchive`, a text.
    package static let storage: Set<Int> = [2001, 2005]
    /// `TSWP.DrawableAttachmentArchive`, a drawable anchored in a text.
    package static let drawableAttachment = 2003
    /// `TSWP.FootnoteReferenceAttachmentArchive`.
    package static let footnoteReference = 2008
    /// `TSWP.NumberAttachmentArchive`, the page's number or the count of pages.
    package static let numberAttachment = 2043
    /// `TSWP.HighlightArchive`, words marked for a comment,
    /// `TSD.CommentStorageArchive`, the comment, and
    /// `TSK.AnnotationAuthorArchive`, who wrote it.
    package static let highlight = 2013
    package static let commentStorage = 3056
    package static let annotationAuthor = 212
    /// `TSWP.ShapeInfoArchive`, a shape that may hold a text.
    package static let shape = 2011
    /// `TSWP.ParagraphStyleArchive`.
    package static let paragraphStyle = 2022
    /// `TSD.ImageArchive`, and it and `TSD.MovieArchive`.
    package static let image = 3005
    package static let media: Set<Int> = [image, 3007]
    /// `TSD.GroupArchive`.
    package static let group = 3008
    /// `TST.TableInfoArchive`, and `TST.WPTableInfoArchive`, which wraps one.
    package static let table = 6000
    package static let wrappedTable = 6007
    /// `TST.TableModelArchive`, `TST.Tile`, `TST.TableDataList`, its
    /// segment, `TST.HeaderStorageBucket`, and `TST.RichTextPayloadArchive`.
    package static let tableModel = 6001
    package static let tile = 6002
    package static let dataList = 6005
    package static let dataListSegment = 6011
    package static let headerBucket = 6006
    package static let richTextPayload = 6218
}

// MARK: - What Following References Costs

/// Counts what looking a document's objects up has cost: the bytes of each
/// object found, and a little for the lookup itself.
///
/// A reference names any object, any number of times: ten thousand slides
/// can be one slide, twenty thousand footnotes one long text, and every
/// cell of a table one rich text. Each of those loops has a limit of its
/// own, but the limits multiply. The meter is what they all draw on, so the
/// whole reading is held to a multiple of the document's size
/// (`IWorkLimits.workFactor`).
///
/// A class, so that the copies of a store share one count. A reading runs
/// on one thread, and the meter is never shared between readings.
package final class IWorkWorkMeter {
    /// What one lookup costs beyond its object's bytes, so that lookups of
    /// empty objects are counted too.
    package static let lookupCost = 64

    /// The cost so far.
    package private(set) var spent = 0

    /// Adds the cost of looking up an object of `bytes` bytes. The sum
    /// stops at the largest integer rather than passing it.
    package func charge(_ bytes: Int) {
        let (sum, overflow) = spent.addingReportingOverflow(max(bytes, 0) + Self.lookupCost)
        spent = overflow ? .max : sum
    }
}

// MARK: - The Objects of a Document

/// Every object of a document, by its identifier: what the `.iwa` files of
/// its `Index` folder hold.
///
/// An `.iwa` file is a run of chunks, each a 4-byte header (a zero byte and
/// the chunk's length in 24 bits, little-endian) and one raw Snappy block.
/// Unpacked, the file is objects back to back: a varint, the length of an
/// `ArchiveInfo` message, that message (the object's identifier, and for
/// each of its payloads a type and a length), and the payloads.
package struct IWorkObjectStore {
    /// The objects, by identifier.
    package private(set) var objects: [UInt64: IWorkObject] = [:]
    /// The unpacked bytes taken so far, held to `IWorkLimits.totalBytes`.
    private var unpackedBytes = 0
    /// What looking objects up has cost so far, shared by every copy of
    /// this store (the reader's, its texts', and each table's).
    private let meter = IWorkWorkMeter()
    /// The most looking objects up may cost: `IWorkLimits.workFloor`, and
    /// `workFactor` times the bytes unpacked.
    private var workAllowance = IWorkLimits.current.workFloor

    /// Whether looking objects up has cost all it may. From then on no
    /// object is found, and the reader refuses the document as too large
    /// (`IWorkContentReader.checkWork()`).
    package var workIsSpent: Bool { meter.spent > workAllowance }

    /// The object `identifier` names, when the document holds it and the
    /// work allowed is not spent. Each lookup is charged its object's
    /// bytes, which is what reading it costs, so that references that name
    /// one object thousands of times come to an end.
    package func object(_ identifier: UInt64?) -> IWorkObject? {
        guard let identifier, let object = objects[identifier] else { return nil }
        meter.charge(object.payload.count)
        return workIsSpent ? nil : object
    }

    /// The message of the object `identifier` names, when the document
    /// holds it and it is of one of `types`: a reference does not say what
    /// it leads to, so every step of a walk checks.
    package func message(_ identifier: UInt64?, of types: Set<Int>) -> IWorkMessage? {
        guard let object = object(identifier), types.contains(object.type) else { return nil }
        return object.message
    }

    /// The message of the object `identifier` names when it is of `type`.
    package func message(_ identifier: UInt64?, of type: Int) -> IWorkMessage? {
        message(identifier, of: [type])
    }

    /// Adds the objects of one `.iwa` file.
    /// - Throws: `IWorkDamage.malformed` for a file that is not chunks of
    ///   Snappy around objects, and `.tooLarge` past a limit.
    package mutating func add(iwa file: [UInt8]) throws {
        let limits = IWorkLimits.current
        var unpacked: [UInt8] = []
        var position = 0
        while position < file.count {
            // The chunk's header: its type, always zero, and its length.
            guard file.count - position >= 4, file[position] == 0 else { throw IWorkDamage.malformed }
            let length = Int(file[position + 1]) | Int(file[position + 2]) << 8 | Int(file[position + 3]) << 16
            position += 4
            guard length <= file.count - position else { throw IWorkDamage.malformed }
            try IWorkSnappy.unpack(file[position..<(position + length)], onto: &unpacked, limit: limits.chunkBytes)
            position += length
            guard unpackedBytes + unpacked.count <= limits.totalBytes else { throw IWorkDamage.tooLarge }
        }
        unpackedBytes += unpacked.count
        workAllowance = limits.workFloor + limits.workFactor * unpackedBytes
        try addObjects(in: unpacked[...], limits: limits)
    }

    /// Adds the objects that lie back to back in `bytes`, one file's
    /// unpacked bytes.
    private mutating func addObjects(in bytes: ArraySlice<UInt8>, limits: IWorkLimits) throws {
        var position = bytes.startIndex
        let end = bytes.endIndex
        while position < end {
            let infoLength = try IWorkWire.varint(in: bytes, at: &position)
            guard infoLength <= UInt64(end - position) else { throw IWorkDamage.malformed }
            let info = IWorkMessage(bytes[position..<(position + Int(infoLength))])
            position += Int(infoLength)

            // `ArchiveInfo`: the identifier (1), and a `MessageInfo` (2) for
            // each payload that follows: its type (1) and its length (3).
            let identifier = info.integer(1) ?? 0
            var first: IWorkObject?
            for payload in info.messages(2) {
                guard let length = payload.integer(3), length <= UInt64(end - position) else {
                    throw IWorkDamage.malformed
                }
                // The first payload is the object; a later one is a patch
                // to it, which a text reader has no use for.
                if first == nil {
                    first = IWorkObject(
                        type: Int(clamping: payload.integer(1) ?? 0),
                        payload: bytes[position..<(position + Int(length))]
                    )
                }
                position += Int(length)
            }
            guard let first else { continue }
            if objects[identifier] == nil {
                guard objects.count < limits.objects else { throw IWorkDamage.tooLarge }
                objects[identifier] = first
            } else if !info.flag(3) {
                // An object told again whole replaces the earlier telling;
                // one that only patches it (`should_merge`, 3) does not.
                objects[identifier] = first
            }
        }
    }
}
