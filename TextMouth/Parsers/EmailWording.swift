import TextMouthArchives
import TextMouthBase

/// Labels added when mail becomes a book, and why it can't be read. Keep the
/// sender's date and time zone as written, just as we keep their name and the
/// subject.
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

    /// A line of a mailbox past the limit, which it names.
    static var lineTooLong: String {
        // Translators: Why a mailbox, a file with several email messages, could not be imported: a single line in it is too long. %@ is the longest line TextMouth reads, with its unit, such as "1 MB".
        InterfaceText.line("email.lineTooLong", "This mailbox file has a line longer than \(ArchiveFigures.size(Int64(EmailMailbox.lineLimit))), the most TextMouth reads in one line.")
    }

    /// The headers of a message past the limit, which it names.
    static var headersTooLong: String {
        // Translators: Why an email file could not be imported. Headers are the lines at the start of a message that give its subject, its sender and the way it came. %@ is the most TextMouth reads of them, with its unit, such as "262 KB".
        InterfaceText.line("email.headersTooLong", "This email file has a message whose headers, such as its subject and sender, are longer than \(ArchiveFigures.size(Int64(EmailPart.headerLimit))), the most TextMouth reads.")
    }
}
