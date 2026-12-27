import TextMouthBase

/// Commands shared by the Mac and iPhone. Read the current language on
/// every use, including when a sheet stays open across a language change.
enum CommonWording {
    static var done: String {
        // Translators: Button that closes a sheet or ends editing when no separate Save is needed.
        InterfaceText.line("common.done", "Done")
    }

    static var delete: String {
        // Translators: Command that deletes the chosen item or confirms its deletion.
        InterfaceText.line("common.delete", "Delete")
    }

    static var apply: String {
        // Translators: Button that applies the chosen changes or corrections.
        InterfaceText.line("common.apply", "Apply")
    }

    static var rename: String {
        // Translators: Button that gives a folder or other item a new name.
        InterfaceText.line("common.rename", "Rename")
    }

    static var edit: String {
        // Translators: Command or heading for editing the chosen item.
        InterfaceText.line("common.edit", "Edit")
    }

    static var stop: String {
        // Translators: Command to stop playback, recording or work in progress. Also the Stop key and the choice to stop when a book ends.
        InterfaceText.line("common.stop", "Stop")
    }

    static var save: String {
        // Translators: Command that saves a recording, a file or changes made in an editor.
        InterfaceText.line("common.save", "Save")
    }

    static var ok: String {
        // Translators: Button that acknowledges an alert and closes it.
        InterfaceText.line("common.ok", "OK")
    }

    static var close: String {
        // Translators: Command that closes a window, sheet or panel.
        InterfaceText.line("common.close", "Close")
    }

    static var cancel: String {
        // Translators: Button that dismisses a question without proceeding, cancels an operation or leaves a sheet without saving.
        InterfaceText.line("common.cancel", "Cancel")
    }
}
