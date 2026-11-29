import Foundation

// MARK: - Paths Between the Parts of an Office Open XML Package

/// How the parts of an Office Open XML package (a PowerPoint presentation,
/// FMT33) name one another: a part's relationships are in a part beside it,
/// and each relationship's target is a path relative to the part that owns
/// it. A package is untrusted input, and its parts are only ever looked up
/// among the archive's entries (`ODTDocumentReader.Package`), never written
/// anywhere, so a target that points outside the package (`../../x`) names
/// no file on disk: here it names no part at all.
enum OfficePartPaths {

    /// The path, from the package's root, of the part a relationship of the
    /// part at `source` names as `target`: `../slides/slide1.xml` from
    /// `ppt/notesSlides/notesSlide1.xml` is `ppt/slides/slide1.xml`, and a
    /// target that begins with `/` is already from the root. Nil for a
    /// target that climbs out of the package, is empty, or names a folder:
    /// such a relationship names no part.
    static func resolve(_ target: String, relativeTo source: String) -> String? {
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
    static func relationshipsPath(ofPartAt path: String) -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let name = components.last else { return "_rels/.rels" }
        return (components.dropLast() + ["_rels", "\(name).rels"]).joined(separator: "/")
    }
}
