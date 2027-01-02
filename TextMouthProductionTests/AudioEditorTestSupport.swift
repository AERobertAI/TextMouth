import AVFoundation
import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

// Stand-ins and fixtures shared by the audio editor window's tests (FR04),
// so each exists once. No test of the editor ever plays a sound: the
// player is `FakeAudioEditorPlayer`, which only notes what it was asked.

// MARK: - A Player That Makes No Sound

/// A player for the audio editor that plays nothing: it notes what the
/// editor asked of it, and a test moves its clock and ends its plays.
@MainActor
final class FakeAudioEditorPlayer: AudioEditorPlayback {
    /// One play asked for: where from, and where it was to stop.
    struct Play: Equatable {
        let from: TimeInterval
        let until: TimeInterval?
    }

    var onStop: (@MainActor () -> Void)?
    var onTime: (@MainActor (TimeInterval) -> Void)?

    /// How many frames each preview loaded lasted, in order.
    private(set) var loadedFrames: [Int64] = []
    /// Where each preview was loaded, in order.
    private(set) var loadedAt: [TimeInterval] = []
    /// Every play asked for, in order.
    private(set) var plays: [Play] = []
    /// How many times it was paused.
    private(set) var pauses = 0
    /// Every seek, in order.
    private(set) var seeks: [TimeInterval] = []
    /// Whether it was closed.
    private(set) var isClosed = false
    /// The last preview loaded, kept so its composition can be checked.
    private(set) var preview: AudioEditComposition?

    private(set) var isPlaying = false
    var currentTime: TimeInterval = 0

    func load(_ preview: AudioEditComposition, at time: TimeInterval) {
        self.preview = preview
        loadedFrames.append(preview.frames)
        loadedAt.append(time)
        isPlaying = false
        currentTime = time
    }

    func play(from time: TimeInterval, until end: TimeInterval?) {
        plays.append(Play(from: time, until: end))
        currentTime = time
        isPlaying = true
    }

    func pause() {
        pauses += 1
        isPlaying = false
    }

    func seek(to time: TimeInterval) {
        seeks.append(time)
        currentTime = time
        isPlaying = false
    }

    func close() {
        isClosed = true
        isPlaying = false
        onStop = nil
        onTime = nil
    }

    // MARK: What the Test Does

    /// The clock moves to `time` while playing, as the player reports it.
    func tick(to time: TimeInterval) {
        currentTime = time
        onTime?(time)
    }

    /// The play under way stops by itself, at `time`: its end time, or the
    /// end of the audio.
    func finishPlaying(at time: TimeInterval) {
        currentTime = time
        isPlaying = false
        onStop?()
    }
}

// MARK: - Sentences Announced

/// The sentences an editor announced, in order.
@MainActor
final class EditorAnnouncements {
    /// Every sentence, oldest first.
    var sentences: [String] = []
    /// The priority of each of them, in the same order.
    private(set) var priorities: [NSAccessibilityPriorityLevel] = []

    /// The announcer to hand a model. It holds the recorder weakly, as the
    /// model must not keep it; a model that outlives its recorder, as one a
    /// teardown closes does, says its sentences to no one, and never stops
    /// the test host.
    var announce: @MainActor (String, NSAccessibilityPriorityLevel) -> Void {
        { [weak self] sentence, priority in
            self?.sentences.append(sentence)
            self?.priorities.append(priority)
        }
    }
}

// MARK: - A Save That Was Cut Off

extension AudioEditSession {
    /// Ends this session of `book` with `closing` and renders its edits as TextMouth does when it ends right after the
    /// edited file took the book's place: `library` hears nothing of it, and the edit history notes the save as unfinished.
    /// `policy` says whether an original is kept.
    func renderAsAStoppedSave(
        of book: Book, in library: LibraryViewModel, policy: AudioOriginalPolicy = .keep, closing: @MainActor () -> Void
    ) async throws {
        let move = AudioEditPlaces.Move(of: book, along: try XCTUnwrap(savedFileRoute))
        let edited = audioFile
        closing()
        _ = try await AudioEditBookRender.run(AudioEditBookRender.Request(
            package: book.tmbDirectory, bookFile: book.fileInPackage, audioFile: edited, globalPolicy: policy,
            metadata: AudioRenderMetadata(title: book.title, author: nil),
            scratch: try AudioEditScratch.folder(for: book.id, home: book.home),
            makeProcessor: library.audioEditProcessorFactory(), ffmpeg: nil, mayReplace: { true }, move: move
        ))
    }
}

// MARK: - A Book to Edit

/// A library of one audiobook in a package of its own, in a folder of the
/// sandbox's library, for the editor's tests: its audio written by the test.
@MainActor
struct AudioEditorTestBook {
    /// The library holding the book.
    let library: LibraryViewModel
    /// The book.
    let book: Book
    /// Its package.
    let package: URL

