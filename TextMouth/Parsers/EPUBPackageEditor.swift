import Foundation
import TextMouthBase

// MARK: - Editing a Package Document in Place (FR90)
//
// Book Settings' "Also write to the library's copy of the EPUB file" puts the
// title, author, publisher, and date a person typed into the book's package
// document (its OPF file). A package document carries namespaces, prefixes,
// comments, entities, attribute order, and its own spacing, and other
// reading apps depend on them, so nothing here writes a tree back out. The
// document's own bytes are kept, and only the values that changed are cut
// out and replaced:
//
// 1. The tree reader (`EPUBParser.readingXML`) decides what changes, with
//    the rules reading uses: which `dc:creator` names the author, and so on
//    (`EPUBPackageEditor.plan`).
// 2. A scanner of this file's own (`PackageMarkup`) finds where each element
//    starts and ends in the bytes. It reads markup only, never values.
// 3. Each change is one splice of the bytes (`EPUBPackageEditor.splices`).
// 4. The result is read again by the tree reader, and every changed value
//    must read back as it was written, or nothing is written at all.
//
// The iPhone has no other way to write a package: iOS's Foundation has no
// `XMLDocument`, and the portable tree (`PortableXML.swift`) only reads.

// MARK: - The Markup of a Package Document

/// Where every element of an XML document starts and ends in its bytes.
///
/// The scanner reads the markup alone: tags, comments, CDATA sections,
/// processing instructions, and a document type declaration. It never
/// decodes a value, so it works on any encoding whose markup characters are
/// ASCII bytes (UTF-8, ISO Latin 1, Windows-1252); a UTF-16 document, which
/// TextMouth's EPUB reader does not read either, is refused as not
/// well-formed.
struct PackageMarkup {
    /// One element, by its place in the bytes.
    struct Element {
        /// Its name as written, such as `dc:title`.
        let qualifiedName: [UInt8]
        /// The element holding it, as an index into `elements`, or nil for
        /// the root.
        let parent: Int?
        /// The offset of its start tag's `<`.
        let start: Int
        /// The offset just past its start tag's `>`.
        let startTagEnd: Int
        /// Whether it is an empty-element tag, such as `<dc:date/>`.
        let isEmptyTag: Bool
        /// The offset of its end tag's `<`: its content is
        /// `startTagEnd..<contentEnd`. An empty-element tag has none, and
        /// this is `startTagEnd`.
        var contentEnd: Int
        /// Its attributes, in order, each with the offsets of its value,
        /// between the quotes.
        let attributes: [(name: String, value: Range<Int>)]

        /// Its name without a prefix, as the tree reader's `localName`.
        var localName: String {
            let name = qualifiedName.firstIndex(of: Ascii.colon).map { qualifiedName[($0 + 1)...] } ?? qualifiedName[...]
            return String(decoding: name, as: UTF8.self)
        }
    }

    /// The ASCII bytes the scanner names.
    enum Ascii {
        static let tab = UInt8(ascii: "\t")
        static let lineFeed = UInt8(ascii: "\n")
        static let carriageReturn = UInt8(ascii: "\r")
        static let space = UInt8(ascii: " ")
        static let less = UInt8(ascii: "<")
        static let greater = UInt8(ascii: ">")
        static let slash = UInt8(ascii: "/")
        static let equals = UInt8(ascii: "=")
        static let colon = UInt8(ascii: ":")
        static let quote = UInt8(ascii: "\"")
        static let apostrophe = UInt8(ascii: "'")
        static let openBracket = UInt8(ascii: "[")
        static let closeBracket = UInt8(ascii: "]")

        /// Whether `byte` is one of XML's four white-space characters.
        static func isSpace(_ byte: UInt8) -> Bool {
            byte == space || byte == tab || byte == lineFeed || byte == carriageReturn
        }
    }

    /// The document's bytes.
    let bytes: [UInt8]
    /// Every element, in document order (the order of their start tags).
    private(set) var elements: [Element] = []

    /// Scans `bytes`.
    /// - Throws: `EPUBParserError.writeFailed` when the markup is not
    ///   well-formed: a tag, comment, or section that never ends, or an end
    ///   tag that closes no open element.
    init(_ bytes: [UInt8]) throws {
        self.bytes = bytes
        // The elements whose end tags are still to come, innermost last.
        var open: [Int] = []
        var offset = 0
        while let tagStart = bytes[offset...].firstIndex(of: Ascii.less) {
            if starts(with: "<!--", at: tagStart) {
                offset = try end(of: "-->", from: tagStart + 4)
            } else if starts(with: "<![CDATA[", at: tagStart) {
                offset = try end(of: "]]>", from: tagStart + 9)
            } else if starts(with: "<?", at: tagStart) {
                offset = try end(of: "?>", from: tagStart + 2)
            } else if starts(with: "<!", at: tagStart) {
                offset = try endOfDeclaration(from: tagStart + 2)
            } else if starts(with: "</", at: tagStart) {
                offset = try closeElement(at: tagStart, open: &open)
            } else {
                offset = try openElement(at: tagStart, open: &open)
            }
        }
        guard open.isEmpty else { throw Self.notWellFormed }
    }

    /// The elements whose local name is `name`, in document order, each with
    /// its index into `elements`: the same elements, in the same order, as
    /// the tree reader's `XMLElementIndex.elements(named:)`.
    func elements(named name: String) -> [(index: Int, element: Element)] {
        elements.enumerated().filter { $0.element.localName == name }.map { (index: $0.offset, element: $0.element) }
    }

