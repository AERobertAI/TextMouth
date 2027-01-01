import Foundation
import TextMouthBase

// MARK: - Paths Between the Parts of an Office Open XML Package

/// How the parts of an Office Open XML package (a PowerPoint presentation,
/// FMT33) name one another: a part's relationships are in a part beside it,
/// and each relationship's target is a path relative to the part that owns
/// it. A package is untrusted input, and its parts are only ever looked up
/// among the archive's entries (`ODTDocumentReader.Package`), never written
/// anywhere, so a target that points outside the package (`../../x`) names
/// no file on disk: here it names no part at all.
package enum OfficePartPaths {

    /// The path, from the package's root, of the part a relationship of the
    /// part at `source` names as `target`: `../slides/slide1.xml` from
    /// `ppt/notesSlides/notesSlide1.xml` is `ppt/slides/slide1.xml`, and a
    /// target that begins with `/` is already from the root. Nil for a
    /// target that climbs out of the package, is empty, or names a folder:
    /// such a relationship names no part.
    package static func resolve(_ target: String, relativeTo source: String) -> String? {
        // A target is a URI reference: what follows `#` or `?` names no part.
        let reference = target.prefix { $0 != "#" && $0 != "?" }
        let path = reference.removingPercentEncoding ?? String(reference)
        // No path at all would name the source's own folder.
        guard !path.isEmpty else { return nil }
        var components: [Substring] = []
        if !path.hasPrefix("/") {
            // The folder of the source part.
            components = Array(source.split(separator: "/", omittingEmptySubsequences: true).dropLast())
        }
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".":
                continue
            case "..":
                // Above the root there is nothing of the package's.
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default:
                components.append(component)
            }
        }
        guard !components.isEmpty, !path.hasSuffix("/") else { return nil }
        return components.joined(separator: "/")
    }

    /// The path of the relationships part of the part at `path`:
    /// `ppt/slides/_rels/slide1.xml.rels` for `ppt/slides/slide1.xml`, and
    /// the package's own `_rels/.rels` for the empty path.
    package static func relationshipsPath(ofPartAt path: String) -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let name = components.last else { return "_rels/.rels" }
        return (components.dropLast() + ["_rels", "\(name).rels"]).joined(separator: "/")
    }
}

// MARK: - The Relationships of One Part

/// The relationships of one part of an Office Open XML package (a workbook,
/// FMT35, or a presentation, FMT33): where each ID leads inside the package,
/// and as what. They are read by the parser every Office Open XML reader
/// shares (`DOCXRelationshipsParser`), and each target is the path
/// `OfficePartPaths` makes of it, so one that climbs out of the package
/// names no part.
package struct OfficeRelationships {
    /// An unresolved link is reported by the part that contains it.
    static let missingTarget = "a listed part has no usable target" // l10n: no (a parser's damage reason)
    /// The part the relationships belong to, which their targets are relative to.
    package let source: String
    /// Each relationship's target as written, by its ID.
    private(set) var targets: [String: String] = [:]
    /// Each relationship's kind, a URI whose end says what the target is, by its ID.
    private var types: [String: String] = [:]
    /// The IDs of the relationships that lead outside the package.
    private var externalIDs: Set<String> = []

    /// Reads the relationships of the part at `source`: those in the
    /// `_rels` folder beside it (the package's own `_rels/.rels` for the
    /// empty path). A part without that file has none.
    /// - Parameters:
    ///   - examine: called with the relationships part's bytes before they
    ///     are parsed, so a reader can count them against its budget.
    ///   - damaged: makes the error thrown for a damaged relationships
    ///     part, since the parser's own error names a Word document.
    /// - Throws: `damaged()`, whatever `examine` throws, and `ImportCancelled`.
    package init(
        of source: String, in package: ODTDocumentReader.Package,
        examine: (Data) throws -> Void = { _ in }, damaged: () -> Error
    ) throws {
        let file = OfficePartPaths.relationshipsPath(ofPartAt: source)
        let data = try package.part(file)
        if let data { try examine(data) }
        guard let links = try ImportCancellation.attempt({ try Self(of: source, data: data) }) else { throw damaged() }
        self = links
    }

    /// Word reads through its own ZIP index and keeps the parser's
    /// diagnosis, including the path of a damaged relationships part.
    init(of source: String, data: Data?) throws {
        self.source = source
        guard let data else { return }
        let file = OfficePartPaths.relationshipsPath(ofPartAt: source)
        let parser = DOCXRelationshipsParser(data: data, file: file)
        targets = try parser.parse()
        types = parser.types
        externalIDs = parser.externalIDs
    }

    /// The path of the part the relationship `id` names; nil for one that
    /// is missing, leads outside the package, or climbs out of it.
    package func part(for id: String) -> String? {
        guard !externalIDs.contains(id), let target = targets[id] else { return nil }
        return OfficePartPaths.resolve(target, relativeTo: source)
    }

    /// The path of the part the relationship `id` names when its kind ends
    /// with `suffix`; nil for another kind, and wherever `part(for:)` is nil.
    package func part(for id: String, ofKind suffix: String) -> String? {
        types[id]?.hasSuffix(suffix) == true ? part(for: id) : nil
    }

    /// The distinct internal parts of the named kinds, such as headers
    /// and footers. Both Office namespaces end their URIs in the same name.
    func parts(ofKinds names: Set<String>) -> [String] {
        var paths = Set<String>()
        for (id, type) in types {
            guard let kind = type.split(separator: "/").last, names.contains(String(kind)),
                  let path = part(for: id) else { continue }
            paths.insert(path)
        }
        return paths.sorted()
    }

    /// The part of the first relationship, by ID, whose kind ends with
    /// `suffix`; nil when none is of that kind. The order makes a damaged
    /// package's choice the same at every reading.
    package func firstPart(ofKind suffix: String) -> String? {
        types.filter { $0.value.hasSuffix(suffix) }.keys.sorted().firstResult(part(for:))
    }

    /// Use a conventional path only when there is no relationship of
    /// this kind. An unusable target cannot authorize some other part.
    func firstPart(ofKind suffix: String, otherwise path: String) -> String? {
        types.values.contains { $0.hasSuffix(suffix) } ? firstPart(ofKind: suffix) : path
    }
}
