import Foundation

// MARK: - What an Import Asks

/// How a RAR collection too large for a stand-in is imported (FR66).
enum LargeCollectionHandling: Equatable, Sendable {
    /// Each book in it on its own, as a batch's books are.
    case separateBooks
    /// Its tracks as one audiobook, as an archive of tracks is.
    case oneAudiobook
}

/// What the import of a collection (a ZIP or RAR archive of books or
/// tracks) asks the person while it prepares the archive, on the import's
/// own thread, waiting for each answer (FR65, FR66). The library answers
/// through its panels (`LibraryCollectionQuestions`); a test answers itself.
protocol CollectionQuestions: AnyObject {
    /// The password of the protected collection named `name`, or nil when
    /// the person cancels. `failure` says why the last password did not
    /// open it, and is nil the first time: every call for one collection is
    /// one panel, which stays up between attempts.
    func password(forCollection name: String, failure: String?) -> UnlockChoice?

    /// How to import the large collection named `name`, which unpacks to
    /// `unpackedSize` bytes, or nil when the person cancels. `suggested` is
    /// the answer its contents point to.
    func handling(
        ofLargeCollection name: String, unpackedSize: Int64, suggested: LargeCollectionHandling
    ) -> LargeCollectionHandling?

    /// Told once the collection asks nothing more: its panel, if any, goes.
    /// `unlocked` says whether a password the person typed opened it.
    func finished(unlocked: Bool)

    /// Whether the person cancelled a question after answering it: Cancel
    /// pressed while the password they typed was being tried, which no
    /// answer can take back. The import then ends as if they had cancelled
    /// before answering.
    var wasCancelledAfterAnswering: Bool { get }
}

/// The person cancelled a collection's question: the import ends, adding
/// nothing and saying nothing more, as Cancel in the password panel does
/// for books.
struct CollectionImportDeclined: Error, Equatable {}

// MARK: - The Archive a Collection Is Read From

/// The archive the import of a collection reads, made ready from the file
/// the person chose (FR65, FR66), so that a protected collection and a RAR
/// one go through the same detection and extraction as a plain ZIP archive:
///
/// - A plain ZIP archive is read as it is.
/// - A protected ZIP archive is asked for its password once, tried first
///   with every password remembered (`CredentialStore.candidates`), and
///   written plain to a scratch folder (`ZipDecryptor.writePlainArchive`).
/// - A RAR archive is unpacked into the ZIP archive that stands in for it
///   (`RARStandIn`, FMT58), after its password when it has one.
/// - A RAR archive too large for a stand-in (past about 4 GB, or 65,535
///   members) is not copied at all: it is extracted straight to disk by
///   the import, as separate books or one audiobook, as the person answers
///   (`Form.largeRAR`).
///
/// Its scratch folder is an extraction directory, swept at launch if a
/// crash leaves it, and removed by `remove()` when the import ends.
final class CollectionArchive {

    /// What the import reads.
    enum Form {
        /// A ZIP archive at this location: the file chosen, the stand-in of
        /// a RAR archive, or the plain copy of a protected archive.
        case zip(URL)
        /// A RAR archive too large for a stand-in, opened (with its
        /// password, when it has one), to be extracted straight to disk as
        /// the person chose.
        case largeRAR(RARArchive, LargeCollectionHandling)
    }

    /// What the import reads.
    let form: Form
    /// The file the person chose, when `form` reads another in its place:
    /// the messages and the books name it.
    let original: URL?
    /// The scratch folder of a stand-in or a plain copy.
    private let scratch: ArchiveExtractionDirectory?

