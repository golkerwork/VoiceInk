import Foundation
import SwiftData

class CustomVocabularyService {
    static let shared = CustomVocabularyService()

    private init() {}

    func getCustomVocabulary(from context: ModelContext) -> String {
        guard let customWords = getCustomVocabularyWords(from: context), !customWords.isEmpty else {
            return ""
        }

        let wordsText = customWords.joined(separator: ", ")
        return "Important Vocabulary: \(wordsText)"
    }

    /// The dictionary as a short comma-separated list for Whisper's prompt. Whisper only reads about
    /// 224 tokens of prompt, so the list is capped.
    func whisperHint(from context: ModelContext, maxCharacters: Int = 400) -> String {
        guard let words = getCustomVocabularyWords(from: context) else { return "" }
        var hint = ""
        for word in words {
            let next = hint.isEmpty ? word : "\(hint), \(word)"
            if next.count > maxCharacters { break }
            hint = next
        }
        return hint
    }

    private func getCustomVocabularyWords(from context: ModelContext) -> [String]? {
        let descriptor = FetchDescriptor<VocabularyWord>(sortBy: [SortDescriptor(\VocabularyWord.word)])

        do {
            let items = try context.fetch(descriptor)
            let words = items.map { $0.word }
            return words.isEmpty ? nil : words
        } catch {
            return nil
        }
    }
}
