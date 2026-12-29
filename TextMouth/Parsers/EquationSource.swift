import Foundation
import TextMouthBase

/// A previous reader can lose every letter of a formula. The cache alone
/// cannot identify these books. The page-reader version asks this question
/// once, on the maintenance queue, only for an unchanged source and cache.
package enum EquationSource {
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
            case .html: return try check(DocumentByteLimit.contents(of: file), office: false)
            case .odt, .slides, .docx:
                if DocumentSourceCheck.beginsAsMarkup(file) {
                    return try check(DocumentByteLimit.contents(of: file), office: format == .docx)
                }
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
                    return check(data, office: false)
                }
            case .daisy: break
            default: return false
            }

            let package = try DAISYParser.makeFileProvider(from: file)
            return package.listFiles().contains { path in
                let name = path.lowercased()
                let office = format == .docx || (format == .slides && name.hasPrefix("ppt/"))
                if office {
                    guard name.hasSuffix(".xml"), name.hasPrefix(format == .docx ? "word/" : "ppt/") else { return false }
                } else if format == .odt || format == .slides {
                    guard name == "content.xml" || name.hasSuffix("/content.xml") else { return false }
                } else {
                    guard ["xhtml", "html", "htm", "xht", "xml", "dtbook", ""].contains((name as NSString).pathExtension) else {
                        return false
                    }
                }
                guard let data = try? package.readFile(at: path) else { return false }
                return check(data, office: office)
            }
        } catch { return false }
    }

    /// ASCII tag names agree in all single-byte encodings. Only UTF-16
    /// and UTF-32 require decoding before searching the markup.
    private static func check(_ data: Data, office: Bool) -> Bool {
        let bytes = data.prefix(1_000).contains(0) ? Array(TextFileDecoder.markupText(data).utf8) : Array(data)
        return hasEquation(in: bytes, office: office)
    }

    /// Skip comments, quoted attributes and raw text. In Office XML the
    /// mathematical run is m:oMath, while w:oMath is only a setting.
    static func hasEquation(in bytes: [UInt8], office: Bool = false) -> Bool {
        var scanner = MarkupScanner(bytes: bytes)
        while true {
            switch scanner.next() {
            case .startTag(let tag):
                let name = scanner.lowercasedName(tag.name)
                if office {
                    if name == "omath" || (name.hasSuffix(":omath") && name != "w:omath") { return true }
                } else if Equation.isMath(name) { return true }
                if tag.isSelfClosing { continue }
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
