import CoreGraphics
import Foundation
import ImageIO
import TextMouthBase
import UniformTypeIdentifiers

// MARK: - Errors

/// Why a picture of a page, or a book of them, could not be read (FMT34).
/// Each case has the sentence an import says when it ends the whole book
/// (`errorDescription`), and, for what can go wrong on one page of several,
/// the reason that page's report gives (`pageReason`); the words are
/// `PageImageWording`'s.
package enum PageImageError: LocalizedError, LogDescribing, Equatable, Sendable {
    /// ImageIO finds no picture in the bytes.
    case notAPicture
    /// ImageIO knows the picture's kind, which TextMouth does not decode,
    /// named by the system's description of it.
    case unreadableKind(String)
    /// The picture says it holds more pixels than TextMouth decodes.
    case tooLarge(width: Int, height: Int)
    /// ImageIO knows the picture but could not decode it.
    case cannotDecode
    /// The page's file `file` in a comic book archive could not be taken out
    /// of it, for `reason`, which completes "The file “…” in this comic book
    /// archive is damaged or incomplete: …" (`PackageDamage`): an archive
    /// entry's own reason (`ArchiveEntryReader`), or a checksum that does not
    /// match.
    case damagedPage(file: String, reason: String)
    /// A TIFF of more pages than TextMouth reads in one book, by its count.
    case tooManyPages(Int)
    /// A comic book archive of more pictures than TextMouth reads in one
    /// book, refused at the first picture past the limit, uncounted.
    case tooManyPictures
    /// A comic book archive that is no ZIP archive.
    case notAnArchive
    /// A comic book archive in several RAR volumes. Each file is a book by
    /// itself, so no reader ever has them all.
    case splitArchive
    /// A comic book archive that holds no picture TextMouth reads.
    case noPictures
    /// Text recognition found no text on any of `pageCount` pages.
    case noText(PageImageWording.Subject, pageCount: Int)
    /// Text recognition could not run at all, for `reason`.
    case recognitionUnavailable(PageImageWording.Subject, reason: String)
    /// Every page that held anything failed, as the report's sentence says
    /// (`PDFExtractionDiagnostics.problem`): nothing could be read.
    case noPageReadable(String)

    package var errorDescription: String? {
        switch self {
        case .notAPicture: return PageImageWording.notAPicture
        case .unreadableKind(let kind): return PageImageWording.unreadableKind(kind)
        case let .tooLarge(width, height): return PageImageWording.tooLarge(width: width, height: height)
        case .cannotDecode: return PageImageWording.cannotDecode
        case let .damagedPage(file, reason):
            return PackageDamage.message(file: file, reason: reason, container: .comicBookArchive)
        case .tooManyPages(let count): return PageImageWording.tooManyPages(count)
        case .tooManyPictures: return PageImageWording.tooManyPictures
        case .notAnArchive: return PageImageWording.notAnArchive
        case .splitArchive: return PageImageWording.splitArchive
        case .noPictures: return PageImageWording.noPictures
        case let .noText(subject, pageCount): return PageImageWording.noText(in: subject, pageCount: pageCount)
        case let .recognitionUnavailable(subject, reason):
            return PageImageWording.recognitionUnavailable(in: subject, reason: reason)
        case .noPageReadable(let sentence): return sentence
        }
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        switch self {
        case .notAPicture: return "This file could not be read as a picture." // l10n: no (debug log)
        case .unreadableKind: return "TextMouth can't read this kind of picture." // l10n: no (debug log)
        case let .tooLarge(width, height):
            return "This picture is \(width) by \(height) pixels, more than TextMouth reads." // l10n: no (debug log)
        case .cannotDecode: return "This picture could not be decoded." // l10n: no (debug log)
        case let .damagedPage(file, reason):
            return PackageDamage.logMessage(file: file, reason: reason, container: .comicBookArchive)
        case .tooManyPages(let count): return "This picture holds \(count) pages, more than TextMouth reads." // l10n: no (debug log)
        case .tooManyPictures: return "This comic book archive holds more pictures than TextMouth reads." // l10n: no (debug log)
        case .notAnArchive: return "This file could not be read as a comic book archive." // l10n: no (debug log)
        case .splitArchive: return "This comic book archive is split into several files." // l10n: no (debug log)
        case .noPictures: return "This comic book archive holds no pictures TextMouth can read." // l10n: no (debug log)
        case .noText(let subject, _): return "No text was found in \(subject.phrase)." // l10n: no (debug log)
        case let .recognitionUnavailable(subject, reason):
            return "OCR could not run on \(subject.phrase): \(reason)." // l10n: no (debug log)
        case .noPageReadable: return "Text recognition could not read any of its pages." // l10n: no (debug log)
        }
    }

    /// Why one page of a longer book could not be read, completing the
    /// parenthesis of a page its report names: "page 3 (its picture could
    /// not be decoded)". Every case a single page can meet has its own; the
    /// others, which end a whole book, give their sentence.
    package var pageReason: String {
        switch self {
        case .notAPicture: return PageImageWording.pageNotAPicture
        case .unreadableKind(let kind): return PageImageWording.pageOfUnreadableKind(kind)
        case let .tooLarge(width, height): return PageImageWording.pageTooLarge(width: width, height: height)
        case .cannotDecode: return PageImageWording.pageCannotDecode
        case .damagedPage(_, let reason): return PageImageWording.pageFileDamaged(reason)
        case .tooManyPages, .tooManyPictures, .notAnArchive, .splitArchive, .noPictures, .noText, .recognitionUnavailable, .noPageReadable:
            return errorDescription ?? ""
        }
    }
}

