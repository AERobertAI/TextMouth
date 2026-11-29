import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes a picture's sentence with the system's on-device language model
/// (Foundation Models), on macOS and iOS 26 and later.
///
/// It uses the model on the device only: `SystemLanguageModel`, never the
/// cloud model (Private Cloud Compute), which the description code must
/// never name (a test reads its sources for that). Nothing is sent anywhere, and no model
/// is downloaded by TextMouth. Where the system has no model, the device
/// cannot run one, or Apple Intelligence is off, it says so
/// (`unavailability`) and is never asked, so the feature is quiet there: no
/// prompt, no alert, and the picture is described from the facts alone.
///
/// Only the API of the 26 releases is used, so this compiles with the
/// Xcode 26 SDK as with the 27 one. The 27 releases' image captions
/// (`caption(ofPicture:for:)`) are not built yet; when they are, their code
/// goes behind `#if compiler(>=6.4)`, which is what tells the 27 SDK's
/// compiler from Xcode 26's, as well as `#available`.
struct SystemPictureSentenceWriter: PictureSentenceWriter {

    var unavailability: PictureSentenceUnavailability? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(let reason):
                return Self.unavailability(for: reason)
            }
        }
        #endif
        return .systemTooOld
    }

    func writes(language: String) -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
        }
        #endif
        return false
    }

    func sentence(for request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        if let unavailability { return .unavailable(unavailability) }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return await Self.respond(to: request)
        }
        #endif
        return .unavailable(.systemTooOld)
    }

    #if canImport(FoundationModels)
    /// Why the system says its model cannot be used, in TextMouth's terms.
    @available(macOS 26.0, iOS 26.0, *)
    private static func unavailability(
        for reason: SystemLanguageModel.Availability.UnavailableReason
    ) -> PictureSentenceUnavailability {
        switch reason {
        case .deviceNotEligible: return .deviceNotEligible
        case .appleIntelligenceNotEnabled: return .appleIntelligenceOff
        case .modelNotReady: return .modelNotReady
        @unknown default: return .unknown
        }
    }

    /// Asks the model for the sentence of `request`, in a session of its
    /// own, which holds the instructions and is thrown away after the one
    /// answer, so no picture's facts reach the next picture's sentence.
    @available(macOS 26.0, iOS 26.0, *)
    private static func respond(to request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        let instructions: String = PicturePrompt.instructions(
            language: request.language, userInstructions: request.userInstructions
        )
        let prompt: String = PicturePrompt.prompt(for: request.evidence)
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return .sentence(response.content)
        } catch {
            return PictureSentenceFailure.outcome(forErrorNamed: String(describing: error))
        }
    }
    #endif
}

/// Reads what went wrong from an error of the language model by the name
/// of its case alone.
///
/// The 26 releases throw `LanguageModelSession.GenerationError`, which the
/// 27 SDK deprecates in favour of `LanguageModelError`; naming either type
/// would not compile cleanly with both SDKs, and both spell their cases
/// alike. An error's own text is never kept or logged: it may quote the
/// picture's words.
enum PictureSentenceFailure {
    /// The outcome for an error whose description, as
    /// `String(describing:)` gives it, is `description`: the case's name,
    /// then its payload in parentheses.
    static func outcome(forErrorNamed description: String) -> PictureSentenceOutcome {
        let name = String(description.prefix { $0.isLetter })
        switch name {
        case "guardrailViolation", "refusal":
            return .refused
        case "unsupportedLanguageOrLocale":
            return .languageUnsupported
        default:
            return .failed(name.isEmpty ? "unknown" : name) // l10n: no (an error's kind for the debug log)
        }
    }
}
