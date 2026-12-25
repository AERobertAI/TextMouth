import Foundation

// MARK: - The Series and the Narrator a Package Names

/// The series a save puts into an EPUB's package (FU100).
package struct EPUBSeries: Equatable, Sendable {
    /// The series' name; empty when the person cleared it, which takes the
    /// series out of the package.
    package var name: String
    /// The book's number there, empty when it has none; nil leaves the
    /// package's number as it is.
    package var number: String?

    package init(name: String, number: String?) {
        self.name = name
        self.number = number
    }
}

/// One change to the meta elements of a package, which are named by their
/// place among all of them, in document order, as the package is before any
/// change.
enum SeriesEdit: Equatable {
    /// Gives a meta element this text.
    case setText(meta: Int, String)
    /// Gives the `content` of calibre's meta element this value.
    case setContent(meta: Int, name: String, value: String)
    /// Gives a meta element that has no ID this one, so others can refine it.
    case identify(meta: Int, id: String)
    /// Takes a meta element out.
    case remove(meta: Int)
    /// Adds a meta element with these attributes, in order, and this text,
    /// or none, at the end of the metadata.
    case add(attributes: [MetaAttribute], text: String?)
}

/// An attribute of a meta element to be written.
struct MetaAttribute: Equatable {
    let name: String
    let value: String
}

extension EPUBParser {
    /// The names of calibre's meta elements for a series and its number.
    private static let calibreSeries = "calibre:series", calibreSeriesIndex = "calibre:series_index"

    /// Whether `meta` gives the book itself `property`, with a value.
    private static func isBookProperty(_ meta: XMLElement, _ property: String) -> Bool {
        meta.attribute(forName: "property")?.stringValue == property && meta.attribute(forName: "refines") == nil
            && meta.stringValue?.nonBlank != nil
    }

    /// The collections the book itself belongs to, in document order, each
    /// with its place among all the meta elements, its ID ("" for none), and
    /// its type in small letters, nil for none.
    private static func seriesCollections(
        in index: XMLElementIndex
    ) -> [(meta: Int, element: XMLElement, id: String, type: String?)] {
        let types = refinements("collection-type", in: index)
        return index.elements(named: "meta").enumerated().filter { isBookProperty($0.element, "belongs-to-collection") }.map {
            let id = $0.element.attribute(forName: "id")?.stringValue ?? ""
            let type = types[id]?.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (meta: $0.offset, element: $0.element, id: id, type: type)
        }
    }