// MARK: - The Limits of a Decode

/// How TextMouth decodes an untrusted picture for text recognition (FMT34),
/// in its own process, within limits that every decode passes:
///
/// - **Only common kinds.** ImageIO picks its decoder by the bytes, never by
///   the name, so the kind it identifies is checked against `readableTypes`
///   before a pixel is decoded: PNG, JPEG, HEIC and HEIF, TIFF, GIF, and
///   WebP, the common kinds that photographs, scans, and the web use.
///   Camera raw, DNG, Photoshop, OpenEXR, and the rest of ImageIO's rarer
///   decoders are never reached from a book.
/// - **A declared size checked first.** A picture says its size in its
///   header, which ImageIO reads without decoding; one past
///   `PageImageWording.maximumMegapixels` is refused, so a small file that
///   claims a vast picture cannot fill the Mac's memory.
/// - **Decoded small.** Each page is decoded through ImageIO's thumbnail
///   reader, which applies the picture's EXIF orientation (which
///   `VNImageRequestHandler(cgImage:)` ignores), reads the picture itself,
///   never the small preview a camera embeds, and gives a picture of no more
///   than the device's `Limits.decodedPixels`. That caps the picture it
///   gives, not the decode. Asked for more than half a JPEG's, PNG's, or
///   TIFF's sides, ImageIO decodes the picture whole before scaling it;
///   asked for half or less (a PNG: less than half, rounded down), it reads
///   it at a half, a quarter, or an eighth of them. It reads a HEIC by its
///   tiles, and always decodes a WebP or GIF whole. Measured on the
///   development Mac with these options, the page flattened, a 6,000 by
///   6,000 picture's decode peaked at 435 to 445 MB at its own size and at
///   197 to 357 MB at the Mac's 16 megapixels (404 MB as a GIF), and one of
///   10,000 by 10,000, the most a picture may declare, at 198 to 269 MB (517
///   MB as a WebP, 916 MB as a GIF). The Mac has the memory; the iPhone
///   reads a larger picture at a fraction of its sides (`Limits.phone`).
/// - **Flattened.** The page is drawn onto an opaque background before it is
///   read, since Vision finds no text drawn on transparency.
package enum PageImageDecoding {
    /// The kinds of picture TextMouth decodes, by the type identifier ImageIO
    /// gives the bytes.
    package static let readableTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier, UTType.heif.identifier,
        UTType.tiff.identifier, UTType.gif.identifier, UTType.webP.identifier,
    ]

    /// The most pixels a picture may declare, from `PageImageWording`.
    package static let maximumPixels = PageImageWording.maximumMegapixels * 1_000_000

    /// Write just this raster, upright, with no reference to the source
    /// file. Rendered pages and export conversions use the same encoder.
    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }

    /// How large a device decodes a page, and whether it reads a large
    /// picture at a fraction of its sides (see "Decoded small" above).
    package struct Limits: Equatable, Sendable {
        /// The most pixels a page's picture is decoded to. A larger picture
        /// is scaled down to it, its proportions kept, so a tall strip of a
        /// page is not shrunk to a sliver as a cap on its longest side would
        /// shrink it.
        package let decodedPixels: Int
        /// Whether a larger picture is read at a half, a quarter, or an
        /// eighth of its sides, the largest of them within `decodedPixels`,
        /// so that ImageIO reduces it as it reads it instead of decoding it
        /// whole first; it then comes out with between a quarter of
        /// `decodedPixels` and all of them.
        package let readsAtAFraction: Bool

        /// The Mac's: 16 megapixels, a 12-megapixel phone photograph at its
        /// full size, and 64 MB once flattened, from a picture ImageIO may
        /// decode whole first; the Mac has the memory for the peaks above.
        package static let mac = Limits(decodedPixels: 16_000_000, readsAtAFraction: false)

        /// The iPhone's: 4 megapixels, a larger picture read at a fraction of
        /// its sides (a 12-megapixel photograph at half, 3 megapixels; a 24-
        /// or 48-megapixel one at a quarter, 1.5 or 3), so that a page's
        /// decode stays well under 100 MB: at most 72 MB in the probe above,
        /// for JPEG, PNG, HEIC, and TIFF pictures up to the most a picture may
        /// declare. A WebP or GIF picture is still decoded whole, 164 MB and
        /// 307 MB for 6,000 by 6,000. The iPhone ends an app that holds more
        /// memory than its model allows; that can't be measured on an iPhone
        /// here, so these are the Mac's measurements of the ImageIO that the
        /// iPhone uses too.
        package static let phone = Limits(decodedPixels: 4_000_000, readsAtAFraction: true)

        /// This device's.
        package static var thisDevice: Limits {
            #if os(iOS)
            phone
            #else
            mac
            #endif
        }
    }

    /// The fractions of a picture's sides that ImageIO reads one at, as their
    /// denominators, least first.
    package static let readingFractions = [2, 4, 8]

    /// Refuses a picture that declares `width` by `height` pixels when it
    /// declares no size, or more than `maximumPixels`, counted in floating
    /// point so that no declared size can overflow.
    /// - Throws: `PageImageError.cannotDecode` for a size of nothing, and
    ///   `.tooLarge` for one past the limit.
    package static func checkDeclaredSize(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw PageImageError.cannotDecode }
        guard Double(width) * Double(height) <= Double(maximumPixels) else {
            throw PageImageError.tooLarge(width: width, height: height)
        }
    }

    /// The longest side to decode a picture of `width` by `height` pixels at
    /// within `limits`, as the thumbnail reader takes its limit: the
    /// picture's own when it holds no more than `decodedPixels`, else the
    /// side that scales its area down to them, rounded up; or, when the
    /// limits read at a fraction, one pixel under the picture's side over
    /// the least of `readingFractions` that brings it within them, when that
    /// is smaller.
    package static func decodedLongestSide(width: Int, height: Int, within limits: Limits) -> Int {
        let longest = max(width, height)
        let pixels = Double(width) * Double(height)
        let cap = Double(limits.decodedPixels)
        guard pixels > cap else { return longest }
        let scaled = max(1, Int((Double(longest) * (cap / pixels).squareRoot()).rounded(.up)))
        guard limits.readsAtAFraction,
              let fraction = readingFractions.first(where: { pixels / Double($0 * $0) <= cap }) ?? readingFractions.last
        else { return scaled }
        // One pixel under the side over the fraction, rounded down: ImageIO
        // reads a JPEG or TIFF at that fraction when asked for no more than
        // it, but a PNG only when asked for less (measured), and then scales
        // the page down by the pixel.
        return min(scaled, max(1, longest / fraction - 1))
    }
}

