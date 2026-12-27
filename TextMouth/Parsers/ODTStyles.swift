import Foundation

// MARK: - What a Style Says

/// A font size as a style writes it: a length, or a share of the size of
/// the style it is based on.
package enum ODTFontSize: Equatable {
    /// A size in points.
    case points(Double)
    /// A percentage of the inherited size (`150%` is 1.5).
    case factor(Double)

    /// The size in a style's `fo:font-size` (`12pt`, `0.5in`, `1.2cm`,
    /// `10mm`, `16px`, `1pc`, or `120%`), or nil for a value that is none
    /// of these or not a sane size.
    package init?(_ value: String?) {
        guard let text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        // The units a length can have, with their size in points.
        let units: [(suffix: String, points: Double)] = [
            ("pt", 1), ("in", 72), ("cm", 72 / 2.54), ("mm", 72 / 25.4), ("px", 0.75), ("pc", 12),
        ]
        if text.hasSuffix("%"), let percent = Double(text.dropLast()), percent.isFinite, percent > 0, percent <= 10_000 {
            self = .factor(percent / 100)
        } else if let unit = units.first(where: { text.hasSuffix($0.suffix) }),
                  let amount = Double(text.dropLast(unit.suffix.count)),
                  amount.isFinite, amount > 0, amount * unit.points <= 1_000 {
            self = .points(amount * unit.points)
        } else {
            return nil
        }
    }

    /// This size where it is based on `inherited` (a size in points).
    package func applied(to inherited: Double) -> Double {
        switch self {
        case .points(let points): return points
        case .factor(let factor): return min(inherited * factor, 1_000)
        }
    }
}

/// What one style states, or what a style and the styles it is based on
/// state together. A property a style leaves unsaid is nil, so it is
/// inherited.
package struct ODTStyleProperties: Equatable {
    /// `style:parent-style-name`: the style this one is based on.
    package var parent: String?
    /// `style:list-style-name`: the list a paragraph of the style belongs to.
    package var listStyleName: String?
    /// The master page the style names (`style:master-page-name`), on which a
    /// paragraph or table of the style begins a page; empty for one that says
    /// it names none.
    var masterPage: String?
    /// Whether the style names a master page.
    package var hasMasterPage: Bool? { masterPage.map { !$0.isEmpty } }
    /// `style:default-outline-level`: the heading level of a paragraph of
    /// the style; 0 when the style declares none (an empty value).
    package var outlineLevel: Int?
    /// Bold (`fo:font-weight`).
    package var bold: Bool?
    /// Italic (`fo:font-style`).
    package var italic: Bool?
    /// Hidden text (`text:display`).
    package var hidden: Bool?
    /// The size of the text (`fo:font-size`).
    package var fontSize: ODTFontSize?
    /// A page break before (`fo:break-before`) and after (`fo:break-after`).
    package var breaksBefore: Bool?
    package var breaksAfter: Bool?
    /// A line above or below the paragraph (`fo:border` and the like), as in
    /// Writer's style Horizontal Line.
    var hasLine: Bool?

    /// These properties, with each one `child` states put over them: a
    /// style that is based on this one.
    package func overridden(by child: ODTStyleProperties) -> ODTStyleProperties {
        var merged = self
        merged.listStyleName = child.listStyleName ?? listStyleName
        merged.masterPage = child.masterPage ?? masterPage
        merged.outlineLevel = child.outlineLevel ?? outlineLevel
        merged.bold = child.bold ?? bold
        merged.italic = child.italic ?? italic
        merged.hidden = child.hidden ?? hidden
        merged.breaksBefore = child.breaksBefore ?? breaksBefore
        merged.breaksAfter = child.breaksAfter ?? breaksAfter
        merged.hasLine = child.hasLine ?? hasLine
        // A size that is a share of the inherited one is a share of this
        // style's, whose own size may itself be a share of the one before.
        switch (fontSize, child.fontSize) {
        case (_, nil): merged.fontSize = fontSize
        case (.points(let base)?, .factor?): merged.fontSize = .points(child.fontSize?.applied(to: base) ?? base)
        case (.factor(let base)?, .factor(let own)?): merged.fontSize = .factor(min(base * own, 10_000))
        default: merged.fontSize = child.fontSize
        }
        return merged
    }
}

