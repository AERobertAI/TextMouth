import AVFoundation
import ImageIO
import TextMouthBase
import TextMouthExport

/// The original front cover of a book (FR124). The writers share the
/// check on its size and type. Only FLAC also needs its dimensions.
struct AudioExportCover: Equatable, Sendable {
    /// Leaves room for the picture header in FLAC's 24-bit block and
    /// bounds the copies of a tag held at once on the phone.
    static let maximumBytes = 8 * 1_048_576
    let bytes: Data
    let kind: ExportPictureKind
    let width: Int
    let height: Int
    let depth: Int
    let colors: Int

    /// Read the header without decoding the pixels. The file's extension
    /// alone cannot tell a player which image decoder to use.
    init?(_ bytes: Data) {
        guard bytes.count <= Self.maximumBytes, let kind = ExportPictureKind(of: bytes), kind == .jpeg || kind == .png,
              let image = CGImageSourceCreateWithData(bytes as CFData, nil),
              let fields = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = fields[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = fields[kCGImagePropertyPixelHeight] as? Int, height > 0,
              let bits = fields[kCGImagePropertyDepth] as? Int, (1...16).contains(bits) else { return nil }
        self.bytes = bytes
        self.kind = kind
        self.width = width
        self.height = height
        let model = fields[kCGImagePropertyColorModel] as? String
        let channels: Int
        if model == kCGImagePropertyColorModelGray as String {
            channels = 1
        } else if model == kCGImagePropertyColorModelCMYK as String {
            channels = 4
        } else {
            channels = 3
        }
        let alpha = fields[kCGImagePropertyHasAlpha] as? Bool == true ? 1 : 0
        let indexed = fields[kCGImagePropertyIsIndexed] as? Bool == true
        depth = indexed ? bits : (channels + alpha) * bits
        colors = indexed ? 1 << bits : 0
    }

    /// The picture as offered, relative to the package so that neither
    /// a replacement nor a link inside the package can supply its bytes.
    struct File: Equatable, Sendable {
        let package: URL
        let path: String
        let identity: BookExportService.ItemIdentity
    }

    /// Look once per book, even for an export of hundreds of separate
    /// tracks. Search only its package and its own folder of recordings.
    static func files(in folder: URL) -> [File] {
        let package = folder.pathExtension.lowercased() == "tmb" ? folder : folder.deletingLastPathComponent()
        guard package.pathExtension.lowercased() == "tmb" else { return [] }
        return DatalessFiles.withoutDownloading {
            var files: [File] = []
            let candidates = ["cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.jpeg", "folder.png"]
            for directory in package == folder ? [package] : [package, folder] {
                // If the package is a link, do not descend into its tracks either.
                guard BookExportService.ItemIdentity(ofItemAt: directory)?.kind == S_IFDIR else { break }
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
                let matches = names.filter { candidates.contains($0.lowercased()) }.sorted()
                for candidate in candidates {
                    guard let name = matches.first(where: { $0.lowercased() == candidate }),
                          let identity = BookExportService.ItemIdentity(ofItemAt: directory.appendingPathComponent(name)),
                          identity.kind == S_IFREG else { continue }
                    let path = directory == package ? name : directory.lastPathComponent + "/" + name
                    files.append(File(package: package, path: path, identity: identity))
                }
            }
            return files
        }
    }

    /// The book's own picture first, otherwise the first track's artwork.
    /// A missing or unsupported picture never prevents an audio export.
    static func read(_ files: [File], in track: AudioEditBase, for format: AudioExportFormat) async -> Self? {
        guard !format.renderFormat.isPCM else { return nil }
        for file in files {
            if let cover = DatalessFiles.withoutDownloading({ readFile(file) }) { return cover }
        }
        let url = track.url
        if track.format.mFormatID == kAudioFormatFLAC {
            return flacArtwork(at: url).flatMap(Self.init)
        }
        guard let asset = try? AudioEditBase.checkedAsset(at: url, name: url.lastPathComponent, preciseTiming: false),
              let item = try? await asset.load(.commonMetadata).first(where: { $0.commonKey == .commonKeyArtwork }),
              let bytes = try? await item.load(.dataValue) else { return nil }
        return Self(bytes)
    }

    /// Neither the folder nor its file may have become a link to a
    /// picture outside the book since the export was offered.
    private static func readFile(_ file: File) -> Self? {
        guard let size = file.identity.stamp?.byteCount, size > 0, size <= maximumBytes else { return nil }
        let folder = open(file.package.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        let descriptor = openat(folder, file.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        guard BookExportService.ItemIdentity(ofDescriptor: descriptor) == file.identity,
              let data = try? handle.read(upToCount: Int(size) + 1), data.count == size,
              BookExportService.ItemIdentity(ofDescriptor: descriptor) == file.identity else { return nil }
        return Self(data)
    }

    /// AVFoundation reports no common artwork for a FLAC. Core Audio
    /// hands its PICTURE block back as retained data (AudioFile.h).
    private static func flacArtwork(at url: URL) -> Data? {
        do { try AudioEditBase.requireOpenable(url, name: url.lastPathComponent) } catch { return nil }
        var file: AudioFileID?
        let opened = AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileFLACType, &file) // lint-ok: requireOpenable refuses Ogg by name and content above.
        guard opened == noErr, let file else { return nil }
        defer { AudioFileClose(file) }
        var data: Unmanaged<CFData>?
        var size = UInt32(MemoryLayout.size(ofValue: data))
        guard AudioFileGetProperty(file, kAudioFilePropertyAlbumArtwork, &size, &data) == noErr, let data else { return nil }
        return data.takeRetainedValue() as Data
    }
}