// MARK: - A Picture's Pages

/// A picture file's pages, ready to be decoded one at a time for text
/// recognition within `PageImageDecoding`'s limits: every page of a TIFF,
/// the main picture of any other kind (an animated GIF's or PNG's other
/// frames, and a HEIC's other pictures, are no pages).
package struct PageImageSource {
    /// The type ImageIO identified the bytes as (`PageImageDecoding.readableTypes`).
    package let typeIdentifier: String
    /// The indexes, among the source's pictures, of the book's pages, in order.
    package let pageIndexes: [Int]
    /// ImageIO's reader of the bytes.
    private let source: CGImageSource

    /// What ImageIO is told as it opens bytes: decode nothing until asked,
    /// and keep nothing decoded. Made afresh each time, since a Core
    /// Foundation dictionary is not safe to share between threads.
    private static var openingOptions: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }

    /// The pages of the picture file at `url`, read lazily from the file:
    /// every page of a TIFF.
    /// - Parameter maximumPages: the most pages a TIFF may have (tests give
    ///   a smaller limit than the book's).
    /// - Throws: `PageImageError` when the bytes are no picture, a kind
    ///   TextMouth does not decode, or a TIFF of more pages than it reads in
    ///   one book.
    package init(url: URL, maximumPages: Int = PageImageWording.maximumPages) throws {
        try self.init(
            source: CGImageSourceCreateWithURL(url as CFURL, Self.openingOptions),
            readingEveryPage: true, maximumPages: maximumPages
        )
    }

    /// The one page of a picture held in `data`, as a comic book archive's
    /// picture is: its main picture, even of a TIFF of several.
    /// - Throws: `PageImageError` when the bytes are no picture or a kind
    ///   TextMouth does not decode.
    package init(data: Data) throws {
        try self.init(
            source: CGImageSourceCreateWithData(data as CFData, Self.openingOptions),
            readingEveryPage: false, maximumPages: 1
        )
    }

    /// Test the actual image, even for a file with a familiar signature.
    /// For an unchanged picture a tiny thumbnail suffices. For a conversion
    /// use the same bounded, oriented decode as for a rendered page.
    package static func exportBytes(_ data: Data, asPNG: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, openingOptions),
              let page = try? Self(source: source, readingEveryPage: false, maximumPages: 1, forExport: true),
              let index = page.pageIndexes.first else { return nil }
        let limits = asPNG ? PageImageDecoding.Limits.phone : .init(decodedPixels: 64, readsAtAFraction: true)
        guard let decoded = try? page.decodedPage(at: index, within: limits, forDescription: true),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { return nil }
        guard asPNG else { return data }
        guard let png = PageImageDecoding.png(decoded.image), png.count <= EPUBPictures.maximumPictureBytes else { return nil }
        return png
    }

    /// An Office picture may be a bitmap or a Windows metafile. Only
    /// ImageIO identifying and decoding the bytes can enable conversion.
    /// An ordinary page import still accepts exactly its usual formats.
    private static func canConvert(_ type: String) -> Bool {
        if type == UTType.bmp.identifier { return true }
        guard let suffix = UTType(type)?.preferredFilenameExtension else { return false }
        return suffix == "emf" || suffix == "wmf"
    }

    /// Checks the kind of `source` and lists its pages, decoding nothing:
    /// with `readingEveryPage`, every picture of a TIFF, up to
    /// `maximumPages`; otherwise, and for every other kind, the main picture
    /// alone.
    private init(source: CGImageSource?, readingEveryPage: Bool, maximumPages: Int, forExport: Bool = false) throws {
        guard let source, let type = CGImageSourceGetType(source) as String?, CGImageSourceGetCount(source) > 0 else {
            throw PageImageError.notAPicture
        }
        guard PageImageDecoding.readableTypes.contains(type) || (forExport && Self.canConvert(type)) else {
            throw PageImageError.unreadableKind(UTType(type)?.localizedDescription ?? PageImageWording.unnamedKind)
        }
        let count = CGImageSourceGetCount(source)
        if readingEveryPage, type == UTType.tiff.identifier {
            // A TIFF's pictures are its pages, each read in turn.
            guard count <= maximumPages else { throw PageImageError.tooManyPages(count) }
            pageIndexes = Array(0..<count)
        } else {
            pageIndexes = [CGImageSourceGetPrimaryImageIndex(source)]
        }
        self.source = source
        typeIdentifier = type
    }

    /// The picture of the page at `index` (one of `pageIndexes`), upright and
    /// no larger than `limits` allow, as decoded: it may still have an alpha
    /// channel (`DecodedPage.flattened(onto:maximumSide:)`).
    /// - Parameter limits: how large it is decoded: this device's, unless a
    ///   test asks for another's.
    /// - Throws: `PageImageError.tooLarge` for a page that declares more than
    ///   `PageImageDecoding.maximumPixels`, before anything is decoded, and
    ///   `.cannotDecode` for one ImageIO cannot decode or that declares no
    ///   size.
    package func decodedPage(
        at index: Int, within limits: PageImageDecoding.Limits = .thisDevice, forDescription: Bool = false
    ) throws -> DecodedPage {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        try PageImageDecoding.checkDeclaredSize(width: width, height: height)
        if forDescription {
            // GIF and WebP decode whole even for a thumbnail. Leave room
            // for the file, Vision and the backing of a transparent image.
            // A very long, thin strip can also have enormous padded rows.
            let whole = typeIdentifier == UTType.gif.identifier || typeIdentifier == UTType.webP.identifier
                || !PageImageDecoding.readableTypes.contains(typeIdentifier)
            guard max(width, height) <= 65_535, !whole || width * height <= 12_000_000 else {
                throw PageImageError.tooLarge(width: width, height: height)
            }
        }
        let options: [CFString: Any] = [
            // Always from the picture itself, never from the small preview a
            // camera embeds in it.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // The EXIF orientation applied, so the page is upright.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: PageImageDecoding.decodedLongestSide(
                width: width, height: height, within: limits
            ),
            // Decoded now, inside the caller's autorelease pool, not later.
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw PageImageError.cannotDecode
        }
        return DecodedPage(image: image, hasAlpha: Self.declaresAlpha(properties))
    }

    /// Whether a picture's properties say it has transparency
    /// (`kCGImagePropertyHasAlpha`): what the picture says of itself, not
    /// whether ImageIO gives the decoded picture an alpha channel, which it
    /// gives an opaque HEIC photograph too. A picture that says nothing has
    /// none.
    package static func declaresAlpha(_ properties: [CFString: Any]) -> Bool {
        (properties[kCGImagePropertyHasAlpha] as? NSNumber)?.boolValue ?? false
    }
}

