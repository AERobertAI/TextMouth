import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers
import ZIPFoundation

extension TMouth {
    /// List only complete archives. Extraction always publishes a new
    /// directory, never merging a tree into one the listener already has.
    func archive(_ request: Request) throws {
        let listing = request.words.first == "list"
        guard listing || request.words.first == "extract" else { throw Failure.usage }
        try request.check(2, listing ? ["--json"] : ["--out"])
        guard let path = request.words.last else { throw Failure.usage }
        let file = URL(fileURLWithPath: path)
        try Self.regularFile(file)
        do {
            try withArchive(at: file) { source in
                if listing {
                    let names = try source.checkedNames(verifyContents: true)
                    if request.json { try json(names) }
                    else { for name in names { try line(Self.field(name)) } }
                } else {
                    let folder = file.deletingLastPathComponent().appendingPathComponent(ArchiveInspection.baseName(ofArchive: file))
                    let target = try request.destination(default: folder)
                    try publish(target, source: file) { scratch, _ in
                        _ = try source.checkedNames(verifyContents: false)
                        try source.extract(to: scratch)
                    }
                }
            }
        } catch let error as any OwnArchiveError where error.refusal == .wrongPasswordOrDamaged {
            // Some 7z and RAR records leave both explanations possible.
            throw UnlockFailure.wrongPasswordOrDamaged
        } catch where CollectionArchive.wrongPasswordWording(for: error) != nil {
            throw UnlockFailure.wrongPassword
        }
    }

    /// Use the collection importer's readers directly. Its interactive
    /// import can use the Keychain and stage a file on the library volume.
    /// Here only a protected ZIP needs scratch space, in a private folder.
    private func withArchive(at file: URL, body: (Collection) throws -> Void) throws {
        if OwnArchives.kind(ofFileAt: file) != nil || (file.pathExtension.lowercased() == "rar" && RARArchive.isRAR(fileAt: file)) {
            try body(.native(try openCollection(file)))
        } else if EncryptedArchiveGuard.encryptedNames(inFileAt: file).isEmpty {
            try body(.zip(try ArchiveExtractor.open(file)))
        } else {
            try WorkingFolder.temporary { directory in
                try ArchiveBudget().admit(CollectionArchive.inspection(ofZipAt: file), extractingInto: directory)
                let copy = directory.appendingPathComponent("collection.zip")
                try withPassword { try ZipDecryptor.writePlainArchive(ofFileAt: file, password: $0, to: copy) }
                try body(.zip(try ArchiveExtractor.open(copy)))
            }
        }
    }

    /// Protected headers and visible names with protected members both
    /// require the password before the first name is printed.
    private func openCollection(_ file: URL) throws -> any OwnArchive {
        do {
            let archive = try OwnArchives.open(at: file)
            if !archive.hasEncryptedFile { return archive }
        } catch let error as any OwnArchiveError where error.refusal == .passwordRequired {
            // The encrypted headers can only be read on the second open.
        }
        return try withPassword { secret in
            try ArchiveStandIn.withEachForm(of: secret) { form in
                let archive = try OwnArchives.open(at: file, password: form)
                try archive.provePassword()
                return archive
            }
        }
    }

    /// ZIP and the app's native RAR, 7z, tar and compressed stream readers.
    private enum Collection {
        case zip(Archive)
        case native(any OwnArchive)

        /// A published tree must stand on its own, with no links, absolute
        /// paths or parent components. List checks bytes and checksums to
        /// a discard sink. Extract checks those as it writes, exactly once.
        func checkedNames(verifyContents: Bool) throws -> [String] {
            var names: [String] = []
            let budget = ArchiveBudget()
            let directory = FileManager.default.temporaryDirectory

            /// Check paths before disclosing any names or creating members.
            func check(_ name: String, link: Bool) throws {
                guard !link, !name.isEmpty, !name.contains("\0"), !name.hasPrefix("/"),
                      !name.split(separator: "/").contains("..") else { throw FileImportError.archivePathOutside }
                // Extraction only needs the path check. Do not keep
                // unbounded names before the extractor admits the archive.
                if verifyContents { names.append(name) }
            }

            switch self {
            case .zip(let archive):
                // The extractor already checks for a short listing and
                // the volume's free space before creating the first member.
                if verifyContents {
                    let inspection = ArchiveInspection(of: archive)
                    try ArchiveListing.refuseShortListing(holding: inspection.entryCount, of: archive) { _, _ in Failure.failed }
                    try budget.admit(inspection, extractingInto: directory)
                }
                for entry in archive.entries {
                    try check(entry.path, link: entry.type == .symlink)
                    if verifyContents, entry.type == .file {
                        let crc = try ArchiveEntryReader.stream(entry, in: archive) { try budget.charge(Int64($0.count)) }
                        guard entry.matches(crc) else { throw Failure.failed }
                    }
                }
            case .native(let archive):
                if verifyContents { try budget.admit(archive.inspection, extractingInto: directory) }
                for (i, member) in archive.members.enumerated() {
                    try check(member.name, link: member.isLink)
                    if verifyContents, member.isFile {
                        try archive.unpack(memberAt: i, limit: .max) { try budget.charge(Int64($0.count)) }
                    }
                }
            }
            return names
        }

        /// The importer's extraction budget counts actual bytes in flight
        /// as well as checking the number and declared sizes of entries.
        func extract(to folder: URL) throws {
            switch self {
            case .zip(let archive): try ArchiveExtractor.extract(archive: archive, into: folder, budget: ArchiveBudget())
            case .native(let archive): try ArchiveExtractor.extract(ownArchive: archive, into: folder, budget: ArchiveBudget())
            }
        }
    }
}

extension TMouthWording {
    static var archive: String {
        // Translators: Terminal help for archive.
        InterfaceText.line("tmouth.archive", "List an archive or extract it into a new folder.")
    }
}
