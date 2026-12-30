import Foundation
import TextMouthBase

// MARK: - Why a PDF Was Not Written

/// Why the PDF writer wrote no file: the sentence a listener gets, and for
/// the debug log what was found, in English and without any of the book's text.
struct PDFExportError: LocalizedError, LogDescribing, CustomStringConvertible {
    /// What the log says.
    let logDescription: String

    /// The error that the file Core Graphics drew is not of the shape
    /// expected, as `error` found.
    init(_ error: PDFSyntaxError) {
        logDescription = error.description
    }

    /// The error whose log line is `detail`.
    init(detail: String) {
        logDescription = "PDF export: \(detail)" // l10n: no (log text)
    }

    var errorDescription: String? {
        BookExportWording.pdfCouldNotBeWritten
    }

    /// What a test that throws it prints: the library has no reflection metadata.
    var description: String { logDescription }
}

// MARK: - The Keys the Rewriter Reads and Sets

/// The keys of PDF's dictionaries that the rewriter reads and sets, each
/// under a name that says what it is.
enum PDFKey {
    static let previousTable = "Prev" // l10n: no (a PDF key)
    static let tableStream = "XRefStm" // l10n: no (a PDF key)
    static let length = "Length" // l10n: no (a PDF key)
    static let filter = "Filter" // l10n: no (a PDF key)
    static let filterParameters = "DecodeParms" // l10n: no (a PDF key)
    static let catalog = "Root" // l10n: no (a PDF key)
    static let pages = "Pages" // l10n: no (a PDF key)
    static let kids = "Kids" // l10n: no (a PDF key)
    static let type = "Type" // l10n: no (a PDF key)
    static let metadata = "Metadata" // l10n: no (a PDF key)
    static let size = "Size" // l10n: no (a PDF key)
    static let language = "Lang" // l10n: no (a PDF key)
    static let tabOrder = "Tabs" // l10n: no (a PDF key)
    static let contents = "Contents" // l10n: no (a PDF key)
    static let annotations = "Annots" // l10n: no (a PDF key)
    static let structureTree = "StructTreeRoot" // l10n: no (a PDF key)
    static let markInformation = "MarkInfo" // l10n: no (a PDF key)
    static let viewerPreferences = "ViewerPreferences" // l10n: no (a PDF key)
    static let structureParents = "StructParents" // l10n: no (a PDF key)
    static let structureParent = "StructParent" // l10n: no (a PDF key)
    static let flags = "F" // l10n: no (a PDF key)
}

// MARK: - The File Core Graphics Drew

/// The PDF file that Core Graphics drew, read as far as the rewriter needs:
/// where each object is, and the objects that are parsed (the catalog, the
/// pages, their annotations, and the dictionaries of streams).
///
/// Core Graphics writes one cross-reference table at the end, every object in
/// plain syntax, and streams deflated. A file of any other shape (a
/// cross-reference stream, an update appended) is refused.
struct PDFDrawnFile {
    /// The file's bytes, mapped, so a book of thousands of pages takes no
    /// memory of its own.
    let bytes: Data
    /// For each object's number, where its "N G obj" begins; nil for a number
    /// the file holds no object for.
    private(set) var offsets: [Int?]
    /// The trailer's dictionary.
    private(set) var trailer: PDFDictionary
    /// Every object the file holds, in the order of the file: its number, and
    /// the bytes from its "N G obj" to the next object.
    private(set) var objects: [(number: Int, range: Range<Int>)] = []

