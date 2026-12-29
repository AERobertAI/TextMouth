import Foundation

/// Office readers leave a file name, a Word relationship or an iWork
/// data reference in the text. Only a file in this same package can answer.
package struct OfficePictures: BookPictureSource {
    private let read: (String) -> Data?

    /// A flat OpenDocument can supply an embedded picture, never a file
    /// beside it. Packages use the same bounded ZIP reader.
    package init(at url: URL, format: BookFormat) throws {
        if (format == .odt || format == .slides) && DocumentSourceCheck.beginsAsMarkup(url) {
            self.init(package: nil, content: { try DocumentByteLimit.contents(of: url) })
            return
        }
        let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
        switch format {
        case .docx:
            // Each part can give the same ID to a different picture.
            // Never guess which one an unqualified ID in an old edit meant.
            let parts = [DOCXParser.Part.document, DOCXParser.Part.footnotes, DOCXParser.Part.endnotes, DOCXParser.Part.comments]
            let links = try parts.map { part in
                try OfficeRelationships(of: part, in: package) { DOCXParserError.invalidArchive }
            }
            self.init(package: package, resolve: { name in
                if let split = name.firstIndex(of: "#") {
                    let part = links.first { $0.source == name[..<split] }
                    return part?.part(for: String(name[name.index(after: split)...]), ofKind: "/image")
                }
                let found = Set(links.compactMap { $0.part(for: name, ofKind: "/image") })
                return found.count == 1 ? found.first : nil
            })
        default:
            // OpenDocument names content.xml's neighbours. A PowerPoint
            // slide's reader already resolved its relationship to a path.
            self.init(package: package, content: { try package.part(ODTDocumentReader.Package.contentPath) })
        }
    }

    /// The picture source must match the text source. An iWork '09
    /// book is a PDF as far as the page and picture readers are concerned.
    package static func iWork(at url: URL) throws -> any BookPictureSource {
        let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
        switch try IWorkPackage.pictureParts(in: package) {
        case .preview(let pdf): return try RenderedPictures(at: url, format: .pdf, preview: pdf)
        case .metadata(let folder, let data):
            let files = try iWorkFiles(folder: folder, metadata: data)
            return Self(package: package, resolve: { files[$0] })
        case nil: return Self()
        }
    }

    /// The document supplied no file map. Count unresolved references.
    private init() { read = { _ in nil } }

    /// Look up package members as before. Only the first request for
    /// embedded data needs to parse the XML, and only that picture is
    /// decoded. A damaged part cannot trigger repeated attempts.
    private init(
        package: ODTDocumentReader.Package?, content: (() throws -> Data?)? = nil,
        resolve: @escaping (String) -> String? = { OfficePartPaths.resolve($0, relativeTo: ODTDocumentReader.Package.contentPath) }
    ) {
        var embedded: XMLPictureFiles?
        read = { name in
            if let content, name.hasPrefix(ODTXMLReader.imagePrefix) {
                if embedded == nil {
                    embedded = XMLPictureFiles()
                    if let data = try? content() {
                        let reader = EmbeddedImages(data: data, file: ODTDocumentReader.Package.contentPath)
                        if (try? reader.read()) != nil { embedded = reader.files }
                    }
                }
                return embedded?.bytes(atPath: name)
            }
            guard let package, let path = resolve(name), !path.isEmpty else { return nil }
            return try? package.part(path, limit: EPUBPictures.maximumPictureBytes)
        }
    }

    /// Only binary data directly inside a picture belongs to that
    /// picture. Other objects and thumbnails have their own payloads.
    private final class EmbeddedImages: ODTXMLReader {
        private(set) var files = XMLPictureFiles()
        private var image: (name: String, depth: Int)?
        private var binaryDepth: Int?

        /// Match the exact start tag the text reader used. Nested markup
        /// in base64 makes the picture unreadable.
        override func startElement(_ name: String, attributes: [String: String]) {
            if binaryDepth != nil { files.append("!") }
            else if name == "draw:image", image == nil {
                image = (imageKey, depth)
            } else if name == "office:binary-data", image?.depth == depth - 1 {
                binaryDepth = depth
            }
        }

        /// The parser can split a value across text and CDATA nodes.
        override func characters(_ text: String) {
            if depth == binaryDepth { files.append(text) }
        }

        /// The shared index rejects duplicate payloads in one image.
        override func endElement(_ name: String) {
            if depth == binaryDepth, let image {
                files.finish(image.name)
                binaryDepth = nil
            }
            if depth == image?.depth { image = nil }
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