    /// Frames a second of the books these tests write.
    static let rate = 8_000.0

    /// A book named `name` (its file's name, extension included) whose
    /// audio `write` writes to the URL it is given; the folder, the book's
    /// scratch folder, and the reading text are removed as `test` ends.
    static func make(
        named name: String,
        for test: XCTestCase,
        write: (URL) throws -> Void
    ) throws -> AudioEditorTestBook {
        let folderPath = "Audio Editor \(UUID().uuidString.prefix(8))"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        let package = folder.appendingPathComponent("Editor-Unknown-1-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        let book = Book(
            title: (name as NSString).deletingPathExtension,
            format: .audio,
            filePath: package.appendingPathComponent(name).path,
            md5Hash: "before-\(UUID().uuidString)",
            folderPath: folderPath,
            tmbDirectoryName: package.lastPathComponent
        )
        test.addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
            AudioEditScratch.remove(for: book.id)
            ReadingTextCache.shared.remove(bookID: book.id)
        }
        try write(book.bookFileURL)
        library.library.addBook(book)
        return AudioEditorTestBook(library: library, book: book, package: package)
    }

    /// A book of `seconds` seconds of an identity ramp (`AudioTestFixtures`),
    /// whose every sample names its frame.
    static func ramp(seconds: Double, named name: String = "Harbour Survey.wav", for test: XCTestCase) throws -> AudioEditorTestBook {
        try make(named: name, for: test) { url in
            try AudioTestFixtures.writeIdentityRamp(to: url, frames: Int(seconds * rate), sampleRate: rate)
        }
    }
}

extension AudioEditorTestBook {
    /// A book of two tracks, a.wav and b.wav, each a quarter second of an
    /// identity ramp, in a folder with `manifest`, as an imported folder of
    /// audio files is kept.
    static func tracks(manifest: AudioManifest, for test: XCTestCase) throws -> AudioEditorTestBook {
        try make(named: "audio", for: test) { folder in
            for name in ["a.wav", "b.wav"] {
                try AudioTestFixtures.writeIdentityRamp(
                    to: folder.appendingPathComponent(name),
                    frames: Int(rate / 4),
                    sampleRate: rate
                )
            }
            try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        }
    }
}

// MARK: - Edits That Were Started Over

extension AudioEditorTestBook {
    /// Changes the edits of `file`, an audio file by its path inside the package, or the book's own when nil, as the editor
    /// does.
    func changeEdits(of file: String? = nil, _ change: (inout AudioEditList) throws -> Void) throws {
        let file = file ?? book.fileInPackage
        try AudioEditHistoryStore.update(package: package, bookFile: book.fileInPackage) { history in
            var list = history.listOrNew(for: file)
            try change(&list)
            history.setList(list)
        }
    }

    /// Keeps `sound` as a take, and records an edit of `file`, made at `date`, that inserts it. Gives the take's path. The
    /// words of `sound` stand in for audio, so nothing can play it.
    @discardableResult
    func recordTake(_ sound: String, in file: String? = nil, at date: Date = Date()) throws -> String {
        let take = "\(AudioEditPackage.takesFolder)/\(UUID().uuidString).caf", url = package.appendingPathComponent(take)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(sound.utf8).write(to: url)
        let checksum = AudioEditPackage.checksum(of: file ?? book.fileInPackage, in: package)
        try changeEdits(of: file) { list in
            let sound = AudioEditTake(file: take, range: AudioTimeRange(start: 0, end: 1))
            list.record(.insert(at: 0, with: sound), at: date, madeOn: checksum)
        }
        return take
    }

    /// Starts the edits of `file` over, as the editor does with ones that no longer fit their audio. The copy of the history
    /// has the time `date` in its name, or, when that is nil, the time now.
    func startOver(_ file: String? = nil, at date: Date? = nil) throws {
        let name = try AudioEditHistoryStore.update(package: package, bookFile: book.fileInPackage) { history in
            let list = try XCTUnwrap(history.list(for: file ?? book.fileInPackage))
            defer { history.removeList(for: list.audioFile) }
            return try AudioEditPackage.keepSetAside(list, inPackage: package)
        }
        guard let date else { return }
        let history = AudioEditPackage.historyURL(in: package)
        try FileManager.default.moveItem(
            at: history.deletingLastPathComponent().appendingPathComponent(name),
            to: LibraryIndexQuarantine.copyURL(for: history, at: date, marker: ".set-aside-")
        )
    }
}

// MARK: - A Recorder That Needs No Microphone