    /// Reads the cross-reference table and the trailer of the file at `url`.
    /// - Throws: `PDFSyntaxError` for a file of another shape, and what
    ///   mapping the file throws.
    init(contentsOf url: URL) throws {
        bytes = try Data(contentsOf: url, options: .alwaysMapped)
        // "startxref" and the table's place are the file's last lines.
        let tail = bytes.suffix(256)
        guard let keyword = tail.range(of: Data("startxref".utf8), options: .backwards) else { // l10n: no (PDF syntax)
            throw PDFSyntaxError("no startxref") // l10n: no (log text)
        }
        var parser = PDFObjectParser(Array(bytes[keyword.upperBound...]))
        guard let tableOffset = try parser.value().integer, tableOffset > 0, tableOffset < bytes.count else {
            throw PDFSyntaxError("startxref names no place in the file") // l10n: no (log text)
        }

        parser = PDFObjectParser(Array(bytes[tableOffset...]))
        try parser.expect("xref") // l10n: no (PDF syntax)
        var offsets: [Int?] = []
        var trailer: PDFDictionary?
        while trailer == nil {
            parser.skipWhiteSpace()
            let word = parser.regularToken()
            if word == "trailer" { // l10n: no (PDF syntax)
                trailer = try parser.value().dictionary
                break
            }
            // A subsection: the first object's number, how many, and a line for each.
            parser.skipWhiteSpace()
            guard let first = Int(word), let count = Int(parser.regularToken()), first >= 0, count >= 0,
                  count <= bytes.count / 18 else {
                throw PDFSyntaxError("a cross-reference subsection has no numbers") // l10n: no (log text)
            }
            if offsets.count < first + count {
                offsets += [Int?](repeating: nil, count: first + count - offsets.count)
            }
            for number in first..<(first + count) {
                parser.skipWhiteSpace()
                let offset = Int(parser.regularToken())
                parser.skipWhiteSpace()
                _ = parser.regularToken()
                parser.skipWhiteSpace()
                let kind = parser.regularToken()
                guard let offset, kind == "n" || kind == "f" else {
                    throw PDFSyntaxError("a cross-reference line is not one") // l10n: no (log text)
                }
                // Core Graphics names objects it never wrote as in use at 0.
                offsets[number] = kind == "n" && offset > 0 && offset < tableOffset ? offset : nil
            }
        }
        guard let trailer, trailer[PDFKey.previousTable] == nil, trailer[PDFKey.tableStream] == nil else {
            throw PDFSyntaxError("the file has more than one cross-reference table") // l10n: no (log text)
        }
        self.offsets = offsets
        self.trailer = trailer

        // Each object runs to where the next begins; the last, to the table.
        let ordered = offsets.enumerated().compactMap { number, offset in offset.map { (number: number, offset: $0) } }
            .sortedStably { $0.offset < $1.offset }
        for (place, object) in ordered.enumerated() {
            let end = place + 1 < ordered.count ? ordered[place + 1].offset : tableOffset
            objects.append((object.number, object.offset..<end))
        }
    }

    /// The object `number`: its value, and for a stream where its data is.
    /// - Throws: `PDFSyntaxError` when the file holds no such object, or it
    ///   does not parse.
    func object(_ number: Int) throws -> (value: PDFValue, stream: Range<Int>?) {
        guard offsets.indices.contains(number), let offset = offsets[number] else {
            throw PDFSyntaxError("object \(number) is not in the file") // l10n: no (log text)
        }
        // A dictionary is short, and a stream's dictionary comes before its
        // data: parse from a window that grows until the value fits.
        var window = 4096
        while true {
            let end = min(offset + window, bytes.count)
            var parser = PDFObjectParser(Array(bytes[offset..<end]))
            do {
                guard try parser.value().integer == number else { throw PDFSyntaxError("object \(number) is elsewhere") } // l10n: no (log text)
                _ = try parser.value()
                try parser.expect("obj") // l10n: no (PDF syntax)
                let value = try parser.value()
                parser.skipWhiteSpace()
                let afterValue = parser.position
                guard parser.regularToken() == "stream" else { return (value, nil) } // l10n: no (PDF syntax)
                // The data begins after the end of the keyword's line.
                var start = parser.position
                if start < parser.bytes.count, parser.bytes[start] == 0x0D { start += 1 }
                if start < parser.bytes.count, parser.bytes[start] == 0x0A { start += 1 }
                guard afterValue < start, let dictionary = value.dictionary, let length = try self.length(of: dictionary),
                      length >= 0, offset + start + length <= bytes.count else {
                    throw PDFSyntaxError("a stream has no length") // l10n: no (log text)
                }
                return (value, (offset + start)..<(offset + start + length))
            } catch let error as PDFSyntaxError {
                // The value may only have been cut off by the window.
                guard end < bytes.count, window < 1 << 24 else { throw error }
                window *= 8
            }
        }
    }

    /// The length a stream's `dictionary` gives, which may be an object of its own.
    private func length(of dictionary: PDFDictionary) throws -> Int? {
        if let number = dictionary[PDFKey.length]?.referencedObject {
            return try object(number).value.integer
        }
        return dictionary[PDFKey.length]?.integer
    }

