import TextMouthBase

/// Labels added when mail becomes a book. Keep the sender's date and
/// time zone as written, just as we keep their name and the subject.
enum EmailWording {
    static var format: String {
        // Translators: Book format for an email message or a mailbox containing several messages.
        InterfaceText.line("email.format", "Email")
    }

    static var noSubject: String {
        // Translators: Heading of a message without a subject line.
        InterfaceText.line("email.noSubject", "No subject")
    }

    /// The From field in a message heading.
    static func from(_ sender: String) -> String {
        // Translators: Part of a message heading. %@ is the sender's name or email address.
        InterfaceText.line("email.from", "From \(sender)")
    }

    /// The Date field in a message heading.
    static func date(_ date: String) -> String {
        // Translators: Part of a message heading. %@ is the date and time as written in the message.
        InterfaceText.line("email.date", "Date \(date)")
    }

    /// An attached file, named without opening it.
    static func attachment(_ name: String) -> String {
        // Translators: A file attached to an email. %@ is the filename.
        InterfaceText.line("email.attachment", "Attachment \(name)")
    }

    static var damaged: String {
        // Translators: An email message or mailbox could not be imported.
        InterfaceText.line("email.damaged", "This email file is damaged or incomplete. Get a fresh copy and import it again.")
    }
}