/// What an editor's punch-ins record with in tests: a capture backend that
/// needs no microphone, two stand-in microphones, a count-in that makes no
/// sound, and takes kept in a folder of the test's own.
@MainActor
struct SilentEditorRecorder {
    /// The capture backend punch-ins record through.
    let backend: FakeCaptureBackend
    /// The microphones punch-ins choose from.
    let catalog: FakeRecordingInputCatalog
    /// The recorder to hand a model.
    let recorder: AudioEditorRecorder

    /// A recorder for `test`, whose microphones say yes unless `permission`
    /// says otherwise, and whose count-in is `countIn`: nothing, unless a
    /// test holds it open (`HeldCountIn`). It pauses the books of `readers`,
    /// the test's own, and none without them: never the app's.
    init(
        for test: XCTestCase,
        permission: FakeMicrophonePermission = FakeMicrophonePermission(.authorized),
        readers: NowPlayingService? = nil,
        countIn: @escaping @MainActor () async -> Void = {}
    ) throws {
        backend = FakeCaptureBackend(sampleRate: AudioEditorTestBook.rate)
        catalog = FakeRecordingInputCatalog([TestMicrophones.builtIn, TestMicrophones.airPods])
        let service = RecordingService(
            backend: backend,
            permission: permission.permission,
            takesFolder: try RecordingAudioFixtures.makeTakesFolder(for: test),
            pollInterval: nil
        )
        recorder = AudioEditorRecorder(
            service: service, catalog: catalog, countIn: countIn, announcementLead: .zero,
            pauseReaders: { readers?.pauseEveryPlayingReader() }
        )
    }
}

/// A count-in a test holds open: a punch-in stays in it, as one waits for
/// VoiceOver and the tone on the iPhone, until the test ends it. It makes no
/// sound, is ended as the test ends, and ends by itself at its limit, so
/// nothing waits for good.
@MainActor
final class HeldCountIn {
    /// The longest a count-in is held, in seconds: far longer than a test
    /// needs, and short enough that a test gone wrong still ends.
    static let limit: TimeInterval = 10

    /// Whether a punch-in is in the count-in now.
    private(set) var isWaiting = false
    /// Whether the count-in has been ended: one begun afterwards ends at once.
    private var isEnded = false

    /// A count-in held until `end()`, or until `test` ends.
    init(for test: XCTestCase) {
        test.addTeardownBlock { @MainActor [self] in end() }
    }

    /// The count-in itself: returns once the test has ended it, or at the
    /// limit.
    func hold() async {
        isWaiting = true
        let deadline = Date().addingTimeInterval(Self.limit)
        while !isEnded, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        isWaiting = false
    }

    /// Ends the count-in, now and for every later punch-in.
    func end() {
        isEnded = true
    }
}

// MARK: - An Editor on a Ramp

extension XCTestCase {
    /// An editor on `seconds` seconds of an identity ramp in a file named
    /// `name`, a WAVE file unless that says otherwise
    /// (`AudioEditorTestBook.ramp`), playing half a second after each move
    /// only when `playsAfterMoves` says so. Its preview is loaded, and its
    /// levels measured, unless `loadsPreview` is false: then, until an edit
    /// loads it, it has found no pauses. The harness, its library and its
    /// recorder of sentences among it, which the model holds only weakly,
    /// is kept until the test ends, when the editor is closed.
    @MainActor
    func openRamp(
        seconds: Double,
        named name: String = "Harbour Survey.wav",
        playsAfterMoves: Bool = false,
        loadsPreview: Bool = true
    ) async throws -> EditorHarness {
        let harness = try await EditorHarness.open(try AudioEditorTestBook.ramp(seconds: seconds, named: name, for: self), for: self)
        AudioEditorPreferences.playAfterMoves.write(playsAfterMoves, to: harness.store)
        if loadsPreview {
            await harness.model.loadPreview()
        }
        addTeardownBlock { @MainActor in harness.model.windowClosed() }
        return harness
    }
}

// MARK: - Where VoiceOver Starts

extension XCTestCase {
    /// Hosts `view` until it has made its VoiceOver focus request
    /// (`InitialVoiceOverFocusModifier`), and checks that it makes exactly
    /// one, and that the one element the request looks for, which VoiceOver
    /// starts on, is labelled `label`.
    @MainActor
    func checkVoiceOverStarts<Content: View>(
        on label: String,
        in view: Content,
        size: NSSize = NSSize(width: 600, height: 520),
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        withHostedView(view, size: size, until: { !self.descendants(of: $0, as: VoiceOverFocusTriggerView.self).isEmpty }) { hosting in
            let requests = descendants(of: hosting, as: VoiceOverFocusTriggerView.self).count
            XCTAssertEqual(requests, 1, "VoiceOver should start on \(label) alone", file: file, line: line)
            XCTAssertEqual(voiceOverFocusTargetLabels(in: hosting), [label], file: file, line: line)
        }
    }
}