/// How a level of a list is marked.
package enum ODTListMarker: Equatable {
    /// Numbered (`text:list-level-style-number`).
    case number(start: Int)
    /// Bulleted (`text:list-level-style-bullet` and `-image`).
    case bullet
    /// A level that shows no mark: a number style whose format is empty.
    case none
}

// MARK: - The Styles of a Document

/// The styles of an OpenDocument text document: the paragraph, text, and
/// table styles of `styles.xml` and of the automatic styles of
/// `content.xml`, and the list styles, kept by name. It resolves a style
/// through `style:parent-style-name`, with a guard against a chain that
/// loops (a hostile file can name a style as its own ancestor).
package final class ODTStyleSheet {
    /// The most styles a document may define. Real documents define
    /// hundreds; a file that defines more is not a document.
    package static let maximumStyles = 100_000

    /// The longest chain of parents followed.
    private static let longestChain = 64

    /// The size of text a style chain does not size: Word's and Writer's
    /// default.
    private static let defaultPoints = 12.0

    /// The styles, by family (`paragraph`, `text`, `table`) and name. The
    /// default style of a family (`style:default-style`) is kept under the
    /// empty name.
    private var styles: [String: [String: ODTStyleProperties]] = [:]
    /// The marks of each list style's levels, by list style name and level
    /// (1 is the outermost).
    private var lists: [String: [Int: ODTListMarker]] = [:]
    /// The styles already resolved, by family and name.
    private var resolved: [String: ODTStyleProperties] = [:]
    /// The master pages, whose headers and footers stand on the pages (DR16);
    /// empty unless they are read.
    var masterPages = ODTMasterPages()
    /// How many styles and list styles have been added.
    package private(set) var count = 0

    /// Adds a style of `family` named `name` (empty for the family's
    /// default).
    package func add(_ properties: ODTStyleProperties, family: String, name: String) {
        styles[family, default: [:]][name] = properties
        resolved.removeAll()
        count += 1
    }

    /// Adds a list style and the marks of its levels.
    package func addList(named name: String, levels: [Int: ODTListMarker]) {
        lists[name] = levels
        count += 1
    }

    /// The mark of `level` (1 is the outermost) of the list style `name`,
    /// or nil when the document defines no such level.
    package func marker(ofList name: String?, level: Int) -> ODTListMarker? {
        name.flatMap { lists[$0]?[level] }
    }

    /// The properties the style `name` of `family` states with those of
    /// every style it is based on, put over the family's default. Nil `name`
    /// gives the default alone; a name the document does not define does too.
    package func properties(family: String, name: String?) -> ODTStyleProperties {
        let key = family + "\u{0}" + (name ?? "")
        if let known = resolved[key] { return known }
        // The chain, the style first, with a guard against loops.
        let found = OfficeStyleChain.walk(
            from: name, limit: Self.longestChain, lookup: { self.styles[family]?[$0] }, parent: { $0.parent }
        )
        // The family's default first, then from the oldest ancestor down.
        var merged = styles[family]?[""] ?? ODTStyleProperties()
        for style in found.styles.reversed() { merged = merged.overridden(by: style) }
        // A paragraph of the styles Title and Subtitle, or of the base style
        // Heading that Writer's headings and titles are based on, is a heading
        // though the style names no outline level, as the DOCX and rich-text
        // readers read their "Title" (level 1) and "Subtitle" (level 2).
        // The name of a parent the document does not define counts too.
        if family == "paragraph", merged.outlineLevel == nil {
            let named = found.names.union(found.next.map { [$0] } ?? [])
            // Writer bases Subtitle on Heading too, so it is asked first.
            if named.contains("Subtitle") {
                merged.outlineLevel = 2
            } else if named.contains("Title") || named.contains("Heading") {
                merged.outlineLevel = 1
            }
        }
        resolved[key] = merged
        return merged
    }

    /// The size of text in points where no style says: the default
    /// paragraph style's, or 12.
    package var defaultPointSize: Double {
        properties(family: "paragraph", name: nil).fontSize?.applied(to: Self.defaultPoints) ?? Self.defaultPoints
    }
}

