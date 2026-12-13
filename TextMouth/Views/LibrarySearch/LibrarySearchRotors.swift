import SwiftUI

/// One entry of a Search Library rotor: its words, and the row it moves to,
/// by the row's ID in the list.
struct LibrarySearchRotorEntry: Identifiable, Equatable, Sendable {
    /// The ID of the row the entry moves to.
    let id: String
    /// What the rotor reads for it.
    let label: String

    /// Each book's entry: its heading, at its first match, or at its Show
    /// All row when it lists no match. A book that lists neither has none.
    static func books(in sections: [LibrarySearchSection]) -> [LibrarySearchRotorEntry] {
        sections.compactMap { section in
            if let first = section.rows.first {
                return LibrarySearchRotorEntry(id: first.id, label: section.group.heading)
            }
            guard section.more == .showAll else { return nil }
            return LibrarySearchRotorEntry(id: section.showAllRowID, label: section.group.heading)
        }
    }

    /// Each listed match's entry, as its row speaks it.
    static func matches(in sections: [LibrarySearchSection]) -> [LibrarySearchRotorEntry] {
        sections.flatMap { section in
            section.rows.map { LibrarySearchRotorEntry(id: $0.id, label: $0.spokenLabel) }
        }
    }
}

/// The results' rotors, the Mac window's and the iPhone screen's alike:
/// Books, moving to each book's first row, and Matches, moving to each match
/// listed, each entry its row's words. The list's rows carry the IDs the
/// entries name: a match row its own, and a Show All row its section's
/// `showAllRowID`.
struct LibrarySearchRotors: ViewModifier {
    /// What the list shows.
    let sections: [LibrarySearchSection]

    func body(content: Content) -> some View {
        content
            .accessibilityRotor(LibrarySearchWording.booksRotor) {
                ForEach(LibrarySearchRotorEntry.books(in: sections)) { entry in
                    AccessibilityRotorEntry(entry.label, id: entry.id)
                }
            }
            .accessibilityRotor(LibrarySearchWording.matchesRotor) {
                ForEach(LibrarySearchRotorEntry.matches(in: sections)) { entry in
                    AccessibilityRotorEntry(entry.label, id: entry.id)
                }
            }
    }
}
