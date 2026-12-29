import CoreGraphics
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes from Vision's facts on macOS and iOS 26, and from the picture
/// too where the on-device model takes images. Nothing leaves the device.
struct SystemPictureSentenceWriter: PictureSentenceWriter {

    /// Why the device's own model cannot be asked now.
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

    /// The system decides which interface languages this model writes.
    func writes(language: String) -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
        }
        #endif
        return false
    }

    /// A device with a ready text model need not accept image attachments.
    var canCaption: Bool {
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(macOS 27, iOS 27, *) {
            return SystemLanguageModel.default.capabilities.contains(.vision)
        }
        #endif
        return false
    }

    /// The picture is already oriented and opaque. Keep the attachment
    /// in memory and bound generation even if the book asks for a long reply.
    func caption(ofPicture image: CGImage, for request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(macOS 27, iOS 27, *) {
            if let unavailability { return .unavailable(unavailability) }
            guard canCaption else { return .unavailable(.unknown) }
            guard writes(language: request.language) else { return .languageUnsupported }
            let prompt = Prompt {
                PicturePrompt.captionPrompt(for: request.evidence)
                Attachment(image)
            }
            return await Self.respond(
                to: prompt, instructions: PicturePrompt.captionInstructions(
                    language: request.language, userInstructions: request.userInstructions
                ),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 128)
            )
        }
        #endif
        return .unavailable(.systemTooOld)
    }

    /// The text-only request keeps the rules and generation options of OS 26.
    func sentence(for request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        if let unavailability { return .unavailable(unavailability) }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return await Self.respond(
                to: Prompt(PicturePrompt.prompt(for: request.evidence)),
                instructions: PicturePrompt.instructions(language: request.language, userInstructions: request.userInstructions)
            )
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

    /// Each request has its own session. Neither an earlier picture nor
    /// a rejected caption can influence the next answer.
    @available(macOS 26.0, iOS 26.0, *)
    private static func respond(
        to prompt: Prompt, instructions: String, options: GenerationOptions = GenerationOptions()
    ) async -> PictureSentenceOutcome {
        do {
            try Task.checkCancellation()
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
            let response = try await session.respond(to: prompt, options: options)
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
