import CryptoKit
import Foundation
import TextMouthBase

/// The checksums a book's own file is known by: the MD5 of a file's bytes,
/// streamed, and of a folder's files (an RTFD, a folder of tracks). Every
/// import, ZIP batch, and text-cache fingerprint hashes through here, the
/// parsers' package inventories included, so it lives with the parsers,
/// below the app (FR76); `FileImportService` keeps each name for the app's
/// callers and tests.
package enum ContentChecksum {
    /// The checksum of a book's own file, `url`, a book of `format`: the MD5
    /// of its bytes, except for an RTFD, which is a folder, not a file,
    /// whose checksum is that of the regular files anywhere inside it
    /// (`folderHash(of:in:)`). A plain file named .rtfd is hashed as a file.
    /// Internal so a book's fingerprint digests its RTFD with the very same
    /// walk the import used (`FingerprintHasher.md5`), and a package holding
    /// an RTFD is checked by it (`FileImportService.inspectContent`, `reconstructedBook`).
    package static func contentChecksum(of url: URL, format: BookFormat?) throws -> String {
        guard format == .rtfd, FolderContents.isFolder(url) else { return try md5Hash(of: url) }
        let paths = try FolderContents.allRegularFilePaths(in: url)
        return try folderHash(of: paths, in: url)
    }

    /// The checksum a folder of tracks is known by: the MD5 of each file's
    /// path in the folder, `paths`, sorted, with the MD5 of its bytes, so a
    /// folder holding the same files under the same names has the same one.
    /// Internal so a cue sheet's import knows its book the same way
    /// (`FileImportService.importCueSheetWithReport`).
    /// - Parameter beforeEachFile: run before each file is read; an error it
    ///   throws, such as an import's Cancel (`ImportCancellation`), ends the
    ///   reading there.
    /// - Parameter digest: the importer also takes a stamp at this read,
    ///   using the same URL without a second walk of the folder.
    package static func folderHash(
        of paths: [String], in folder: URL, digest: (URL) throws -> String = md5Hash(of:),
        beforeEachFile: () throws -> Void = {}
    ) throws -> String {
        folderHash(ofDigests: try paths.map { path in
            try beforeEachFile()
            return (path: path, digest: try digest(folder.appendingPathComponent(path, isDirectory: false)))
        })
    }

    /// The checksum `folderHash(of:in:)` makes, from `files` already read:
    /// each a path in the folder and the MD5 of its bytes, spelled as
    /// `md5Hash(of:)` spells it. The MD5 of a listing of each path and its
    /// digest, in the order of the paths. Shared by packed publications
    /// (FR79) and an edited recording's list of track checksums (FU126).
    package static func folderHash(ofDigests files: [(path: String, digest: String)]) -> String {
        var listing = ""
        for file in files.sortedStably(by: { $0.path < $1.path }) {
            listing += "\(file.path)\n\(file.digest)\n"
        }
        return FingerprintHasher.md5.digestOfData(Data(listing.utf8))
    }

    /// The MD5 of the file, read in chunks and returned as 32 lowercase hexadecimal digits.
    package static func md5Hash(of url: URL) throws -> String {
        try FileDigest.hex(of: url, using: Insecure.MD5.self)
    }
}
