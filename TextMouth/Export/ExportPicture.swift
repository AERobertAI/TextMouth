import Foundation
import TextMouthBase

// MARK: - The Pictures of an Exported Book (DR22)

/// The kinds of picture an export keeps: the ones every EPUB reading app can show (EPUB 3.3, section 3.2, "Core media
/// types"). A picture of any other kind (a TIFF, a BMP, a HEIC) needs a second one beside it for the apps that cannot
/// show it, so it is left out and its alternative text stays.
///
/// A kind is told by the picture's own bytes, never by its file's name or by what the book says of it: both come from
/// the book's file, which is untrusted, and a reading app refuses a picture whose kind is not the one named.
package enum ExportPictureKind: String, CaseIterable, Sendable, NamedCase {
    case jpeg, png, gif, webP

    /// The kind of the picture whose file holds `bytes`, or nil when they begin no picture of these kinds.
    package init?(of bytes: Data) {
        let start = Array(bytes.prefix(12))
        if start.starts(with: [0xFF, 0xD8, 0xFF]) {
            self = .jpeg
        } else if start.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            self = .png
        } else if start.starts(with: "GIF87a".utf8) || start.starts(with: "GIF89a".utf8) { // l10n: no (a file's first bytes)
            self = .gif
        } else if start.starts(with: "RIFF".utf8), start.dropFirst(8).elementsEqual("WEBP".utf8) { // l10n: no (a file's first bytes)
            self = .webP
        } else {
            return nil
        }
    }

    /// The media type the package document gives a picture of this kind.
    package var mediaType: String {
        switch self {
        case .jpeg: return "image/jpeg" // l10n: no (a MIME type)
        case .png: return "image/png" // l10n: no (a MIME type)
        case .gif: return "image/gif" // l10n: no (a MIME type)
        case .webP: return "image/webp" // l10n: no (a MIME type)
        }
    }

    /// The extension of the file a picture of this kind is written as.
    package var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png, .gif: return rawValue
        case .webP: return "webp"
        }
    }

    /// Whether a picture of this kind that holds `bytes` is sure to stay still, so that an export may say it holds
    /// nothing that flashes or moves: a JPEG, which cannot move, and a PNG without the chunk that begins an animation
    /// (`acTL`, which stands before the first picture data). A GIF and a WebP may move, and are not looked into.
    package func isStill(in bytes: Data) -> Bool {
        switch self {
        case .jpeg:
            return true
        case .png:
            let pictureData = bytes.range(of: Data("IDAT".utf8))?.lowerBound ?? bytes.endIndex // l10n: no (a PNG chunk's name)
            return bytes.range(of: Data("acTL".utf8), in: bytes.startIndex..<pictureData) == nil // l10n: no (a PNG chunk's name)
        case .gif, .webP:
            return false
        }
    }
}

/// One picture of a book, as an export that keeps pictures (EPUB) is given it: found in the book's own file, and known
/// to be one the export can keep. Its bytes are not here, since a book may hold hundreds of megabytes of pictures: the
/// writer asks for them (`bytes()`) when it writes the picture, one picture at a time.
///
/// Where the picture stands, and its alternative text, are its run's (`ExportRun.picture`), as one picture may stand in
/// several places.
package struct ExportPicture: Equatable, Sendable {
    /// The picture's number among the pictures of the book that the export keeps, from 1, in the order they are first
    /// met. A picture shown twice has one number.
    package let number: Int
    /// The picture's kind.
    package let kind: ExportPictureKind
    /// Whether the picture is sure never to move (`ExportPictureKind.isStill(in:)`).
    package let isStill: Bool
    /// Whether TextMouth looked at the picture and found nothing to say of it, so that the words at its place say only
    /// that, and are no alternative text ("Image, no description.").
    package let isUndescribed: Bool
    /// Reads the picture's file.
    private let read: @Sendable () -> Data?

    /// A picture whose file `read` reads, answering nil when it no longer can.
    package init(
        number: Int,
        kind: ExportPictureKind,
        isStill: Bool = true,
        isUndescribed: Bool = false,
        read: @escaping @Sendable () -> Data?
    ) {
        self.number = number
        self.kind = kind
        self.isStill = isStill
        self.isUndescribed = isUndescribed
        self.read = read
    }

    /// The picture's file, as the book holds it, read from the book now; nil when the book's file changed or went away
    /// since the picture was found. The writer then writes the picture's words in its place.
    package func bytes() -> Data? {
        read()
    }

    /// Where the export keeps the picture, relative to its documents: "images/picture-1.jpg".
    package var address: String {
        "images/picture-\(number).\(kind.fileExtension)" // l10n: no (a file name in an exported package)
    }

    /// Two pictures of one document are the same picture when they have the same number, which one finder gives; the
    /// rest is compared for a test that makes its own.
    package static func == (first: ExportPicture, second: ExportPicture) -> Bool {
        first.number == second.number && first.kind == second.kind && first.isStill == second.isStill
            && first.isUndescribed == second.isUndescribed
    }
}

/// Where content.md names a picture: what a finder is given to find it by.
package struct ExportPicturePlace: Equatable, Sendable {
    /// The picture's source as content.md has it: what the book's document names it by, or empty.
    package var source: String
    /// The chapter the picture stands in, among the text's chapters, from 0.
    package var chapter: Int
    /// How many chapters the text has: 1 for a text without a chapter marker.
    package var chapterCount: Int
}

/// Finds the picture at a place of content.md, or answers nil for one the export cannot keep, whose alternative text
/// then stays as text. The walk calls it for each picture, in the order the text is read, on the thread it runs on.
package typealias ExportPictureFinder = (_ place: ExportPicturePlace) -> ExportPicture?