// MARK: - A Decoded Page

/// One page's picture, decoded and upright, before it is flattened.
package struct DecodedPage {
    /// The picture as decoded, possibly with an alpha channel.
    package let image: CGImage

    /// Whether the picture says it has transparency
    /// (`PageImageSource.declaresAlpha(_:)`), so that what it draws on
    /// transparency could be lost against one background and seen against
    /// another.
    package let hasAlpha: Bool

    /// The background a page is flattened onto.
    package enum Background: Sendable {
        /// White: dark print on transparency, the usual case, shows on it.
        case white
        /// Black: light print on transparency, which white would hide.
        case black
        /// When neither reading found anything, leave contrast for
        /// both dark and light strokes in the caption's thumbnail.
        case neutral

        /// The background's gray level.
        package var gray: CGFloat {
            switch self {
            case .white: 1
            case .black: 0
            case .neutral: 0.5
            }
        }
    }

    /// The page drawn onto an opaque `background` in 8-bit sRGB, so that
    /// text drawn on transparency is seen and every kind of picture (CMYK,
    /// gray, 16-bit) reaches Vision in one form. Vision gets its full size.
    /// A caption can ask for a smaller copy without decoding the file again.
    /// - Throws: `PageImageError.cannotDecode` when the picture cannot be
    ///   drawn.
    package func flattened(onto background: Background, maximumSide: Int? = nil) throws -> CGImage {
        let longest = max(image.width, image.height)
        let limit = maximumSide ?? longest
        guard limit > 0, longest > 0 else { throw PageImageError.cannotDecode }
        let scale = min(1, Double(limit) / Double(longest))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw PageImageError.cannotDecode }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if scale < 1 { context.interpolationQuality = .high }
        context.setFillColor(CGColor(gray: background.gray, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let flattened = context.makeImage() else { throw PageImageError.cannotDecode }
        return flattened
    }
}