    /// The dictionary that the object `number` is.
    /// - Throws: `PDFSyntaxError` when it is none.
    func dictionary(_ number: Int) throws -> PDFDictionary {
        guard let dictionary = try object(number).value.dictionary else {
            throw PDFSyntaxError("object \(number) is no dictionary") // l10n: no (log text)
        }
        return dictionary
    }

    /// The data of the stream `stream` of the dictionary `dictionary`, as
    /// drawn: inflated when it is deflated.
    /// - Throws: `PDFSyntaxError` for a filter other than Flate.
    func data(of stream: Range<Int>, in dictionary: PDFDictionary) throws -> [UInt8] {
        let stored = Array(bytes[stream])
        switch dictionary[PDFKey.filter] {
        case nil:
            return stored
        case .name("FlateDecode")?, .array([.name("FlateDecode")])?: // l10n: no (PDF syntax)
            return try PDFSyntax.inflate(stored)
        default:
            throw PDFSyntaxError("a stream has a filter other than Flate") // l10n: no (log text)
        }
    }

    /// The numbers of the page objects under the page tree node `node`, in
    /// the order of the pages.
    /// - Throws: `PDFSyntaxError` for a tree that is none, or deeper than any
    ///   Core Graphics writes.
    func pageObjects(under node: Int, depth: Int = 16) throws -> [Int] {
        guard depth > 0 else { throw PDFSyntaxError("the page tree is too deep") } // l10n: no (log text)
        let dictionary = try dictionary(node)
        if dictionary[PDFKey.type] == .name("Page") { return [node] } // l10n: no (PDF syntax)
        guard let kids = dictionary[PDFKey.kids]?.array else { throw PDFSyntaxError("a page tree node has no kids") } // l10n: no (log text)
        var pages: [Int] = []
        for kid in kids {
            guard let number = kid.referencedObject else { throw PDFSyntaxError("a page tree's kid is no reference") } // l10n: no (log text)
            pages += try pageObjects(under: number, depth: depth - 1)
        }
        return pages
    }

    /// Whether the object at `range` is one of the structure elements, or
    /// the structure tree's root, that Core Graphics wrote: they are left out
    /// of the rewritten file, which has TextMouth's own. An object that is
    /// one and is not recognized stays in the file unused, and harms nothing.
    func isDrawnStructure(_ range: Range<Int>) -> Bool {
        let start = bytes[range.lowerBound..<min(range.lowerBound + 96, range.upperBound)]
        return start.range(of: Data("/Type /StructElem".utf8)) != nil // l10n: no (PDF syntax)
            || start.range(of: Data("/Type /StructTreeRoot".utf8)) != nil // l10n: no (PDF syntax)
    }
}

// MARK: - The File Written

/// Writes a file a buffer at a time, counting the bytes, so the rewriter knows
/// where each object begins.
struct PDFOutput {
    /// The file written to.
    private let handle: FileHandle
    /// The bytes not yet written.
    private var buffer = Data()
    /// How many bytes were given so far: where the next will stand.
    private(set) var offset = 0

    /// How many bytes are gathered before they are written.
    private static let bufferSize = 1 << 16

    /// An output into the new file at `url`, where nothing may be yet.
    /// - Throws: what creating the file throws, a file already there included.
    init(creating url: URL) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        try self.init(to: FileHandle(forWritingTo: url))
    }

    /// An output into the file that `handle` writes to.
    init(to handle: FileHandle) {
        self.handle = handle
    }

    /// Adds `data` to the file.
    mutating func write(_ data: some DataProtocol) throws {
        buffer.append(contentsOf: data)
        offset += data.count
        if buffer.count >= Self.bufferSize { try flush() }
    }

    /// Adds `text`, which is PDF syntax: every character one byte.
    mutating func write(_ text: String) throws {
        try write(PDFSyntax.bytes(text))
    }

    /// Writes what is gathered.
    mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Writes what is gathered and closes the file.
    mutating func close() throws {
        try flush()
        try handle.close()
    }
}

// MARK: - The Rewriter