    /// The changes that make the package `index` lists name `series`: none
    /// when reading it already gives that name and number (FU100).
    ///
    /// The series the package has is changed where it stands, so it never
    /// names two: its `belongs-to-collection` of the type `series` (EPUB
    /// 3.3, D.3), or one of no type that TextMouth reads as the series, and
    /// calibre's two meta elements, which EPUB 2 readers understand and an
    /// EPUB 3 package may also hold (EPUB 3.3, 5.9.3). A package without a
    /// series gets calibre's, and, when it is EPUB 3, a collection too. A
    /// cleared series takes all of these out; a collection of another type,
    /// such as a `set`, is left as it is.
    ///
    /// A number that `group-position` can't hold, such as "IV", is written
    /// nowhere, and calibre's index takes only a single decimal number.
    static func seriesEdits(for series: EPUBSeries, in index: XMLElementIndex) -> [SeriesEdit] {
        let read = namedDetails(in: index)
        let wanted = NamedDetails(series: series.name, number: series.number)
        let number = series.number == nil && wanted.series == read.series ? read.seriesNumber : wanted.seriesNumber
        let position = number.wholeMatch(of: /[0-9]+(\.[0-9]+)*/) != nil ? number : ""
        // The package is right as it is, as far as it can be.
        if wanted.series == read.series, number == read.seriesNumber || position == read.seriesNumber { return [] }

        let metas = index.elements(named: "meta")
        /// What `meta`'s attribute `name` holds.
        func value(_ name: String, of meta: XMLElement) -> String? {
            meta.attribute(forName: name)?.stringValue
        }
        /// The places of the meta elements that `matches`.
        func places(_ matches: (XMLElement) -> Bool) -> [Int] {
            metas.indices.filter { matches(metas[$0]) }
        }
        let names = places { value("name", of: $0) == calibreSeries }
        let indexes = places { value("name", of: $0) == calibreSeriesIndex }
        let collections = seriesCollections(in: index)

        if wanted.series.isEmpty {
            let gone = collections.filter { $0.type == nil || $0.type == "series" }
            var removed = Set(gone.map(\.meta) + names + indexes)
            // What refines a removed collection goes with it, and what
            // refines that.
            var ids = Set(gone.map(\.id).filter { !$0.isEmpty })
            var found = true
            while found {
                found = false
                for place in metas.indices where !removed.contains(place) {
                    guard let target = value("refines", of: metas[place]), ids.contains(String(target.drop { $0 == "#" })) else {
                        continue
                    }
                    removed.insert(place)
                    if let id = value("id", of: metas[place]) { ids.insert(id) }
                    found = true
                }
            }
            return removed.sorted().map { .remove(meta: $0) }
        }

        var edits: [SeriesEdit] = []
        /// A meta element refining the element `id` with `property`.
        func refinement(_ property: String, of id: String, _ text: String) -> SeriesEdit {
            .add(attributes: [MetaAttribute(name: "refines", value: "#\(id)"), MetaAttribute(name: "property", value: property)], text: text)
        }
        /// An ID the package doesn't use yet.
        func freshID() -> String {
            let used = index.ids
            return (1...).lazy.map { $0 == 1 ? "series" : "series-\($0)" }.first { !used.contains($0) } ?? "series"
        }

        // EPUB 3's collection: the one typed `series`, else, with no calibre
        // meta to be read before it, the one of no type.
        let target = collections.first { $0.type == "series" }
            ?? (names.isEmpty ? collections.first { $0.type == nil } : nil)
        if let target {
            if NamedDetails(series: target.element.stringValue).series != wanted.series {
                edits.append(.setText(meta: target.meta, wanted.series))
            }
            let id = target.id.isEmpty ? freshID() : target.id
            if target.id.isEmpty { edits.append(.identify(meta: target.meta, id: id)) }
            if target.type == nil { edits.append(refinement("collection-type", of: id, "series")) }
            let positions = places {
                value("property", of: $0) == "group-position" && value("refines", of: $0) == "#\(id)"
            }
            if position.isEmpty {
                edits += positions.map { .remove(meta: $0) }
            } else if let first = positions.first {
                if metas[first].stringValue != position { edits.append(.setText(meta: first, position)) }
            } else {
                edits.append(refinement("group-position", of: id, position))
            }
        } else if index.elements(named: "package").first.flatMap({ value("version", of: $0) })?.hasPrefix("3") == true {
            let id = freshID()
            edits.append(.add(attributes: [
                MetaAttribute(name: "property", value: "belongs-to-collection"), MetaAttribute(name: "id", value: id)
            ], text: wanted.series))
            edits.append(refinement("collection-type", of: id, "series"))
            if !position.isEmpty { edits.append(refinement("group-position", of: id, position)) }
        }

        /// Makes the one meta element of calibre's `name`, of those at
        /// `places`, hold `content`; none when `content` is empty.
        func calibre(_ name: String, at places: [Int], hold content: String) {
            guard !content.isEmpty else {
                edits += places.map { .remove(meta: $0) }
                return
            }
            if let first = places.first {
                if value("content", of: metas[first]) != content {
                    edits.append(.setContent(meta: first, name: name, value: content))
                }
                edits += places.dropFirst().map { .remove(meta: $0) }
            } else {
                edits.append(.add(attributes: [
                    MetaAttribute(name: "name", value: name), MetaAttribute(name: "content", value: content)
                ], text: nil))
            }
        }
        calibre(calibreSeries, at: names, hold: wanted.series)
        calibre(calibreSeriesIndex, at: indexes, hold: position.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil ? position : "")
        return edits
    }

