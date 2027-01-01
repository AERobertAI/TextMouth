import Foundation
import SwiftSoup
import TextMouthBase

/// A previous reader can lose every letter of a formula. The cache alone
/// cannot identify these books. The page-reader version asks this question
/// once, on the maintenance queue, only for an unchanged source and cache.
/// The words that TextMouth has stopped reading (FU148) are looked for in
/// the same documents.
package enum EquationSource {
    /// Only HTML treats a title as raw text. A DTBook title can hold math.
    enum Markup { case html, xml, office }

    /// Look in text-bearing parts, using the readers' own bounded openers.
    /// Never rebuild a book on the strength of a missing or unreadable part.
    package static func contains(in file: URL, format: BookFormat) -> Bool {
        do {
            switch format {
            case .kfx: return try KFXParser.hasMathML(in: file)
            case .html, .epub, .mobi, .daisy:
                // Some KFX files have the older .azw name.
                if format == .mobi, try KFXSignature.kind(ofFileAt: file) == .container { return try KFXParser.hasMathML(in: file) }
                return try hasDocument(in: file, format: format, where: check)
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
            default: return false
            }
        } catch { return false }
    }

    /// Whether `isWanted` says so of a document that the words of `file`, a
    /// web page, an EPUB, a Kindle or a DAISY book, come from. Each is asked
    /// once, and passed over when it can't be read.
    private static func hasDocument(in file: URL, format: BookFormat, where isWanted: (Data, Markup) -> Bool) throws -> Bool {
        let paths: [String], markup: Markup, read: (String) throws -> Data?
        switch format {
        case .html: return try isWanted(DocumentByteLimit.contents(of: file), .html)
        case .mobi: return try MOBIBook.markup(in: MOBIParser.mappedContents(of: file)).contains { isWanted(Data($0), .html) }
        case .epub:
            // The manifest identifies text even with an unfamiliar
            // extension. Inspect each chapter once, skipping resources
            // and XHTML outside the book's reading order.
            let (archive, path, opf) = try EPUBParser.openPackage(at: file)
            paths = EPUBParser.readingOrderPaths(archive: archive, opfPath: path, opfData: opf).map(\.path)
            markup = .html
            read = { try archive.file(at: $0).map { try EPUBParser.data(of: $0, in: archive.archive) } }
        case .daisy:
            let provider = try daisyPackage(file)
            if let contents = DAISYParser.nccPath(in: provider.listFiles()) {
                // Its contents name the chapters.
                let navigation = try DAISYParser.navigation202(from: provider, includesPages: false)
                paths = [contents] + navigation.references.map { ParserUtilities.splitFragment($0).path }
                markup = .html
            } else {
                paths = try DAISYParser.dtbookPaths(in: provider, orderingBySMIL: false)
                markup = .xml
            }
            read = { try provider.readFile(at: $0) }
        default: return false
        }
        var seen = Set<String>()
        return paths.contains { path in
            guard seen.insert(path).inserted, let data = try? read(path) else { return false }
            return isWanted(data, markup)
        }
    }

    // MARK: - Words No Longer Read (FU148)

    /// The elements whose words TextMouth read until FU146.
    private static let silencedTags = PublicationSemantics.unreadTags.subtracting(["script", "style"])

    /// How many letters and digits `file`'s pages hold in ruby's notes and
    /// in the words in place of a film, a recording or a script. Nil when no
    /// text stands there, and no picture, which was read by its description
    /// or a note. Only a page with such a tag is parsed. DTBook has none.
    package static func silencedLetters(in file: URL, format: BookFormat) -> Int? {
        var letters = 0, isFound = false
        _ = try? hasDocument(in: file, format: format) { data, markup in
            guard markup == .html, hasTag(in: tagBytes(of: data), where: silencedTags.contains) else { return false }
            let html = TextFileDecoder.markupText(data)
            guard let page = try? MarkupGuard.parse(html) else { return false }
            let flow = PublicationSemantics.ReadingFlow(source: html)
            var waiting = [page.body() ?? page]
            while let element = waiting.popLast() {
                let tag = element.tagName().lowercased()
                if silencedTags.contains(tag), !flow.isHidden(element) {
                    let words = (try? element.text()) ?? ""
                    letters += letterCount(words)
                    isFound = isFound || !words.isEmpty || (try? element.select("img").first()) != nil
                } else if !flow.excludes(element, tag: tag) {
                    waiting += element.children().array()
                }
            }
            return false // The search goes on, so every page is counted.
        }
        return isFound ? letters : nil
    }

    /// The letters and digits of `markdown`, a stored text, without its
    /// pictures, the addresses of its links and its markers. The signs of
    /// the text itself stand behind a backslash and go first.
    package static func letters(ofStoredText markdown: String) -> Int {
        letterCount([#"\\."#, #"(?:!\[[^\]\n]*)?\]\((?:<[^>\n]*>)?[^)\n]*\)|<!--.*?-->"#].reduce(markdown) {
            $0.replacingOccurrences(of: $1, with: "", options: .regularExpression)
        })
    }

    /// The letters and digits of `text`, which count alike in any script.
    private static func letterCount(_ text: String) -> Int {
        text.unicodeScalars.lazy.filter(CharacterSet.alphanumerics.contains).count
    }

    // MARK: - Formulas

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
    /// its inventory to stay inside the package.
    private static func daisyPackage(_ file: URL) throws -> DAISYFileProvider {
        if DAISYParser.isPackageEntryFile(file) || (file.isFolder && !DAISYParser.packageEntryPoints(in: file).isEmpty) {
            return ListedFileProvider(inventory: try DAISYPackageInventory.make(for: file))
        }
        return try DAISYParser.makeFileProvider(from: file)
    }

    /// Whether a part of a book holds a formula.
    private static func check(_ data: Data, as markup: Markup) -> Bool { hasEquation(in: tagBytes(of: data), as: markup) }

    /// ASCII tag names agree in all single-byte encodings. Only UTF-16
    /// and UTF-32 require decoding before searching the markup.
    private static func tagBytes(of data: Data) -> [UInt8] {
        data.prefix(1_000).contains(0) ? Array(TextFileDecoder.markupText(data).utf8) : Array(data)
    }

    /// In Office XML the mathematical run is m:oMath, while w:oMath is only
    /// a setting.
    static func hasEquation(in bytes: [UInt8], as markup: Markup = .html) -> Bool {
        hasTag(in: bytes, as: markup) { name in
            markup == .office ? name == "omath" || (name.hasSuffix(":omath") && name != "w:omath") : Equation.isMath(name)
        }
    }

    /// Whether a tag opens an element whose name, in lower case, `isWanted`.
    /// Skip comments, quoted attributes and raw text.
    private static func hasTag(in bytes: [UInt8], as markup: Markup = .html, where isWanted: (String) -> Bool) -> Bool {
        var scanner = MarkupScanner(bytes: bytes)
        while true {
            switch scanner.next() {
            case .startTag(let tag):
                let name = scanner.lowercasedName(tag.name)
                if isWanted(name) { return true }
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
