import Foundation
import TextMouthBase

/// What the Library tab of Settings says (the design of October 30, 2026,
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md, section 9, "The Library tab"):
/// every label, hint, caption, alert, and announcement of the list of the
/// Library window's views, the same on screen, to VoiceOver, and on a
/// braille display.
enum LibraryViewsSettingsWording {
    // MARK: - The Tab

    /// The tab's name in the Settings window's toolbar.
    static var tabTitle: String {
        // Translators: Library menu, main/Settings tab title, shortcut group, top-level name (spoken and Record save-in).
        InterfaceText.line("common.library", "Library")
    }
    /// The heading above the list.
    static var sectionHeader: String {
        // Translators: Library Settings: heading above views list and VoiceOver list label.
        InterfaceText.line("libraryViewsSettings.views", "Views")
    }
    /// What the list is, and where a new window opens.
    static var orderCaption: String {
        // Translators: Library Settings: caption explaining list order and default window view.
        InterfaceText.line("libraryViewsSettings.orderCaption", "The View pop-up of a Library window offers these views in this order. A new window opens at the first one offered.")
    }
    /// The phone offers commands on each row. Read their actual names
    /// here too, even if someone has changed the interface words.
    static var phoneVisibilityCaption: String {
        let always = showAction(.always)
        let applicable = showAction(.whenApplicable)
        let hide = showAction(.hidden)
        // Translators: iPhone Library views caption. %1$@: Show Always. %2$@: Show When Applicable. %3$@: Hide.
        return InterfaceText.line("libraryViewsSettings.visibilityCaptionPhone", "\(always) offers a view even when empty. \(applicable) offers it only when it lists something. \(hide) leaves it out. The current view stays open until you choose another.")
    }

    /// What the three visibilities do, and that a window keeps its view.
    static var visibilityCaption: String {
        // Translators: Library Settings: caption explaining the three visibilities.
        InterfaceText.line("libraryViewsSettings.visibilityCaption", "Always offers a view all the time. When Applicable offers it only while it lists something: the Reading List while it holds a book, episode, or article, and Feeds while there is a feed. Hidden leaves it out. A window keeps its view until you choose another.")
    }

    // MARK: - The List

    /// What VoiceOver calls the list.
    static var listLabel: String {
        // Translators: Library Settings: heading above views list and VoiceOver list label.
        InterfaceText.line("libraryViewsSettings.views", "Views")
    }

    /// A view's row as VoiceOver reads it and a braille display shows it, in
    /// one element: "Reading List, built in, always, 5 of 6".
    static func rowLabel(name: String, isBuiltIn: Bool, visibility: LibraryViewVisibility, number: Int, count: Int) -> String {
        // The row's two words, localized on their own and joined by commas as the row has always been.
        let origin = isBuiltIn ? builtIn : custom
        let visibilityText = visibilityWord(visibility)
        // Translators: Library Settings: VoiceOver and braille row label. %1$@: name. %2$@: built in or custom. %3$@: lowercase visibility. %4$lld: position. %5$lld: total.
        return InterfaceText.line("libraryViewsSettings.rowLabel", "\(name), \(origin), \(visibilityText), \(number: number) of \(number: count)")
    }

    /// The row's word for a view TextMouth made.
    static var builtIn: String {
        // Translators: Library Settings row tag for a built-in view.
        InterfaceText.line("libraryViewsSettings.builtIn", "built in")
    }
    /// The row's word for a view the listener made.
    static var custom: String {
        // Translators: Library Settings row tag for a user-made view.
        InterfaceText.line("libraryViewsSettings.custom", "custom")
    }

    /// A visibility as the row says it, in a sentence: "always", "when
    /// applicable", or "hidden".
    static func visibilityWord(_ visibility: LibraryViewVisibility) -> String {
        switch visibility {
        case .always:
            // Translators: Lowercase visibility in Library view row spoken label.
            return InterfaceText.line("libraryViewsSettings.visibilityWord.always", "always")
        case .whenApplicable:
            // Translators: Lowercase visibility in Library view row spoken label.
            return InterfaceText.line("libraryViewsSettings.visibilityWord.applicable", "when applicable")
        case .hidden:
            // Translators: Lowercase visibility in Library view row spoken label.
            return InterfaceText.line("libraryViewsSettings.visibilityWord.hidden", "hidden")
        }
    }

