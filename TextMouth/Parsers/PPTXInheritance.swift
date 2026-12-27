import Foundation

// MARK: - A Paragraph's Bullet, From the File

/// What one step of the file says of a paragraph's bullet: the choice group
/// `EG_TextBullet` of ECMA-376 part 1, 21.1.2.4 (`a:buNone`, `a:buAutoNum`,
/// `a:buChar`, `a:buBlip`). A step that says nothing is `nil` where one of
/// these is asked for, and the next step is looked at.
package enum PPTXBullet: Equatable {
    /// No bullet: the search ends here.
    case noBullet
    /// A character or picture as a bullet.
    case bulleted
    /// An automatic number or letter: its scheme (`type`) and the number it
    /// begins at (`startAt`, ECMA-376 part 1, 21.1.2.4.1).
    case numbered(scheme: String, startAt: Int)

    /// The numbers `startAt` may name (`ST_TextBulletStartAtNum`).
    private static let startNumbers = 1...32_767

    /// The bullet the element `name` names; nil for any other element.
    init?(element name: String, attributes: [String: String]) {
        switch name {
        case "a:buNone":
            self = .noBullet
        case "a:buChar", "a:buBlip":
            self = .bulleted
        case "a:buAutoNum":
            let start = attributes["startAt"].flatMap { Int($0) } ?? 1
            self = .numbered(
                scheme: attributes["type"] ?? "arabicPeriod", // l10n: no (a name inside the file format)
                startAt: min(max(start, Self.startNumbers.lowerBound), Self.startNumbers.upperBound)
            )
        default:
            return nil
        }
    }

    /// The kind of list the slide model names for this bullet.
    var listKind: SlideParagraph.ListKind {
        switch self {
        case .noBullet: return .none
        case .bulleted: return .bulleted
        case .numbered: return .numbered
        }
    }

    /// The Latin and Roman schemes of DrawingML and their PowerPoint
    /// 2000 equivalents ([MS-PPT] 2.13.28). Delimiters still distinguish
    /// separate runs when the counter compares the original schemes.
    var numberStyle: NumberedListParts.Style? {
        guard case .numbered(let scheme, _) = self else { return nil }
        switch scheme {
        case "alphaLcPeriod", "alphaLcParenBoth", "alphaLcParenR", "0", "8", "9": return .lowerLetter
        case "alphaUcPeriod", "alphaUcParenBoth", "alphaUcParenR", "1", "10", "11": return .upperLetter
        case "romanLcPeriod", "romanLcParenBoth", "romanLcParenR", "4", "5", "6": return .lowerRoman
        case "romanUcPeriod", "romanUcParenBoth", "romanUcParenR", "7", "14", "15": return .upperRoman
        default: return nil
        }
    }
}

// MARK: - A List Style

/// The bullets one list style gives (`a:lstStyle` of a shape, or
/// `p:titleStyle`, `p:bodyStyle`, `p:otherStyle`, or `p:notesStyle` of a
/// master; ECMA-376 part 1, 21.1.2.4.12): one for each level (`a:lvl1pPr` to
/// `a:lvl9pPr`), and one for every level that names none (`a:defPPr`).
struct PPTXListStyle {
    /// The level 0 to 8 each `a:lvlNpPr` names a bullet for.
    private var levels: [Int: PPTXBullet] = [:]
    /// The bullet of `a:defPPr`.
    private var fallback: PPTXBullet?

    /// The bullet at `level`, or nil when the style says nothing of it.
    func bullet(atLevel level: Int) -> PPTXBullet? { levels[level] ?? fallback }

    /// Notes `bullet` for `level`, or for every level when `level` is nil.
    mutating func set(_ bullet: PPTXBullet, level: Int?) {
        if let level {
            levels[level] = bullet
        } else {
            fallback = bullet
        }
    }
}

/// Gathers the bullets of the list style that is open, from the elements a
/// part's reader passes it.
struct PPTXListStyleCollector {
    /// The level element open: a level, or `nil` within `a:defPPr`; the
    /// outer nil means no level element is open.
    private var level: Int??
    /// The style gathered so far.
    private(set) var style = PPTXListStyle()

    /// The level an `a:lvlNpPr` element stands for, 0 to 8; nil for another
    /// element.
    private static func level(of name: String) -> Int? {
        guard name.hasPrefix("a:lvl"), name.hasSuffix("pPr"), // l10n: no (names inside the file format)
              let number = Int(name.dropFirst(5).dropLast(3)), (1...9).contains(number) else { return nil }
        return number - 1
    }

    /// An element inside the style starts.
    mutating func start(_ name: String, attributes: [String: String]) {
        if name == "a:defPPr" {
            level = Int??.some(nil)
        } else if let number = Self.level(of: name) {
            level = .some(number)
        } else if let level, let bullet = PPTXBullet(element: name, attributes: attributes) {
            style.set(bullet, level: level)
        }
    }

