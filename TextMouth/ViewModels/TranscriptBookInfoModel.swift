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

    /// Apply a choice to open readers too, including a reader behind the
    /// Library's Book Settings.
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

/// What Book Settings shows of a recording's transcript: the line saying where
/// it came from, once it has been read, and the choice of Narrator or Text.
///
/// The sheet calls `load(for:)` as it appears: the line is absent until the
/// read answers, and then appears in the sheet's scrolling list without moving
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
    /// Hears of each choice, by the ID of its book.
    private let chosen: @MainActor (UUID) -> Void

    /// Whether the text is read rather than the narrator played.
    @Published private(set) var prefersText = false
    @Published private(set) var offersNarration = false
    private var bookID: UUID?

    /// Reads the text, or plays the narrator, from now on. Only a choice made
    /// here may replace one saved elsewhere.
    func choose(prefersText: Bool) {
        guard let bookID, offersNarration, prefersText != self.prefersText else { return }
        self.prefersText = prefersText
        NarrationChoice.save(prefersText: prefersText, for: bookID)
        chosen(bookID)
    }

    /// Check the actual pairing even on first import, before the reader has
    /// written a transcript layer. Merely opening Book Settings never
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
            return TranscriptTextBuilder.containsMappedSentence(
                of: transcript, over: index, bookFileName: book.bookFileURL.lastPathComponent
            ) { ReaderViewModel.hasSpeakableText($0) }
        }
    }

    /// A model that reads transcripts as the app does, or through `reader`, and tells `chosen` of each choice.
    init(reader: Reader? = nil, chosen: @escaping @MainActor (UUID) -> Void = { _ in }) {
        self.reader = reader
        self.chosen = chosen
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
            prefersText = NarrationChoice.prefersText(for: book.id)
            offersNarration = true
        }
    }
}

/// Narrator or Text in Book Settings, on both apps a native picker with its
/// keyboard behavior and spoken selection. Reuse the translated names.
struct NarrationPicker: View {
    @ObservedObject var model: TranscriptBookInfoModel

    var body: some View {
        if model.offersNarration {
            Picker(HTMLReadingWording.bookInfoLabel, selection: Binding(get: { model.prefersText }, set: { model.choose(prefersText: $0) })) {
                Text(BookDetailsWording.narratorField).tag(false)
                Text(TranscriptionWording.narrationText).tag(true)
            }
            .pickerStyle(.menu)
            .accessibilityValue(model.prefersText ? TranscriptionWording.narrationText : BookDetailsWording.narratorField)
            .accessibilityHint([BookDetailsWording.narratorField, TranscriptionWording.narrationText].formatted(.list(type: .or).locale(InterfaceLanguage.current.locale)))
        }
    }
}
