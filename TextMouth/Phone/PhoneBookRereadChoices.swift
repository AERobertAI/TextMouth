import Foundation
import TextMouthParsers

/// The lists of choices the iPhone's Book Info opens from its re-read rows
/// (FR33, FR89): Text Encoding, Braille Code, and Braille File Characters.
///
/// The Mac shows each row's items in a pop-up button's menu. The iPhone shows
/// them in its own list of choices (`PhoneChoiceSheet`), which returns
/// VoiceOver's focus where a menu does not, so each row's items are made into
/// that list's choices here: the same items, by the same names, from the same
/// model as the Mac's pop-up (`BookRereadChoosing`). Plain and shared, so the
/// Mac's test host tests what the iPhone lists.
@MainActor
enum PhoneBookRereadChoices {
    /// How long a row waits before it acts, once its list of choices has
    /// closed or Keep This Code was pressed: the app's own wait after a
    /// sheet closes (`VoiceOverAnnouncer.afterSheetDelay`), as the library's
    /// lists of choices wait. VoiceOver's focus is back on the row by then,
    /// since it is returned after the shorter `PhoneListFocus.settleDelay`,
    /// so the question that follows, or a refusal's words, come after that
    /// landing and are not cut off by it. No time of this row's own.
    static let waitAfterListCloses: Duration = .seconds(VoiceOverAnnouncer.afterSheetDelay)

    /// The choices of a row whose list has no groups (Text Encoding, Braille
    /// File Characters): every item of `model`, in its order, each by the
    /// name the Mac's pop-up lists it by (`BookRereadChoosing.name(of:)`), so
    /// the item selected says what decided it, as "Windows-1251 (Cyrillic),
    /// guessed".
    static func plain<Model: BookRereadChoosing>(of model: Model) -> [PhoneChoiceGroup<Model.Item>] {
        [group(of: model.items, in: model)]
    }

    /// The choices of the Braille Code row: the tables `model` offers, in
    /// groups, one for each language under its name as a heading, as the
    /// iPhone's Settings lists them for the Braille code of new books
    /// (`PhoneSettingsModel.brailleTableGroups(codes:)`), each by the same
    /// words. The book's own table says when it was guessed, as its row
    /// does. A table of the book's that this device does not offer, such as
    /// one of a Mac's own, stands last, in a group with no heading, as it
    /// stands last in the Mac's pop-up. Until the tables are listed the
    /// model has the book's own table alone, and so has the list.
    /// - Parameter codes: The codes offered, which a test may give its own.
    static func brailleCodes(
        of model: BrailleCodeChoiceModel,
        codes: [BrailleCode] = BrailleTableCatalog.offeredCodes
    ) -> [PhoneChoiceGroup<BrailleCodeChoiceModel.Item>] {
        let items = model.items
        // The tables the model offers, by their ids, and what it lists besides (the book's own table, when not offered).
        let offered = Set(items.compactMap { item -> String? in
            if case .table(let id) = item { return id }
            return nil
        })
        let selection = model.selection
        var listed: Set<String> = []
        var groups: [PhoneChoiceGroup<BrailleCodeChoiceModel.Item>] = PhoneSettingsModel.brailleTableGroups(codes: codes)
            .compactMap { language in
                let choices = language.choices.filter { offered.contains($0.id) }.map { choice -> PhoneChoice<BrailleCodeChoiceModel.Item> in
                    listed.insert(choice.id)
                    let item = BrailleCodeChoiceModel.Item.table(choice.id)
                    // The book's own table says who chose it, when that was a guess.
                    let label = item == selection ? BrailleCodeWording.describe(choice.label, origin: model.storedOrigin) : choice.label
                    return PhoneChoice(id: item, label: label)
                }
                return choices.isEmpty ? nil : PhoneChoiceGroup(id: language.id, title: language.title, choices: choices)
            }
        // Whatever the groups do not hold, in the model's order: the book's own table before the tables are listed, and one
        // this device does not offer.
        let rest = items.filter { item in
            if case .table(let id) = item { return !listed.contains(id) }
            return true
        }
        if !rest.isEmpty {
            groups.append(group(of: rest, in: model))
        }
        return groups
    }

    /// One group with no heading of `items`, each named as `model` names it.
    private static func group<Model: BookRereadChoosing>(of items: [Model.Item], in model: Model) -> PhoneChoiceGroup<Model.Item> {
        PhoneChoiceGroup(id: "", title: nil, choices: items.map { PhoneChoice(id: $0, label: model.name(of: $0)) })
    }
}
