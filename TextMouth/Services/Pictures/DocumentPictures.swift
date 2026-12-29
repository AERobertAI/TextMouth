import Foundation
import TextMouthBase
import TextMouthParsers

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
