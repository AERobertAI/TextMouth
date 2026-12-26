import Foundation
import TextMouthBase

/// RFC 4155 mailboxes, including common mboxo and mboxrd quoting.
/// Keep one message at a time. Neither a missing separator nor a missing
/// newline may make the line buffer grow to the size of the mailbox.
package enum EmailMailbox {
    private static let lineLimit = 1024 * 1024

    // MARK: A Mailbox That Mail Exported

    /// The name of the file of messages in a mailbox that Apple's Mail
    /// exports. Such a mailbox is a folder named "X.mbox" (Mail declares its
    /// type, `com.apple.mail.mbox`, as a folder, and the Finder shows one),
    /// around this file, which has no extension, and Mail's own list of it.
    private static let exportedFileName = "mbox"
    /// The name of Mail's list of the messages, which holds no message.
    private static let exportedListName = "table_of_contents"

    /// The file of messages in `folder`, when `folder` is a mailbox that
    /// Mail exported: a folder named ".mbox" holding a regular file named
    /// "mbox", in any letter case. Nil for anything else, a plain mailbox
    /// file and a folder merely named so included. A link named "mbox" is
    /// no such file: it could lead anywhere. Only the folder is listed.
    package static func exportedFile(in folder: URL) -> URL? {
        guard folder.pathExtension.lowercased() == exportedFileName,
              (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        // As Mail spells it first, then as a disk that tells case apart may hold it.
        guard let name = names.first(where: { $0 == exportedFileName })
                ?? names.first(where: { $0.lowercased() == exportedFileName }) else { return nil }
        let file = folder.appendingPathComponent(name, isDirectory: false)
        return (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true ? file : nil
    }

    /// Whether `file` is one of the two files that make up a mailbox Mail
    /// exported (`exportedFile(in:)`): its messages or its list. A search of
    /// a folder takes the mailbox for one book, and neither file for a file
    /// that is no book.
    package static func isPartOfExportedMailbox(_ file: URL) -> Bool {
        let name = file.lastPathComponent.lowercased()
        guard name == exportedFileName || name == exportedListName else { return false }
        return exportedFile(in: file.deletingLastPathComponent()) != nil
    }

    /// The mailboxes that Mail exported into `folder`: those directly in it,
    /// and those in the plain folders directly in it, where Mail puts a
    /// mailbox's own mailboxes ("Archive.mbox" beside a folder "Archive").
    /// Each is one book. In the order of their paths; none when `folder` is
    /// such a mailbox itself, or no folder. Names alone are read, and of at
    /// most `foldersListedAtMost` folders, since a choice in a picker waits
    /// for it.
    package static func exportedMailboxes(in folder: URL) -> [URL] {
        guard exportedFile(in: folder) == nil else { return [] }
        /// The folders directly in `parent`, hidden ones left out.
        func folders(in parent: URL) -> [URL] {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )) ?? []
            return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        }
        let top = folders(in: folder)
        let below = top.filter { exportedFile(in: $0) == nil }.prefix(foldersListedAtMost).flatMap(folders)
        return (top + below).filter { exportedFile(in: $0) != nil }
            .sortedStably { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The most folders `exportedMailboxes(in:)` looks into below the one chosen.
    private static let foldersListedAtMost = 200

    // MARK: Reading

    /// Hand off a complete message before reading the next one. A single
    /// .eml has no envelope line and keeps all its original quoting.
    static func read(_ url: URL, consume: (Data) throws -> Void) throws {
        try ImportCancellation.throwIfCancelled()
        guard url.pathExtension.lowercased() == "mbox" else {
            try consume(DocumentByteLimit.contents(of: url))
            return
        }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var message = Data()
        var started = false
        var pending = Data()

        // Drain Foundation objects as each chunk passes, even when the
        // caller's own autorelease pool lives for the entire import.
        var reading = true
        while reading {
            reading = try autoreleasepool {
                try ImportCancellation.throwIfCancelled()
                guard var chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty else { return false }
                while let end = chunk.firstIndex(of: 10) {
                    pending.append(chunk[..<end])
                    guard pending.count <= lineLimit else { throw DocumentTooLargeError(limit: Int64(lineLimit)) }
                    try accept(pending, terminated: true, started: &started, message: &message, consume: consume)
                    pending.removeAll(keepingCapacity: true)
                    chunk = chunk[(end + 1)...]
                }
                pending.append(chunk)
                guard pending.count <= lineLimit else { throw DocumentTooLargeError(limit: Int64(lineLimit)) }
                return true
            }
        }
        if !pending.isEmpty {
            try accept(pending, terminated: false, started: &started, message: &message, consume: consume)
        }
        guard started, !message.isEmpty else { throw EmailDamage.malformed }
        try consume(message)
    }

    /// A sender and a ctime date must follow "From ". A date may have a
    /// time zone on either side of its year and a trailing remote host.
    private static func separator(_ line: Data) -> Bool {
        guard line.count <= 1024, line.starts(with: "From ".utf8) else { return false }
        // A quoted local part may have spaces and escaped quotes. Keep
        // the single-word form too for local senders without a domain.
        let pattern = #"^From +(?:"(?:[^"\\]|\\.)*"@\S+|\S+) +"# // l10n: no (mbox sender pattern)
            + #"(Mon|Tue|Wed|Thu|Fri|Sat|Sun) +(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +"# // l10n: no (mbox date pattern)
            + #"(0?[1-9]|[12][0-9]|3[01]) +([01]?[0-9]|2[0-3]):[0-5][0-9](?::(?:[0-5][0-9]|60))?"# // l10n: no (mbox day and time)
            + #"( +([A-Z]{1,6}|[+-]\d{4}))? +\d{4}( +([A-Z]{1,6}|[+-]\d{4}))?( +remote from +\S+)? *\r?$"# // l10n: no (mbox year, zone and host)
        return String(decoding: line, as: UTF8.self).range(of: pattern, options: .regularExpression) != nil
    }

    /// Remove exactly one layer of mbox quoting before MIME decoding.
    /// Keep the original CR, if present, for a binary or encoded part.
    private static func accept(
        _ line: Data, terminated: Bool, started: inout Bool, message: inout Data, consume: (Data) throws -> Void
    ) throws {
        if separator(line) {
            if started { try consume(message) }
            started = true
            message.removeAll(keepingCapacity: true)
            return
        }
        guard started else {
            if line.isEmpty || line == Data([13]) { return }
            throw EmailDamage.malformed
        }
        let quoted = line.first == 62 && line.drop(while: { $0 == 62 }).starts(with: "From ".utf8)
        try DocumentByteLimit.check(byteCount: Int64(message.count + line.count + (terminated ? 1 : 0)))
        message.append(quoted ? line.dropFirst() : line)
        if terminated { message.append(10) }
    }
}
