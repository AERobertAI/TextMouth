import Foundation

// MARK: - The Series and the Narrator a Package Names

extension EPUBParser {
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
            metas.filter {
                $0.attribute(forName: "property")?.stringValue == property && $0.attribute(forName: "refines") == nil
                    && $0.stringValue?.nonBlank != nil
            }
        }

        let types = refinements("collection-type", in: index), positions = refinements("group-position", in: index)
        let collections = properties("belongs-to-collection").map { collection in
            let id = collection.attribute(forName: "id")?.stringValue ?? ""
            let type = types[id]?.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (name: collection.stringValue, number: positions[id]?.first, type: type)
        }
        let custom = content("calibre:series")?.nonBlank.map { (name: $0, number: content("calibre:series_index"), type: "") }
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
