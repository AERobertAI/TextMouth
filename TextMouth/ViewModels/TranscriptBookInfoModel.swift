import SwiftUI
import TextMouthBase
import TextMouthParsers

/// The playback choice belongs to a book on this device. Nothing about the
/// choice changes the package, the library row, or what another device sees
/// as the current place. With no preference the recording plays as before.
@MainActor
enum NarrationChoice {
    static let changed = Notification.Name("NarrationChoiceChanged") // l10n: no (internal notification)

    /// The library identity survives a move or rename.
    private static func key(_ id: UUID) -> String {
        "narrationText." + id.uuidString // l10n: no (local preference key)
    }

    /// Whether to use the listener's own voice where timed words exist.
    static func prefersText(for id: UUID) -> Bool {
        TextMouthRuntime.current.preferences.bool(forKey: key(id))
    }

    /// Apply a saved edit to open readers too, including a reader behind
    /// the Library's Book Information sheet.
    static func save(prefersText: Bool, for id: UUID) {
        let preferences = TextMouthRuntime.current.preferences
        if prefersText {
            preferences.set(true, forKey: key(id))
        } else {
            preferences.removeObject(forKey: key(id))
        }
        NotificationCenter.default.post(name: changed, object: id)
    }
}

/// What a Book Information sheet's read-only Transcript detail holds: the
/// line saying where the book's transcript came from, once it has been read.
///
/// Both audiobook sheets (the library's and reader's editor, and an
/// episode's read-only sheet) own one, so the loading is written once and
/// can be tested without drawing either sheet. The sheet calls `load(for:)`
/// from its `.task(id:)` as it appears: the detail is absent until the read
/// answers, and then appears in the sheet's scrolling list without moving
/// the sheet or the focus.
@MainActor
final class TranscriptBookInfoModel: ObservableObject {
    /// Gives the line for a book (`TranscriptStore.bookInfoLine(for:)`, which
    /// reads off the main thread and downloads nothing); tests pass their own.
    typealias Reader = @Sendable (Book) async -> String?

    /// The line, or nil until the book's transcript has been read and for a
    /// book that has none.
    @Published private(set) var line: String?

    /// Reads the line for a book.
    private let reader: Reader?

    /// The picker edits a draft. Discarding the sheet changes nothing.
    @Published var prefersText = false
    @Published private(set) var offersNarration = false
    private var openedWithText = false
    private var bookID: UUID?

    /// Only a choice changed in this sheet may replace one saved elsewhere.
    func saveNarration() {
        guard let bookID, offersNarration, prefersText != openedWithText else { return }
        NarrationChoice.save(prefersText: prefersText, for: bookID)
        openedWithText = prefersText
    }

    /// Check the actual pairing even on first import, before the reader has
    /// written a transcript layer. Merely opening Book Information never
    /// rebuilds the cache or brings a book down from the cloud.
    nonisolated static func offersNarration(for book: Book, lookup: TranscriptStore.Lookup) -> Bool {
        guard book.format.isAudio, case .found(let transcript) = lookup,
              transcript.source?.knownOrigin == .narration else { return false }
        return DatalessFiles.withoutDownloading {
            guard let index = (try? BookInfo.load(from: book.tmbDirectory))?.contentIndex,
                  index.kind == .audio, index.validationFailure(for: book.format, audioBaseURL: nil) == nil,
                  !DatalessFiles.isDataless(TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory)),
                  case .current = TranscriptTextLoader.audioCheck(
                      of: transcript.audioFiles, for: book, audioIndex: index,
                      isDataless: DatalessFiles.isDataless, hasher: .md5,
                      secondLook: TranscriptAudioSecondLook(for: book)
                  ) else { return false }
            let chapters = TranscriptTextBuilder.chapters(
                of: transcript, over: index, bookFileName: book.bookFileURL.lastPathComponent
            )
            return chapters.contains { chapter in
                chapter.sentences.contains { ReaderViewModel.hasSpeakableText($0.text) }
            }
        }
    }

    /// A model that reads transcripts as the app does, or through `reader`.
    init(reader: Reader? = nil) {
        self.reader = reader
    }

    /// Reads the transcript of `book`, if there is one, and holds its line.
    /// Any line held for another book goes first, so it is never shown beside
    /// this one. A read that finishes after the sheet moved on (the task was
    /// cancelled) is dropped.
    func load(for book: Book?) async {
        line = nil
        offersNarration = false
        bookID = nil
        guard let book else { return }
        if let reader {
            let answer = await reader(book)
            if !Task.isCancelled { line = answer }
            return
        }
        guard book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return }
        let directory = book.tmbDirectory
        let (detail, offers) = await OffMainWork.run {
            let lookup = TranscriptStore.read(from: directory)
            return (TranscriptionWording.bookInfoLine(for: lookup), Self.offersNarration(for: book, lookup: lookup))
        }
        guard !Task.isCancelled else { return }
        line = detail
        if offers {
            bookID = book.id
            openedWithText = NarrationChoice.prefersText(for: book.id)
            prefersText = openedWithText
            offersNarration = true
        }
    }
}

/// The two Book Information sheets share a native picker, including its
/// keyboard behavior and spoken selection. Reuse the translated names.
struct NarrationPicker: View {
    @ObservedObject var model: TranscriptBookInfoModel

    var body: some View {
        if model.offersNarration {
            Picker(HTMLReadingWording.bookInfoLabel, selection: $model.prefersText) {
                Text(BookDetailsWording.narratorField).tag(false)
                Text(TranscriptionWording.narrationText).tag(true)
            }
            .pickerStyle(.menu)
            .accessibilityValue(model.prefersText ? TranscriptionWording.narrationText : BookDetailsWording.narratorField)
            .accessibilityHint([BookDetailsWording.narratorField, TranscriptionWording.narrationText].formatted(.list(type: .or).locale(InterfaceLanguage.current.locale)))
        }
    }
}
