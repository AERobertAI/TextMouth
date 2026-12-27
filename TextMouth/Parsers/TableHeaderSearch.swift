import Foundation
import TextMouthBase

// MARK: - Looking for a Table's Header

/// Tells the books whose tables may name their columns (FR25) from the many
/// that have no such table, by their files' bytes, without reading any: a
/// library is asked for them when "Say column names before cells" is turned
/// on, and reading hundreds of books again would take minutes.
///
/// It says yes too often rather than too seldom: of a file that it can't look
/// into quickly or at all, and of one whose only `<th>` stands beside a row.
/// Such a book is read again, and stays as it is when no name was found.
package enum TableHeaderSearch {
    /// Whether the book of `format` at `file` may declare a table's header.
    package static func mayFindHeader(in file: URL, format: BookFormat) -> Bool {
        do {
            switch format {
            case .html:
                return try DocumentByteLimit.contents(of: file).withUnsafeBytes(hasHeaderTag)
            case .webarchive:
                return try Data(WebArchiveReader.mainPage(of: file).text.utf8).withUnsafeBytes(hasHeaderTag)
            case .epub, .daisy:
                let package = try DAISYParser.makeFileProvider(from: file)
                return try package.listFiles().contains { path in
                    try !filesWithoutTables.contains((path as NSString).pathExtension.lowercased())
                        && package.readFile(at: path).withUnsafeBytes(hasHeaderTag)
                }
            case .mobi:
                return try MOBIBook.markup(in: MOBIParser.mappedContents(of: file)).contains { $0.withUnsafeBytes(hasHeaderTag) }
            default:
                // A KFX book's markup is made only as it is read.
                return true
            }
        } catch {
            return true
        }
    }

    /// The name extensions of a package's sound, pictures and fonts, which
    /// are most of its bytes.
    private static let filesWithoutTables = Set(
        BookFormat.audio.fileExtensions + BookFormat.picture.fileExtensions
            + ["gif", "webp", "bmp", "svg", "mp4", "m4v", "mov", "webm", "ttf", "otf", "woff", "woff2", "css", "js"]
    )

    /// How the tags looked for begin: `<th` or `<thead`, or either after a
    /// prefix's colon.
    private static let headerTag = Array("<thead".utf8)

    /// Whether `markup` has a tag that begins an element named `th` or
    /// `thead`, whatever its case and its prefix. The markup may be in UTF-8,
    /// in UTF-16, or in any encoding that writes ASCII as it is.
    static func hasHeaderTag(_ markup: UnsafeRawBufferPointer) -> Bool {
        // How much of `headerTag` stands right before the byte.
        var matched = 0
        // UTF-16 has a zero byte beside each of these letters.
        for byte in markup where byte != 0 {
            if byte == UInt8(ascii: "<") || byte == UInt8(ascii: ":") {
                matched = 1
            } else if matched > 0 {
                if (matched == 3 || matched == headerTag.count) && endsName(byte) { return true }
                // A letter's case is one bit.
                matched = matched < headerTag.count && byte | 0x20 == headerTag[matched] ? matched + 1 : 0
            }
        }
        return false
    }

    /// Whether `byte` can follow an element's name in its tag.
    private static func endsName(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"), 0x0C:
            true
        default:
            false
        }
    }
}
