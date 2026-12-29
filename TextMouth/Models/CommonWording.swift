import TextMouthBase

/// Commands shared by the Mac and iPhone. Read the current language on
/// every use, including when a sheet stays open across a language change.
enum CommonWording {
    static var done: String {
        // Translators: Button closing a sheet or ending editing when no Save is needed.
        InterfaceText.line("common.done", "Done")
    }

    static var delete: String {
        // Translators: Command deleting the chosen item or confirming deletion.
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
        // Translators: Command stopping playback/recording/work; Stop key; end-of-book choice.
        InterfaceText.line("common.stop", "Stop")
    }

    static var save: String {
        // Translators: Command saving a recording, file, or editor changes.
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
        // Translators: Button dismissing a dialog, canceling an action, or closing without saving.
        InterfaceText.line("common.cancel", "Cancel")
    }
}
