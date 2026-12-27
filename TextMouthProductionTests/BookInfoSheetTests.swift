import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The Book Information sheet as VoiceOver meets it: one way to close
/// without saving, the Cancel button that Escape presses, beside Save. A
/// Close button in the sheet's header did the same as Cancel until October
/// 6, 2026, so VoiceOver met two controls for it; the user asked for such
/// duplicate controls to go.
///
/// The buttons are read as an accessibility client reads them, as VoiceOver
/// does.
@MainActor
final class BookInfoSheetTests: XCTestCase {
    /// The same fields are editable with or without an EPUB file.
    private let metadata = EPUBMetadata(
        title: "Ferry Timetable", author: "Harbour Board", publisher: "", publicationDate: "",
        isbn: "", language: "en", identifier: "", epubVersion: "3.0"
    )

    /// Among the sheet's buttons are one Cancel and the Save button, and no
    /// Close.
    func testTheSheetOffersOneWayToCloseWithoutSaving() throws {
        let sheet = EPUBMetadataEditor(metadata: metadata, canWriteToFile: true) { _, _, _ in .success(nil) }

        try withHostedControls(sheet) { controls in
            XCTAssertTrue(controls.contains { $0.label == EPUBMetadataSaveWording.writeBackToggleTitle })
            let buttons = controls.filter { $0.role == .button }.map(\.label)
            XCTAssertEqual(buttons.filter { $0 == "Cancel" }.count, 1, "Cancel is not the one way to close: \(buttons)")
            XCTAssertFalse(buttons.contains("Close"), "The header's Close button is back: \(buttons)")
            XCTAssertTrue(
                buttons.contains(EPUBMetadataSaveWording.saveButtonLabel(writesToFile: false)),
                "No Save button: \(buttons)"
            )
        }
    }

    /// Metadata can use the rich fields even when the reader cannot write the file.
    func testLibraryOnlyEditorOmitsTheFileSwitchButKeepsSave() throws {
        let sheet = EPUBMetadataEditor(metadata: metadata, canWriteToFile: false) { _, _, _ in .success(nil) }
        try withHostedControls(sheet) { controls in
            XCTAssertFalse(controls.contains { $0.label == EPUBMetadataSaveWording.writeBackToggleTitle })
            let save = EPUBMetadataSaveWording.saveButtonLabel(writesToFile: false)
            XCTAssertTrue(controls.contains { $0.role == .button && $0.label == save })
        }
    }
}
