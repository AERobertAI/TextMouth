import Foundation

/// The pictures of a Kindle book in the KF8 format, read from the book's own
/// file (DR22): records of their own, after the book's text.
///
/// Written from the format's specification (the MobileRead wiki's "KF8" page)
/// with foliate-js's `mobi.js` (MIT) read as a map: its `loadResource`, which
/// counts a picture's number from the record that the first header of the file
/// names, in a hybrid file too. No code is copied.
///
/// A MOBI 6 book's markup names its pictures in another way, which the reading
/// text does not keep, so it has none here.
package struct KindlePictures: Sendable {
    /// How a KF8 book's markup names one of its pictures:
    /// `kindle:embed:000A?mime=image/png` for a resource of the book, or
    /// `kindle:flow:0003?mime=image/svg+xml` for an SVG picture, which is a
    /// part of the book's text and is not read here.
    package struct Reference: Equatable, Sendable {
        /// The picture's number among the book's resources, 1 for the first;
        /// nil for an SVG picture, which is none of them.
        package let number: Int?
        /// A name for the picture, whose record has none: its number as the
        /// markup writes it and its type, such as "000A.png".
        package let name: String

        /// The picture that `source` names; nil for a source that names none.
        package init?(_ source: String) {
            let resource = "kindle:embed:", flow = "kindle:flow:" // l10n: no (link schemes of the format)
            guard let scheme = [resource, flow].first(where: { source.prefix($0.count).lowercased() == $0 }) else { return nil }
            let parts = source.dropFirst(scheme.count).split(separator: "?", maxSplits: 1)
            // The number is in base 32, in four digits; eight are far more than a book has records for.
            guard let digits = parts.first, digits.count <= 8, let number = Int(digits, radix: 32), number > 0 else { return nil }
            // "mime=image/png": the type is what follows the slash.
            let type = parts.dropFirst().first?.split(separator: "/").dropFirst().first?.prefix { $0.isASCII && $0.isLetter } ?? ""
            // Any other flow is text or a style sheet.
            guard scheme == resource || type == "svg" else { return nil }
            self.number = scheme == resource ? number : nil
            name = type.isEmpty ? String(digits) : "\(digits).\(type)"
        }
    }

    /// The file's records.
    private let database: MOBIPalmDatabase
    /// The record that number 1 names; nil for a book without resources.
    private let firstRecord: Int?

    /// The pictures of the Kindle book at `url`, whose file is mapped into
    /// memory, so only the pictures that are read take any.
    /// - Throws: `MOBIError` for a file that is damaged or no Kindle book, or
    ///   is protected, which TextMouth never gets round; and the file system's
    ///   error for one that cannot be read.
    package init(url: URL) throws {
        try self.init(data: MOBIParser.mappedContents(of: url))
    }

    /// The pictures of the Kindle book in `data`.
    /// - Throws: as `init(url:)` does.
    package init(data: Data) throws {
        database = try MOBIPalmDatabase(data: data)
        let headers = try MOBIHeaders(record0: try database.record(0, "Record 0"), requiresMOBIHeader: true)
        try MOBIBook.refuseProtected(headers)
        firstRecord = headers.firstResourceRecord
    }

    /// The bytes of the picture that `reference` names, or nil when the book
    /// has no such record, or one too large.
    package func bytes(of reference: Reference) -> Data? {
        guard let firstRecord, let number = reference.number,
              let record = try? database.record(firstRecord + number - 1, "A picture"),
              record.count <= EPUBPictures.maximumPictureBytes else { return nil }
        return record.data
    }
}
