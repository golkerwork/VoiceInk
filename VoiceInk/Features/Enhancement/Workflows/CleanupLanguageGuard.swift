import Foundation
import NaturalLanguage

/// Small local models sometimes translate while cleaning up, even when the prompt says to keep the
/// language. My Whisper never translates: for every cleanup prompt, keep the original text when the
/// cleanup came back in another language. Assistant answers are left alone.
enum CleanupLanguageGuard {
    /// How sure we must be about the language of what was dictated.
    private static let originalConfidence = 0.6
    /// How sure we must be that the cleanup is in a different language.
    private static let cleanedConfidence = 0.6
    /// The cleanup still counts as the original language if that language scores at least this much.
    private static let sameLanguageFloor = 0.2

    static func resolvedText(original: String, cleaned: String, isAssistantResponse: Bool = false) -> String {
        guard !isAssistantResponse, switchedLanguage(from: original, to: cleaned) else { return cleaned }
        return original
    }

    /// True when `output` is clearly in a different language than `source`.
    static func switchedLanguage(from source: String, to output: String) -> Bool {
        guard let sourceLanguage = dominantLanguage(of: source, minimumConfidence: originalConfidence) else {
            return false
        }
        let outputHypotheses = hypotheses(for: output)
        guard let outputTop = outputHypotheses.max(by: { $0.value < $1.value }),
            outputTop.key != sourceLanguage,
            outputTop.value >= cleanedConfidence,
            (outputHypotheses[sourceLanguage] ?? 0) < sameLanguageFloor
        else { return false }
        return true
    }

    static func dominantLanguage(of text: String, minimumConfidence: Double = 0.6) -> NLLanguage? {
        guard let top = hypotheses(for: text).max(by: { $0.value < $1.value }), top.value >= minimumConfidence else {
            return nil
        }
        return top.key
    }

    private static func hypotheses(for text: String) -> [NLLanguage: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 3)
    }
}
