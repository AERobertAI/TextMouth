import Foundation

/// Office readers leave a file name, a Word relationship or an iWork
/// data reference in the text. Only a file in this same package can answer.
package struct OfficePictures: BookPictureSource {
    private let read: (String) -> Data?

    /// Open the same bounded ZIP reader for all three families. A flat
    /// OpenDocument has no package to resolve an external picture against.
    package init(at url: URL, format: BookFormat) throws {
        if (format == .odt || format == .slides) && DocumentSourceCheck.beginsAsMarkup(url) {
            self.init()
            return
        }
        let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
        let resolve: (String) -> String?
        switch format {
        case .docx:
            // Each part can give the same ID to a different picture.
            // Never guess which one an unqualified ID in an old edit meant.
            let parts = [DOCXParser.Part.document, DOCXParser.Part.footnotes, DOCXParser.Part.endnotes, DOCXParser.Part.comments]
            let links = try parts.map { part in
                try OfficeRelationships(of: part, in: package) { DOCXParserError.invalidArchive }
            }
            resolve = { name in
                if let split = name.firstIndex(of: "#") {
                    let part = links.first { $0.source == name[..<split] }
                    return part?.part(for: String(name[name.index(after: split)...]), ofKind: "/image")
                }
                let found = Set(links.compactMap { $0.part(for: name, ofKind: "/image") })
                return found.count == 1 ? found.first : nil
            }
        default:
            // OpenDocument names content.xml's neighbours. A PowerPoint
            // slide's reader already resolved its relationship to a path.
            resolve = { OfficePartPaths.resolve($0, relativeTo: "content.xml") }
        }
        self.init(package: package, resolve: resolve)
    }

    /// The picture source must match the text source. An iWork '09
    /// book is a PDF as far as the page and picture readers are concerned.
    package static func iWork(at url: URL) throws -> any BookPictureSource {
        let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
        switch try IWorkPackage.pictureParts(in: package) {
        case .preview(let pdf): return try RenderedPictures(at: url, format: .pdf, preview: pdf)
        case .metadata(let folder, let data):
            let files = try iWorkFiles(folder: folder, metadata: data)
            return Self(package: package) { files[$0] }
        case nil: return Self()
        }
    }

    /// The document supplied no file map. Count each local reference
    /// that cannot be resolved, even in a flat document.
    private init() { read = { _ in nil } }

    /// Only a path from the selected part map may name an entry.
    private init(package: ODTDocumentReader.Package, resolve: @escaping (String) -> String?) {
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
    private static func iWorkFiles(folder: String, metadata: Data) throws -> [String: String] {
        var limits = IWorkLimits.current
        // Only metadata is needed. Bound the expanded bytes and the
        // number of tiny fields before decoding a hostile index.
        limits.totalBytes = min(limits.totalBytes, 16 << 20)
        limits.objects = min(limits.objects, 50_000)
        limits.fieldsPerMessage = min(limits.fieldsPerMessage, 100_000)
        return try IWorkLimits.$current.withValue(limits) {
            var store = IWorkObjectStore()
            try store.add(iwa: [UInt8](metadata))
            var files: [String: String] = [:]
            for object in store.objects.values where object.type == 11006 {
                for item in object.message.messages(4) {
                    guard let id = item.integer(1), let file = item.string(4),
                          !file.isEmpty, !file.contains("/"), file != ".", file != ".." else { continue }
                    let name = "data\(id)" // l10n: no (IWorkContentReader's picture key)
                    // An ambiguous reference must never describe the wrong picture.
                    files[name] = files[name] == nil ? folder + "Data/" + file : "" // l10n: no (an iWork path)
                }
            }
            return files
        }
    }
}