/// Makes the PDF that Core Graphics drew a tagged one (FMT49).
///
/// Core Graphics can tag a PDF itself, with either of two sets of calls.
/// `Scripts/agents/probes/pdf-tags-probe.m` draws the same pages with both and
/// prints what a reader gets; run it again on a later system. On macOS 27.2.1:
///
/// - `CGPDFContextBeginTag`, all that macOS 14 and iOS 26 have, loses the words
///   beside a link in their paragraph and those after a page's end, names a
///   parent tree that is not in the file, ties no link to its words, and can
///   call nothing an artifact.
/// - `CGPDFStructureElement`, new in macOS 27 and iOS 27, does all that right,
///   and writes a picture's description under a key that no reader knows.
/// - Neither says which cells a header cell heads, how a list is numbered, or
///   what a link's annotation is, and neither gives the document its language,
///   its tab order, or its title in the window's title bar.
///
/// So TextMouth records the structure itself while it draws (`PDFStructure`)
/// and writes the file once more:
///
/// - every object Core Graphics wrote is copied as it is, but for its own
///   structure elements, which are left out;
/// - the catalog gets the book's language, the structure tree's root, and the
///   request to show the title rather than the file's name;
/// - each page gets its key in the parent tree and the tab order of the
///   structure; each link annotation its key and its words;
/// - each page's content has its marks numbered from 0 within the page, named
///   for their element, and those that are artifacts made artifacts;
/// - the structure's elements and the parent tree are added, and a new
///   cross-reference table.
///
/// Nothing is held whole but the table of objects and the structure: pages
/// are read and written one at a time.
enum PDFFileRewriter {
    /// What the catalog says of the document.
    struct Details {
        /// The book's language tag, or nil when it is not known.
        var language: String?
    }

    /// How many entries one leaf of the parent tree holds.
    private static let parentTreeLeafSize = 64

    /// Writes the file at `drawn` with `structure` as a new file at `url`.
    /// - Throws: `PDFExportError` when the drawn file is not of the shape
    ///   expected or does not match the structure; `CancellationError` when
    ///   stopped; and what reading and writing the files throws.
    static func rewrite(
        _ drawn: URL,
        structure: PDFStructure,
        details: Details,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        do {
            try rewriteChecked(drawn, structure: structure, details: details, to: url, cancellation: cancellation)
        } catch let error as PDFSyntaxError {
            throw PDFExportError(error)
        }
    }