    /// A visibility as the Visibility pop-up names it: "Always", "When
    /// Applicable", or "Hidden".
    static func visibilityName(_ visibility: LibraryViewVisibility) -> String {
        switch visibility {
        // Translators: Library Settings: Visibility pop-up choice.
        case .always: return InterfaceText.line("libraryViewsSettings.visibilityName.always", "Always")
        // Translators: Library Settings: Visibility pop-up choice.
        case .whenApplicable: return InterfaceText.line("libraryViewsSettings.visibilityName.applicable", "When Applicable")
        // Translators: Library Settings: Visibility pop-up choice.
        case .hidden: return InterfaceText.line("libraryViewsSettings.visibilityName.hidden", "Hidden")
        }
    }

    /// Folders' row hint: what it shows.
    static var foldersHint: String {
        // Translators: Library Settings: row hint for Folders.
        InterfaceText.line("libraryViewsSettings.foldersHint", "Shows one folder at a time")
    }
    /// The Reading List's row hint: what it shows.
    static var readingListHint: String {
        // Translators: Library Settings: row hint for Reading List.
        InterfaceText.line("libraryViewsSettings.readingListHint", "Shows the books in the order you arrange")
    }

    // MARK: - Commands

    /// The command that moves a view one place up, as a VoiceOver action
    /// and a context menu item.
    static var moveUpAction: String {
        // Translators: Menu/button/VoiceOver action moving a book, filter preset, substitution rule, or view up.
        InterfaceText.line("common.moveUp", "Move Up")
    }
    /// The command that moves a view one place down.
    static var moveDownAction: String {
        // Translators: Menu/button/VoiceOver action moving a book, filter preset, substitution rule, or view down.
        InterfaceText.line("common.moveDown", "Move Down")
    }
    /// The command that gives a view `visibility`: "Show Always", "Show When
    /// Applicable", or "Hide".
    static func showAction(_ visibility: LibraryViewVisibility) -> String {
        switch visibility {
        // Translators: Library Settings: visibility menu command.
        case .always: return InterfaceText.line("libraryViewsSettings.showAction.always", "Show Always")
        // Translators: Library Settings: visibility menu command.
        case .whenApplicable: return InterfaceText.line("libraryViewsSettings.showAction.whenApplicable", "Show When Applicable")
        // Translators: Library Settings: visibility menu command.
        case .hidden: return InterfaceText.line("libraryViewsSettings.showAction.hidden", "Hide")
        }
    }
    /// The command that makes a custom copy of a view.
    static var duplicateAction: String {
        // Translators: Library Settings command making a custom copy of a view.
        InterfaceText.line("libraryViewsSettings.duplicateAction", "Duplicate")
    }
    /// The command that deletes a custom view, asking first.
    static var deleteAction: String {
        // Translators: Library Settings command deleting a custom view; asks first.
        InterfaceText.line("libraryViewsSettings.deleteAction", "Delete…")
    }
    /// The command that gives a built-in view back its own, asking first.
    static var restoreAction: String {
        // Translators: Library Settings command restoring a built-in view; asks first.
        InterfaceText.line("libraryViewsSettings.restoreAction", "Restore Default…")
    }

    // MARK: - Visibility

    /// The Visibility pop-up's visible label.
    static var visibilityTitle: String {
        // Translators: Library Settings: visible label of Visibility pop-up.
        InterfaceText.line("libraryViewsSettings.visibilityTitle", "Visibility")
    }
    /// The Visibility pop-up's spoken label, naming the view it sets.
    static func visibilityLabel(name: String) -> String {
        // Translators: Library Settings: spoken label of Visibility pop-up. %@: view name.
        InterfaceText.line("libraryViewsSettings.visibilityLabel", "Visibility of \(name)")
    }
    /// The Visibility pop-up's hint.
    static var visibilityHint: String {
        // Translators: Library Settings: hint of Visibility pop-up.
        InterfaceText.line("libraryViewsSettings.visibilityHint", "Sets when the View pop-up offers this view")
    }
    /// The Visibility pop-up's hint for Folders, whose visibility is fixed.
    static var foldersVisibilityHint: String {
        // Translators: Library Settings: Visibility pop-up hint for Folders (fixed).
        InterfaceText.line("libraryViewsSettings.foldersVisibilityHint", "Folders is always shown: every folder and feed opens there.")
    }

    // MARK: - Moving

