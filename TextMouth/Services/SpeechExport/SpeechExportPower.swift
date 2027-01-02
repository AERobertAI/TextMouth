import Combine
import Foundation
#if os(macOS)
import IOKit.pwr_mgt
#endif

/// Keeps the Mac awake while a speech export (FMT43) speaks a book into a
/// file, which can take half an hour: a power assertion that stops the Mac
/// sleeping when it is left idle, while still letting the display sleep.
///
/// An assertion's ID is a plain number, so the two closures that hold and
/// release one are all there is to it; tests pass their own, which record
/// what was asked of them.
struct SpeechExportPower: Sendable {
    /// An assertion's ID: the plain number the Mac's `IOPMAssertionID` is.
    typealias AssertionID = UInt32

    /// Holds an assertion named `reason` (the name `pmset -g assertions`
    /// lists it by), and gives its ID, or nil when the system would not
    /// take it.
    var hold: @Sendable (_ reason: String) -> AssertionID?
    /// Lets the assertion with an ID go.
    var release: @Sendable (AssertionID) -> Void

    #if os(macOS)
    /// The system's own power assertions: one that keeps the system from
    /// sleeping when the user leaves the Mac idle (the display still
    /// sleeps), taken through `IOPMAssertionCreateWithName` and let go
    /// through `IOPMAssertionRelease`.
    static let live = SpeechExportPower(
        hold: { reason in
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &id
            )
            return result == kIOReturnSuccess ? id : nil
        },
        release: { id in
            _ = IOPMAssertionRelease(id)
        }
    )
    #else
    /// Phase 0 stand-in: iOS has no IOKit, so no assertion is held, and
    /// `whileHeld` runs its work anyway, as it does when the Mac refuses one.
    /// The iPhone interface decides how an export keeps its device awake.
    static let live = SpeechExportPower(hold: { _ in nil }, release: { _ in })
    #endif

    /// Runs `body` while an assertion named `reason` is held, and lets the
    /// assertion go however `body` ends, returning or throwing. When the
    /// system would not take the assertion, `body` still runs: the export
    /// goes on, and the Mac may sleep when left idle.
    /// - Returns: What `body` returns.
    /// - Throws: What `body` throws.
    func whileHeld<Value>(reason: String, _ body: () throws -> Value) rethrows -> Value {
        let id = hold(reason)
        defer {
            if let id {
                release(id)
            }
        }
        return try body()
    }

    /// Holds an assertion named `reason` for work that ends later, and
    /// returns what lets it go.
    @MainActor
    func begin(_ reason: String) -> (@MainActor () -> Void) {
        let id = hold(reason)
        return { if let id { release(id) } }
    }
}

/// Keeps the device awake while its library does long work the listener asked
/// for. An import of hundreds of books otherwise stood still from the moment
/// an idle Mac fell asleep until somebody came back to it, and an iPhone that
/// locked by itself stopped Describe Pictures and the naming of chapters.
///
/// Work TextMouth begins by itself, such as the update of the books' texts
/// after a new version, still lets the device sleep.
@MainActor
final class LibraryWorkPower {
    /// Begins a hold named for its work, and returns what ends it.
    typealias Hold = @MainActor (_ name: String) -> (@MainActor () -> Void)

    /// The app's own: a power assertion on the Mac, and on the iPhone a hold
    /// on the screen's sleep, since iOS stops an app soon after the lock.
    #if os(macOS)
    static let shared = LibraryWorkPower(begin: SpeechExportPower.live.begin)
    #else
    static let shared = LibraryWorkPower { _ in PhoneScreenSleep.hold() }
    #endif

    /// Begins what keeps the device awake.
    private let begin: Hold
    /// What follows the library's work, from the first `attach(to:)` on.
    private var subscriptions: Set<AnyCancellable> = []

    /// A keeper that keeps the device awake by `begin`.
    init(begin: @escaping Hold) {
        self.begin = begin
    }

    /// Keeps the device awake for the long work of `library` from now on, and
    /// for that of each temporary book (FR131), which has a library of its own.
    /// Each of the Mac's Library windows attaches the app's one library as it
    /// appears.
    func attach(
        to library: LibraryViewModel, pictures: PictureDescriptionJobs = .shared, transcriptions: TranscribedBooks = .shared,
        temporaryBooks: TemporaryBookSessions = .shared
    ) {
        guard subscriptions.isEmpty else { return }
        let equip = temporaryBooks.equip
        temporaryBooks.equip = { [weak self] own in
            equip(own)
            guard let self else { return }
            own.beginHold = self.awake(during: own.beginHold)
            #if os(macOS)
            // Nothing is converted there that nobody asked for.
            own.oggConversion.beginHold = self.awake(during: own.oggConversion.beginHold)
            #endif
        }
        library.beginHold = awake(during: library.beginHold)
        library.textExtraction.beginHold = awake(during: library.textExtraction.beginHold)
        library.textRereads.beginHold = awake(during: library.textRereads.beginHold)
        // An archive's password or a folder's question can wait all night
        // for its answer, and its import does nothing meanwhile.
        let importing = library.$isImporting.combineLatest(library.$collectionQuestion) { $0 && $1 == nil }
        hold("Importing books", while: importing) // l10n: no (in the system's list of assertions only)
        let moving = library.$dataDirectoryMove.map { $0 != nil }
        hold("Moving the library", while: moving) // l10n: no (in the system's list of assertions only)
        let describing = pictures.$cancellable.map { !$0.isEmpty }
        hold("Describing pictures", while: describing) // l10n: no (in the system's list of assertions only)
        #if os(macOS)
        // An iPhone goes on with both behind its lock.
        let transcribing = transcriptions.$transcribingBookID.map { $0 != nil }
        hold("Transcribing audio", while: transcribing) // l10n: no (in the system's list of assertions only)
        hold("Converting audio", while: library.oggConversion.$isAskedUnderWay) // l10n: no (in the system's list of assertions only)
        #endif
    }

    /// `hold`, which on the iPhone lets work finish in the background, with
    /// the device kept awake as well.
    private func awake(during hold: @escaping Hold) -> Hold {
        { [begin] name in
            let ends = [hold(name), begin(name)]
            return { for end in ends { end() } }
        }
    }

    /// Keeps the device awake, for `reason`, whenever `isWorking` says so.
    private func hold(_ reason: String, while isWorking: some Publisher<Bool, Never>) {
        var end: (@MainActor () -> Void)?
        isWorking.removeDuplicates().sink { [begin] works in
            end?()
            end = works ? begin(reason) : nil
        }
        .store(in: &subscriptions)
    }
}
