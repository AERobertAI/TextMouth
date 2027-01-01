import Foundation
import TextMouthBase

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

/// An element of a package, named by its place among all those of its name, in
/// document order, as the package is before any change.
struct ElementPlace: Hashable {
    let name: String
    let ordinal: Int

    /// The `meta` element at `ordinal`.
    static func meta(_ ordinal: Int) -> ElementPlace { ElementPlace(name: "meta", ordinal: ordinal) }
}

/// One change to a package that gives it a series or takes it out.
enum SeriesEdit: Equatable {
    /// Gives an element this text.
    case setText(ElementPlace, String)
    /// Gives an element this attribute, in place of its own of that name.
    case setAttribute(ElementPlace, MetaAttribute)
    /// Takes an element out.
    case remove(ElementPlace)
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

    /// The elements that refine one of `ids`, and those that refine them,
    /// without those that give one of `ids` itself one of `properties`.
    static func refiners(
        of ids: [String], keeping properties: Set<String> = [], in index: XMLElementIndex
    ) -> Set<ElementPlace> {
        // EPUB 3.3, 5.3.6: only a `meta` and a `link` refine.
        var refining: [String: [(place: ElementPlace, element: XMLElement)]] = [:]
        for name in ["meta", "link"] {
            for (ordinal, element) in index.elements(named: name).enumerated() {
                guard let refined = refinedID(of: element) else { continue }
                refining[refined, default: []].append((ElementPlace(name: name, ordinal: ordinal), element))
            }
        }
        var found: Set<ElementPlace> = []
        // "" is a collection without an ID, which nothing refines.
        var open = ids.filter { !$0.isEmpty }
        while let id = open.popLast() {
            // Each ID is looked at once, so a ring of refinements ends.
            for (place, element) in refining.removeValue(forKey: id) ?? [] {
                if properties.contains(element.attribute(forName: "property")?.stringValue ?? ""), ids.contains(id) { continue }
                found.insert(place)
                if let own = element.attribute(forName: "id")?.stringValue { open.append(own) }
            }
        }
        return found
    }

