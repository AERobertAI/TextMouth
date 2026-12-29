import Foundation
import TextMouthArchives
import TextMouthBase

/// The words of pictures of pages and comic book archives (FMT34): the
/// sentences an import says when it cannot read one, the reasons a page of a
/// longer book could not be read, the titles its chapters take, and the
/// limits those sentences name. They live here, as every format's words live
/// in a wording enum of their own, so the tests can name them.
///
/// Each refusal completes "Reading its text failed: ", as in "Could not
/// import “IMG_4821.heic”. Reading its text failed: No text was found in this
/// picture." Each page's reason completes the parenthesis of a page that
/// could not be read, as in "Text recognition could not read 1 of 12 pages:
/// page 3 (its picture could not be decoded)." (`pagesNotRead`).
///
/// Every sentence is a whole localized string for each subject (FR34): a
/// picture and a comic book archive each have their own, so a language
/// agrees the noun and its article. A number the sentence names as a limit
/// is formatted first and is a `%@`, so a sentence holds at most one count
/// that its plural forms vary on.
package enum PageImageWording {

    // MARK: - What Is Being Read

    /// How the sentences name the book being read.
    package enum Subject: Equatable, Sendable {
        /// A picture file: PNG, JPEG, HEIC, or TIFF.
        case picture
        /// A comic book archive: a ZIP of pictures named .cbz.
        case archive

        /// The words that name it in a sentence: "this picture", "this comic
        /// book archive". English only: `ExtractionReport`'s English
        /// sentences (a parser's damage reasons) glue it in; this type's own
        /// sentences are whole.
        package var phrase: String {
            switch self {
            case .picture: return "this picture" // l10n: no (inside ExtractionReport's English sentences)
            case .archive: return "this comic book archive" // l10n: no (inside ExtractionReport's English sentences)
            }
        }

        /// How its report names it (`ExtractionReport.container`).
        package var container: String { phrase }
    }

    // MARK: - Limits

    /// The most pixels a picture may say it holds before TextMouth decodes
    /// it, in megapixels: a 600 dpi scan of an A3 page is about 70, and the
    /// largest phone photographs are 48.
    package static let maximumMegapixels = 100

    /// The most pages one book of pictures may have: the pages of a TIFF, or
    /// the pictures of a comic book archive. Text recognition took about a
    /// fifth of a second for a 2-megapixel page on the development Mac, and
    /// takes longer for a large photograph, so 2,000 pages is several minutes
    /// at the least; a comic has a few dozen, a scanned book a few hundred.
    package static let maximumPages = 2_000

    // MARK: - Refusals of a Whole Book

    /// A picture, or every page of a book of them, in which text recognition
    /// found no text: "No text was found in this picture.", "No text was
    /// found in the one picture of this comic book archive.", or, for a book
    /// of several pages, "No text was found on any of the 3 pages of this
    /// picture." and "… of this comic book archive."
    package static func noText(in subject: Subject, pageCount: Int) -> String {
        guard pageCount > 1 else {
            return subject == .archive
                // Translators: Single-picture comic archive import error: OCR found no text.
                ? InterfaceText.line("pageImage.noText.oneArchive", "No text was found in the one picture of this comic book archive.")
                // Translators: Picture import error: OCR found no text.
                : InterfaceText.line("pageImage.noText.picture", "No text was found in this picture.")
        }
        return subject == .archive
            // Translators: Multi-page comic archive import error: OCR found no text. %lld: page count (more than 1).
            ? InterfaceText.line("pageImage.noText.archive", "No text was found on any of the \(number: pageCount) pages of this comic book archive.")
            // Translators: Multi-page picture (like TIFF) import error: OCR found no text. %lld: page count (more than 1).
            : InterfaceText.line("pageImage.noText.pages", "No text was found on any of the \(number: pageCount) pages of this picture.")
    }

    /// Text recognition could not run at all, so nothing could be read, as a
    /// PDF without embedded text says it (`PDFParserError.ocrFailed`): "No
    /// text could be read from this picture: OCR could not run (text
    /// recognition is not available)."
    package static func recognitionUnavailable(in subject: Subject, reason: String) -> String {
        // The reason is a parser's English (question 3).
        subject == .archive
            // Translators: Comic archive import error: OCR unavailable. %@: English reason phrase.
            ? InterfaceText.line("pageImage.recognitionUnavailable.archive", "No text could be read from this comic book archive: OCR could not run (\(reason)).")
            // Translators: Picture import error: OCR unavailable. %@: English reason phrase.
            : InterfaceText.line("pageImage.recognitionUnavailable.picture", "No text could be read from this picture: OCR could not run (\(reason)).")
    }

    /// Bytes in which ImageIO finds no picture at all, in the words the other
    /// formats use for a file that is not what its name says: "This file
    /// could not be read as a picture. It may be damaged, or another kind of
    /// file."
    package static var notAPicture: String {
        // Translators: Picture import error: file is not a picture. Two sentences.
        InterfaceText.line("pageImage.notAPicture", "This file could not be read as a picture. It may be damaged, or another kind of file.")
    }

    /// A picture of a kind ImageIO knows but TextMouth does not decode,
    /// named by the system's description of its kind: "TextMouth can't read
    /// this kind of picture (DNG image). Save it as a PNG or JPEG picture,
    /// then import that copy."
    package static func unreadableKind(_ kind: String) -> String {
        // Translators: Picture import error: unsupported picture type. %@: system type (like "DNG image").
        InterfaceText.line("pageImage.unreadableKind", "TextMouth can't read this kind of picture (\(kind)). Save it as a PNG or JPEG, then import that copy.")
    }

    /// What `unreadableKind(_:)` names a kind by when the system has no
    /// description of it.
    package static var unnamedKind: String {
        // Translators: Fallback system picture type inside parentheses.
        InterfaceText.line("pageImage.unnamedKind", "a kind the system does not name")
    }

    /// A picture that says it holds more pixels than TextMouth decodes: "This
    /// picture is 30,000 by 30,000 pixels, larger than the 100 megapixels
    /// TextMouth reads in one picture."
    package static func tooLarge(width: Int, height: Int) -> String {
        // Translators: Picture import error: exceeds pixel limit. %1$@: size (like "30,000 by 30,000 pixels"). %2$lld: megapixel limit.
        InterfaceText.line("pageImage.tooLarge", "This picture is \(dimensions(width: width, height: height)), larger than the \(number: maximumMegapixels) megapixels TextMouth reads.")
    }

    /// A picture ImageIO knows but could not decode: "This picture could not
    /// be decoded. It may be damaged."
    package static var cannotDecode: String {
        // Translators: Picture import error when decoding fails. Two sentences.
        InterfaceText.line("pageImage.cannotDecode", "This picture could not be decoded. It may be damaged.")
    }

    /// A TIFF of more pages than TextMouth reads, by its count: "This picture
    /// holds 3,000 pages, more than the 2,000 TextMouth reads in one book."
    package static func tooManyPages(_ count: Int) -> String {
        // Translators: Multi-page picture (like TIFF) import error. %1$lld: page count. %2$@: formatted limit.
        InterfaceText.line("pageImage.tooManyPages", "This picture holds \(number: count) pages, more than the \(ArchiveFigures.count(maximumPages)) TextMouth reads.")
    }

    /// A comic book archive of more pictures than TextMouth reads, refused at
    /// the first picture past the limit, so never counted in full: "This
    /// comic book archive holds more than the 2,000 pictures TextMouth reads
    /// in one book."
    package static var tooManyPictures: String {
        // Translators: Comic archive import error: too many pictures. %@: formatted limit.
        InterfaceText.line("pageImage.tooManyPictures", "This comic book archive holds more than the \(ArchiveFigures.count(maximumPages)) pictures TextMouth reads.")
    }

    /// A comic book archive that is no ZIP archive, in the words the other
    /// formats use: "This file could not be read as a comic book archive. It
    /// may be damaged, or another kind of file."
    package static var notAnArchive: String {
        // Translators: Comic archive import error: not a ZIP archive. Two sentences.
        InterfaceText.line("pageImage.notAnArchive", "This file could not be read as a comic book archive. It may be damaged, or another kind of file.")
    }

    /// A comic kept in several RAR volumes, of which each is a book of its own
    /// to an import. The archive's own words would ask for the other volumes,
    /// which never helps a comic (B281).
    package static var splitArchive: String {
        // Translators: Split RAR comic archive (.cbr) import error. Two sentences.
        InterfaceText.line("pageImage.splitArchive", "This comic book archive is split into several files. TextMouth can only read a comic kept in one file.")
    }

    /// A comic book archive that holds no picture TextMouth reads: "This
    /// comic book archive holds no pictures TextMouth can read."
    package static var noPictures: String {
        // Translators: Comic archive import error: no readable pictures.
        InterfaceText.line("pageImage.noPictures", "This comic book archive holds no pictures TextMouth can read.")
    }

    /// The pages of a book of pictures that text recognition could not
    /// read, as an import's warning, and a refusal when no page could be,
    /// say them: "Text recognition could not read 1 of 3 pages: page 2 (its
    /// picture could not be decoded).", "… could not read any of the 2
    /// pages: pages 1 and 2 (…).", and, for a book of one page, "… could not
    /// read the only page: page 1 (…)." `pages` names the pages and why, as
    /// the report groups them (`PDFExtractionDiagnostics`), in English.
    package static func pagesNotRead(_ failed: Int, of total: Int, pages: String) -> String {
        if failed >= total {
            return total == 1
                // Translators: Single-page picture import error: OCR failed. %@: page and reason (like "page 1 (its picture could not be decoded)").
                ? InterfaceText.line("pageImage.pagesNotRead.only", "Text recognition could not read the only page: \(pages).")
                // Translators: Multi-page picture import error: OCR failed on all pages. %1$lld: page count. %2$@: pages and reasons.
                : InterfaceText.line("pageImage.pagesNotRead.recognitionAny", "Text recognition could not read any of the \(number: total) pages: \(pages).")
        }
        // Translators: Warning after picture book import when OCR missed pages. %1$@: count (like "1 of 12 pages"). %2$@: pages and reasons.
        return InterfaceText.line("pageImage.pagesNotRead.recognition", "Text recognition could not read \(Self.pages(done: failed, of: total)): \(pages).")
    }

    // MARK: - Why One Page Could Not Be Read

    // Each reason completes the parenthesis after a page's number in the
    // sentences of `PDFExtractionDiagnostics`: "page 3 (its picture could
    // not be decoded)". Each starts in lowercase and has no full stop.

    /// The page's file in the archive is no picture.
    package static var pageNotAPicture: String {
        // Translators: Comic page error in parentheses after page number. Lowercase, no period.
        InterfaceText.line("pageImage.pageNotAPicture", "its file could not be read as a picture")
    }

    /// The page is a kind of picture TextMouth does not decode, named by the
    /// system's description of its kind: "it is a kind of picture TextMouth
    /// can't read (DNG image)".
    package static func pageOfUnreadableKind(_ kind: String) -> String {
        // Translators: Comic page error in parentheses after page number. Lowercase, no period. %@: system type (like "DNG image").
        InterfaceText.line("pageImage.pageOfUnreadableKind", "it is a kind of picture TextMouth can't read (\(kind))")
    }

    /// The page says it holds more pixels than TextMouth decodes: "it is
    /// 30,000 by 30,000 pixels, larger than 100 megapixels".
    package static func pageTooLarge(width: Int, height: Int) -> String {
        // Translators: Comic page error in parentheses after page number. Lowercase, no period. %1$@: dimensions. %2$lld: megapixel limit.
        InterfaceText.line("pageImage.pageTooLarge", "it is \(dimensions(width: width, height: height)), larger than \(number: maximumMegapixels) megapixels")
    }

    /// The page's picture could not be decoded.
    package static var pageCannotDecode: String {
        // Translators: Comic page error in parentheses after page number. Lowercase, no period.
        InterfaceText.line("pageImage.pageCannotDecode", "its picture could not be decoded")
    }

    /// Why a page's file is damaged when its bytes do not match the checksum
    /// the archive stores for them, in the words an EPUB's damaged member
    /// gets; it completes "… is damaged or incomplete: …".
    package static var failsChecksum: String {
        // Translators: Comic page error after "its file is damaged or incomplete:". Lowercase, no period.
        InterfaceText.line("pageImage.failsChecksum", "its contents do not match the checksum stored with them")
    }

    /// The page's file in the archive is damaged, for `reason`, which an
    /// archive entry gives (`ArchiveEntryReader`) or `failsChecksum` is: "its
    /// file is damaged or incomplete: its compressed data could not be
    /// decoded".
    package static func pageFileDamaged(_ reason: String) -> String {
        // Translators: Comic page error in parentheses after page number. Lowercase, no period. %@: English error or checksum phrase.
        InterfaceText.line("pageImage.pageFileDamaged", "its file is damaged or incomplete: \(reason)")
    }

    // MARK: - Chapter Titles

    /// The title of a page's chapter in a book of several pages: "Page 3".
    package static func pageTitle(_ number: Int) -> String {
        // Translators: Spoken/printed page label or picture-book chapter title. %@: page label/number (no grouping), like 13 or xii.
        InterfaceText.line("common.pageValue", "Page \(String(number))")
    }

    /// The title of a comic book archive's page that its ComicInfo.xml calls
    /// a cover, by one value of its Type (`FrontCover`, `InnerCover`,
    /// `BackCover`); nil for any other value.
    package static func coverTitle(forPageType type: String) -> String? {
        switch type {
        // Translators: Comic archive chapter title for front cover (from ComicInfo.xml). Title case.
        case "FrontCover": return InterfaceText.line("pageImage.coverTitle.front", "Front Cover")
        // Translators: Comic archive chapter title for inner cover (from ComicInfo.xml). Title case.
        case "InnerCover": return InterfaceText.line("pageImage.coverTitle.inner", "Inner Cover")
        // Translators: Comic archive chapter title for back cover (from ComicInfo.xml). Title case.
        case "BackCover": return InterfaceText.line("pageImage.coverTitle.back", "Back Cover")
        default: return nil
        }
    }

    /// The title of a comic book archive's page whose Type lists `types`
    /// (ComicInfo's Type is a list of values, as in "FrontCover Story"): the
    /// first cover among them; nil when none is a cover, and the page keeps
    /// its number.
    package static func coverTitle(forPageTypes types: [String]) -> String? {
        types.lazy.compactMap(coverTitle(forPageType:)).first
    }

    // MARK: - Parts

    /// The pages read of a book's total: "3 of 12 pages", as an import's line
    /// says it.
    package static func pages(done: Int, of total: Int) -> String {
        // Translators: Text-recognition page count total during import, following "3 of". %lld: page count.
        CountWording.part(done, of: InterfaceText.line("importProgress.pages", "\(number: total) pages"))
    }

    /// A picture's size in words: "1,224 by 1,584 pixels".
    private static func dimensions(width: Int, height: Int) -> String {
        // Translators: Picture size. %1$lld: width in pixels. %2$lld: height in pixels.
        InterfaceText.line("pageImage.dimensions", "\(number: width) by \(number: height) pixels")
    }
}
