import Foundation
import TextMouthBase

/// A previous reader can lose every letter of a formula. The cache alone
/// cannot identify these books. The page-reader version asks this question
/// once, on the maintenance queue, only for an unchanged source and cache.
package enum EquationSource {
    /// Only HTML treats a title as raw text. A DTBook title can hold math.
    enum Markup { case html, xml, office }

    /// Look in text-bearing parts, using the readers' own bounded openers.
    /// Never rebuild a book on the strength of a missing or unreadable part.
    package static func contains(in file: URL, format: BookFormat) -> Bool {
        do {
            switch format {
            case .kfx: return try KFXParser.hasMathML(in: file)
            case .mobi:
                // Some KFX files have the older .azw name.
                if try KFXSignature.kind(ofFileAt: file) == .container { return try KFXParser.hasMathML(in: file) }
                return try MOBIBook.markup(in: MOBIParser.mappedContents(of: file)).contains { hasEquation(in: $0) }
            case .html: return try check(DocumentByteLimit.contents(of: file), as: .html)
            case .docx:
                let package = try ODTDocumentReader.Package(at: file, mediaType: nil)
                /// Only Word's document, notes, comments and linked
                /// margins can contribute words. The glossary cannot.
                func hasMath(_ path: String) -> Bool {
                    guard let data = try? package.part(path) else { return false }
                    return check(data, as: .office)
                }
                let parts = [DOCXParser.Part.document, DOCXParser.Part.footnotes, DOCXParser.Part.endnotes, DOCXParser.Part.comments]
                if parts.contains(where: hasMath) { return true }
                let links = try OfficeRelationships(of: DOCXParser.Part.document, in: package, damaged: { DOCXParserError.invalidArchive })
                return links.parts(ofKinds: ["header", "footer"]).contains(where: hasMath)
            case .odt, .slides:
                if DocumentSourceCheck.beginsAsMarkup(file) {
                    return try check(DocumentByteLimit.contents(of: file), as: .xml)
                }
                let package = try ODTDocumentReader.Package(at: file, mediaType: nil)
                if format == .slides, let result = try powerPointContainsMath(package) { return result }
                let path = ODTDocumentReader.Package.contentPath
                guard let data = try package.part(path) else { return false }
                let formulas = try package.formulas()
                guard !formulas.isEmpty else { return check(data, as: .xml) }
                let objects = FormulaReferences(data: data, file: path)
                objects.formulas = formulas
                try objects.read()
                return objects.found
            case .epub:
                // The manifest identifies text even with an unfamiliar
                // extension. Inspect each chapter once, skipping resources
                // and XHTML outside the book's reading order.
                let (archive, path, opf) = try EPUBParser.openPackage(at: file)
                let chapters = EPUBParser.readingOrderPaths(archive: archive, opfPath: path, opfData: opf)
                var seen = Set<String>()
                return chapters.contains { chapter in
                    guard seen.insert(chapter.path).inserted, let entry = archive.file(at: chapter.path),
                          let data = try? EPUBParser.data(of: entry, in: archive.archive) else { return false }
                    return check(data, as: .html)
                }
            case .daisy: return try daisyContainsMath(file)
            default: return false
            }
        } catch { return false }
    }

    /// A package may contain an unused formula. Follow the same object
    /// links as Writer and Impress without converting any of their text.
    private final class FormulaReferences: ODTXMLReader {
        private(set) var found = false

        /// Stop at the first embedded formula or link to a readable one.
        override func startElement(_ name: String, attributes: [String: String]) {
            if Equation.isMath(name) || (name == "draw:object" && linkedEquation(attributes["xlink:href"]) != nil) {
                found = true
                finishEarly()
            }
        }
    }

    /// Only the presentation determines which parts hold slides. A deck
    /// without a presentation part may be an OpenDocument package.
    private static func powerPointContainsMath(_ package: ODTDocumentReader.Package) throws -> Bool? {
        let budget = SlideReadingBudget()
        guard let (show, links) = try PPTXDeckReader.presentation(in: package, budget: budget) else { return nil }
        var seen = Set<String>()
        /// A slide and its linked parts share the deck reader's size bound.
        func hasMath(_ path: String) throws -> Bool {
            guard seen.insert(path).inserted, let data = try? package.part(path) else { return false }
            try budget.spend(part: data)
            return check(data, as: .office)
        }
        for id in show.slideRelationshipIDs {
            guard let path = links.part(for: id), !seen.contains(path) else { continue }
            if try hasMath(path) { return true }
            let slide = try PPTXDeckReader.relationships(ofPartAt: path, in: package, budget: budget)
            if try slide.parts(ofKinds: ["notesSlide", "diagramData", "chart"]).contains(where: hasMath) { return true }
        }
        return false
    }

    /// A loose DAISY package can share a folder with another book. Use
    /// its inventory to stay inside the package, then its own text list.
    private static func daisyContainsMath(_ file: URL) throws -> Bool {
        let provider: DAISYFileProvider
        if DAISYParser.isPackageEntryFile(file) || (file.isFolder && !DAISYParser.packageEntryPoints(in: file).isEmpty) {
            provider = ListedFileProvider(inventory: try DAISYPackageInventory.make(for: file))
        } else {
            provider = try DAISYParser.makeFileProvider(from: file)
        }
        let html = DAISYParser.nccPath(in: provider.listFiles()) != nil
        let paths: [String]
        if html {
            let navigation = try DAISYParser.navigation202(from: provider, includesPages: false)
            paths = navigation.references.map { ParserUtilities.splitFragment($0).path }
        } else {
            paths = try DAISYParser.dtbookPaths(in: provider, orderingBySMIL: false)
        }
        var seen = Set<String>()
        return paths.contains { path in
            guard seen.insert(path).inserted, let data = try? provider.readFile(at: path) else { return false }
            return check(data, as: html ? .html : .xml)
        }
    }

    /// ASCII tag names agree in all single-byte encodings. Only UTF-16
    /// and UTF-32 require decoding before searching the markup.
    private static func check(_ data: Data, as markup: Markup) -> Bool {
        let bytes = data.prefix(1_000).contains(0) ? Array(TextFileDecoder.markupText(data).utf8) : Array(data)
        return hasEquation(in: bytes, as: markup)
    }

    /// Skip comments, quoted attributes and raw text. In Office XML the
    /// mathematical run is m:oMath, while w:oMath is only a setting.
    static func hasEquation(in bytes: [UInt8], as markup: Markup = .html) -> Bool {
        var scanner = MarkupScanner(bytes: bytes)
        while true {
            switch scanner.next() {
            case .startTag(let tag):
                let name = scanner.lowercasedName(tag.name)
                if markup == .office {
                    if name == "omath" || (name.hasSuffix(":omath") && name != "w:omath") { return true }
                } else if Equation.isMath(name) { return true }
                if markup != .html || tag.isSelfClosing { continue }
                switch name {
                case "script": _ = scanner.skipRawText(.script, name: name)
                case "style": _ = scanner.skipRawText(.plain, name: name)
                case "title", "textarea": _ = scanner.skipRawText(.replaceable, name: name)
                default: break
                }
            case .finished: return false
            default: break
            }
        }
    }
}