    /// An element inside the style ends.
    mutating func end(_ name: String) {
        if name == "a:defPPr" || Self.level(of: name) != nil { level = nil }
    }
}

// MARK: - Placeholders

/// What a `p:ph` says of the placeholder it is (ECMA-376 part 1, 19.3.1.36):
/// its type and its index, each nil when the element leaves it out.
struct PPTXPlaceholderKey: Equatable {
    var type: String?
    var index: Int?

    /// The placeholder `p:ph` with these attributes.
    init(_ attributes: [String: String]) {
        type = attributes["type"]
        index = attributes["idx"].flatMap { Int($0) }
    }

    /// The type a placeholder of `type` has on the master, which holds only
    /// titles, a body, and the furniture: a centred title is a title, and a
    /// content, subtitle, chart, table, or other placeholder is a body.
    static func masterType(_ type: String?) -> String {
        switch type {
        case "title", "ctrTitle": return "title" // l10n: no (names inside the file format)
        case "dt", "ftr", "hdr", "sldNum": return type ?? "" // l10n: no (names inside the file format)
        default: return "body" // l10n: no (a name inside the file format)
        }
    }
}

/// Which of a master's text styles a shape takes (ECMA-376 part 1,
/// 19.3.1.52, `p:txStyles`): titles the title style, other placeholders the
/// body style, and text boxes and the furniture the other style. A notes page
/// takes the notes master's notes style (19.3.1.28).
enum PPTXTextStyleKind: Hashable {
    case title, body, other, notes

    /// The kind of the style element `name`; nil for another element.
    init?(element name: String) {
        switch name {
        case "p:titleStyle": self = .title
        case "p:bodyStyle": self = .body
        case "p:otherStyle": self = .other
        case "p:notesStyle": self = .notes
        default: return nil
        }
    }

    /// The style a slide's shape takes whose placeholder is of `type`, nil
    /// for a shape that is no placeholder.
    static func ofSlideShape(placeholderType type: String?) -> PPTXTextStyleKind {
        guard let type else { return .other }
        switch PPTXPlaceholderKey.masterType(type) {
        case "title": return .title // l10n: no (a name inside the file format)
        case "body": return .body // l10n: no (a name inside the file format)
        default: return .other
        }
    }
}

// MARK: - A Layout's or a Master's Styles

/// The list styles of one slide layout, slide master, or notes master.
struct PPTXPartStyles {
    /// A placeholder of the part: its type, and the bullets of its own list
    /// style.
    struct Placeholder {
        var type: String
        var style: PPTXListStyle
    }

    /// The placeholders by index, by type, and by the type a master gives
    /// them: the first of each, so that a part of many shapes is searched in
    /// no time.
    private var byIndex: [Int: Placeholder] = [:]
    private var byType: [String: Placeholder] = [:]
    private var byMasterType: [String: Placeholder] = [:]
    /// The master's text styles.
    var textStyles: [PPTXTextStyleKind: PPTXListStyle] = [:]

    /// Adds a placeholder with the list style `style`.
    mutating func add(_ key: PPTXPlaceholderKey, style: PPTXListStyle) {
        // A `p:ph` without a type is an object placeholder, without an index
        // the first.
        let type = key.type ?? "obj" // l10n: no (a name inside the file format)
        let placeholder = Placeholder(type: type, style: style)
        if byIndex[key.index ?? 0] == nil { byIndex[key.index ?? 0] = placeholder }
        if byType[type] == nil { byType[type] = placeholder }
        let masterType = PPTXPlaceholderKey.masterType(type)
        if byMasterType[masterType] == nil { byMasterType[masterType] = placeholder }
    }

    /// The layout's placeholder a slide's placeholder `key` takes after: the
    /// one of its index, or else of its type.
    func layoutPlaceholder(for key: PPTXPlaceholderKey) -> Placeholder? {
        key.index.flatMap { byIndex[$0] } ?? byType[key.type ?? "obj"] // l10n: no (a name inside the file format)
    }

    /// The master's placeholder of the master type of `type`.
    func masterPlaceholder(ofType type: String?) -> Placeholder? {
        byMasterType[PPTXPlaceholderKey.masterType(type)]
    }
}

// MARK: - The Inheritance

/// Where a paragraph that names no bullet takes one from, in the order the
/// standard gives (ECMA-376 part 1, 19.3.1.36 for how a placeholder inherits
/// and 21.1.2.4 for a paragraph's properties): the shape's own list style,
/// the layout's placeholder, the master's placeholder, then the master's
/// text style, each at the paragraph's level. The presentation's
/// p:defaultTextStyle applies only where none of those say.
struct PPTXTextInheritance {
    /// The slide's layout; nil for a notes page, and for a slide whose
    /// layout is missing or damaged.
    var layout: PPTXPartStyles?
    /// The slide master, or a notes page's notes master.
    var master: PPTXPartStyles?
    /// The presentation's defaults, absent from notes.
    var defaults = PPTXListStyle()