    /// Makes the archive at `source` ready to import.
    /// - Parameters:
    ///   - questions: asks for a password and how to import a large
    ///     archive; nil refuses a protected archive in words, as before
    ///     FR65, and imports a large one as its contents suggest.
    ///   - standInLimit: the most bytes a RAR stand-in may hold
    ///     (`RARStandIn.largestArchive`); tests pass less, so a small
    ///     archive counts as a large one without gigabytes being written.
    ///   - isCancelled: asked while a stand-in or a plain copy is written.
    /// - Throws: `CollectionImportDeclined` when the person cancels a
    ///   question; `ImportCancelled`; `RARError`, `ZipDecryptor.Failure`,
    ///   or `EncryptedArchiveError` for an archive that cannot be read; an
    ///   `ArchiveBudgetError` past the budget.
    init(
        of source: URL,
        questions: (any CollectionQuestions)?,
        standInLimit: Int64 = RARStandIn.largestArchive,
        isCancelled: @escaping ImportCancellationCheck
    ) throws {
        // Every question is asked first, and quickly; the panel goes before
        // the work, which may take minutes, begins.
        let plan: Plan
        do {
            plan = try Self.plan(for: source, questions: questions, standInLimit: standInLimit)
            if questions?.wasCancelledAfterAnswering == true { throw CollectionImportDeclined() }
        } catch {
            questions?.finished(unlocked: false)
            throw error
        }
        questions?.finished(unlocked: plan.passwordWasTyped)

        let made: (directory: ArchiveExtractionDirectory, file: URL)?
        switch plan.work {
        case .readAsItIs:
            made = nil
        case .largeRAR:
            made = nil
        case .standIn(let archive, let passwordGiven):
            made = try Self.inScratchFolder(standingInFor: source) { file in
                try RARStandIn.writeStandIn(of: archive, passwordGiven: passwordGiven, to: file, isCancelled: isCancelled)
            }
        case .plainCopy(var password):
            defer { password.wipe() }
            made = try Self.inScratchFolder(standingInFor: source) { file in
                // Held to the budget a stand-in is, before a byte of it is written.
                try ArchiveBudget().admit(Self.inspection(ofZipAt: source), extractingInto: file.deletingLastPathComponent())
                // Cancel is asked before each entry is written.
                try Self.sayingWhy(of: source, afterItsPasswordFit: true) {
                    try ZipDecryptor.writePlainArchive(ofFileAt: source, password: password, to: file, isCancelled: isCancelled)
                }
            }
        }
        scratch = made?.directory
        if case .largeRAR(let archive, let handling) = plan.work {
            form = .largeRAR(archive, handling)
        } else {
            form = .zip(made?.file ?? source)
        }
        if case .readAsItIs = plan.work { original = nil } else { original = source }
    }

