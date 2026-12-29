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
/// text keeps only to know an ornament by (`PictureMarkdown.ornamentCount`), so
/// it has none here.
package struct KindlePictures: BookPictureSource, Sendable {
    /// What a MOBI 6 book's picture is named by in the reading text, before its number.
    package static let olderScheme = "recindex:" // l10n: no (an address in the stored text)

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

    /// Where the file's records lie.
    private let database: MOBIPalmDatabase
    /// The file the pictures are read from. They are never read from
    /// `database`, whose file is mapped into memory: an export may take
    /// minutes, and to touch a page of a mapped file whose disk or server went
    /// away meanwhile, or that was cut short, would end the app.
    private let file: OwnAudioBytes
    /// The record that number 1 names; nil for a book without resources.
    private let firstRecord: Int?

    /// The pictures of the Kindle book at `url`, of which only those that are
    /// read take any memory.
    /// - Throws: `MOBIError` for a file that is damaged or no Kindle book, or
    ///   is protected, which TextMouth never gets round; and the file system's
    ///   error for one that cannot be read.
    package init(url: URL) throws {
        let contents = try MOBIParser.mappedContents(of: url)
        guard let file = OwnAudioBytes(path: url.path) else { throw CocoaError(.fileReadUnknown) }
        try self.init(data: contents, file: file)
    }

    /// The pictures of the Kindle book in `data`, read from `file`, which holds the same bytes.
    /// - Throws: as `init(url:)` does.
    package init(data: Data, file: OwnAudioBytes) throws {
        self.file = file
        database = try MOBIPalmDatabase(data: data)
        let headers = try MOBIHeaders(record0: try database.record(0, "Record 0"), requiresMOBIHeader: true)
        try MOBIBook.refuseProtected(headers)
        firstRecord = headers.firstResourceRecord
    }

    /// The bytes of the picture that `reference` names, or nil when the book
    /// has no such record, or one too large, or its file can't be read now.
    package func bytes(of reference: Reference) -> Data? {
        reference.number.flatMap { bytes(number: $0) }
    }

    /// MOBI 6 records its number in decimal. KF8's scheme also covers
    /// flows such as SVG, which must count even though they have no
    /// record among the images. Neither can name a file on the network.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        guard source.hasPrefix(olderScheme) || source.lowercased().hasPrefix("kindle:") else { return nil }
        return source
    }

    /// Keep the old style out of the KF8 exporter's reference syntax.
    package func bytes(atPath path: String) -> Data? {
        if path.hasPrefix(Self.olderScheme) {
            let digits = path.dropFirst(Self.olderScheme.count)
            guard digits.utf8.count <= 10, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(digits), number > 0 else { return nil }
            return bytes(number: number)
        }
        return Reference(path).flatMap { bytes(of: $0) }
    }

    /// Both forms count from one at the first header's resource offset.
    private func bytes(number: Int) -> Data? {
        guard let firstRecord, number <= Int.max - firstRecord,
              let place = try? database.record(firstRecord + number - 1, "A picture").range,
              place.count <= EPUBPictures.maximumPictureBytes,
              let bytes = try? file.read(at: place.lowerBound, count: place.count) else { return nil }
        return Data(bytes)
    }
}