// MARK: - Reading the Styles

/// Reads the style definitions of a part: all of `styles.xml`, and the
/// styles of `content.xml` or a flat document, which come before the body.
/// The content reader hands it the elements it does not read itself
/// (`ODTStyleCollector.handles(_:)`).
package final class ODTStyleCollector {
    /// The style sheet the definitions go into.
    package let sheet: ODTStyleSheet

    /// Reads the master pages, whose text is skipped unless headers and
    /// footers are read.
    private var masterPages = MarginReading.current.readsHeadersAndFooters ? ODTMasterPageCollector() : nil

    /// The style being defined: its family, its name, and what it says.
    private var style: (family: String, name: String, properties: ODTStyleProperties)?
    /// The list style being defined, and the marks of its levels so far.
    private var list: (name: String, levels: [Int: ODTListMarker])?

    /// A collector that adds the styles it reads to `sheet`.
    package init(sheet: ODTStyleSheet) {
        self.sheet = sheet
    }

    /// Whether `name` is a style element that this collector reads.
    package static func handles(_ name: String) -> Bool {
        name.hasPrefix("style:") || name.hasPrefix("text:list-style") || name.hasPrefix("text:list-level-style")
    }

    /// Whether `name` holds master pages, whose headers and footers are text:
    /// a reader of styles skips it whole, unless they are to be read.
    func skips(_ name: String) -> Bool {
        masterPages == nil && (name == "style:master-page" || name == "office:master-styles")
    }

    /// Whether a master page is open, so that every element and word is this
    /// collector's.
    var isInMasterPage: Bool { masterPages?.isOpen == true }

    /// Text inside the element open now: a header's or a footer's.
    func characters(_ text: String) {
        masterPages?.characters(text)
    }

    /// An element starts. Whether the sheet outgrew its limit is for the
    /// caller to ask (`ODTStyleSheet.count`).
    package func start(_ name: String, attributes: [String: String]) {
        if masterPages?.start(name, attributes, styles: sheet) == true { return }
        switch name {
        case "style:style":
            style = (attributes["style:family"] ?? "", attributes["style:name"] ?? "", ODTStyleProperties(
                parent: attributes["style:parent-style-name"],
                listStyleName: attributes["style:list-style-name"],
                masterPage: attributes["style:master-page-name"],
                // An empty value, or one that is no number, declares no level (0):
                // it is not inherited from the style this one is based on.
                outlineLevel: attributes["style:default-outline-level"].map { Int($0) ?? 0 }
            ))
        case "style:default-style":
            style = (attributes["style:family"] ?? "", "", ODTStyleProperties())
        case "style:text-properties":
            guard style != nil else { return }
            readTextProperties(attributes)
        case "style:paragraph-properties", "style:table-properties":
            guard style != nil else { return }
            style?.properties.breaksBefore = attributes["fo:break-before"].map(Self.isPageBreak)
            style?.properties.breaksAfter = attributes["fo:break-after"].map(Self.isPageBreak)
            let borders = ["fo:border", "fo:border-top", "fo:border-bottom"].compactMap { attributes[$0] }
            if !borders.isEmpty { style?.properties.hasLine = borders.contains { !$0.contains("none") } }
        case "text:list-style":
            list = (attributes["style:name"] ?? "", [:])
        case "text:list-level-style-number":
            // An empty format shows no number.
            let empty = attributes["style:num-format"]?.isEmpty == true
            let start = ListLevelFormat.number(attributes["text:start-value"]) ?? 1
            addLevel(attributes, empty ? .none : .number(start: start))
        case "text:list-level-style-bullet", "text:list-level-style-image":
            addLevel(attributes, .bullet)
        default:
            break
        }
    }

    /// An element ends.
    package func end(_ name: String) {
        if isInMasterPage {
            if let finished = masterPages?.end(name) { sheet.masterPages.add(finished) }
            return
        }
        switch name {
        case "style:style", "style:default-style":
            if let finished = style { sheet.add(finished.properties, family: finished.family, name: finished.name) }
            style = nil
        case "text:list-style":
            if let finished = list { sheet.addList(named: finished.name, levels: finished.levels) }
            list = nil
        default:
            break
        }
    }

    /// Reads `style:text-properties` into the style being defined.
    private func readTextProperties(_ attributes: [String: String]) {
        if let weight = attributes["fo:font-weight"] {
            // CSS weights: a number from 600 up, and "bold", are bold.
            style?.properties.bold = weight == "bold" || (Int(weight).map { $0 >= 600 } ?? false)
        }
        if let slant = attributes["fo:font-style"] {
            style?.properties.italic = slant == "italic" || slant == "oblique"
        }
        if let size = ODTFontSize(attributes["fo:font-size"]) {
            style?.properties.fontSize = size
        }
        if let display = attributes["text:display"] {
            // "true" shows the text, "none" hides it, and "condition" hides
            // it when the condition is "none".
            style?.properties.hidden = display == "none" || (display == "condition" && attributes["text:condition"] == "none")
        }
    }

    /// Adds the level a `text:list-level-style-…` element defines to the
    /// list style being defined.
    private func addLevel(_ attributes: [String: String], _ marker: ODTListMarker) {
        guard list != nil, let level = attributes["text:level"].flatMap({ Int($0) }), (1...10).contains(level) else { return }
        list?.levels[level] = marker
    }

    /// Whether a `fo:break-before` or `fo:break-after` value breaks the page.
    private static func isPageBreak(_ value: String) -> Bool {
        value == "page"
    }
}

