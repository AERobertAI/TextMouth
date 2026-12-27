import AVFoundation
import Foundation
import TextMouthBase
import TextMouthParsers

/// One installed voice as a list of voices offers it: a plain value, so a
/// list's choices can be tested without the voices a machine happens to have.
struct VoiceOption: Hashable, Sendable {
    /// The voice's identifier, which sets it.
    let identifier: String
    /// The voice's name, as "Samantha".
    let name: String
    /// The word for its quality: "Standard", "Enhanced", or "Premium".
    let qualityLabel: String
    /// Its language, as "en-US".
    let language: String
    /// Whether it's a Personal Voice, which the iPhone doesn't list, since
    /// the app can't render one there.
    let isPersonalVoice: Bool

    /// The voice as its choice, and the row that shows it, say it:
    /// "Samantha, Enhanced quality".
    var choiceLabel: String {
        SettingsWording.voiceLabel(name: name, quality: qualityLabel)
    }

    /// The two-letter code the language filter goes by, as "en".
    var languageCode: String {
        String(language.prefix(2))
    }

    /// The name of the language `code` in the interface's language, else the
    /// code itself.
    static func languageName(_ code: String) -> String {
        InterfaceLanguage.current.locale.localizedString(forLanguageCode: code) ?? code
    }
}

extension VoiceOption {
    /// The option for an installed `voice`.
    init(_ voice: AVSpeechSynthesisVoice) {
        self.init(
            identifier: voice.identifier,
            name: voice.name,
            qualityLabel: voice.qualityLabel,
            language: voice.language,
            isPersonalVoice: voice.voiceTraits.contains(.isPersonalVoice)
        )
    }

    /// The voices of `catalog` that can be chosen on this device.
    @MainActor
    static func offered(by catalog: VoiceCatalog) -> [VoiceOption] {
        catalog.voices.map(VoiceOption.init).offered(onPhone: ThisDevice.isPhone)
    }
}

extension [VoiceOption] {
    /// Those of these voices that can be chosen: on the iPhone no Personal
    /// Voice, which the app can't speak with there.
    func offered(onPhone: Bool) -> [VoiceOption] {
        onPhone ? filter { !$0.isPersonalVoice } : self
    }

    /// The languages of these voices, as two-letter codes, sorted.
    var languageCodes: [String] {
        Set(map(\.languageCode)).sortedStably()
    }

    /// The language filter's choices over these voices: "All", then each
    /// language by the name `name(code)` gives it.
    func languageChoices(naming name: (String) -> String = VoiceOption.languageName) -> [LabeledChoice<String>] {
        [LabeledChoice(id: "", label: ReaderViewWording.allLanguages)]
            + languageCodes.map { LabeledChoice(id: $0, label: name($0)) }
    }

    /// The voices of `language`, two letters or "" for every one, and always
    /// the voice `identifier`, so that a control never stands on nothing.
    func of(language: String, keeping identifier: String?) -> [VoiceOption] {
        filter { $0.language.hasPrefix(language) || $0.identifier == identifier }
    }
}
