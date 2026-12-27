import AVFoundation
import Foundation

// MARK: - A Feed's, a Folder's, or the Reading List's Own Settings (FR23)

/// How a reader takes the voice, speed, and pitch that a place around its
/// book has of its own, and where it keeps what the listener changes while
/// reading.
///
/// What the reader plays at is the book's own setting, else the nearest
/// place's (`playbackLayers`), else the global one, each of the three by
/// itself. What the listener changes is kept in the nearest place whose
/// settings are switched on, so the next book there follows it, unless this
/// book already keeps a setting of its own; then, as with no such place, it
/// is kept in the book. VoiceOver says which.
extension ReaderViewModel {

    // MARK: What Counts

    /// Takes the places whose own settings count for this book, out of
    /// `places`, and applies what that changes: as the reader opens, and
    /// whenever such a place's settings change (from its sheet, another
    /// reader, or a sync), the book moves, or it is read from the Reading
    /// List or no longer. Nothing is said: whoever changed them hears it
    /// where they did.
    func followPlaybackPlaces(_ places: PlaybackPlaces) {
        guard !hasClosed else { return }
        var layers = places.layers(around: book, fromReadingList: isOpenedFromReadingList)
        if !places.hasFolder(of: book) {
            // The library tells of a folder's new name before this copy of
            // the book has the new path, which asks again
            // (`applyLibraryUpdate(_:)`). What the folder gave counts until
            // then: the global settings, put in for that moment, could stop
            // a recording for as long as a new pitch takes to join it.
            layers += playbackLayers.filter { $0.place != .readingList }
        }
        guard layers != playbackLayers else { return }
        playbackLayers = layers
        applySpeechSettingsOfTheBook()
    }

    /// Takes them again as they are now, after this book moved, or began or
    /// stopped being read from the Reading List.
    func followPlaybackPlaces() {
        followPlaybackPlaces(libraryViewModel.playbackScopes.places)
    }

    /// The value of `choice` set for this book, by the book itself or by the
    /// nearest place around it; nil where the global setting counts.
    func playbackChoice<Value>(_ choice: KeyPath<PlaybackChoices, Value?>) -> Value? {
        book.localVoiceSettings[keyPath: choice] ?? playbackLayers.nearest(choice)?.value
    }

    /// The place whose own speed the book plays at; nil while the speed is
    /// the book's own or the global one.
    var speedPlace: PlaybackLayer? {
        book.localVoiceSettings.speed == nil ? playbackLayers.nearest(\.speed)?.layer : nil
    }

    /// The same priority applies when a voice is still on its way.
    var localVoiceIDs: [String] {
        ([book.localVoiceID] + playbackLayers.map(\.choices.voiceID)).compactMap { $0 }
    }

    /// The voice set for this book, by the book itself or by the nearest
    /// place around it: the first of them that is installed here, since a
    /// voice chosen on another device may not be. Nil where the global voice
    /// counts. Found without making the main thread wait long on a speech
    /// service that does not answer; a voice it names later is applied when
    /// it does (`VoiceLookup.answeredLateNotification`).
    var chosenVoice: AVSpeechSynthesisVoice? {
        for identifier in localVoiceIDs {
            if let voice = speechService.voiceLookup.answeredVoice(.identifier(identifier)) { return voice }
        }
        return nil
    }

    // MARK: What the Listener Changes

    /// The place that keeps what the listener changes while reading; nil when
    /// the book does, which keeps a setting of its own already or lies in no
    /// place that has any.
    var playbackOwner: PlaybackLayer? {
        book.keepsOwnPlayback ? nil : playbackLayers.first
    }

    /// Keeps `value`, a voice, speed, or pitch just chosen and applied, where
    /// it belongs (`playbackOwner`), and says `words`, naming the place when
    /// one around the book has settings of its own. A place that can keep
    /// nothing now leaves it to the book: a feed whose record is only in the
    /// cloud.
    func keepPlaybackChoice<Value>(
        _ value: Value, as choice: WritableKeyPath<PlaybackChoices, Value?>, saying words: String
    ) {
        let layersBefore = playbackLayers
        readRecordOfTheFeed()
        let kind = PlaybackKind(of: book)
        let keeper: PlaybackLayer?
        if let owner = playbackOwner, var scope = libraryViewModel.playbackScope(of: owner.place), scope[kind] != nil {
            scope[kind]?[keyPath: choice] = value
            // Every reader in that place follows it, this one among them.
            libraryViewModel.setPlaybackScope(scope, of: owner.place)
            keeper = owner
        } else {
            book.localVoiceSettings[keyPath: choice] = value
            saveLocalVoiceSettings()
            // A feed whose settings were switched off on another device: as its
            // record was read, the reader went back to the global settings.
            if playbackLayers != layersBefore { applySpeechSettingsOfTheBook() }
            keeper = nil
        }
        announceToVoiceOver(playbackLayers.isEmpty ? words : PlaybackScopeWording.said(words, for: keeper))
    }

    /// Has the record of the feed around this book read now, if TextMouth has
    /// just opened and it isn't yet, so that the feed can keep a change. The
    /// places are then the record's, not what the device remembered of them.
    private func readRecordOfTheFeed() {
        // Neither a book with its own settings nor the Reading List asks the feed.
        guard !book.keepsOwnPlayback, playbackLayers.first?.place != .readingList else { return }
        var feedID = book.feedLink?.feedID
        // A book of the listener's own can lie in a feed's folder.
        if feedID == nil, case .feed(let id) = playbackLayers.first?.place { feedID = id }
        if let feedID { libraryViewModel.feeds.store.readNow(feedID) }
    }

    /// Whether the book keeps settings of its own, as the switch in its sheet
    /// shows while a place around it has some. Turning it on gives the book
    /// what it plays at now, so nothing changes until the listener changes
    /// something; turning it off lets it follow the place again.
    var keepsOwnPlayback: Bool {
        get { book.keepsOwnPlayback }
        set {
            guard newValue != keepsOwnPlayback else { return }
            guard newValue else { return removeOwnPlayback() }
            var own = book.localVoiceSettings
            if isAudioBook {
                own.speed = audioSpeed
                own.pitch = audioPitch
            } else {
                own = PlaybackChoices(
                    voiceID: speechService.currentVoice?.identifier,
                    speed: speechService.wordsPerMinute,
                    pitch: speechService.pitchMultiplier
                )
            }
            book.localVoiceSettings = own
            saveLocalVoiceSettings()
        }
    }

    /// Takes the book's own voice, speed, and pitch from it, saves that, and
    /// plays at what counts then. Nothing is said.
    func removeOwnPlayback() {
        dropOwnPlayback()
        saveLocalVoiceSettings()
    }

    /// Lets go of the voice, speed, and pitch this reader's copy of the book
    /// keeps, and plays at what counts then: also after the library took them
    /// from the book itself, and saved that.
    func dropOwnPlayback() {
        book.clearLocalVoiceSettings()
        applySpeechSettingsOfTheBook()
    }
}
