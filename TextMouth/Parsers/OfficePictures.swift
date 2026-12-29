import Foundation

/// Office readers leave a file name, a Word relationship or an iWork
/// data reference in the text. Only a file in this same package can answer.
package struct OfficePictures: BookPictureSource {
    private let read: (String) -> Data?

    /// Open the same bounded ZIP reader for all three families. A flat
    /// OpenDocument has no package to resolve an external picture against.
    package init(at url: URL, format: BookFormat) throws {
        if (format == .odt || format == .slides) && DocumentSourceCheck.beginsAsMarkup(url) {
            read = { _ in nil }
            return
        }
        let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
        let resolve: (String) -> String?
        switch format {
        case .docx:
            let links = try OfficeRelationships(of: DOCXParser.Part.document, in: package) { DOCXParserError.invalidArchive }
            resolve = { links.part(for: $0, ofKind: "/image") }
        case .iworkPages, .iworkKeynote, .iworkNumbers:
            let files = try Self.iWorkFiles(in: package)
            resolve = { files[$0] }
        default:
            // OpenDocument names content.xml's neighbours. A PowerPoint
            // slide's reader already resolved its relationship to a path.
            resolve = { OfficePartPaths.resolve($0, relativeTo: "content.xml") }
        }
        read = { name in
            guard let path = resolve(name), !path.isEmpty else { return nil }
            return try? package.part(path, limit: EPUBPictures.maximumPictureBytes)
        }
    }

    /// An empty reference marks a missing embedded picture.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        EPUBPictures.hasScheme(source) || source.hasPrefix("//") ? nil : source
    }

    /// Inflate only the requested file and verify its size and checksum.
    package func bytes(atPath path: String) -> Data? { read(path) }

    /// TSP.PackageMetadata (11006) lists DataInfo records in field 4.
    /// Each pairs an identifier with the stored file name (4). Field 3
    /// is the preferred name, which can differ or be shared by two files.
    private static func iWorkFiles(in package: ODTDocumentReader.Package) throws -> [String: String] {
        guard let index = try IWorkPackage.pictureMetadata(in: package) else { return [:] }
        var limits = IWorkLimits.current
        // Only metadata is needed. Bound the expanded bytes and the
        // number of tiny fields before decoding a hostile index.
        limits.totalBytes = min(limits.totalBytes, 16 << 20)
        limits.objects = min(limits.objects, 50_000)
        limits.fieldsPerMessage = min(limits.fieldsPerMessage, 100_000)
        return try IWorkLimits.$current.withValue(limits) {
            var store = IWorkObjectStore()
            try store.add(iwa: [UInt8](index.data))
            var files: [String: String] = [:]
            for object in store.objects.values where object.type == 11006 {
                for item in object.message.messages(4) {
                    guard let id = item.integer(1), let file = item.string(4),
                          !file.isEmpty, !file.contains("/"), file != ".", file != ".." else { continue }
                    let name = "data\(id)" // l10n: no (IWorkContentReader's picture key)
                    // An ambiguous reference must never describe the wrong picture.
                    files[name] = files[name] == nil ? index.folder + "Data/" + file : "" // l10n: no (an iWork path)
                }
            }
            return files
        }
    }
}
