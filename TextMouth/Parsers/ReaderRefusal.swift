import Foundation
import SwiftSoup
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

/// Which errors of reading a book's file are a reader's lasting refusal of that file (B79): damage, a password, a size no reader
/// takes, nothing to read. The same file, read again, is refused again, until the reader itself changes.
package enum ReaderRefusal {
    /// Whether `error`, thrown while a book's file was read, is a lasting refusal of the file.
    ///
    /// Only what is named here is one. Every other error may pass by itself, so a case or a type added later is tried again at
    /// each launch until it is named here, rather than keep a book from its next reading. What passes:
    /// - a full disk (`ArchiveBudgetError.notEnoughSpace`, and the system's own error), a Cancel, and every other system error;
    /// - a file, or a part beside it, that isn't there (`fileNotFound`, `missingContent`, an archive's missing volume): a sync
    ///   service or the user may yet bring it;
    /// - a time limit, a helper that was stopped, and text recognition that didn't work (`ocrFailed`, `recognitionUnavailable`,
    ///   `noPageReadable`);
    /// - what this TextMouth or this device lacks, not the file: a braille table or code, braille file characters, or an
    ///   encoding it doesn't know, which an update can bring without changing the reader.
    ///
    /// Readers word some failures of the disk as damage ("not an archive"), so whoever acts on a refusal checks that the file
    /// itself reads (`RereadFailure`).
    package static func isLasting(_ error: any Error) -> Bool {
        switch error {
        // Types of which every case is the file's fault.
        case is ArchiveEntryOverflow, is DAISYPackageError, is DocumentTooLargeError, is EncryptedArchiveError, is IWorkDamage,
             is IWorkUnreadableError, is KFXError, is MOBIError, is MarkupRefusal, is ODTPartDamage, is OLEDamage,
             is PackageGuardRefusal, is PasswordProtectedDocument, is PortableXMLError, is SSMLReader.Failure, is SheetReadError,
             is SlideDeckError, is WebArchiveReader.Failure:
            return true
        // The same of the libraries' own: a page SwiftSoup can't parse, and a ZIP archive that doesn't hold together.
        case is SwiftSoup.Exception, is Archive.ArchiveError:
            return true
        case let archive as any OwnArchiveError:
            return archive.refusal != .missingVolume
        case ArchiveBudgetError.expandsPastLimit, ArchiveBudgetError.tooManyEntries, ArchiveBudgetError.extractedPastDeclaredSize:
            return true
        case BrailleFileError.notBrailleASCII, BrailleFileError.notInFileCode, BrailleFileError.eightBitBraille,
             BrailleFileError.utf16Text, BrailleFileError.damagedPEF, BrailleFileError.eightDotBraille,
             BrailleFileError.tooManyPages, BrailleFileError.tooManyRows, BrailleFileError.fileTooLarge:
            return true
        // The book's braille table changed since the book was read, which keeps its text as it was (review R2). With no
        // version now, the tables may only have been out of reach.
        case BrailleTranslation.Failure.changedTable(_, then: _, now: .some):
            return true
        case DAISYParserError.invalidArchive, DAISYParserError.notDAISYBook, DAISYParserError.parseError,
             DAISYParserError.malformedXML, DAISYParserError.unsafeXML:
            return true
        case DOCXParserError.invalidArchive, DOCXParserError.missingEntry, DOCXParserError.malformedXML, DOCXParserError.unsafeXML:
            return true
        case EBrailleRefusal.notAZIPArchive, EBrailleRefusal.missingPackageDocument, EBrailleRefusal.noBraille:
            return true
        case EPUBParserError.invalidArchive, EPUBParserError.copyProtected, EPUBParserError.missingContainer,
             EPUBParserError.missingOPF, EPUBParserError.invalidOPF, EPUBParserError.missingSpine, EPUBParserError.damagedFile,
             EPUBParserError.unsafeFile, EPUBParserError.noReadableChapters:
            return true
        case FileImportError.noTextToRead, FileImportError.unreadableArchive:
            return true
        case PDFParserError.cannotOpenPDF, PDFParserError.passwordProtected, PDFParserError.noTextContent:
            return true
        case PageImageError.notAPicture, PageImageError.unreadableKind, PageImageError.tooLarge, PageImageError.cannotDecode,
             PageImageError.damagedPage, PageImageError.tooManyPages, PageImageError.tooManyPictures, PageImageError.notAnArchive,
             PageImageError.noPictures, PageImageError.noText:
            return true
        #if os(iOS)
        // The iPhone reads no Word older than Word 6, which the Mac leaves to textutil.
        case PhoneImportRefusal.wordOlderThanSix:
            return true
        #endif
        case TextEncodingError.unsupportedDeclaredEncoding, TextEncodingError.invalidForDeclaredEncoding,
             TextEncodingError.invalidForMarkedEncoding, TextEncodingError.invalidForChosenEncoding:
            return true
        case TextutilConverter.Failure.unreadable:
            return true
        default:
            return damageDomains.contains((error as NSError).domain)
        }
    }

    /// The domains of damage that no type here names: what Foundation's XML parser says, which some readers let through as it is, and
    /// ZIPFoundation's error for compressed bytes that don't unpack, a type it keeps to itself.
    private static let damageDomains = [
        XMLParser.errorDomain,
        "(extension in ZIPFoundation):Foundation.Data.CompressionError", // l10n: no (an error's domain)
    ]
}
