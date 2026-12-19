import XCTest
import ZIPFoundation
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Which errors of a reading are the file's fault, so that the launch tries the book once for each version of its reader, and which
/// may pass by themselves, so that it is tried again (B79, `ReaderRefusal`). Each passing error stands beside the same reader's
/// lasting ones. `RefusedRereadTests` reads real damaged files of every format.
final class ReaderRefusalTests: XCTestCase {

    /// Damage, a password, a size no reader takes, and nothing to read: the same file is refused again.
    func testWhatIsWrongWithTheFileLasts() {
        let errors: [any Error] = [
            EPUBParserError.invalidArchive, EPUBParserError.copyProtected, EPUBParserError.missingSpine,
            EPUBParserError.damagedFile(file: "one.xhtml", reason: "cut short"), EPUBParserError.noReadableChapters(ExtractionReport()),
            DOCXParserError.invalidArchive, DOCXParserError.malformedXML(file: "word/document.xml", reason: "cut short"),
            DAISYParserError.invalidArchive, DAISYParserError.malformedXML(file: "book.opf", reason: "cut short"),
            PDFParserError.cannotOpenPDF, PDFParserError.passwordProtected, PDFParserError.noTextContent,
            PageImageError.notAnArchive, PageImageError.damagedPage(file: "1.png", reason: "cut short"), PageImageError.noPictures,
            PageImageError.noText(.archive, pageCount: 3),
            ArchiveBudgetError.tooManyEntries(count: 9, limit: 8, withNestedArchives: false),
            RARError.notRAR, RARError.passwordRequired, SevenZipError.truncated, TarError.tooManyMembers,
            Archive.ArchiveError.invalidCRC32, EncryptedArchiveError(names: ["one.xhtml"]), PasswordProtectedDocument(),
            FileImportError.noTextToRead, FileImportError.unreadableArchive, DocumentTooLargeError(limit: 64),
            MOBIError.notAKindleBook, MOBIError.copyProtected, KFXError.noFlowingText, SheetReadError(), SlideDeckError.unreadable,
            IWorkDamage.malformed, OLEDamage(reason: "a chain loops"), MarkupRefusal.tooMuchMarkup, PortableXMLError.tooDeep,
            TextutilConverter.Failure.unreadable(.doc), TextEncodingError.invalidForMarkedEncoding(file: "a.txt", encoding: "UTF-16"),
            BrailleFileError.damagedPEF, EBrailleRefusal.noBraille,
            BrailleTranslation.Failure.changedTable("en-us-g2.ctb", then: "3.33.0", now: "3.35.0"),
            NSError(domain: XMLParser.errorDomain, code: XMLParser.ErrorCode.tagNameMismatchError.rawValue),
        ]
        for error in errors {
            XCTAssertTrue(ReaderRefusal.isLasting(error), "\(ErrorLogDescription.logDescription(of: error)) may pass by itself")
        }
    }

    /// The final XML parser error need not be the first syntax error. Ask the real reader.
    func testMalformedXMLStillCountsWhenTheParserReportsAStop() {
        for document in ["<a><b></a></b>", "<!DOCTYPE a [<!ENTITY x 'value'>]><a/>"] {
            XCTAssertThrowsError(try PortableXMLDocument(xmlString: document)) { error in
                XCTAssertTrue(ReaderRefusal.isLasting(error), "\(error)")
            }
        }
    }

    /// Compressed bytes that don't unpack, whose error ZIPFoundation has a type for that only it can name: made here as it makes one,
    /// from an archive whose first block is of a kind there isn't.
    func testACompressedPartThatDoesNotUnpackLasts() throws {
        let text = Data("The words of a part, the words of a part, the words of a part.".utf8)
        let archive = try Archive(data: Data(), accessMode: .create)
        try archive.addEntry(with: "part.txt", type: .file, uncompressedSize: Int64(text.count), compressionMethod: .deflate) { position, size in
            // Even a bad request from the writer must fail the test without a range trap.
            guard let start = Int(exactly: position), start >= 0, start <= text.count,
                  size >= 0, size <= text.count - start else { throw CocoaError(.fileReadUnknown) }
            return text.subdata(in: start..<(start + size))
        }
        var bytes = try XCTUnwrap(archive.data)
        // The entry's header is 30 bytes, then its name.
        let block = try XCTUnwrap(bytes.indices.dropFirst(30 + "part.txt".utf8.count).first)
        bytes[block] = 0xFF
        let broken = try Archive(data: bytes, accessMode: .read)
        let entry = try XCTUnwrap(broken["part.txt"])
        XCTAssertThrowsError(try broken.extract(entry) { _ in }) { error in
            XCTAssertTrue(ReaderRefusal.isLasting(error), (error as NSError).domain)
        }
    }

