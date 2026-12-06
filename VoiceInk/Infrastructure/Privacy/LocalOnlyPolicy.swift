import Foundation

/// My Whisper's promise: dictation, cleanup and meeting notes never leave this Mac.
/// Local builds refuse every cloud AI provider. Downloading models is not affected.
enum LocalOnlyPolicy {
    static var isEnforced: Bool {
        #if LOCAL_BUILD
            return true
        #else
            return false
        #endif
    }

    static var message: String {
        String(
            localized:
                "My Whisper only uses AI on this Mac. Choose Parakeet or Whisper for transcription and Ollama for cleanup."
        )
    }

    /// Chat models for cleanup and meeting notes: Ollama and VoiceInk Refine run on this Mac.
    static func allows(_ provider: AIProvider) -> Bool {
        guard isEnforced else { return true }
        switch provider {
        case .ollama, .voiceInkRefine:
            return true
        default:
            return false
        }
    }

    /// Transcription engines that run on this Mac.
    static func allows(_ provider: ModelProvider) -> Bool {
        guard isEnforced else { return true }
        switch provider {
        case .whisper, .fluidAudio, .transcribeCpp, .nativeApple:
            return true
        default:
            return false
        }
    }
}

struct LocalOnlyError: LocalizedError {
    var errorDescription: String? { LocalOnlyPolicy.message }
}