    /// Whether the package `index` lists reads as holding `series`, as far as
    /// it can hold it: what a save checks before it keeps what it wrote.
    static func packageNames(_ series: EPUBSeries, in index: XMLElementIndex) -> Bool {
        let wanted = NamedDetails(series: series.name)
        return seriesEdits(for: series, in: index).isEmpty
            && (wanted.series.isEmpty || namedDetails(in: index).series == wanted.series)
    }

#if os(macOS)
    /// Makes `edits` in `doc`, the Mac's writer's tree, adding new elements to
    /// `metadata`.
    static func apply(_ edits: [SeriesEdit], to doc: XMLDocument, metadata: XMLElement?) {
        // The places are those of the document as it was.
        let metas = XMLElementIndex(doc).elements(named: "meta")
        // A new element is named as the metadata element is.
        let prefix = metadata?.name?.split(separator: ":").dropLast().first.map { "\($0):" } ?? ""
        /// An attribute node, to be added to an element.
        func attribute(_ name: String, _ value: String) -> XMLNode? {
            XMLNode.attribute(withName: name, stringValue: value) as? XMLNode
        }
        for edit in edits {
            switch edit {
            case .setText(let place, let text) where metas.indices.contains(place):
                metas[place].stringValue = text
            case .setContent(let place, _, let value) where metas.indices.contains(place):
                metas[place].removeAttribute(forName: "content")
                if let node = attribute("content", value) { metas[place].addAttribute(node) }
            case .identify(let place, let id) where metas.indices.contains(place):
                if let node = attribute("id", id) { metas[place].addAttribute(node) }
            case .remove(let place) where metas.indices.contains(place):
                metas[place].detach()
            case .add(let attributes, let text):
                let element = XMLElement(name: prefix + "meta")
                for one in attributes {
                    if let node = attribute(one.name, one.value) { element.addAttribute(node) }
                }
                if let text { element.stringValue = text }
                metadata?.addChild(element)
            case .setText, .setContent, .identify, .remove:
                break
            }
        }
    }
#endif

    /// The series, the book's number there, and the narrators that the
    /// package document `index` lists names (FR110, FR114).
    ///
    /// - Series: EPUB 3's `belongs-to-collection` (EPUB 3.3, D.3.4) whose
    ///   `collection-type` is `series`, with its `group-position`; else the
    ///   `calibre:series` and `calibre:series_index` meta elements, the
    ///   custom of EPUB 2 books, whose format has no place for a series;
    ///   else a collection of no type, and at last one of another type, such
    ///   as a `set`. A collection that refines another is what that one
    ///   belongs to, not the book.
    /// - Narrators: every creator and contributor of the role `nrt`, the MARC
    ///   relator for a narrator; without one, the names a book with recorded
    ///   speech gives as `media:narrator` (D.8.3).
    static func namedDetails(in index: XMLElementIndex) -> NamedDetails {
        let metas = index.elements(named: "meta")
        /// What the meta element called `name` holds, as EPUB 2 writes one.
        func content(_ name: String) -> String? {
            metas.first { $0.attribute(forName: "name")?.stringValue == name }?.attribute(forName: "content")?.stringValue
        }
        /// The meta elements that give the book itself `property`, as EPUB 3 writes one.
        func properties(_ property: String) -> [XMLElement] {
            metas.filter { isBookProperty($0, property) }
        }

        let positions = refinements("group-position", in: index)
        let collections = seriesCollections(in: index).map {
            (name: $0.element.stringValue, number: positions[$0.id]?.first, type: $0.type)
        }
        let custom = content(calibreSeries)?.nonBlank.map { (name: $0, number: content(calibreSeriesIndex), type: "") }
        let series = collections.first { $0.type == "series" } ?? custom
            ?? collections.first { $0.type == nil } ?? collections.first

        let roles = refinements("role", in: index)
        let narrators = (index.elements(named: "creator") + index.elements(named: "contributor"))
            .filter { hasRole("nrt", $0, refinedRoles: roles) }.compactMap(name(of:))
        return NamedDetails(
            series: series?.name, number: series?.number,
            narrators: narrators.isEmpty ? properties("media:narrator").compactMap(\.stringValue) : narrators
        )
    }
}
