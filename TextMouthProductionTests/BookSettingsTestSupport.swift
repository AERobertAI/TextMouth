import SwiftUI
import XCTest
@testable import TextMouth

// BookSettingsTestSupport.swift: Book Settings (FR112) as the Mac's tests make
// it, opened from the Library or over a reader.

@MainActor
extension XCTestCase {
    /// Book Settings of `book` as the Library opens it: in `library`, or in one
    /// that holds nothing else, with settings of the test's own unless given.
    func bookSettings(
        of book: Book, in library: LibraryViewModel? = nil, settings: SettingsViewModel? = nil, info: LibraryBookInfo = .simple
    ) throws -> BookSettingsModel {
        let library = library ?? {
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book])
            return model
        }()
        return BookSettingsModel(
            book: book, library: library, settings: try settings ?? makeIsolatedSettings("book-settings"), info: info
        )
    }

    /// The sheet of `bookSettings(of:in:settings:info:)`.
    func bookSettingsSheet(
        of book: Book, in library: LibraryViewModel? = nil, settings: SettingsViewModel? = nil, info: LibraryBookInfo = .simple
    ) throws -> BookSettingsSheet {
        let model = try bookSettings(of: book, in: library, settings: settings, info: info)
        return BookSettingsSheet(model)
    }

    /// The text fields of `reader`'s book, as Edit Details… opens them over it.
    func detailsEditor(over reader: ReaderViewModel) -> BookDetailsEditor {
        BookDetailsEditor(model: BookSettingsModel(
            book: reader.book, library: reader.libraryViewModel, settings: reader.settingsViewModel, reader: reader
        ))
    }
}
