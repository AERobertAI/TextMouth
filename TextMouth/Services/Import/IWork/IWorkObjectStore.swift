import Foundation

// MARK: - An Object

/// One object of a Keynote, Numbers, or Pages document: its type's number
/// in the app's registry, and its payload, a protobuf message.
struct IWorkObject {
    /// The type's number, which says what message the payload is.
    let type: Int
    /// The payload's bytes, a slice of its file's unpacked bytes.
    let payload: ArraySlice<UInt8>

    /// The payload, read.
    var message: IWorkMessage { IWorkMessage(payload) }
}

// MARK: - The Type Numbers the Reader Knows

/// The registry numbers of the messages the reader follows
/// (research/IWORK-READING-2026-11-28.md lists each with its fields). The
/// numbers below 100 belong to one app each: 1 is Keynote's document and
/// Numbers' document, and 2 is Keynote's show and Numbers' sheet.
enum IWorkType {
    /// Pages' document, `TP.DocumentArchive`.
    static let pagesDocument = 10_000
    /// Keynote's and Numbers' document.
    static let document = 1
    /// Keynote's show, `KN.ShowArchive`, and Numbers' sheet, `TN.SheetArchive`.
    static let showOrSheet = 2
    /// `KN.SlideNodeArchive` and `KN.SlideArchive`.
    static let slideNode = 4
    static let slide: Set<Int> = [5, 6]
    /// `KN.PlaceholderArchive` (7 and 12), a text box with a role.
    static let placeholder: Set<Int> = [7, 12]
    /// `KN.NoteArchive`.
    static let note = 15
    /// `TSWP.StorageArchive`, a text.
    static let storage: Set<Int> = [2001, 2005]
    /// `TSWP.DrawableAttachmentArchive`, a drawable anchored in a text.
    static let drawableAttachment = 2003
    /// `TSWP.FootnoteReferenceAttachmentArchive`.
    static let footnoteReference = 2008
    /// `TSWP.ShapeInfoArchive`, a shape that may hold a text.
    static let shape = 2011
    /// `TSWP.ParagraphStyleArchive`.
    static let paragraphStyle = 2022
    /// `TSD.ImageArchive` and `TSD.MovieArchive`.
    static let media: Set<Int> = [3005, 3007]
    /// `TSD.GroupArchive`.
    static let group = 3008
    /// `TST.TableInfoArchive`, and `TST.WPTableInfoArchive`, which wraps one.
    static let table = 6000
    static let wrappedTable = 6007
    /// `TST.TableModelArchive`, `TST.Tile`, `TST.TableDataList`, its
    /// segment, `TST.HeaderStorageBucket`, and `TST.RichTextPayloadArchive`.
    static let tableModel = 6001
    static let tile = 6002
    static let dataList = 6005
    static let dataListSegment = 6011
    static let headerBucket = 6006
    static let richTextPayload = 6218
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
struct IWorkObjectStore {
    /// The objects, by identifier.
    private(set) var objects: [UInt64: IWorkObject] = [:]
    /// The unpacked bytes taken so far, held to `IWorkLimits.totalBytes`.
    private var unpackedBytes = 0

    /// The object `identifier` names, when the document holds it.
    func object(_ identifier: UInt64?) -> IWorkObject? {
        identifier.flatMap { objects[$0] }
    }

    /// The message of the object `identifier` names, when the document
    /// holds it and it is of one of `types`: a reference does not say what
    /// it leads to, so every step of a walk checks.
    func message(_ identifier: UInt64?, of types: Set<Int>) -> IWorkMessage? {
        guard let object = object(identifier), types.contains(object.type) else { return nil }
        return object.message
    }

    /// The message of the object `identifier` names when it is of `type`.
    func message(_ identifier: UInt64?, of type: Int) -> IWorkMessage? {
        message(identifier, of: [type])
    }

    /// Adds the objects of one `.iwa` file.
    /// - Throws: `IWorkDamage.malformed` for a file that is not chunks of
    ///   Snappy around objects, and `.tooLarge` past a limit.
    mutating func add(iwa file: [UInt8]) throws {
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