    /// The Move Up button's spoken label, naming the view it moves.
    static func moveUpLabel(name: String) -> String {
        // Translators: Library Settings: spoken label of Move Up button. %@: view name.
        InterfaceText.line("libraryViewsSettings.moveUpLabel", "Move \(name) Up")
    }
    /// The Move Down button's spoken label.
    static func moveDownLabel(name: String) -> String {
        // Translators: Library Settings: spoken label of Move Down button. %@: view name.
        InterfaceText.line("libraryViewsSettings.moveDownLabel", "Move \(name) Down")
    }
    /// The Move Up button's hint.
    static var moveUpHint: String {
        // Translators: Library Settings: hint of Move Up button.
        InterfaceText.line("libraryViewsSettings.moveUpHint", "Moves it one place up")
    }
    /// The Move Down button's hint.
    static var moveDownHint: String {
        // Translators: Library Settings: hint of Move Down button.
        InterfaceText.line("libraryViewsSettings.moveDownHint", "Moves it one place down")
    }
    /// Move Up's hint while the view is first, when it is dimmed.
    static var firstInListHint: String {
        // Translators: Library Settings: dimmed Move Up hint for first view.
        InterfaceText.line("libraryViewsSettings.firstInListHint", "The view is first in the list.")
    }
    /// Move Down's hint while the view is last, when it is dimmed.
    static var lastInListHint: String {
        // Translators: Library Settings: dimmed Move Down hint for last view.
        InterfaceText.line("libraryViewsSettings.lastInListHint", "The view is last in the list.")
    }
    /// What VoiceOver says after a move: the view and its new place,
    /// "Reading List, 4 of 6", short enough to hear after each of many
    /// moves.
    static func placeAnnouncement(name: String, number: Int, count: Int) -> String {
        // Translators: Item and position (alert queue, moved view or book). %1$@: name/title. %2$lld: position from 1. %3$lld: total. Keep short.
        InterfaceText.line("common.valueCountOfCount", "\(name), \(number: number) of \(number: count)")
    }

    // MARK: - Duplicate

    /// Duplicate's hint.
    static var duplicateHint: String {
        // Translators: Library Settings: hint of Duplicate command.
        InterfaceText.line("libraryViewsSettings.duplicateHint", "Makes your own view with these conditions and sort.")
    }
    /// Duplicate's hint for Folders and the Reading List, when it is dimmed.
    static var duplicateUnavailableHint: String {
        // Translators: Library Settings: dimmed Duplicate hint for Folders and Reading List.
        InterfaceText.line("libraryViewsSettings.duplicateUnavailableHint", "Folders and the Reading List have no conditions to copy.")
    }
    /// What VoiceOver says after Duplicate: the copy and its place.
    static func duplicated(name: String, number: Int, count: Int) -> String {
        // Translators: Library Settings: announced after Duplicate. %1$@: copy name. %2$lld: position. %3$lld: total.
        InterfaceText.line("libraryViewsSettings.duplicated", "Made \(name), \(number: number) of \(number: count).")
    }

    // MARK: - Delete

    /// Delete…'s hint.
    static var deleteHint: String {
        // Translators: Library Settings: hint of Delete… command.
        InterfaceText.line("libraryViewsSettings.deleteHint", "Deletes the view. What it lists stays in the library.")
    }
    /// Delete…'s hint for a built-in view, when it is dimmed.
    static var deleteBuiltInHint: String {
        // Translators: Library Settings: dimmed Delete… hint for built-in views.
        InterfaceText.line("libraryViewsSettings.deleteBuiltInHint", "A built-in view can be hidden, not deleted.")
    }
    /// The question Delete… asks.
    static func deleteTitle(name: String) -> String {
        // Translators: Library Settings: Delete… confirmation title. %@: view name.
        InterfaceText.line("libraryViewsSettings.deleteTitle", "Delete the view “\(name)”?")
    }
    /// Deleting the current view changes which view the phone shows,
    /// without deleting anything the view lists.
    static var phoneDeleteMessage: String {
        // Translators: iPhone confirmation message for deleting a Library view.
        InterfaceText.line("libraryViewsSettings.deleteMessagePhone", "This deletes the view’s conditions and sort. Its books, episodes, articles, and feeds stay in the library. If this view is open, another takes its place.")
    }

    /// What the question says Delete does, and what it keeps on the Mac.
    static var deleteMessage: String {
        // Translators: Library Settings: confirmation message for Delete….
        InterfaceText.line("libraryViewsSettings.deleteMessage", "Its conditions and sort are deleted. The books, episodes, articles, and feeds it lists stay in the library, and a Library window showing it shows another view.")
    }
    /// What VoiceOver says once the view is deleted.
    static func deleted(name: String) -> String {
        // Translators: Announced after deleting a Library view or feed. %@: view name, or list of deleted feed parts.
        InterfaceText.line("common.deletedValue", "Deleted \(name).")
    }

    // MARK: - Restore Default

