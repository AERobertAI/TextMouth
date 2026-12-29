import Foundation

/// The pictures of a KF8 or MOBI 6 Kindle book, read from the book's own
/// file (DR22): records of their own, after the book's text.
///
/// Written from the format's specification (the MobileRead wiki's "KF8" page)
/// with foliate-js's `mobi.js` (MIT) read as a map: its `loadResource`, which
/// counts a picture's number from the record that the first header of the file
/// names, in a hybrid file too. No code is copied.
///
/// MOBI 6 uses decimal record numbers and KF8 uses base 32. A hybrid
/// book can name the same resource both ways.
package struct KindlePictures: BookPictureSource, Sendable {
    /// What a MOBI 6 book's picture is named by in the reading text, before its number.
    package static let olderScheme = "recindex:" // l10n: no (an address in the stored text)

    /// How a KF8 book's markup names one of its pictures:
    /// `kindle:embed:000A?mime=image/png` for a resource of the book, or
    /// `kindle:flow:0003?mime=image/svg+xml` for an SVG picture, which is a
    /// part of the book's text and is not read here.
    package struct Reference: Equatable, Sendable {
        /// The picture's number among the book's resources, 1 for the first;
        /// nil for an SVG picture, which is none of them.
        package let number: Int?
        /// A name for the picture, whose record has none: its number as the
        /// markup writes it and its type, such as "000A.png".
        package let name: String

        /// The picture that `source` names; nil for a source that names none.
        package init?(_ source: String) {
            let resource = "kindle:embed:", flow = "kindle:flow:" // l10n: no (link schemes of the format)
            guard let scheme = [resource, flow].first(where: { source.prefix($0.count).lowercased() == $0 }) else { return nil }
            let parts = source.dropFirst(scheme.count).split(separator: "?", maxSplits: 1)
            // The number is in base 32, in four digits; eight are far more than a book has records for.
            guard let digits = parts.first, digits.count <= 8, let number = Int(digits, radix: 32), number > 0 else { return nil }
            // "mime=image/png": the type is what follows the slash.
            let type = parts.dropFirst().first?.split(separator: "/").dropFirst().first?.prefix { $0.isASCII && $0.isLetter } ?? ""
            // Any other flow is text or a style sheet.
            guard scheme == resource || type == "svg" else { return nil }
            self.number = scheme == resource ? number : nil
            name = type.isEmpty ? String(digits) : "\(digits).\(type)"
        }
    }

    /// Where the file's records lie.
    private let database: MOBIPalmDatabase
    /// The file the pictures are read from. They are never read from
    /// `database`, whose file is mapped into memory: an export may take
    /// minutes, and to touch a page of a mapped file whose disk or server went
    /// away meanwhile, or that was cut short, would end the app.
    private let file: OwnAudioBytes
    /// The record that number 1 names; nil for a book without resources.
    private let firstRecord: Int?

    /// The pictures of the Kindle book at `url`, of which only those that are
    /// read take any memory.
    /// - Throws: `MOBIError` for a file that is damaged or no Kindle book, or
    ///   is protected, which TextMouth never gets round; and the file system's
    ///   error for one that cannot be read.
    package init(url: URL) throws {
        let contents = try MOBIParser.mappedContents(of: url)
        guard let file = OwnAudioBytes(path: url.path) else { throw CocoaError(.fileReadUnknown) }
        try self.init(data: contents, file: file)
    }

    /// The pictures of the Kindle book in `data`, read from `file`, which holds the same bytes.
    /// - Throws: as `init(url:)` does.
    package init(data: Data, file: OwnAudioBytes) throws {
        self.file = file
        database = try MOBIPalmDatabase(data: data)
        let headers = try MOBIHeaders(record0: try database.record(0, "Record 0"), requiresMOBIHeader: true)
        try MOBIBook.refuseProtected(headers)
        firstRecord = headers.firstResourceRecord
    }

    /// The bytes of the picture that `reference` names, or nil when the book
    /// has no such record, or one too large, or its file can't be read now.
    package func bytes(of reference: Reference) -> Data? {
        reference.number.flatMap { bytes(number: $0) }
    }

    /// MOBI 6 records its number in decimal. KF8's scheme also covers
    /// flows such as SVG, which must count even though they have no
    /// record among the images. Neither can name a file on the network.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        guard source.hasPrefix(olderScheme) || source.lowercased().hasPrefix("kindle:") else { return nil }
        // Padding and a "mime" hint say nothing about which record is
        // meant. Count even an absent record only once, keeping the first
        // spelling in the reading text for the export's report.
        return resourceNumber(in: source).map { olderScheme + String($0) } ?? source
    }

    /// Each spelling has its own radix and size limit.
    private static func resourceNumber(in path: String) -> Int? {
        guard path.hasPrefix(olderScheme) else { return Reference(path)?.number }
        let digits = path.dropFirst(olderScheme.count)
        guard digits.utf8.count <= 10, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(digits), number > 0 else { return nil }
        return number
    }

    /// The same read for a stored name and a normalized lookup.
    package func bytes(atPath path: String) -> Data? {
        Self.resourceNumber(in: path).flatMap(bytes(number:))
    }

    /// Both forms count from one at the first header's resource offset.
    private func bytes(number: Int) -> Data? {
        guard let firstRecord, number <= Int.max - firstRecord,
              let place = try? database.record(firstRecord + number - 1, "A picture").range,
              place.count <= EPUBPictures.maximumPictureBytes,
              let bytes = try? file.read(at: place.lowerBound, count: place.count) else { return nil }
        return Data(bytes)
    }
}