    /// The namespaces in force inside the element at `index`, by prefix: its
    /// own declarations over those of each element around it.
    func namespacesInScope(ofElementAt index: Int) -> [String: String] {
        var scope: [String: String] = [:]
        var current: Int? = index
        while let here = current {
            for (name, value) in elements[here].attributes where name == "xmlns" || name.hasPrefix("xmlns:") {
                // An inner declaration is met first and is kept.
                let prefix = String(name.dropFirst(6))
                guard scope[prefix] == nil else { continue }
                scope[prefix] = String(decoding: bytes[value], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            current = elements[here].parent
        }
        return scope
    }

    // MARK: Scanning

    /// What a document whose markup cannot be followed is refused with.
    private static var notWellFormed: EPUBParserError {
        .writeFailed("The package document is not well-formed XML") // l10n: no (a parser's damage reason)
    }

    /// Whether the ASCII text `text` is at `offset`.
    private func starts(with text: StaticString, at offset: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard offset + count <= bytes.count else { return false }
        return text.withUTF8Buffer { bytes[offset..<(offset + count)].elementsEqual($0) }
    }

    /// The offset just past the next `terminator` at or after `offset`.
    private func end(of terminator: StaticString, from offset: Int) throws -> Int {
        let last = bytes.count - terminator.utf8CodeUnitCount
        var index = offset
        while index <= last {
            if starts(with: terminator, at: index) { return index + terminator.utf8CodeUnitCount }
            index += 1
        }
        throw Self.notWellFormed
    }

    /// The offset just past the `>` that ends a declaration (`<!DOCTYPE …>`)
    /// whose text starts at `offset`. A `>` inside a quoted literal or the
    /// square brackets of an internal subset does not end it.
    private func endOfDeclaration(from offset: Int) throws -> Int {
        var depth = 0
        var index = offset
        while index < bytes.count {
            let byte = bytes[index]
            if byte == Ascii.quote || byte == Ascii.apostrophe {
                guard let close = bytes[(index + 1)...].firstIndex(of: byte) else { break }
                index = close
            } else if byte == Ascii.openBracket {
                depth += 1
            } else if byte == Ascii.closeBracket {
                depth -= 1
            } else if byte == Ascii.greater, depth <= 0 {
                return index + 1
            }
            index += 1
        }
        throw Self.notWellFormed
    }

    /// The offset of the first byte at or after `offset` that is not white
    /// space, or the end of the bytes.
    private func skippingSpace(from offset: Int) -> Int {
        bytes[offset...].firstIndex { !Ascii.isSpace($0) } ?? bytes.count
    }

    /// The offset of the first byte at or after `offset` that ends a name:
    /// white space, `/`, `>`, or `=`.
    private func endOfName(from offset: Int) -> Int {
        bytes[offset...].firstIndex {
            Ascii.isSpace($0) || $0 == Ascii.slash || $0 == Ascii.greater || $0 == Ascii.equals
        } ?? bytes.count
    }

    /// Reads the end tag at `tagStart`, which closes the innermost open
    /// element, and returns the offset just past it.
    private mutating func closeElement(at tagStart: Int, open: inout [Int]) throws -> Int {
        let nameEnd = endOfName(from: tagStart + 2)
        let tagEnd = skippingSpace(from: nameEnd)
        guard tagEnd < bytes.count, bytes[tagEnd] == Ascii.greater,
              let closed = open.popLast(),
              elements[closed].qualifiedName.elementsEqual(bytes[(tagStart + 2)..<nameEnd]) else {
            throw Self.notWellFormed
        }
        elements[closed].contentEnd = tagStart
        return tagEnd + 1
    }

    /// Reads the start tag at `tagStart`, records its element, and returns
    /// the offset just past the tag.
    private mutating func openElement(at tagStart: Int, open: inout [Int]) throws -> Int {
        let nameEnd = endOfName(from: tagStart + 1)
        guard nameEnd > tagStart + 1 else { throw Self.notWellFormed }
        var attributes: [(name: String, value: Range<Int>)] = []
        var index = nameEnd
        while true {
            index = skippingSpace(from: index)
            guard index < bytes.count else { throw Self.notWellFormed }
            if bytes[index] == Ascii.greater || bytes[index] == Ascii.slash { break }
            // An attribute: its name, `=`, and its quoted value.
            let attributeEnd = endOfName(from: index)
            let equals = skippingSpace(from: attributeEnd)
            guard attributeEnd > index, equals < bytes.count, bytes[equals] == Ascii.equals else { throw Self.notWellFormed }
            let quote = skippingSpace(from: equals + 1)
            guard quote < bytes.count, bytes[quote] == Ascii.quote || bytes[quote] == Ascii.apostrophe,
                  let close = bytes[(quote + 1)...].firstIndex(of: bytes[quote]) else {
                throw Self.notWellFormed
            }
            attributes.append((String(decoding: bytes[index..<attributeEnd], as: UTF8.self), (quote + 1)..<close))
            index = close + 1
        }
        let isEmptyTag = bytes[index] == Ascii.slash
        if isEmptyTag { index += 1 }
        guard index < bytes.count, bytes[index] == Ascii.greater else { throw Self.notWellFormed }
        let tagEnd = index + 1
        elements.append(Element(
            qualifiedName: Array(bytes[(tagStart + 1)..<nameEnd]),
            parent: open.last,
            start: tagStart,
            startTagEnd: tagEnd,
            isEmptyTag: isEmptyTag,
            contentEnd: tagEnd,
            attributes: attributes
        ))
        if !isEmptyTag { open.append(elements.count - 1) }
        return tagEnd
    }
}

// MARK: - The Editor

/// Puts edited metadata into a package document's own bytes (see the top of
/// this file).
package enum EPUBPackageEditor {
    /// The namespace of the Dublin Core elements (`dc:title`, `dc:creator`,
    /// `dc:publisher`, `dc:date`).
    static let dublinCore = "http://purl.org/dc/elements/1.1/"

    /// One change to the package document.
    struct Change: Equatable {
        /// The local name of the element that takes the value, such as
        /// `creator`.
        let name: String
        /// Which element of that name takes it, counted from 0 in document
        /// order, or nil for a new element at the end of the metadata.
        let ordinal: Int?
        /// The value, as a person typed it.
        let value: String
    }

    /// The package document `package` with `metadata`'s title, author,
    /// publisher, publication date, and, when it says one, series
    /// (`EPUBParser.seriesEdits`) in it, and every other byte as it
    /// was. A value the document already reads as, apart from the white
    /// space around it, is left exactly as written, so a save that changed
    /// nothing returns `document` itself.
    ///
    /// The rules are the Mac's (`EPUBParser.updateOPFMetadata`): the title
    /// goes into the first `title` element; the author into the credit
    /// that named the first author, or a new creator when none did.
    /// A cleared author leaves no other author to take its place. The publisher
    /// and the date into the first element of their name, or a new one when
    /// there is none and the value is not empty. A new element goes at the
    /// end of the `metadata` element, on a line of its own, indented as the
    /// element before it.
    ///
    /// Both writers change the author only when the package reads as another, so a save
    /// that changed nothing changes nothing: an author the package names in
    /// a `dcterms:creator` meta or a contributor stays where it is, and a
    /// package that names no one is not given the placeholder.
    ///
    /// - Parameters:
    ///   - document: The package document's bytes, as its archive holds them.
    ///   - file: Its path inside the book, which a refusal names.
    ///   - metadata: The metadata to write.
    /// - Throws: What reading the document throws, or
    ///   `EPUBParserError.writeFailed` when its markup cannot be followed or
    ///   the result does not read back as written.
    package static func edited(_ document: Data, file: String, taking metadata: EPUBMetadata) throws -> Data {
        let document = try editingDetails(document, file: file, taking: metadata)
        let text = TextFileDecoder.markupText(document)
        let (changes, series) = try EPUBParser.readingXML(text, file: file) { tree in
            (try plan(for: metadata, in: tree),
             metadata.seriesToWrite.map { EPUBParser.seriesEdits(for: $0, in: XMLElementIndex(tree)) } ?? [])
        }
        guard !changes.isEmpty || !series.isEmpty else { return document }

        let markup = try PackageMarkup(Array(document))
        let writing = TextWriting(keepsUnicode: declaresUTF8(markup.bytes) && String(data: document, encoding: .utf8) != nil)
        let (spliced, written) = try splices(for: changes, series: series, in: markup, writing: writing)
        guard !spliced.isEmpty else { return document }
        let result = Data(apply(spliced, to: markup.bytes))

        // Nothing is written unless the tree reader finds every value where
        // it was put, reading as it was meant to.
        let resultText = TextFileDecoder.markupText(result)
        let readsBack = try EPUBParser.readingXML(resultText, file: file) { document in
            let index = XMLElementIndex(document)
            if let wanted = metadata.seriesToWrite, !series.isEmpty, !EPUBParser.packageNames(wanted, in: index) { return false }
            // Series removal can renumber the meta elements. Compare the
            // credits by their new ordinals after excluding removed metas.
            let removedMetas = series.compactMap { edit -> Int? in
                if case .remove(let place) = edit, place.name == "meta" { return place.ordinal }
                return nil
            }
            var byName: [String: [XMLElement]] = [:]
            return written.allSatisfy { change in
                if byName[change.name] == nil { byName[change.name] = index.elements(named: change.name) }
                guard let elements = byName[change.name] else { return false }
                // A new element is the last of its name; a changed one is
                // where it was less the elements taken out before it.
                var place = change.ordinal ?? elements.count - 1
                if change.name == "meta" {
                    let dropped = removedMetas.filter { $0 < place }.count
                    place -= dropped
                }
                guard elements.indices.contains(place) else { return false }
                return (elements[place].stringValue ?? "") == writing.readBack(change.value)
            }
        }
        guard readsBack else {
            throw EPUBParserError.writeFailed("The edited package document did not read back as written") // l10n: no (a parser's damage reason)
        }
        return result
    }

    // MARK: Planning

    /// Apply the row's explicit list edits before either writer handles
    /// the first author, title and series. A decoded Mac document may still
    /// have its original encoding declaration. Only decode archive bytes.
    static func editingDetails(
        _ document: Data, file: String, taking metadata: EPUBMetadata, decoded: Bool = false
    ) throws -> Data {
        guard !metadata.fieldsToWrite.isEmpty else { return document }
        /// Read the input and the check copy in exactly the same encoding.
        func text(_ data: Data) -> String {
            decoded ? String(decoding: data, as: UTF8.self) : TextFileDecoder.markupText(data)
        }
        return try EPUBParser.readingXML(text(document), file: file) { tree in
            let index = XMLElementIndex(tree)
            // The reader gives an only author with the file's own blanks.
            // The sheet corrects those, and the first author's edit writes it.
            let authors = NamedDetails.names(EPUBParser.authorNames(in: index))
            let details = EPUBParser.namedDetails(in: index, authors: authors)
            let roles = EPUBParser.refinements("role", in: index)
            let fields = metadata.fieldsToWrite
            let typed = metadata.details
            var groups: [CreditGroup] = []
            var wanted = authors
            if fields.contains(.author) {
                // A missing list on a primary-only edit from an older app
                // must leave the file's other names alone. [] clears them.
                let listed = typed.authors ?? authors
                wanted = AuthorPlaceholder.isUnknownAuthor(metadata.author) ? []
                    : NamedDetails.names([metadata.author] + listed.dropFirst())
                if !sameNames(wanted, authors) {
                    groups.append(authorGroup(wanted, in: index, roles: roles))
                }
            }
            let readers = fields.contains(.narrator) ? typed.narratorNames : details.narratorNames
            if !sameNames(readers, details.narratorNames) {
                let old = EPUBParser.contributors("nrt", in: index, roles: roles)
                let media = EPUBParser.mediaNarrators(in: index)
                if !old.isEmpty || media.isEmpty { groups.append(CreditGroup("contributor", role: "nrt", old: old, names: readers)) }
                if !media.isEmpty { groups.append(CreditGroup("meta", old: media, names: readers)) }
            }
            let translators = (fields.contains(.translators) ? typed : details).translators ?? []
            let editors = (fields.contains(.editors) ? typed : details).editors ?? []
            let subjects = (fields.contains(.subjects) ? typed : details).subjects ?? []
            let contributors = (fields.contains(.contributors) ? typed : details).contributors ?? []
            if !sameNames(translators, details.translators ?? []) {
                let old = EPUBParser.contributors("trl", in: index, roles: roles)
                groups.append(CreditGroup("contributor", role: "trl", old: old, names: translators))
            }
            if !sameNames(editors, details.editors ?? []) {
                let old = EPUBParser.contributors("edt", in: index, roles: roles)
                groups.append(CreditGroup("contributor", role: "edt", old: old, names: editors))
            }
            if !sameNames(subjects, details.subjects ?? []) {
                groups.append(CreditGroup("subject", old: index.elements(named: "subject"), names: subjects))
            }
            if !sameCredits(contributors, details.contributors ?? []) {
                let old = EPUBParser.additionalCredits(in: index, roles: roles).filter { !["trl", "edt"].contains($0.1.role) }
                groups.append(CreditGroup(old: old, credits: contributors))
            }
            var scalars: [Change] = []
            var removals: [SeriesEdit] = []
            // Use the reader's exact choice of ISBN, including a typo
            // flagged as an ISBN by its publisher (B179).
            var identifier: String?
            if fields.contains(.isbn) {
                let source = try EPUBParser.parseMetadata(text(document), file: file)
                identifier = source.identifier
                if source.isbn != metadata.isbn {
                    try editISBN(from: source.isbn, to: metadata.isbn, in: index, changes: &scalars, removals: &removals)
                }
            }
            // An EPUB requires a language. Clearing it records the
            // undetermined tag, which the reader presents as empty.
            if fields.contains(.language) {
                let tag = metadata.language.nonBlank ?? "und"
                let current = index.elements(named: "language").first
                if current?.stringValue != tag {
                    scalars.append(Change(name: "language", ordinal: current == nil ? nil : 0, value: tag))
                }
            }
            let description = (fields.contains(.bookDescription) ? typed : details).bookDescription ?? ""
            if !description.hasSameSpelling(as: details.bookDescription ?? "") {
                // Edit the description the reader found. Do not disturb
                // translations with their own language attributes.
                let nodes = index.elements(named: "description")
                let position = nodes.firstIndex { NamedDetails.description($0.stringValue) != nil }
                scalars.append(Change(name: "description", ordinal: position, value: description))
            }
            guard !groups.isEmpty || !scalars.isEmpty || !removals.isEmpty else { return document }
            let markup = try PackageMarkup(Array(document))
            let writing = TextWriting(keepsUnicode: decoded || (declaresUTF8(markup.bytes) && String(data: document, encoding: .utf8) != nil))
            let result = try write(groups, scalars: scalars, removals: removals, in: markup, index: index, roles: roles, writing: writing)
            // Also check untouched names. A narrator might, for example,
            // be the only creator and so double as the book's author.
            let read = try EPUBParser.parseMetadata(text(result), file: file)
            let after = read.details
            if let identifier, read.isbn != metadata.isbn || !read.identifier.hasSameSpelling(as: identifier) {
                throw EPUBDetailConflict.identifier
            }
            guard (!fields.contains(.language) || read.language == metadata.language),
                  (after.bookDescription ?? "").hasSameSpelling(as: description),
                  sameNames(subjects, after.subjects ?? []) else {
                throw EPUBDetailConflict.otherDetails
            }
            let byline = NamedDetails.names(read.details.authors ?? [read.author])
            guard sameNames(wanted, byline) else { throw EPUBParserError.sharedAuthorCredit }
            guard sameNames(readers, after.narratorNames), sameNames(translators, after.translators ?? []),
                  sameNames(editors, after.editors ?? []),
                  sameCredits(contributors, after.contributors ?? []) else {
                throw EPUBDetailConflict.otherDetails
            }
            return result
        }
    }

    /// Remove sort names with their authors, even the only author. On
    /// clearing, retire the fallback sources too. A single Unknown slot
    /// prevents an illustrator left behind from becoming the author (B394).
    /// The next real byline replaces that slot.
    private static func authorGroup(_ names: [String], in index: XMLElementIndex, roles: [String: [String]]) -> CreditGroup {
        let creators = index.elements(named: "creator")
        var old = EPUBParser.authorCredits(in: index, refinedRoles: roles, includingFallbacks: names.isEmpty)
        old += creators.filter { node in
            trimmed(node.stringValue ?? "") == AuthorPlaceholder.unknownAuthor &&
                EPUBParser.roles(of: node, refinedRoles: roles, includingAllRoles: true).allSatisfy { $0 == "aut" }
        }
        let retiring = Set(old.map(ObjectIdentifier.init))
        let needsBlank = names.isEmpty && creators.contains { !retiring.contains(ObjectIdentifier($0)) }
        return CreditGroup("creator", role: "aut", old: old, names: needsBlank ? [AuthorPlaceholder.unknownAuthor] : names)
    }

    /// Only a secondary ISBN is editable in place. If the publication
    /// uses its ISBN for identity, keep that identifier exactly as written
    /// and give the edit its own element. Never clear a required identifier
    /// or discard metadata refining an identifier (EPUB 3.3, 5.3.1).
    private static func editISBN(
        from previous: String, to isbn: String, in index: XMLElementIndex,
        changes: inout [Change], removals: inout [SeriesEdit]
    ) throws {
        let identifiers = index.elements(named: "identifier")
        let primary = EPUBParser.packageIdentifier(in: index) ?? identifiers.last
        let slot = previous.isEmpty ? nil : identifiers.lastIndex {
            ISBN.strippingPrefix(from: $0.stringValue ?? "") == previous
        }
        var replace: Int?
        if let slot, identifiers[slot] !== primary {
            let node = identifiers[slot]
            let id = node.attribute(forName: "id")?.stringValue ?? ""
            guard !(node.children ?? []).contains(where: { $0 is XMLElement }),
                  id.isEmpty || EPUBParser.refiners(of: [id], in: index).isEmpty else {
                throw EPUBDetailConflict.otherDetails
            }
            replace = slot
        }
        if isbn.isEmpty {
            guard let replace else { throw EPUBDetailConflict.identifier }
            removals.append(.remove(ElementPlace(name: "identifier", ordinal: replace)))
        } else {
            guard ISBN.displayValue(of: isbn) != nil else { throw EPUBDetailConflict.otherDetails }
            changes.append(Change(name: "identifier", ordinal: replace, value: "urn:isbn:\(isbn)"))
        }
    }

    /// Compare spellings, including the form of an accent (B339).
    private static func sameNames(_ first: [String], _ second: [String]) -> Bool {
        first.elementsEqual(second, by: { $0.hasSameSpelling(as: $1) })
    }

    /// Two people may share a name and differ only in their role.
    private static func sameCredits(_ first: [NamedDetails.Contributor], _ second: [NamedDetails.Contributor]) -> Bool {
        first.elementsEqual(second, by: { $0.name.hasSameSpelling(as: $1.name) && $0.role.hasSameSpelling(as: $1.role) })
    }

    /// A single ordered list as read and as edited. A subject has no
    /// role but needs the same care with its ID and refinements.
    private struct CreditGroup {
        let tag: String
        let old: [(XMLElement, NamedDetails.Contributor)]
        let credits: [NamedDetails.Contributor]

        /// A list of names in one role.
        init(_ tag: String, role: String = "", old: [XMLElement], names: [String]) {
            self.tag = tag
            self.old = old.map { ($0, NamedDetails.Contributor($0.stringValue ?? "", role: role)) }
            credits = names.map { NamedDetails.Contributor($0, role: role) }
        }

        /// Other contributors may each have a different role.
        init(old: [(XMLElement, NamedDetails.Contributor)], credits: [NamedDetails.Contributor]) {
            tag = "contributor"
            self.old = old
            self.credits = credits
        }
    }

    /// Move an unchanged person's element with its attributes, ID and
    /// refinements. A replacement gets a fresh ID and no inherited sort
    /// name. Never change a second role or erase nested markup (B394).
    private static func write(
        _ groups: [CreditGroup], scalars: [Change], removals: [SeriesEdit], in markup: PackageMarkup, index: XMLElementIndex,
        roles: [String: [String]], writing: TextWriting
    ) throws -> Data {
        guard let parent = markup.elements(named: "metadata").first else { throw EPUBParserError.sharedAuthorCredit }
        let scope = markup.namespacesInScope(ofElementAt: parent.index)
        let dc = newElementName(in: scope)
        let epub3 = index.elements(named: "package").first?.attribute(forName: "version")?.stringValue?.hasPrefix("3") == true
        var ids = index.ids
        var serial = 0
        var additions: [[UInt8]] = []
        var edits = removals
        var discarded: [String] = []
        var removed: Set<ElementPlace> = []
        // Match by object identity, never by ordinal in the filtered list.
        var locations: [ObjectIdentifier: (ElementPlace, PackageMarkup.Element)] = [:]
        for name in ["creator", "contributor", "meta", "subject"] {
            let elements = markup.elements(named: name)
            for (i, node) in index.elements(named: name).enumerated() where elements.indices.contains(i) {
                locations[ObjectIdentifier(node)] = (ElementPlace(name: name, ordinal: i), elements[i].element)
            }
        }

        for group in groups {
            let tag = group.tag
            let media = tag == "meta"
            var keep: [NamedDetails.Contributor: (PackageMarkup.Element, XMLElement)] = [:]
            let wanted = Set(group.credits)
            for (node, credit) in group.old {
                // Set equality alone misses an edit to a decomposed accent.
                let unchanged = keep[credit] == nil && wanted.firstIndex(of: credit).map {
                    sameCredits([credit], [wanted[$0]])
                } == true
                // Reordering a shared creator is safe when we carry the
                // complete original element, including every other role.
                // The read-back below checks the order of those roles too.
                let role = credit.role.lowercased()
                let allRoles = EPUBParser.roles(of: node, refinedRoles: roles, includingAllRoles: true)
                guard let (place, element) = locations[ObjectIdentifier(node)], removed.insert(place).inserted,
                      allRoles.allSatisfy({ $0 == role }) || (unchanged && element.parent == parent.index
                        && element.localName == tag && EPUBParser.hasRole(role, node, refinedRoles: roles)),
                      EPUBParser.refinedID(of: node) == nil, !(node.children ?? []).contains(where: { $0 is XMLElement }) else {
                    if tag != "creator" { throw EPUBDetailConflict.otherDetails }
                    throw EPUBParserError.sharedAuthorCredit
                }
                if unchanged {
                    keep[credit] = (element, node)
                } else if let id = node.attribute(forName: "id")?.stringValue {
                    discarded.append(id)
                }
            }
            for (position, credit) in group.credits.enumerated() {
                let name = credit.name
                let role = credit.role
                let old = keep[credit]
                // A moved element in the same scope can keep its comments,
                // entities and spelling of every attribute byte for byte.
                let explicit = old.map { EPUBParser.hasRole(role.lowercased(), $0.1, refinedRoles: roles) } ?? false
                if let (element, _) = old, element.parent == parent.index,
                   media || (element.localName == tag && (role.isEmpty || explicit || position > 0)) {
                    additions.append(Array(markup.bytes[element.start..<end(of: element, in: markup)]))
                    continue
                }
                if media {
                    let qualified = metaName(in: parent.element)
                    let start = [PackageMarkup.Ascii.less] + qualified + Array(" property=\"media:narrator\">".utf8)
                    additions.append(start + writing.content(name) + endTag(qualified))
                    continue
                }
                // Keep all original attributes on a moved credit, including
                // file-as. A dcterms:creator becomes a Dublin Core creator.
                var attributes: [UInt8] = []
                if let (element, _) = old {
                    for (key, range) in element.attributes where key != "property" {
                        attributes += Array(" \(key)=".utf8) + markup.bytes[(range.lowerBound - 1)...range.upperBound]
                    }
                }
                if dc.declaresDublinCore, old?.0.attributes.contains(where: { $0.name == "xmlns:dc" }) != true {
                    attributes += Array(" xmlns:dc=\"\(dublinCore)\"".utf8)
                }
                // The first explicit author outranks an unqualified one.
                // A moved unqualified author in first place needs that role.
                if !role.isEmpty && !explicit && (position == 0 || old == nil) {
                    if epub3 {
                        var id = old?.1.attribute(forName: "id")?.stringValue ?? ""
                        if id.isEmpty {
                            repeat {
                                serial += 1
                                id = "person-\(serial)"
                            } while !ids.insert(id).inserted
                            attributes += writing.attribute(MetaAttribute(name: "id", value: id))
                        }
                        var refinement = [MetaAttribute(name: "refines", value: "#\(id)"), MetaAttribute(name: "property", value: "role")]
                        // The role field also accepts the listener's own words.
                        if credit.isRelatorCode { refinement.append(MetaAttribute(name: "scheme", value: "marc:relators")) }
                        edits.append(.add(attributes: refinement, text: role))
                    } else {
                        if scope["opf"] == nil, old?.0.attributes.contains(where: { $0.name == "xmlns:opf" }) != true {
                            attributes += Array(" xmlns:opf=\"http://www.idpf.org/2007/opf\"".utf8)
                        }
                        attributes += writing.attribute(MetaAttribute(name: "opf:role", value: role))
                    }
                }
                let qualified = dc.prefix + tag
                let start = Array("<\(qualified)".utf8) + attributes + [PackageMarkup.Ascii.greater]
                additions.append(start + writing.content(name) + endTag(Array(qualified.utf8)))
            }
        }
        removed.formUnion(EPUBParser.refiners(of: discarded, in: index))
        edits += removed.map(SeriesEdit.remove)
        let (changes, _) = try splices(for: scalars, series: edits, adding: additions, in: markup, writing: writing)
        return Data(apply(changes, to: markup.bytes))
    }

    /// The changes that give `document` the title, author, publisher, and
    /// publication date of `metadata`: none for a value it already reads as.
    static func plan(for metadata: EPUBMetadata, in document: XMLDocument) throws -> [Change] {
        let index = XMLElementIndex(document)
        var changes: [Change] = []

        /// Whether `element` reads as `value` already, apart from the white
        /// space around either, comparing stored Unicode scalars (B339).
        func reads(_ element: XMLElement, as value: String) -> Bool {
            trimmed(element.stringValue ?? "").hasSameSpelling(as: trimmed(value))
        }

        /// Plans `value` for the first element named `name`, or for a new
        /// one when there is none and `value` is not empty.
        func plan(_ value: String, forFirst name: String, addingWhenMissing: Bool) {
            if let first = index.elements(named: name).first {
                if !reads(first, as: value) { changes.append(Change(name: name, ordinal: 0, value: value)) }
            } else if addingWhenMissing, !value.isEmpty {
                changes.append(Change(name: name, ordinal: nil, value: value))
            }
        }

        // A package with no title element gets none, as on the Mac.
        plan(metadata.title, forFirst: "title", addingWhenMissing: false)

        // Each credit is identified by its place among elements of its
        // own name. Walk each list once even when clearing many authors.
        switch try EPUBParser.authorEdit(in: index, to: metadata.author) {
        case .leave:
            break
        case .replace(let credits, let text):
            let targets = Set(credits.map(ObjectIdentifier.init))
            for name in ["creator", "meta", "contributor"] {
                for (ordinal, element) in index.elements(named: name).enumerated() where targets.contains(ObjectIdentifier(element)) {
                    changes.append(Change(name: name, ordinal: ordinal, value: text))
                }
            }
        case .add:
            changes.append(Change(name: "creator", ordinal: nil, value: metadata.author))
        }

        plan(metadata.publisher, forFirst: "publisher", addingWhenMissing: true)
        plan(metadata.publicationDate, forFirst: "date", addingWhenMissing: true)
        return changes
    }

    /// `text` without the white space around it.
    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Writing Text

    /// How a typed value is written into the document's bytes.
    struct TextWriting {
        /// Whether a character outside ASCII is written as itself, in
        /// UTF-8. Otherwise it is written as a character reference
        /// (`&#xE9;`), which reads the same in every encoding.
        let keepsUnicode: Bool

        /// `value` as the tree reader reads it back: without the characters
        /// XML cannot hold, which are not written.
        func readBack(_ value: String) -> String {
            String(String.UnicodeScalarView(value.unicodeScalars.filter(Self.isXMLCharacter)))
        }

        /// `value` as element content: `&`, `<`, and `>` as entities, a
        /// carriage return as a reference (a parser would otherwise read it
        /// as a line feed), and no character XML cannot hold.
        func content(_ value: String) -> [UInt8] {
            var bytes: [UInt8] = []
            for scalar in value.unicodeScalars where Self.isXMLCharacter(scalar) {
                switch scalar {
                case "&": bytes += Array("&amp;".utf8)
                case "<": bytes += Array("&lt;".utf8)
                case ">": bytes += Array("&gt;".utf8)
                case "\r": bytes += Array("&#13;".utf8)
                default:
                    if scalar.isASCII || keepsUnicode {
                        bytes += Array(String(scalar).utf8)
                    } else {
                        bytes += Array("&#x\(String(scalar.value, radix: 16, uppercase: true));".utf8)
                    }
                }
            }
            return bytes
        }

        /// `value` as an attribute's value between two of `quote`.
        func value(_ value: String, between quote: UInt8) -> [UInt8] {
            let reference = Array((quote == PackageMarkup.Ascii.quote ? "&quot;" : "&apos;").utf8)
            return content(value).flatMap { $0 == quote ? reference : [$0] }
        }

        /// `attribute` for a start tag, with the space before it.
        func attribute(_ attribute: MetaAttribute) -> [UInt8] {
            let quote = PackageMarkup.Ascii.quote
            return Array(" \(attribute.name)=\"".utf8) + value(attribute.value, between: quote) + [quote]
        }

        /// Whether XML 1.0 allows `scalar` in a document (its `Char`
        /// production): tab, line feed, carriage return, and everything from
        /// the space up except the two noncharacters U+FFFE and U+FFFF.
        static func isXMLCharacter(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
            default: return false
            }
        }
    }

    /// Whether the document `bytes` is to be taken as UTF-8 by what it
    /// declares: an XML declaration naming UTF-8, or naming no encoding, or
    /// no declaration at all.
    static func declaresUTF8(_ bytes: [UInt8]) -> Bool {
        // The declaration is ASCII, and ends within the document's first
        // bytes when there is one.
        let head = String(decoding: bytes.prefix(200), as: UTF8.self)
        guard let declaration = head.range(of: "<?xml"), let end = head.range(of: "?>", range: declaration.upperBound..<head.endIndex),
              let encoding = head.range(of: "encoding", range: declaration.upperBound..<end.lowerBound) else {
            return true
        }
        // The name follows `encoding`, `=`, and a quote.
        let name = head[encoding.upperBound..<end.lowerBound]
            .drop { $0.isWhitespace || $0 == "=" || $0 == "\"" || $0 == "'" }
            .prefix { $0 != "\"" && $0 != "'" }
        return name.lowercased() == "utf-8" || name.lowercased() == "utf8"
    }

    // MARK: Splicing

    /// A run of the document's bytes and what replaces it.
    struct Splice {
        let range: Range<Int>
        let replacement: [UInt8]
    }

    /// A meta element uses the namespace prefix of its parent.
    private static func metaName(in metadata: PackageMarkup.Element) -> [UInt8] {
        let colon = PackageMarkup.Ascii.colon
        let prefix = metadata.qualifiedName.split(separator: colon).dropLast().first
        return (prefix.map { Array($0) + [colon] } ?? []) + Array("meta".utf8)
    }

    /// The splices that make `changes` in `markup`, and the changes they
    /// make: a new element is left out, as on the Mac, when the document has
    /// no `metadata` element to hold it.
    /// - Throws: `EPUBParserError.writeFailed` when the scanner finds fewer
    ///   elements of a name than the tree reader did, or two changes that
    ///   touch the same bytes. (That the scanner and the tree reader agree
    ///   on which element is which is proved afterwards, by reading the
    ///   result back.)
    static func splices(
        for changes: [Change], series: [SeriesEdit] = [], adding elements: [[UInt8]] = [],
        in markup: PackageMarkup, writing: TextWriting
    ) throws -> (splices: [Splice], written: [Change]) {
        typealias Ascii = PackageMarkup.Ascii
        var splices: [Splice] = []
        var written: [Change] = []
        // The new elements, in the order planned, which go in together.
        var added: [Change] = []
        // Put a reordered byline ahead of any creators in other roles,
        // even in readers that only present the first creator. Insert before
        // planning removals so a shared starting offset is unambiguous.
        var addedMetas = elements
        let metadata = markup.elements(named: "metadata").first
        if !elements.isEmpty, let metadata, let first = markup.elements.first(where: { $0.parent == metadata.index }) {
            let start = lineRange(of: first, in: markup).lowerBound
            let indent = markup.bytes[start..<first.start].prefix(128)
            splices.append(Splice(range: start..<start, replacement: elements.flatMap { Array(indent) + $0 }))
            addedMetas = []
        }

        // Cache each list so clearing all authors takes one scan per name.
        var namedElements: [String: [(index: Int, element: PackageMarkup.Element)]] = [:]
        /// The element at `place`.
        func element(at place: ElementPlace) throws -> PackageMarkup.Element {
            if namedElements[place.name] == nil { namedElements[place.name] = markup.elements(named: place.name) }
            guard let named = namedElements[place.name], named.indices.contains(place.ordinal) else {
                throw EPUBParserError.writeFailed("The package document's elements could not be located") // l10n: no (a parser's damage reason)
            }
            return named[place.ordinal].element
        }

        for change in changes {
            guard let ordinal = change.ordinal else {
                added.append(change)
                continue
            }
            let element = try element(at: ElementPlace(name: change.name, ordinal: ordinal))
            if let splice = contentSplice(writing.content(change.value), into: element) { splices.append(splice) }
            written.append(change)
        }

        for edit in series {
            switch edit {
            case .setText(let place, let text):
                if let splice = contentSplice(writing.content(text), into: try element(at: place)) { splices.append(splice) }
            case .setAttribute(let place, let attribute):
                let element = try element(at: place)
                if let (_, old) = element.attributes.first(where: { $0.name == attribute.name }) {
                    let value = writing.value(attribute.value, between: markup.bytes[old.upperBound])
                    splices.append(Splice(range: old, replacement: value))
                } else {
                    let end = element.startTagEnd - (element.isEmptyTag ? 2 : 1)
                    splices.append(Splice(range: end..<end, replacement: writing.attribute(attribute)))
                }
            case .remove(let place):
                splices.append(Splice(range: lineRange(of: try element(at: place), in: markup), replacement: []))
            case .add(let attributes, let text):
                guard let metadata else { continue }
                let qualified = metaName(in: metadata.element)
                let tag = [Ascii.less] + qualified + attributes.flatMap(writing.attribute)
                addedMetas.append(tag + (text.map { [Ascii.greater] + writing.content($0) + endTag(qualified) } ?? [Ascii.slash, Ascii.greater]))
            }
        }

        if !added.isEmpty || !addedMetas.isEmpty, let metadata {
            let name = newElementName(in: markup.namespacesInScope(ofElementAt: metadata.index))
            // The declaration a new start tag carries when the document
            // gives Dublin Core no name of its own there.
            let declaration = name.declaresDublinCore ? " xmlns:dc=\"\(dublinCore)\"" : ""
            let newElements = added.map { change -> [UInt8] in
                let qualified = Array((name.prefix + change.name).utf8)
                return [Ascii.less] + qualified + Array(declaration.utf8) + [Ascii.greater]
                    + writing.content(change.value) + endTag(qualified)
            }
            splices.append(insertion(of: newElements + addedMetas, into: metadata, in: markup))
            written += added
        }

        // The splices must not touch one another: applying them is then one
        // pass over the bytes.
        splices.sortStably { $0.range.lowerBound < $1.range.lowerBound }
        for (earlier, later) in zip(splices, splices.dropFirst()) where earlier.range.upperBound > later.range.lowerBound {
            throw EPUBParserError.writeFailed("The package document's metadata elements overlap") // l10n: no (a parser's damage reason)
        }
        return (splices, written)
    }

    /// The splice that gives `element` the content `content`, or nil when it
    /// is an empty-element tag and stays one.
    private static func contentSplice(_ content: [UInt8], into element: PackageMarkup.Element) -> Splice? {
        if !element.isEmptyTag {
            return Splice(range: element.startTagEnd..<element.contentEnd, replacement: content)
        }
        guard !content.isEmpty else { return nil }
        // `<dc:date/>` becomes `<dc:date>…</dc:date>`: its `/>` is replaced,
        // and everything before it kept.
        let replacement = [PackageMarkup.Ascii.greater] + content + endTag(element.qualifiedName)
        return Splice(range: (element.startTagEnd - 2)..<element.startTagEnd, replacement: replacement)
    }

    /// The offset just past `element`'s end tag, or its one tag.
    private static func end(of element: PackageMarkup.Element, in markup: PackageMarkup) -> Int {
        if element.isEmptyTag { return element.startTagEnd }
        let close = markup.bytes[element.contentEnd...].firstIndex(of: PackageMarkup.Ascii.greater)
        return close.map { $0 + 1 } ?? element.contentEnd
    }

    /// The bytes that taking `element` out removes: with the line break and
    /// indentation before it when it starts its line.
    private static func lineRange(of element: PackageMarkup.Element, in markup: PackageMarkup) -> Range<Int> {
        typealias Ascii = PackageMarkup.Ascii
        let before = markup.bytes[..<element.start]
        var start = element.start
        if let last = before.lastIndex(where: { $0 != Ascii.space && $0 != Ascii.tab }), before[last] == Ascii.lineFeed {
            start = last > 0 && before[last - 1] == Ascii.carriageReturn ? last - 1 : last
        }
        return start..<end(of: element, in: markup)
    }

    /// The end tag of the element named `qualifiedName`.
    private static func endTag(_ qualifiedName: [UInt8]) -> [UInt8] {
        [PackageMarkup.Ascii.less, PackageMarkup.Ascii.slash] + qualifiedName + [PackageMarkup.Ascii.greater]
    }

    /// How a new Dublin Core element is named where `scope` is in force: the
    /// prefix to put before its local name, and whether its start tag must
    /// declare that prefix (`dc`) as Dublin Core, since the document gives
    /// Dublin Core no name of its own there. Both writers name a new element
    /// by it.
    static func newElementName(in scope: [String: String]) -> (prefix: String, declaresDublinCore: Bool) {
        // The usual prefix when the document binds it, then any other the
        // document binds, the first in alphabetical order.
        let bound = scope.filter { !$0.key.isEmpty && $0.value == dublinCore }.keys
        if let prefix = bound.contains("dc") ? "dc" : bound.sorted().first {
            return ("\(prefix):", false)
        }
        // Dublin Core as the default namespace: the bare name is in it.
        if scope[""] == dublinCore {
            return ("", false)
        }
        return ("dc:", true)
    }

    /// The splice that puts `newElements` at the end of the element
    /// `metadata`, each on a line of its own and indented as the element
    /// before it, when the document is laid out in lines; directly before
    /// the end tag otherwise.
    private static func insertion(
        of newElements: [[UInt8]], into metadata: (index: Int, element: PackageMarkup.Element), in markup: PackageMarkup
    ) -> Splice {
        typealias Ascii = PackageMarkup.Ascii
        let bytes = markup.bytes
        let element = metadata.element
        if element.isEmptyTag {
            // `<metadata/>` becomes `<metadata>…</metadata>`.
            let replacement = [Ascii.greater] + newElements.joined() + endTag(element.qualifiedName)
            return Splice(range: (element.startTagEnd - 2)..<element.startTagEnd, replacement: Array(replacement))
        }
        // The white space that ends the content. The new lines go before
        // its first line break, straight after what is there now, and after
        // its last line break is the end tag's own indentation.
        let content = bytes[element.startTagEnd..<element.contentEnd]
        let tailStart = content.lastIndex { !Ascii.isSpace($0) }.map { $0 + 1 } ?? content.startIndex
        let tail = bytes[tailStart..<element.contentEnd]
        guard let lineFeed = tail.firstIndex(of: Ascii.lineFeed), let lastLineFeed = tail.lastIndex(of: Ascii.lineFeed) else {
            return Splice(range: element.contentEnd..<element.contentEnd, replacement: Array(newElements.joined()))
        }
        // The document's own line break: a line feed, or a carriage return
        // and a line feed.
        let breakStart = lineFeed > tailStart && bytes[lineFeed - 1] == Ascii.carriageReturn ? lineFeed - 1 : lineFeed
        let lineBreak = bytes[breakStart...lineFeed]
        let closingIndent = bytes[(lastLineFeed + 1)..<element.contentEnd]

        // The indentation of the last element directly inside, when it
        // starts its line; otherwise two spaces more than the end tag's.
        var indent = Array(closingIndent) + [Ascii.space, Ascii.space]
        if let lastChild = markup.elements.last(where: { $0.parent == metadata.index }) {
            let before = bytes[element.startTagEnd..<lastChild.start]
            if let lineStart = before.lastIndex(of: Ascii.lineFeed),
               before[(lineStart + 1)...].allSatisfy({ $0 == Ascii.space || $0 == Ascii.tab }) {
                indent = Array(before[(lineStart + 1)...])
            }
        }
        let lines = newElements.flatMap { Array(lineBreak) + indent + $0 }
        return Splice(range: breakStart..<breakStart, replacement: lines)
    }

    /// `bytes` with every one of `splices` made. The splices are in order
    /// and do not overlap (`splices(for:in:writing:)`).
    static func apply(_ splices: [Splice], to bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count + splices.reduce(0) { $0 + $1.replacement.count })
        var offset = 0
        for splice in splices {
            result += bytes[offset..<splice.range.lowerBound]
            result += splice.replacement
            offset = splice.range.upperBound
        }
        result += bytes[offset...]
        return result
    }
}

// MARK: - Which Writer Rewrites a Package

/// How `EPUBParser.writeMetadata` rewrites a book's package document.
package enum EPUBPackageWriter: Sendable {
    /// In place, keeping every byte but the changed values
    /// (`EPUBPackageEditor`). The iPhone's writer, and its only one.
    case keepingBytes
#if os(macOS)
    /// Read into Foundation's `XMLDocument` and written out anew, which lays
    /// the whole document out again. The Mac's writer since Edit Metadata
    /// was built (TODO A09); it stays the Mac's until the user says the Mac
    /// may change what it writes (FR90's question).
    case rebuildingTree
#endif

    /// The writer the app on this platform uses.
    package static var ofThisPlatform: EPUBPackageWriter {
#if os(macOS)
        .rebuildingTree
#else
        .keepingBytes
#endif
    }
}