// MARK: - styles.xml

/// Reads the styles of `styles.xml`, or of any part that holds only
/// style definitions, into a sheet.
package final class ODTStylesReader: ODTXMLReader {
    private let collector: ODTStyleCollector

    /// Prepares to read `data`, the part at `file`, into `sheet`.
    package init(data: Data, file: String, sheet: ODTStyleSheet) {
        collector = ODTStyleCollector(sheet: sheet)
        super.init(data: data, file: file)
    }

    /// A style element starts; the master pages' text is skipped, unless it
    /// is to be read.
    package override func startElement(_ name: String, attributes: [String: String]) {
        if collector.skips(name) { return skipSubtree() }
        collector.start(name, attributes: attributes)
    }

    /// Text: a header's or a footer's.
    package override func characters(_ text: String) {
        collector.characters(text)
    }

    /// A style element ends, and the style is added.
    package override func endElement(_ name: String) {
        collector.end(name)
        // A style is added where it ends, so this is where the limit is met.
        if collector.sheet.count > ODTStyleSheet.maximumStyles { fail(TextutilConverter.Failure.unreadable(.odt)) }
    }
}

// MARK: - Looks from Styles

extension OfficeRun {
    /// This run with the text properties `properties` state put over it.
    package func applying(_ properties: ODTStyleProperties) -> OfficeRun {
        var run = applying(
            bold: properties.bold, italic: properties.italic,
            size: properties.fontSize.map { OfficeRun.halfPoints($0.applied(to: Double(size) / 2)) }
        )
        if let hidden = properties.hidden { run.hidden = hidden }
        return run
    }
}