/// A KFX image node names an external resource ($164), whose location
/// ($165) names raw media ($417). Keep just those links and byte ranges,
/// whether the media is in the main file, a sidecar or a zipped set.
package struct KFXPictures: BookPictureSource {
    private let media: [String: () -> Data?]

    /// Kindle also uses .azw for a KFX container, which the MOBI reader
    /// recognizes by its bytes. The signature can be a Palm title.
    package static func isContainer(at url: URL) throws -> Bool {
        try KFXSignature.kind(ofFileAt: url, checkingPalmType: true) == .container
    }

    /// Check the containers and their headers once per pass. Only a
    /// call to a stored closure copies a picture's actual bytes.
    package init(at url: URL, maximumFiles: Int = PictureDescriptionRecord.maximumPictures) throws {
        var links: [String: String] = [:]
        var files: [String: () -> Data?] = [:]
        var budget = 200_000
        var indexBytes: Int64 = 0

        /// A resource and its raw file may live in different containers.
        /// Prefer the main file's entries as the text reader does.
        func index(_ container: KFXContainer, companion: Bool = false, read: @escaping (Range<Int>) -> Data?) throws {
            // As in KFXBook, a bad companion spends none of the value
            // budget shared by the rest of the book.
            var spare = budget
            let resources: [KFXContainer.Fragment]
            do { resources = try container.fragments(budget: &spare, only: 164) }
            catch where companion { return }
            budget = spare
            for fragment in resources {
                guard let fields = fragment.value.structValue, let raw = fields[165]?.stringValue else { continue }
                let name = fields[175]?.stringValue ?? fragment.name
                guard links[name] == nil else { continue }
                indexBytes += Int64(name.utf8.count + raw.utf8.count)
                try DocumentByteLimit.check(byteCount: indexBytes)
                links[name] = raw
            }
            for entity in container.entities where entity.type == 417 {
                let name = container.symbols.name(of: entity.id)
                guard files[name] == nil, let range = try? container.payload(of: entity).range,
                      range.count <= EPUBPictures.maximumPictureBytes else { continue }
                // Raw media have no Ion values. Bound the retained
                // closures and names across the set independently.
                guard files.count < maximumFiles else { throw CocoaError(.fileReadCorruptFile) }
                indexBytes += Int64(name.utf8.count)
                try DocumentByteLimit.check(byteCount: indexBytes)
                files[name] = { read(range) }
            }
        }

        if try KFXSignature.kind(ofFileAt: url) == .zip {
            switch try KFXPackage.kind(ofArchiveAt: url) {
            case .protected: throw MOBIError.copyProtected
            case .kindleCreate: throw KFXError.kindleCreatePackage
            case .other: throw MOBIError.notAKindleBook
            case .containers: break
            }
            let package = try ODTDocumentReader.Package(at: url, mediaType: nil)
            try KFXPackage.visitContainers(in: url) { path, container in
                try index(container) { range in
                    guard let data = try? package.part(path), range.upperBound <= data.count else { return nil }
                    return data.subdata(in: range)
                }
            }
        } else {
            let neighbours = KFXSidecar.scan(near: url)
            guard !neighbours.isProtected else { throw MOBIError.copyProtected }

            /// Retain a way to read each region, never the container.
            func indexFile(_ part: URL, _ container: KFXContainer) throws {
                guard let file = OwnAudioBytes(path: part.path) else {
                    if part != url { return }
                    throw CocoaError(.fileReadUnknown)
                }
                try index(container, companion: part != url) { range in
                    guard let bytes = try? file.read(at: range.lowerBound, count: range.count) else { return nil }
                    return Data(bytes)
                }
            }
            try indexFile(url, KFXContainer(bytes: [UInt8](DocumentByteLimit.contents(of: url))))
            try KFXParser.visitSidecars(neighbours, visit: indexFile)
        }
        media = links.compactMapValues { files[$0] }
    }

    /// Accept only the references written by the KFX walk.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        source.hasPrefix("kfx:") ? String(source.dropFirst(4)) : nil
    }

    /// A missing resource is counted by the shared lookup.
    package func bytes(atPath path: String) -> Data? { media[path]?() }
}
