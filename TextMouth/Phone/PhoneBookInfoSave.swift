import Foundation

/// What the three kinds of the iPhone's Edit Details (`PhoneBookDetailsEditor`)
/// share about saving. It compiles on both apps, so the tests of both bundles
/// check it.
enum PhoneBookInfoSave {
    /// A title must have something besides whitespace.
    static func hasTitle(_ title: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Keep both waits for VoiceOver to land, checking the originating
    /// screen again before each attempt to confirm the successful save.
    @MainActor
    static func say(_ saved: String, isCurrent: (@MainActor () -> Bool)?) {
        VoiceOverAnnouncer.afterSheetCloses {
            PhoneAnnouncer.sayResult(saved) { isCurrent?() ?? true }
        }
    }
}
