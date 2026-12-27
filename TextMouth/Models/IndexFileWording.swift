import Foundation
import TextMouthBase

/// What the library says when a book's index file, chosen with Open Book…,
/// leads to no book (FR79, F2): the file's folder holds no book to import,
/// or holds one among other files. Each line names the file, says what is
/// wrong, and says what to do: choose a folder that holds the book alone
/// with Import Folder…, named as the Library menu names it. (The iPhone's
/// refusal of an index file is `PhoneImportWording`'s.)
enum IndexFileWording {
    /// The Library menu's command that imports a folder, which each line
    /// says to choose.
    private static var folderCommand: String { ShortcutAction.importDAISYFolder.title }

    /// Both apps, after Import Folder… found loose EPUB package documents.
    static func loosePackages(in folder: String) -> String {
        // Translators: One explanation for all loose EPUB index files in the selected folder. %@ is its name. Keep the file extension .opf.
        InterfaceText.line("indexFile.loosePackages", "TextMouth can't tell which files go with each .opf file in “\(folder)”. Put each book's files in a separate folder, then import that folder.")
    }

    /// A container, a manifest, a content-types file, an eBraille index, or
    /// a package document whose folder holds no book: "“container.xml”
    /// stands for a book kept unpacked in its folder, but no book is there:
    /// the rest of the book's files are missing, or are not beside it. To
    /// add the book, choose the folder that holds all of its files with
    /// Import Folder… instead."
    static func noBook(named name: String) -> String {
        // Translators: What the library says when a book's index file, such as container.xml or content.opf, was chosen to import, but the folder around it holds no book. %1$@ is the file's name. A book kept unpacked is a book's files in a folder, as they are in its EPUB, Word, or OpenDocument file. %2$@ is the name of the Library menu command that imports a folder, "Import Folder…": keep it the same as that command's name.
        InterfaceText.line("indexFile.noBook", "“\(name)” stands for a book kept unpacked in its folder, but no book is there: the rest of the book's files are missing, or are not beside it. To add the book, choose the folder that holds all of its files with \(folderCommand) instead.")
    }

    /// A package document that lists files of a book, none of which is in
    /// its folder: "“content.opf” stands for a book kept unpacked in its
    /// folder, but none of the files it lists is there, so there is nothing
    /// to import. To add the book, choose the folder that holds all of its
    /// files with Import Folder… instead."
    static func listedFilesMissing(named name: String) -> String {
        // Translators: What the library says when a book's package document, such as content.opf, was chosen to import, but none of the files it lists is in its folder. %1$@ is the file's name. A book kept unpacked is a book's files in a folder, as they are in its EPUB file. %2$@ is the name of the Library menu command that imports a folder, "Import Folder…": keep it the same as that command's name.
        InterfaceText.line("indexFile.listedFilesMissing", "“\(name)” stands for a book kept unpacked in its folder, but none of the files it lists is there, so there is nothing to import. To add the book, choose the folder that holds all of its files with \(folderCommand) instead.")
    }

    /// An index file whose folder holds the book among other files, as a
    /// Downloads folder an EPUB was unzipped into does, so importing the
    /// folder would pack them all: "“content.opf” stands for a book kept
    /// unpacked in its folder, but “Downloads” holds other files too, such
    /// as “Tax Return.pdf”. To add the book, put its files in a folder of
    /// their own, and choose that folder with Import Folder… instead."
    static func holdsOtherFiles(named name: String, folder: String, example: String) -> String {
        // Translators: What the library says when a book's index file, such as content.opf, was chosen to import, but its folder holds other files besides the book, as a Downloads folder a book was unzipped into does. %1$@ is the file's name, %2$@ the folder's name, %3$@ the name of one of the other files or folders in it. %4$@ is the name of the Library menu command that imports a folder, "Import Folder…": keep it the same as that command's name.
        InterfaceText.line("indexFile.holdsOtherFiles", "“\(name)” stands for a book kept unpacked in its folder, but “\(folder)” holds other files too, such as “\(example)”. To add the book, put its files in a folder of their own, and choose that folder with \(folderCommand) instead.")
    }
}