    /// Restore Default…'s hint.
    static var restoreHint: String {
        // Translators: Library Settings: hint of Restore Default… command.
        InterfaceText.line("libraryViewsSettings.restoreHint", "Gives the view back the name, conditions, sort, and limit TextMouth gave it.")
    }
    /// Restore Default…'s hint for a built-in view as TextMouth made it, or
    /// Folders or the Reading List, when it is dimmed.
    static var restoreUnchangedHint: String {
        // Translators: Library Settings: dimmed Restore Default… hint for unchanged built-ins, Folders, Reading List.
        InterfaceText.line("libraryViewsSettings.restoreUnchangedHint", "This view is as TextMouth made it.")
    }
    /// Restore Default…'s hint for a view the listener made, when it is
    /// dimmed.
    static var restoreCustomHint: String {
        // Translators: Library Settings: dimmed Restore Default… hint for custom views.
        InterfaceText.line("libraryViewsSettings.restoreCustomHint", "A view you made has no default to restore.")
    }
    /// The question Restore Default… asks.
    static func restoreTitle(name: String) -> String {
        // Translators: Library Settings: Restore Default… confirmation title. %@: view name.
        InterfaceText.line("libraryViewsSettings.restoreTitle", "Restore “\(name)” to its default?")
    }
    /// What the question says Restore Default does, and what it keeps.
    static var restoreMessage: String {
        // Translators: Library Settings: confirmation message for Restore Default.
        InterfaceText.line("libraryViewsSettings.restoreMessage", "Its name, conditions, sort, and limit go back to TextMouth's own. Its place in the list and when it is offered stay as they are.")
    }
    /// The question's button that restores.
    static var restoreButton: String {
        // Translators: Library Settings: confirmation button for Restore Default.
        InterfaceText.line("libraryViewsSettings.restoreButton", "Restore Default")
    }
    /// What VoiceOver says once the view is restored, by its restored name.
    static func restored(name: String) -> String {
        // Translators: Library Settings: announced after restoring a view. %@: restored view name.
        InterfaceText.line("libraryViewsSettings.restored", "Restored \(name).")
    }

    // MARK: - Added October 31, 2026 (the review of team/views)

    /// New View… and Duplicate's hint at the limit, when they are dimmed,
    /// and Save's problem there (finding 1).
    static var viewLimit: String {
        // Translators: Library Settings: dimmed hint of New View and Duplicate, and Save error at limit. %lld: view limit.
        InterfaceText.line("libraryViewsSettings.viewLimit", "The Library holds at most \(number: LibraryViewDefinitionList.entryLimit) views.")
    }

    /// What Restore Default says, changing nothing, when another view has
    /// the shipped name `name` (finding 5).
    static func restoreNameTaken(name: String) -> String {
        // Translators: Library Settings: Restore Default error when shipped name is taken. %@: view name.
        InterfaceText.line("libraryViewsSettings.restoreNameTaken", "Another view is named \(name). Rename it first, then restore this view.")
    }

    /// What VoiceOver says after a row's action or the context menu gives
    /// the view `name` a visibility (finding 12): "Feeds, hidden", "Feeds,
    /// shown always", "Feeds, shown when applicable". The pop-up says its
    /// own new value.
    static func visibilityChanged(name: String, to visibility: LibraryViewVisibility) -> String {
        switch visibility {
        // Translators: Library Settings: announced after visibility row action or menu. %@: view name.
        case .always: return InterfaceText.line("libraryViewsSettings.visibilityChanged.always", "\(name), shown always")
        // Translators: Library Settings: announced after visibility row action or menu. %@: view name.
        case .whenApplicable: return InterfaceText.line("libraryViewsSettings.whenApplicable", "\(name), shown when applicable")
        // Translators: Library Settings: announced after visibility row action or menu. %@: view name.
        case .hidden: return InterfaceText.line("libraryViewsSettings.visibilityChanged.hidden", "\(name), hidden")
        }
    }

    /// What VoiceOver says once a view is deleted, naming the view selected
    /// now and its place (finding 13): "Deleted Mine. Feeds selected, 6 of
    /// 6."
    static func deleted(name: String, selected: String, number: Int, count: Int) -> String {
        // Translators: Library Settings: announced after deleting a view. %1$@: deleted view. %2$@: selected view. %3$lld: position. %4$lld: total.
        InterfaceText.line("libraryViewsSettings.deleted", "Deleted \(name). \(selected) selected, \(number: number) of \(number: count).")
    }

    // MARK: - Views a Later TextMouth Wrote

    /// What the tab says of entries this TextMouth cannot read: "1 view
    /// needs a newer TextMouth. It is kept as it is, and not offered."
    static func unreadableCaption(count: Int) -> String {
        // Translators: Library Settings caption for views from a newer TextMouth. %lld: view count.
        InterfaceText.line("libraryViewsSettings.unreadableCaption", "\(number: count) views need a newer TextMouth. They are kept as they are, and not offered.")
    }
}
