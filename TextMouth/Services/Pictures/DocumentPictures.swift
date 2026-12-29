import Foundation
import TextMouthBase
import TextMouthParsers

/// A rich text file has picture groups, and an RTFD package may
/// also name an attachment beside its text.
struct RichTextPictures: BookPictureSource {
    private let groups: [String: RTFTokenizer]
    private let folder: URL?

    /// Use the text file chosen by the RTF reader, including a flat RTFD.
    init(at url: URL, format: BookFormat) throws {
        folder = format == .rtfd && url.isFolder ? url : nil
        let file = try RTFDocumentReader.documentFile(at: url, as: format == .rtfd ? .rtfd : .rtf)
        if let folder { try FormattedBookFiles.admit(file.lastPathComponent, in: folder) }
        groups = try RTFTokenizer.pictureIndex(in: file)
    }

    /// Attachment names are single file names. Group keys have no slash.
    static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        source.isEmpty || FormattedBookSource.isSafeName(source) ? source : nil
    }

    /// Refuse an escaping symbolic link or a file past the picture limit.
    func bytes(atPath path: String) -> Data? {
        if var group = groups[path] { return group.pictureBytes() }
        guard let folder, FormattedBookSource.isSafeName(path),
              PictureMarkdown.isPictureFileExtension((path as NSString).pathExtension),
              (try? FormattedBookFiles.admit(path, in: folder, maximumBytes: Int(EPUBPictures.maximumPictureBytes))) != nil
        else { return nil }
        return try? DocumentByteLimit.contents(of: folder.appendingPathComponent(path))
    }
}

/// The DAISY reader resolves pictures relative to each DTBook or HTML
/// document before joining their text. Its checked provider opens both
/// archive members and the files of a book kept as a folder.
struct DAISYPictures: BookPictureSource {
    private let provider: any DAISYFileProvider
    private let folder: URL?

    /// A loose DTBook has a single-file provider. Never search beside it.
    init(at url: URL) throws {
        provider = try DAISYParser.makeFileProvider(from: url, holdingToDeclaredSizes: true)
        folder = url.isFolder ? url : (DAISYParser.isPackageEntryFile(url) ? url.deletingLastPathComponent() : nil)
    }

    /// A local reference with no target is counted as missing.
    static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        EPUBPictures.hasScheme(source) || source.hasPrefix("//") ? nil : source
    }

    /// For a folder, check the resolved target before the provider can
    /// follow a link. Never include a TextMouth package file as a picture.
    func bytes(atPath path: String) -> Data? {
        guard let member = try? DAISYPackageInventory.packagePath(of: path, in: ""),
              FormattedBookSource.isInsideTheBook(member), DAISYPackageInventory.isBookPath(member) else { return nil }
        if let folder {
            guard (try? FormattedBookFiles.admit(member, in: folder, maximumBytes: Int(EPUBPictures.maximumPictureBytes))) != nil
            else { return nil }
        }
        guard let size = provider.byteCount(of: member), size > 0, size <= EPUBPictures.maximumPictureBytes else { return nil }
        return try? provider.readFile(at: member)
    }
}