    /// The native reader's refusal of damaged Word data lasts. The same error
    /// from the fallback helper can also mean that no process could run.
    func testFallbackHelperFailureGetsAnotherTry() throws {
        let file = URL(fileURLWithPath: "/Users/reader/Old.doc")
        try TextutilConversion.$distinguishesHelperFailure.withValue(true) {
            XCTAssertThrowsError(try TextutilConversion.convert(
                file, as: .doc, to: .html, workingIn: file.deletingLastPathComponent(), by: nil
            )) { error in
                XCTAssertFalse(ReaderRefusal.isLasting(error))
            }
        }
        XCTAssertTrue(ReaderRefusal.isLasting(TextutilConverter.Failure.unreadable(.doc)))
    }

    /// A full disk, a Cancel, the cloud, a file or a part that isn't there, a time limit, recognition that didn't work, and what this
    /// TextMouth or this device lacks: the next launch may read the book.
    func testWhatMayPassByItselfDoesNotLast() {
        let errors: [any Error] = [
            Archive.ArchiveError.cancelledOperation, Archive.ArchiveError.unwritableArchive, Archive.ArchiveError.unreadableArchive,
            NSError(domain: XMLParser.errorDomain, code: XMLParser.ErrorCode.outOfMemoryError.rawValue),
            NSError(domain: XMLParser.errorDomain, code: XMLParser.ErrorCode.delegateAbortedParseError.rawValue),
            // The image decoder also uses this when it cannot allocate its drawing context.
            PageImageError.cannotDecode, POSIXError(.ENOMEM),
            POSIXError(.EDEADLK), POSIXError(.ENOSPC), POSIXError(.EIO), POSIXError(.ETIMEDOUT), POSIXError(.ENOENT),
            CocoaError(.fileWriteOutOfSpace), CocoaError(.fileReadNoSuchFile), CocoaError(.fileReadNoPermission),
            CocoaError(.fileReadUnknown),
            ArchiveBudgetError.notEnoughSpace(nestedArchive: nil, needed: 9, available: 3, reserve: 1),
            ImportCancelled(), CancellationError(), AsyncBridge.TimeLimitExceeded(limit: .seconds(1)),
            RARError.missingVolume, EPUBParserError.fileNotFound("one.epub"), DOCXParserError.fileNotFound("one.docx"),
            DAISYParserError.fileNotFound("ncc.html"), DAISYParserError.missingContent("book.xml"), PDFParserError.fileNotFound("one.pdf"),
            PDFParserError.ocrFailed("no answer"), PageImageError.recognitionUnavailable(.archive, reason: "no answer"),
            PageImageError.noPageReadable("no answer"), TextutilConverter.Failure.stopped(reason: "it took too long"),
            BrailleTranslation.Failure.failed, BrailleTranslation.Failure.stopped(reason: "it took too long"),
            BrailleTranslation.Failure.uncheckedTable("en-us-g2.ctb", why: "no answer"),
            BrailleTranslation.Failure.unknownTable("new.ctb"),
            BrailleTranslation.Failure.changedTable("en-us-g2.ctb", then: "3.33.0", now: nil),
            BrailleFileError.unknownFileCode("new"), EBrailleRefusal.unknownBrailleCode("new"),
            TextEncodingError.unknownChosenEncoding(file: "a.txt", identifier: "new"), PhoneImportRefusal.macBrailleTable("new.ctb"),
        ]
        for error in errors {
            XCTAssertFalse(ReaderRefusal.isLasting(error), "\(ErrorLogDescription.logDescription(of: error)) keeps its book from the next launch")
        }
    }
}