    /// The bullet of a paragraph at `level` that names none itself, in a
    /// shape whose own list style is `own` and whose placeholder is
    /// `placeholder`; a shape on a notes page takes the notes style.
    func bullet(
        atLevel level: Int, own: PPTXListStyle, placeholder: PPTXPlaceholderKey?, isNotes: Bool
    ) -> PPTXBullet {
        if let found = own.bullet(atLevel: level) { return found }
        var type: String?
        if let placeholder {
            let inLayout = layout?.layoutPlaceholder(for: placeholder)
            // A slide's placeholder often names only its index; the layout's
            // says the type.
            type = placeholder.type ?? inLayout?.type ?? "obj" // l10n: no (a name inside the file format)
            if let found = inLayout?.style.bullet(atLevel: level)
                ?? master?.masterPlaceholder(ofType: type)?.style.bullet(atLevel: level) {
                return found
            }
        }
        let kind = isNotes ? .notes : PPTXTextStyleKind.ofSlideShape(placeholderType: type)
        return master?.textStyles[kind]?.bullet(atLevel: level) ?? defaults.bullet(atLevel: level) ?? .noBullet
    }
}

// MARK: - Counting

/// Counts the items of numbered lists in one shape's text, as PowerPoint
/// does: a level counts on while its paragraphs keep the same scheme and
/// start, deeper levels do not interrupt it, and a paragraph of the level or
/// a shallower one that is not of its list begins the count again.
struct PPTXListCounter {
    /// For each level, the numbering it is in and the last number it gave.
    private var levels: [Int: (bullet: PPTXBullet, number: Int)] = [:]

    /// The number the next paragraph, at `level` with `bullet`, shows; nil
    /// when it is not numbered.
    mutating func number(of bullet: PPTXBullet, atLevel level: Int) -> Int? {
        levels = levels.filter { $0.key <= level }
        guard case .numbered(_, let start) = bullet else {
            levels[level] = nil
            return nil
        }
        let number = levels[level].map { $0.bullet == bullet ? $0.number + 1 : start } ?? start
        levels[level] = (bullet, number)
        return number
    }
}

// MARK: - Reading a Layout or a Master

/// Reads a slide layout, a slide master, or a notes master for the list
/// styles of its placeholders and, on a master, its text styles.
/// `package`, as its superclass is: an internal subclass of it draws the compiler's
/// false "infinite recursion" warning.
package final class PPTXStyleReader: PPTXXMLReader {
    /// What the part holds.
    private(set) var styles = PPTXPartStyles()

    private let budget: SlideReadingBudget
    /// The placeholder of the shape open, once its `p:ph` is read.
    private var placeholder: PPTXPlaceholderKey?
    /// The list style of the shape open.
    private var shapeStyle = PPTXListStyle()
    /// The list style being read, and the master's text style it is, if it is
    /// one and not a shape's.
    private var collector: PPTXListStyleCollector?
    private var textStyleKind: PPTXTextStyleKind?

    /// Prepares to read `data`, the part at `file`.
    init(data: Data, file: String, budget: SlideReadingBudget) {
        self.budget = budget
        super.init(data: data, file: file)
    }

    /// An element starts.
    package override func startElement(_ name: String, attributes: [String: String]) {
        if collector != nil {
            collector?.start(name, attributes: attributes)
        } else if let kind = PPTXTextStyleKind(element: name) {
            textStyleKind = kind
            collector = PPTXListStyleCollector()
        } else {
            switch name {
            case "mc:Fallback":
                skipSubtree()
            case "p:sp":
                placeholder = nil
                shapeStyle = PPTXListStyle()
            case "p:ph":
                placeholder = PPTXPlaceholderKey(attributes)
            case "a:lstStyle":
                collector = PPTXListStyleCollector()
            default:
                break
            }
        }
    }

    /// An element ends.
    package override func endElement(_ name: String) {
        if let kind = textStyleKind, PPTXTextStyleKind(element: name) == kind {
            styles.textStyles[kind] = collector?.style
            textStyleKind = nil
            collector = nil
        } else if textStyleKind == nil, name == "a:lstStyle", let finished = collector {
            shapeStyle = finished.style
            collector = nil
        } else if collector != nil {
            collector?.end(name)
        } else if name == "p:sp", let key = placeholder {
            chargeDeck { try budget.spendBlock() }
            styles.add(key, style: shapeStyle)
            placeholder = nil
        }
    }
}
