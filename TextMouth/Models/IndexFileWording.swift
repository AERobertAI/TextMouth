import Foundation
import TextMouthBase

/// What the library says when a book's index file, chosen with Open Book…,
/// stands for a book that is not there (FR79, F2): the file's folder holds
/// no book to import. Each line names the file and says what is missing.
/// (The iPhone's refusal of an index file is `PhoneImportWording`'s.)
enum IndexFileWording {
    /// A container, a manifest, a content-types file, an eBraille index, or
    /// a package document whose folder holds no book: "“container.xml”
    /// stands for a book kept unpacked in its folder, but no book is there:
    /// the rest of the book's files are missing, or are not beside it."
    static func noBook(named name: String) -> String {
        // Translators: What the library says when a book's index file, such as container.xml or content.opf, was chosen to import, but the folder around it holds no book. %@ is the file's name. A book kept unpacked is a book's files in a folder, as they are in its EPUB, Word, or OpenDocument file.
        InterfaceText.line("indexFile.noBook", "“\(name)” stands for a book kept unpacked in its folder, but no book is there: the rest of the book's files are missing, or are not beside it.")
    }

    /// A package document that lists files of a book, none of which is in
    /// its folder: "“content.opf” stands for a book kept unpacked in its
    /// folder, but none of the files it lists is there, so there is nothing
    /// to import."
    static func listedFilesMissing(named name: String) -> String {
        // Translators: What the library says when a book's package document, such as content.opf, was chosen to import, but none of the files it lists is in its folder. %@ is the file's name. A book kept unpacked is a book's files in a folder, as they are in its EPUB file.
        InterfaceText.line("indexFile.listedFilesMissing", "“\(name)” stands for a book kept unpacked in its folder, but none of the files it lists is there, so there is nothing to import.")
    }
}