    /// A ZIP archive standing in for `source`, named as it is, written by
    /// `write` into a scratch folder of its own, which is removed again
    /// when `write` fails.
    private static func inScratchFolder(
        standingInFor source: URL, write: (URL) throws -> Void
    ) throws -> (directory: ArchiveExtractionDirectory, file: URL) {
        let directory = try ArchiveExtractionDirectory.make()
        let file = directory.directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".zip")
        do {
            try write(file)
        } catch {
            directory.remove()
            throw error
        }
        return (directory, file)
    }

    /// What making an archive ready comes to, decided before any long work.
    private struct Plan {
        /// The work.
        enum Work {
            /// A ZIP archive read as it is: plain, or protected with no one
            /// to ask, which its extraction refuses in words (B27).
            case readAsItIs
            /// A protected ZIP archive written plain with this password.
            case plainCopy(Secret)
            /// A RAR archive unpacked into its stand-in.
            case standIn(RARArchive, passwordGiven: Bool)
            /// A RAR archive too large for a stand-in.
            case largeRAR(RARArchive, LargeCollectionHandling)
        }
        var work: Work
        /// Whether a password the person typed opened the archive.
        var passwordWasTyped = false
    }

    /// Asks what the archive at `source` needs before it is read: its
    /// password, and how to import it when it is a large RAR archive.
    private static func plan(
        for source: URL, questions: (any CollectionQuestions)?, standInLimit: Int64
    ) throws -> Plan {
        let namedRAR = source.pathExtension.lowercased() == "rar"
        if RARStandIn.isRAR(fileAt: source) || (namedRAR && RARArchive.isRAR(fileAt: source)) {
            var typed = false
            let (archive, passwordGiven) = try openRAR(at: source, questions: questions, typed: &typed)
            guard RARStandIn.fits(archive, limit: standInLimit) else {
                // An archive its extraction would refuse, past the budget or
                // the disk's free space, is refused before it asks how it is
                // to be imported, not after.
                try ArchiveBudget().admit(ArchiveInspection(of: archive), extractingInto: ArchiveExtractionDirectory.defaultParent)
                let handling = try handling(of: archive, named: source.lastPathComponent, questions: questions)
                return Plan(work: .largeRAR(archive, handling), passwordWasTyped: typed)
            }
            return Plan(work: .standIn(archive, passwordGiven: passwordGiven), passwordWasTyped: typed)
        }
        guard let questions, !EncryptedArchiveGuard.encryptedNames(inFileAt: source).isEmpty else {
            return Plan(work: .readAsItIs)
        }
        var typed = false
        let password = try unlock(source, questions: questions, typed: &typed) { password in
            try sayingWhy(of: source) { try ZipDecryptor.check(password: password, forArchiveAt: source) }
            return password
        }
        return Plan(work: .plainCopy(password), passwordWasTyped: typed)
    }

    /// Removes the stand-in or plain copy, and its folder.
    func remove() {
        scratch?.remove()
    }

    /// What the protected ZIP archive at `source` declares in its central
    /// directory, which its password does not hide: its entries, and the
    /// bytes they hold once extracted.
    private static func inspection(ofZipAt source: URL) -> ArchiveInspection {
        let records = ZipCentralDirectory.records(ofFileAt: source) ?? []
        return ArchiveInspection(
            entryCount: records.count,
            declaredSize: records.reduce(Int64(0)) { ArchiveInspection.saturatingSum($0, Int64(clamping: $1.uncompressedSize)) },
            holdsAudioOrArchives: records.contains { !$0.isFolder && ArchiveInspection.holdsAudioOrArchive(atPath: $0.name) }
        )
    }

    /// Runs `body`, which makes the protected ZIP archive at `source` plain
    /// or checks its password, and puts a failure other than a wrong
    /// password in the words an import of a ZIP archive already says: a
    /// kind of protection or a size TextMouth does not open, as the archive
    /// refused for its password (`EncryptedArchiveError`, B27), and damage
    /// as a damaged archive. `ZipDecryptor.Failure` has no words of its own,
    /// since a book's unlock says them (`UnlockFailure`). With
    /// `afterItsPasswordFit`, once the password has opened the archive's
    /// first protected file, a wrong password is a later file protected by
    /// another, which no one is asked for: it is refused in those words too.
    private static func sayingWhy(of source: URL, afterItsPasswordFit: Bool = false, _ body: () throws -> Void) throws {
        do {
            try body()
        } catch ZipDecryptor.Failure.unsupported {
            throw EncryptedArchiveError(names: EncryptedArchiveGuard.encryptedNames(inFileAt: source))
        } catch ZipDecryptor.Failure.wrongPassword where afterItsPasswordFit {
            throw EncryptedArchiveError(names: EncryptedArchiveGuard.encryptedNames(inFileAt: source))
        } catch ZipDecryptor.Failure.damaged {
            throw FileImportError.unreadableArchive
        }
    }

    // MARK: RAR Archives

    /// The RAR archive at `source`, opened: with its password when its
    /// headers or files are protected (asked for through `unlock`), and
    /// whether a password was given, which a file that does not unpack is
    /// then judged by (`RARStandIn`).
    /// - Throws: `RARError.passwordRequired` for a protected archive with
    ///   no one to ask, and what `unlock` throws.
    private static func openRAR(
        at source: URL, questions: (any CollectionQuestions)?, typed: inout Bool
    ) throws -> (RARArchive, Bool) {
        do {
            let archive = try RARArchive(volumes: RARFileVolumes(first: source))
            guard archive.members.contains(where: { $0.isFile && $0.encryption != nil }) else { return (archive, false) }
        } catch RARError.passwordRequired {
            // Its headers are encrypted: nothing is known until a password opens them.
        }
        guard let questions else { throw RARError.passwordRequired }
        let archive = try unlock(source, questions: questions, typed: &typed) { password in
            try RARStandIn.withEachForm(of: password) { form in
                let archive = try RARArchive(volumes: RARFileVolumes(first: source), password: form)
                try prove(form, opens: archive)
                return archive
            }
        }
        return (archive, true)
    }

    /// Proves that the password `archive` was opened with fits, by unpacking
    /// the encrypted file that is quickest to unpack (`quickestProof(among:)`),
    /// whose bytes go nowhere: RAR 5 says so by a check value before the
    /// first byte, RAR 3 and 4 only by a file's checksum
    /// (`RARError.wrongPasswordOrDamaged`). An archive whose headers the
    /// password opened, with no encrypted file, is proven.
    /// - Throws: what `RARArchive.unpack` throws.
    private static func prove(_ password: String, opens archive: RARArchive) throws {
        guard let quickest = quickestProof(among: archive.members) else { return }
        try archive.unpack(memberAt: quickest) { _ in }
    }

    /// The index of the encrypted file among `members` that unpacks with the
    /// fewest bytes, or nil when none can be unpacked. In a solid run a
    /// compressed file is unpacked only after every compressed file before
    /// it, back to the one that starts the run (`RARArchive`'s
    /// `unpacker(for:version:)`), so its cost is their sizes and its own: the
    /// smallest file at the end of a solid archive of gigabytes would make
    /// the password panel wait while all of them unpack. One pass, linear.
    /// A file of no declared size counts as the largest; one refused or of
    /// an unknown compression cannot prove anything and is passed over.
    static func quickestProof(among members: [RARMember]) -> Int? {
        var quickest: (index: Int, cost: Int64)?
        // What unpacking the compressed files of the current run has cost so far.
        var run: Int64 = 0
        for (index, member) in members.enumerated() where member.isFile {
            let size = member.unpackedSize ?? .max
            let cost: Int64
            switch member.compression {
            case .packed:
                // A file that is not solid starts a run of its own.
                run = member.isSolid ? ArchiveInspection.saturatingSum(run, size) : size
                cost = run
            case .stored:
                // A stored file is copied out alone, whatever the run.
                cost = size
            case .unknown:
                continue
            }
            guard member.encryption != nil, member.refusal == nil else { continue }
            if quickest.map({ cost < $0.cost }) ?? true { quickest = (index, cost) }
        }
        return quickest?.index
    }

    /// How the large RAR archive `archive`, named `name`, is imported: as
    /// the person answers, or, with no one to ask, as its contents suggest.
    /// - Throws: `CollectionImportDeclined` when the person cancels.
    private static func handling(
        of archive: RARArchive, named name: String, questions: (any CollectionQuestions)?
    ) throws -> LargeCollectionHandling {
        let paths = archive.members.lazy.filter(\.isFile).map(\.name)
        let suggested: LargeCollectionHandling = LibraryViewModel.holdsOnlyTracks(paths) ? .oneAudiobook : .separateBooks
        guard let questions else { return suggested }
        guard let chosen = questions.handling(
            ofLargeCollection: name, unpackedSize: ArchiveInspection(of: archive).declaredSize, suggested: suggested)
        else { throw CollectionImportDeclined() }
        return chosen
    }

    // MARK: Passwords

    /// What `attempt` makes with the password of the protected collection
    /// at `source`: every password remembered is tried first, in the order
    /// a book's are (`CredentialStore.candidates`), and the person is asked
    /// only when none fits, in one panel that stays up until a password
    /// fits or they cancel. A password typed with Remember on is kept under
    /// the collection's checksum, so the collection, and any book from the
    /// same source, opens with it next time.
    /// `typed` is set when a password the person typed is the one that fits.
    /// - Throws: `CollectionImportDeclined` when the person cancels; any
    ///   error of `attempt` that is not a wrong password.
    private static func unlock<Made>(
        _ source: URL, questions: any CollectionQuestions, typed: inout Bool, attempt: (Secret) throws -> Made
    ) throws -> Made {
        let store = CredentialStores.current
        // The checksum the password is kept under, read only when needed.
        var key: String?
        func collectionKey() -> String? {
            if key == nil { key = try? FileImportService.md5Hash(of: source) }
            return key
        }
        for var candidate in store.candidates(forBook: collectionKey()) {
            defer { candidate.wipe() }
            do {
                return try attempt(candidate)
            } catch let error where wrongPasswordWording(for: error) != nil {
                continue
            }
        }
        var failure: String?
        while true {
            guard var choice = questions.password(forCollection: source.lastPathComponent, failure: failure) else {
                throw CollectionImportDeclined()
            }
            defer { choice.password.wipe() }
            do {
                let made = try attempt(choice.password)
                if choice.remember, let key = collectionKey() { store.remember(choice.password, forBook: key) }
                typed = true
                return made
            } catch let error {
                guard let wording = wrongPasswordWording(for: error) else { throw error }
                failure = wording
            }
        }
    }

    /// The words for `error` when it says the password does not fit, and
    /// nil for any other error, which no password can help.
    static func wrongPasswordWording(for error: any Error) -> String? {
        switch error {
        case ZipDecryptor.Failure.wrongPassword, RARError.wrongPassword, RARError.passwordRequired:
            return ProtectionWording.wrongPassword
        case RARError.wrongPasswordOrDamaged:
            return RARWording.wrongPasswordOrDamaged
        default:
            return nil
        }
    }
}