    /// The changes that make the package `index` lists name `series`: none
    /// when reading it already gives that name and number (FU100).
    ///
    /// The series the package has is changed where it stands, so it never
    /// names two: its `belongs-to-collection` of the type `series` (EPUB
    /// 3.3, D.3), or one of no type that TextMouth reads as the series, and
    /// calibre's two meta elements, which EPUB 2 readers understand and an
    /// EPUB 3 package may also hold (EPUB 3.3, 5.9.3). A package without a
    /// series gets calibre's, and, when it is EPUB 3, a collection too. What
    /// was said of a series that another takes the place of, such as its
    /// identifier, goes; a collection of another type, such as a `set`,
    /// stays.
    ///
    /// A cleared series takes out every collection of the book's and
    /// calibre's elements, since TextMouth reads any of them as the series
    /// when no other is there.
    ///
    /// A number that `group-position` can't hold, such as "IV", is written
    /// nowhere, and calibre's index takes only a single decimal number.
    static func seriesEdits(for series: EPUBSeries, in index: XMLElementIndex) -> [SeriesEdit] {
        let read = namedDetails(in: index)
        let wanted = NamedDetails(series: series.name, number: series.number)
        let number = series.number == nil && wanted.series == read.series ? read.seriesNumber : wanted.seriesNumber
        let position = NamedDetails.groupPosition(number) ?? ""
        // The package is right as it is, as far as it can be, comparing stored
        // Unicode scalars so an accent-form edit is written (B339).
        if wanted.series.hasSameSpelling(as: read.series), number == read.seriesNumber || position == read.seriesNumber { return [] }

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

        // A position can have its own ID, just as the collection can.
        // Remove references to either, even when only the number goes.
        var removed = Set<ElementPlace>()
        /// Takes out these meta elements and anything that refines them.
        func remove(_ ordinals: [Int]) {
            removed.formUnion(ordinals.map(ElementPlace.meta))
            let ids = ordinals.compactMap { value("id", of: metas[$0]) }
            if !ids.isEmpty { removed.formUnion(refiners(of: ids, in: index)) }
        }
        if wanted.series.isEmpty {
            remove(collections.map(\.meta) + names + indexes)
            return removed.map { .remove($0) }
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
        /// The name of `collection`, as it is read.
        func name(of collection: XMLElement) -> String {
            NamedDetails(series: collection.stringValue).series
        }

        // EPUB 3's collection: the one typed `series`, else the one of no
        // type that is read as the series, or names the one calibre's does.
        let custom = names.first.flatMap { value("content", of: metas[$0])?.nonBlank }
        let target = collections.first { $0.type == "series" }
            ?? collections.first { $0.type == nil && (custom == nil || name(of: $0.element) == read.series) }
        if let target {
            let id = target.id.isEmpty ? freshID() : target.id
            if !name(of: target.element).hasSameSpelling(as: wanted.series) {
                edits.append(.setText(.meta(target.meta), wanted.series))
                removed.formUnion(refiners(of: [id], keeping: ["collection-type", "group-position"], in: index))
            }
            if target.id.isEmpty { edits.append(.setAttribute(.meta(target.meta), MetaAttribute(name: "id", value: id))) }
            if target.type == nil { edits.append(refinement("collection-type", of: id, "series")) }
            let positions = places { value("property", of: $0) == "group-position" && refinedID(of: $0) == id }
            if position.isEmpty {
                remove(positions)
            } else if let first = positions.first {
                if metas[first].stringValue != position { edits.append(.setText(.meta(first), position)) }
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
                remove(places)
                return
            }
            let held = MetaAttribute(name: "content", value: content)
            if let first = places.first {
                if !(value("content", of: metas[first]) ?? "").hasSameSpelling(as: content) {
                    edits.append(.setAttribute(.meta(first), held))
                }
                remove(Array(places.dropFirst()))
            } else {
                edits.append(.add(attributes: [MetaAttribute(name: "name", value: name), held], text: nil))
            }
        }
        calibre(calibreSeries, at: names, hold: wanted.series)
        calibre(calibreSeriesIndex, at: indexes, hold: position.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil ? position : "")
        return edits + removed.map { .remove($0) }
    }

    /// Whether the package `index` lists reads as holding `series`, as far as
    /// it can hold it: what a save checks before it keeps what it wrote.
    static func packageNames(_ series: EPUBSeries, in index: XMLElementIndex) -> Bool {
        seriesEdits(for: series, in: index).isEmpty
            && namedDetails(in: index).series == NamedDetails(series: series.name).series
    }

#if os(macOS)
    /// Makes `edits` in `doc`, the Mac's writer's tree, adding new elements to
    /// `metadata`.
    static func apply(_ edits: [SeriesEdit], to doc: XMLDocument, metadata: XMLElement?) {
        // The places are those of the document as it was.
        let index = XMLElementIndex(doc)
        /// The element at `place`.
        func element(at place: ElementPlace) -> XMLElement? {
            let named = index.elements(named: place.name)
            return named.indices.contains(place.ordinal) ? named[place.ordinal] : nil
        }
        /// Gives `element` `attribute`, in place of its own of that name.
        func set(_ attribute: MetaAttribute, of element: XMLElement?) {
            guard let node = XMLNode.attribute(withName: attribute.name, stringValue: attribute.value) as? XMLNode else { return }
            element?.removeAttribute(forName: attribute.name)
            element?.addAttribute(node)
        }
        // A new element is named as the metadata element is.
        let prefix = metadata?.name?.split(separator: ":").dropLast().first.map { "\($0):" } ?? ""
        for edit in edits {
            switch edit {
            case .setText(let place, let text):
                element(at: place)?.stringValue = text
            case .setAttribute(let place, let attribute):
                set(attribute, of: element(at: place))
            case .remove(let place):
                element(at: place)?.detach()
            case .add(let attributes, let text):
                let new = XMLElement(name: prefix + "meta")
                for attribute in attributes { set(attribute, of: new) }
                if let text { new.stringValue = text }
                metadata?.addChild(new)
            }
        }
    }
#endif

    /// The package's unique identifier is independent of any additional
    /// ISBNs. Keep the existing fallback for packages without this link.
    static func packageIdentifier(in index: XMLElementIndex) -> XMLElement? {
        guard let id = index.elements(named: "package").first?.attribute(forName: "unique-identifier")?.stringValue,
              !id.isEmpty,
              let own = index.elements(named: "identifier").first(where: { $0.attribute(forName: "id")?.stringValue == id }),
              own.stringValue?.nonBlank != nil else { return nil }
        return own
    }

    /// Read and edit exactly the same credits, including the narrator
    /// elements used by books with recorded speech.
    static func contributors(_ role: String, in index: XMLElementIndex, roles: [String: [String]]) -> [XMLElement] {
        (index.elements(named: "creator") + index.elements(named: "contributor"))
            .filter { hasRole(role, $0, refinedRoles: roles) && name(of: $0) != nil }
    }

    /// Media Overlay narrators have no role attribute or refinement.
    static func mediaNarrators(in index: XMLElementIndex) -> [XMLElement] {
        index.elements(named: "meta").filter { isBookProperty($0, "media:narrator") }
    }

    /// Keep a person once per role, including an unqualified contributor.
    /// An unqualified creator, by contrast, belongs in the byline.
    static func additionalCredits(in index: XMLElementIndex, roles: [String: [String]]) -> [(XMLElement, NamedDetails.Contributor)] {
        var result: [(XMLElement, NamedDetails.Contributor)] = []
        for kind in ["creator", "contributor"] {
            for node in index.elements(named: kind) {
                guard let name = name(of: node) else { continue }
                // Keep a free-form role's spelling. The four roles with
                // dedicated fields are recognized in either case.
                var codes = self.roles(of: node, refinedRoles: roles, preservingCase: true).map {
                    ["aut", "nrt", "trl", "edt"].contains($0.lowercased()) ? $0.lowercased() : $0
                }
                if codes.isEmpty, kind == "contributor" { codes.append("") }
                for code in codes where code != "aut" && code != "nrt" {
                    result.append((node, NamedDetails.Contributor(name, role: code)))
                }
            }
        }
        return result
    }

    /// The series, the book's number there, the narrators and the authors
    /// named by the package (FR110, FR114, B390). Reuse the authors when
    /// the caller has already read them for the primary author field.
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
    static func namedDetails(in index: XMLElementIndex, authors: [String]? = nil) -> NamedDetails {
        let metas = index.elements(named: "meta")
        /// What the meta element called `name` holds, as EPUB 2 writes one.
        func content(_ name: String) -> String? {
            metas.first { $0.attribute(forName: "name")?.stringValue == name }?.attribute(forName: "content")?.stringValue
        }

        let positions = refinements("group-position", in: index)
        let collections = seriesCollections(in: index).map {
            (name: $0.element.stringValue, number: positions[$0.id]?.first, type: $0.type)
        }
        let custom = content(calibreSeries)?.nonBlank.map { (name: $0, number: content(calibreSeriesIndex), type: "") }
        let series = collections.first { $0.type == "series" } ?? custom
            ?? collections.first { $0.type == nil } ?? collections.first

        let roles = refinements("role", in: index)
        let narrators = contributors("nrt", in: index, roles: roles).compactMap(name(of:))
        var details = NamedDetails(
            series: series?.name, number: series?.number,
            narrators: narrators.isEmpty ? mediaNarrators(in: index).compactMap(\.stringValue) : narrators
        )
        let names = authors ?? authorNames(in: index)
        if names.count > 1 { details.authors = names }
        details.setContributors(additionalCredits(in: index, roles: roles).map(\.1))
        details.subjects = NamedDetails.list(index.elements(named: "subject").compactMap(\.stringValue))
        details.bookDescription = index.elements(named: "description").firstResult {
            $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nonBlank
        }
        return details
    }
}