    /// `rewrite(_:structure:details:to:cancellation:)`, throwing the syntax's own errors.
    private static func rewriteChecked(
        _ drawnURL: URL,
        structure: PDFStructure,
        details: Details,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        let drawn = try PDFDrawnFile(contentsOf: drawnURL)
        guard let catalogNumber = drawn.trailer[PDFKey.catalog]?.referencedObject else {
            throw PDFSyntaxError("the trailer names no catalog") // l10n: no (log text)
        }
        let catalog = try drawn.dictionary(catalogNumber)
        guard let pageTree = catalog[PDFKey.pages]?.referencedObject else {
            throw PDFSyntaxError("the catalog names no pages") // l10n: no (log text)
        }
        let pageObjects = try drawn.pageObjects(under: pageTree)
        guard pageObjects.count == structure.pages.count else {
            throw PDFSyntaxError("the file has \(pageObjects.count) pages, and \(structure.pages.count) were drawn") // l10n: no (log text)
        }

        // What each object that is rewritten is: a page, a page's content, or
        // a link's annotation.
        var pageIndexes: [Int: Int] = [:]
        var contentPages: [Int: Int] = [:]
        var annotationPlaces: [Int: (page: Int, annotation: Int)] = [:]
        var annotationObjects: [[Int]] = []
        for (index, number) in pageObjects.enumerated() {
            try cancellation.checkCancelled()
            let page = try drawn.dictionary(number)
            pageIndexes[number] = index
            contentPages[try contentObject(of: page)] = index
            let annotations = try self.annotationObjects(of: page, in: drawn)
            guard annotations.count == structure.pages[index].annotations.count else {
                throw PDFSyntaxError("a page has \(annotations.count) annotations, and \(structure.pages[index].annotations.count) were made") // l10n: no (log text)
            }
            for (place, annotation) in annotations.enumerated() {
                annotationPlaces[annotation] = (index, place)
            }
            annotationObjects.append(annotations)
        }
        let metadataNumber = catalog[PDFKey.metadata]?.referencedObject
        let annotationKeys = structure.annotationKeys()

        // The new objects follow the drawn file's: the elements, the
        // structure tree's root, and the parent tree.
        let firstElement = max(drawn.offsets.count, drawn.trailer[PDFKey.size]?.integer ?? 0)

        // The file is made only now, and removed again when the writing fails,
        // so a file that was there before is never taken for this one's.
        var output = try PDFOutput(creating: url)
        do {
            try write(
                Plan(
                    drawn: drawn, structure: structure, details: details, catalogNumber: catalogNumber, catalog: catalog,
                    pageObjects: pageObjects, pageIndexes: pageIndexes, contentPages: contentPages,
                    annotationPlaces: annotationPlaces, annotationObjects: annotationObjects,
                    annotationKeys: annotationKeys, metadataNumber: metadataNumber, firstElement: firstElement
                ),
                to: &output, cancellation: cancellation
            )
            try output.close()
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// What the rewriter found in the drawn file before it writes the new one.
    private struct Plan {
        /// The drawn file.
        let drawn: PDFDrawnFile
        /// The structure to write into it.
        let structure: PDFStructure
        /// What the catalog says of the document.
        let details: Details
        /// The catalog's number, and the catalog as drawn.
        let catalogNumber: Int
        let catalog: PDFDictionary
        /// The number of each page's object, in the order of the pages.
        let pageObjects: [Int]
        /// The index of the page that an object is, by the object's number.
        let pageIndexes: [Int: Int]
        /// The index of the page whose content an object is.
        let contentPages: [Int: Int]
        /// The page and the place on it of the link annotation an object is.
        let annotationPlaces: [Int: (page: Int, annotation: Int)]
        /// For each page, the numbers of its link annotations' objects.
        let annotationObjects: [[Int]]
        /// For each page, its link annotations' keys in the parent tree.
        let annotationKeys: [[Int]]
        /// The number of the metadata's object, if the catalog names one.
        let metadataNumber: Int?
        /// The number of the first new object: the structure's first element.
        let firstElement: Int
    }

    /// Writes the new file to `output` as `plan` says: the drawn file's
    /// objects, changed where the structure asks, then the structure.
    private static func write(_ plan: Plan, to output: inout PDFOutput, cancellation: BookExportCancellation) throws {
        let (drawn, structure, firstElement) = (plan.drawn, plan.structure, plan.firstElement)
        let root = firstElement + structure.elements.count
        let parentTree = root + 1
        var catalog = plan.catalog
        var newOffsets = [Int?](repeating: nil, count: firstElement)
        // The second line's bytes above 127 say the file is not text.
        try output.write([UInt8]("%PDF-1.7\n%".utf8) + [0xE2, 0xE3, 0xCF, 0xD3, 0x0A]) // l10n: no (PDF syntax)

        /// Writes the object `number`, whose value is `body`.
        func writeObject(_ number: Int, _ body: String) throws {
            newOffsets[number] = output.offset
            try output.write("\(number) 0 obj\n\(body)\nendobj\n") // l10n: no (PDF syntax)
        }
        /// Writes the stream object `number` of `dictionary`, holding `data`.
        func writeStream(_ number: Int, _ dictionary: PDFDictionary, _ data: [UInt8]) throws {
            var dictionary = dictionary
            dictionary[PDFKey.length] = .number(String(data.count))
            newOffsets[number] = output.offset
            try output.write("\(number) 0 obj\n\(dictionary.serialized)\nstream\n") // l10n: no (PDF syntax)
            try output.write(data)
            try output.write("\nendstream\nendobj\n") // l10n: no (PDF syntax)
        }

        for (place, object) in drawn.objects.enumerated() {
            if place % 256 == 0 { try cancellation.checkCancelled() }
            let number = object.number
            if number == plan.catalogNumber {
                catalog[PDFKey.structureTree] = .reference(number: root, generation: 0)
                catalog[PDFKey.markInformation] = .dictionary(PDFDictionary(key: "Marked", .boolean(true))) // l10n: no (PDF syntax)
                catalog[PDFKey.viewerPreferences] = .dictionary(PDFDictionary(key: "DisplayDocTitle", .boolean(true))) // l10n: no (PDF syntax)
                if let language = plan.details.language {
                    catalog[PDFKey.language] = .string(PDFSyntax.bytes(PDFSyntax.textString(language)))
                }
                try writeObject(number, catalog.serialized)
            } else if let index = plan.pageIndexes[number] {
                var page = try drawn.dictionary(number)
                page[PDFKey.structureParents] = .number(String(index))
                page[PDFKey.tabOrder] = .name("S")
                try writeObject(number, page.serialized)
            } else if let index = plan.contentPages[number] {
                let (value, stream) = try drawn.object(number)
                guard var dictionary = value.dictionary, let stream else {
                    throw PDFSyntaxError("a page's content is no stream") // l10n: no (log text)
                }
                let content = try marked(drawn.data(of: stream, in: dictionary), page: index, of: structure)
                dictionary[PDFKey.filter] = .name("FlateDecode") // l10n: no (PDF syntax)
                dictionary[PDFKey.filterParameters] = nil
                try writeStream(number, dictionary, try PDFSyntax.deflate(content))
            } else if let (page, place) = plan.annotationPlaces[number] {
                var annotation = try drawn.dictionary(number)
                annotation[PDFKey.structureParent] = .number(String(plan.annotationKeys[page][place]))
                annotation[PDFKey.contents] = .string(PDFSyntax.bytes(PDFSyntax.textString(structure.pages[page].annotations[place].contents)))
                // Printed with its page, as PDF/A asks of every annotation.
                annotation[PDFKey.flags] = .number("4")
                try writeObject(number, annotation.serialized)
            } else if number == plan.metadataNumber {
                // The metadata is kept as plain XML, which any tool finds.
                let (value, stream) = try drawn.object(number)
                guard var dictionary = value.dictionary, let stream else {
                    throw PDFSyntaxError("the metadata is no stream") // l10n: no (log text)
                }
                let metadata = try drawn.data(of: stream, in: dictionary)
                dictionary[PDFKey.filter] = nil
                dictionary[PDFKey.filterParameters] = nil
                try writeStream(number, dictionary, metadata)
            } else if !drawn.isDrawnStructure(object.range) {
                newOffsets[number] = output.offset
                try output.write(drawn.bytes[object.range])
            }
        }

        // The structure: an object for each element, then the root.
        newOffsets += [Int?](repeating: nil, count: structure.elements.count + 2)
        for index in structure.elements.indices {
            if index % 1024 == 0 { try cancellation.checkCancelled() }
            try writeObject(firstElement + index, structure.serializedElement(
                index, firstObject: firstElement, root: root, pageObjects: plan.pageObjects, annotationObjects: plan.annotationObjects
            ))
        }
        let keyCount = structure.pages.count + plan.annotationKeys.reduce(0) { $0 + $1.count }
        try writeObject(
            root,
            "<< /Type /StructTreeRoot /K [ \(firstElement + PDFStructure.document) 0 R ] /ParentTree \(parentTree) 0 R" // l10n: no (PDF syntax)
                + " /ParentTreeNextKey \(keyCount) >>" // l10n: no (PDF syntax)
        )

        // The parent tree: leaves of a few entries each under one root.
        var leaves: [(first: Int, last: Int, entries: String)] = []
        structure.forEachParentTreeEntry(firstObject: firstElement) { key, value in
            if let last = leaves.indices.last, leaves[last].last - leaves[last].first + 1 < parentTreeLeafSize {
                leaves[last].last = key
                leaves[last].entries += " \(key) \(value)"
            } else {
                leaves.append((key, key, "\(key) \(value)"))
            }
        }
        newOffsets += [Int?](repeating: nil, count: leaves.count)
        let leafNumbers = leaves.indices.map { parentTree + 1 + $0 }
        try writeObject(parentTree, "<< /Kids [ \(leafNumbers.map { "\($0) 0 R" }.joined(separator: " ")) ] >>") // l10n: no (PDF syntax)
        for (leaf, number) in zip(leaves, leafNumbers) {
            try writeObject(number, "<< /Limits [ \(leaf.first) \(leaf.last) ] /Nums [ \(leaf.entries) ] >>") // l10n: no (PDF syntax)
        }

        try cancellation.checkCancelled()
        try writeTable(of: newOffsets, trailer: drawn.trailer, to: &output)
    }

    /// The number of the object that is the content stream of `page`.
    /// - Throws: `PDFSyntaxError` for a page with no content or more than one stream.
    private static func contentObject(of page: PDFDictionary) throws -> Int {
        if let number = page[PDFKey.contents]?.referencedObject { return number }
        if let streams = page[PDFKey.contents]?.array, streams.count == 1, let number = streams[0].referencedObject { return number }
        throw PDFSyntaxError("a page's content is not one stream") // l10n: no (log text)
    }

    /// The numbers of the annotation objects of `page`, in order: none for a
    /// page without any.
    /// - Throws: `PDFSyntaxError` for annotations that are not objects of their own.
    private static func annotationObjects(of page: PDFDictionary, in drawn: PDFDrawnFile) throws -> [Int] {
        var listed = page[PDFKey.annotations]
        if let number = listed?.referencedObject { listed = try drawn.object(number).value }
        guard let listed else { return [] }
        guard let annotations = listed.array else { throw PDFSyntaxError("a page's annotations are no array") } // l10n: no (log text)
        return try annotations.map { annotation in
            guard let number = annotation.referencedObject else {
                throw PDFSyntaxError("an annotation is no object of its own") // l10n: no (log text)
            }
            return number
        }
    }

    /// `content`, the content stream of the page `page`, with each of its
    /// marked-content sequences as `structure` recorded it: an artifact, or
    /// real content named for its element and numbered among the page's
    /// content from 0.
    /// - Throws: `PDFSyntaxError` when the content holds another number of
    ///   sequences than were recorded.
    private static func marked(_ content: [UInt8], page: Int, of structure: PDFStructure) throws -> [UInt8] {
        let record = structure.pages[page]
        let openings = try PDFSyntax.markedContentOpenings(in: content)
        guard openings.count == record.marksAreArtifacts.count else {
            throw PDFSyntaxError("a page has \(openings.count) marked sequences, and \(record.marksAreArtifacts.count) were drawn") // l10n: no (log text)
        }
        var marked: [UInt8] = []
        marked.reserveCapacity(content.count + openings.count * 8)
        var copied = 0
        var mark = 0
        for (opening, isArtifact) in zip(openings, record.marksAreArtifacts) {
            marked += content[copied..<opening.lowerBound]
            if isArtifact {
                marked += Array("/Artifact BMC".utf8) // l10n: no (PDF syntax)
            } else {
                let role = structure.elements[record.contentOwners[mark]].role.rawValue
                marked += Array("/\(role) << /MCID \(mark) >> BDC".utf8) // l10n: no (PDF syntax)
                mark += 1
            }
            copied = opening.upperBound
        }
        marked += content[copied...]
        return marked
    }

    /// Writes the cross-reference table for the objects at `offsets` (nil for
    /// a number with no object, which is free), the trailer, made from the
    /// drawn file's `trailer`, and the end of the file.
    private static func writeTable(of offsets: [Int?], trailer: PDFDictionary, to output: inout PDFOutput) throws {
        let tableOffset = output.offset
        // The free objects name each other in a chain that begins and ends at object 0.
        let free = offsets.indices.filter { $0 > 0 && offsets[$0] == nil }
        var nextFree: [Int: Int] = [:]
        for (place, number) in free.enumerated() {
            nextFree[number] = place + 1 < free.count ? free[place + 1] : 0
        }
        var table = "xref\n0 \(offsets.count)\n" // l10n: no (PDF syntax)
        table += String(format: "%010d 65535 f \n", free.first ?? 0) // l10n: no (PDF syntax)
        try output.write(table)
        for number in offsets.indices.dropFirst() {
            if let offset = offsets[number] {
                try output.write(String(format: "%010d 00000 n \n", offset)) // l10n: no (PDF syntax)
            } else {
                try output.write(String(format: "%010d 00001 f \n", nextFree[number] ?? 0)) // l10n: no (PDF syntax)
            }
        }
        var trailer = trailer
        trailer[PDFKey.size] = .number(String(offsets.count))
        try output.write("trailer\n\(trailer.serialized)\nstartxref\n\(tableOffset)\n%%EOF\n") // l10n: no (PDF syntax)
    }
}
