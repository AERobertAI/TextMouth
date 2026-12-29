import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Opening a Book's Index File (FR79, F2)

/// Why the index file `fileName`, chosen to import, leads to no book: its
/// folder holds none, holds none of the files it lists, or holds the book
/// among other files.
struct IndexFileWithoutBookError: LocalizedError, Equatable {
    /// The file's name.
    let fileName: String
    /// Why no book is imported.
    let refusal: PublicationIndexFile.Refusal

    var errorDescription: String? {
        switch refusal {
        case .noBook: return IndexFileWording.noBook(named: fileName)
        case .listedFilesMissing: return IndexFileWording.listedFilesMissing(named: fileName)
        case let .holdsOtherFiles(folder, example):
            return IndexFileWording.holdsOtherFiles(named: fileName, folder: folder, example: example)
        }
    }
}

/// A correction that arrived without its WavPack recording. Both apps
/// tell the listener which other file to choose (B305).
struct LoneWavPackCorrection: LogDescribing {
    var logDescription: String { "A correction file needs its WavPack file." } // l10n: no (debug log)
}

extension FileImportService {
    /// What choosing a file with Open Book… does, which the file alone cannot
    /// tell: a book's index file stands for its whole folder on the Mac,
    /// which can read the folder around the file, and is refused on the
    /// iPhone, which is given that one file only.
    enum IndexFileAction: Equatable {
        /// The file is no index file: it imports as the file it is.
        case importAsFile
        /// Import the folder, as Import Folder… imports it.
        case importFolder(URL)
        /// Import the book lying loose in the folder, its own files alone.
        case importLooseBook(URL, PublicationFolder)
        /// The Mac found no book where the file stands.
        case refuseWithoutBook(IndexFileWithoutBookError)
        /// The iPhone, which has only the file, asks for its folder.
        case refuseChooseTheFolder
    }

    /// What to do with the file chosen at `url`; `onPhone` says the file is
    /// the only one of its book the app can read.
    static func indexFileAction(for url: URL, onPhone: Bool) -> IndexFileAction {
        // A picked file brings neither a BARD index's volumes nor a
        // DAISY navigation file's SMIL, text or audio. Without its SMIL
        // the DAISY reader would accept the headings as the book (B310).
        let name = url.lastPathComponent
        if onPhone, BardBraillePackage.isPackageName(name) || DAISYParser.isNCCFileName(name),
           !FolderContents.isFolder(url) {
            return .refuseChooseTheFolder
        }
        // The name alone turns away almost every file, without opening it.
        guard PublicationIndexFile.hasIndexFileName(url), !FolderContents.isFolder(url) else { return .importAsFile }
        if onPhone {
            return PublicationIndexFile.role(ofFileAt: url) == nil ? .importAsFile : .refuseChooseTheFolder
        }
        switch PublicationIndexFile.resolve(url) {
        case nil:
            return .importAsFile
        case let .folder(folder, book)?:
            return book.members == nil ? .importFolder(folder) : .importLooseBook(folder, book)
        case let .refused(refusal)?:
            return .refuseWithoutBook(IndexFileWithoutBookError(fileName: url.lastPathComponent, refusal: refusal))
        }
    }

    /// Imports `url`, a file chosen with Open Book…, opened from Finder, or
    /// sent to the iPhone: the book its folder holds when it is a book's
    /// index file (the Mac), refused when it leads to no book (the Mac) or
    /// the app cannot read its folder (the iPhone), and otherwise the file
    /// itself (`importFileWithReport`). Only a file chosen on its own is
    /// asked: a file found inside an archive or beside tracks is never an
    /// index file.
    /// - Throws: an `ImportFailure` naming the file, around the refusal.
    static func importChosenFile(
        from url: URL, toFolder folderPath: String, observer: ImportStepObserver?, pageFile: URL? = nil
    ) throws -> ImportedBook {
        #if os(iOS)
        let onPhone = true
        #else
        let onPhone = false
        #endif
        switch indexFileAction(for: url, onPhone: onPhone) {
        case .importAsFile:
            // Matching corrections have already been kept beside their audio.
            if url.pathExtension.lowercased() == OwnAudioFormat.wavPack.companionExtension, !FolderContents.isFolder(url) {
                return try ImportRun.perform(importing: url.lastPathComponent, observer: observer) { _ in
                    throw LoneWavPackCorrection()
                }
            }
            return try importFileWithReport(from: url, checksum: nil, toFolder: folderPath, observer: observer, pageFile: pageFile)
        case .importFolder(let folder):
            return try importFileWithReport(from: folder, toFolder: folderPath, observer: observer)
        case let .importLooseBook(folder, book):
            return try importPublicationFolder(book, at: folder, toFolder: folderPath, observer: observer)
        case .refuseWithoutBook(let error):
            // The failure names the file, as any refused file's does.
            return try ImportRun.perform(importing: url.lastPathComponent, observer: observer) { _ in throw error }
        case .refuseChooseTheFolder:
            // Only the iPhone asks for this (`indexFileAction(for:onPhone:)`),
            // and only its branch names the phone's refusal: the shared code
            // never names the iPhone's types outside `#if os(iOS)`.
            return try ImportRun.perform(importing: url.lastPathComponent, observer: observer) { _ in
                #if os(iOS)
                throw PhoneImportRefusal.indexFile
                #else
                throw IndexFileWithoutBookError(fileName: url.lastPathComponent, refusal: .noBook)
                #endif
            }
        }
    }
}
