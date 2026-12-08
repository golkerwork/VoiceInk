import Accelerate
import Foundation
import LLMkit
import SwiftData
import os

enum MeetingNotesError: LocalizedError {
    case noAudioRecorded

    var errorDescription: String? {
        switch self {
        case .noAudioRecorded:
            return String(localized: "No audio was recorded. Check that My Whisper can record the screen and system audio.")
        }
    }
}

/// Turns a finished meeting recording into a speaker-labeled transcript and AI meeting notes,
/// then saves both to History.
@MainActor
struct MeetingNotesProcessor {
    struct Input {
        let recording: MeetingAudioCapture.Recording
        let duration: TimeInterval
        let appName: String?
    }

    private enum Speaker {
        case me
        case others

        var label: String {
            switch self {
            case .me: return String(localized: "Me")
            case .others: return String(localized: "Others")
            }
        }
    }

    private struct Line {
        let start: TimeInterval
        let speaker: Speaker
        let text: String
    }

    private static let sampleRate = AudioProcessor.AudioFormat.targetSampleRate
    private static let chunkSeconds: Double = 30
    /// Chunks quieter than this are treated as silence and skipped, which also avoids Whisper hallucinations.
    private static let silenceRMS: Float = 0.003
    private static let summaryTimeout: TimeInterval = 600
    /// Keeps each request well inside the 4K-token context that local models such as Ollama use by default.
    private static let summaryChunkWords = 1800
    private static let maximumCondenseRounds = 3

    private let logger = Logger(subsystem: "com.prakashjoshipax.voiceink", category: "MeetingNotesProcessor")
    private let engine: VoiceInkEngine
    private let aiService: AIService?

    init(engine: VoiceInkEngine, aiService: AIService?) {
        self.engine = engine
        self.aiService = aiService
    }

    func process(_ input: Input, onPhase: (String) -> Void) async throws -> Transcription {
        let modelContext = engine.modelContext
        guard
            let configuration = ModeRuntimeResolver.transcriptionConfiguration(
                mode: ModeManager.shared.currentEffectiveConfiguration,
                transcriptionModelManager: engine.transcriptionModelManager
            )
        else {
            throw TranscriptionError.noModelSelected
        }

        onPhase(String(localized: "Preparing meeting audio…"))
        let audioProcessor = AudioProcessor()
        let otherSamples = await loadSamples(input.recording.systemAudioURL, with: audioProcessor)
        let mySamples = await loadSamples(input.recording.microphoneURL, with: audioProcessor)

        guard !mySamples.isEmpty || !otherSamples.isEmpty else {
            throw MeetingNotesError.noAudioRecorded
        }
        // The playable copy in History is compressed (about 15 MB per hour instead of 115 MB); WAV is the fallback.
        // Mixing an hour of audio takes a moment, so keep it off the main thread.
        let directory = input.recording.directory
        let sampleRate = Self.sampleRate
        let mixedURL = try await Task.detached(priority: .utility) { () throws -> URL in
            let mixed = Self.mix(mySamples, otherSamples)
            let compressedURL = directory.appendingPathComponent(MeetingAudioStorage.mixedFileName)
            do {
                try MeetingAudioStorage.writeCompressed(samples: mixed, sampleRate: sampleRate, to: compressedURL)
                return compressedURL
            } catch {
                try? FileManager.default.removeItem(at: compressedURL)
                let wavURL = directory.appendingPathComponent(MeetingAudioStorage.legacyMixedFileName)
                try AudioProcessor().saveSamplesAsWav(samples: mixed, to: wavURL)
                return wavURL
            }
        }.value

        let serviceRegistry = TranscriptionServiceRegistry(
            modelProvider: engine.whisperModelManager,
            modelsDirectory: engine.whisperModelManager.modelsDirectory,
            modelContext: modelContext
        )
        let chunksDirectory = input.recording.directory.appendingPathComponent("chunks")
        try FileManager.default.createDirectory(at: chunksDirectory, withIntermediateDirectories: true)

        let transcriptionStart = Date()
        let chunkLength = Int(Self.sampleRate * Self.chunkSeconds)
        let totalLength = max(mySamples.count, otherSamples.count)
        let chunkCount = max(1, Int((Double(totalLength) / Double(chunkLength)).rounded(.up)))
        var lines: [Line] = []

        for chunkIndex in 0..<chunkCount {
            try Task.checkCancellation()
            onPhase(
                String(
                    format: String(localized: "Transcribing meeting… %lld%%"),
                    Int64(chunkIndex * 100 / chunkCount)
                )
            )

            let range = (chunkIndex * chunkLength)..<((chunkIndex + 1) * chunkLength)
            let start = Double(range.lowerBound) / Self.sampleRate

            let othersText = try await transcribeChunk(
                otherSamples, range: range, name: "others-\(chunkIndex)", in: chunksDirectory,
                registry: serviceRegistry, configuration: configuration, audioProcessor: audioProcessor
            )
            var myText = try await transcribeChunk(
                mySamples, range: range, name: "me-\(chunkIndex)", in: chunksDirectory,
                registry: serviceRegistry, configuration: configuration, audioProcessor: audioProcessor
            )

            // Without headphones the mic also hears the call, so drop "Me" lines that just echo the others.
            if let mine = myText, let theirs = othersText, Self.isEcho(mine, of: theirs) {
                myText = nil
            }

            if let othersText {
                lines.append(Line(start: start, speaker: .others, text: othersText))
            }
            if let myText {
                lines.append(Line(start: start, speaker: .me, text: myText))
            }
        }

        await serviceRegistry.cleanup()
        try? FileManager.default.removeItem(at: chunksDirectory)
        let transcriptionDuration = Date().timeIntervalSince(transcriptionStart)

        let transcript = lines.map { line in
            let text = WordReplacementService.shared.applyReplacements(to: line.text, using: modelContext)
            return "[\(Self.timestamp(line.start))] \(line.speaker.label): \(text)"
        }
        .joined(separator: "\n")

        var notes: String?
        var notesModelName: String?
        var notesDuration: TimeInterval?
        if !transcript.isEmpty, let aiService, let notesModel = Self.notesModel(for: aiService) {
            onPhase(String(localized: "Writing meeting notes…"))
            let notesStart = Date()
            do {
                notes = try await summarize(
                    transcript,
                    appName: input.appName,
                    aiService: aiService,
                    provider: notesModel.provider,
                    model: notesModel.model
                )
                notesModelName = notesModel.model
                notesDuration = Date().timeIntervalSince(notesStart)
            } catch {
                logger.error("Meeting summary failed: \(error, privacy: .public)")
                notes = String(
                    format: String(localized: "Meeting notes could not be written: %@"),
                    EnhancementFailureFormatter.message(for: error)
                )
            }
        }

        let transcription = Transcription(
            text: transcript.isEmpty ? String(localized: "No speech was detected in this meeting.") : transcript,
            duration: input.duration,
            enhancedText: notes,
            audioFileURL: mixedURL.absoluteString,
            transcriptionModelName: configuration.model.displayName,
            aiEnhancementModelName: notesModelName,
            promptName: notes == nil ? nil : String(localized: "Meeting Notes"),
            transcriptionDuration: transcriptionDuration,
            enhancementDuration: notesDuration,
            modeName: input.appName.map { String(format: String(localized: "Meeting · %@"), $0) }
                ?? String(localized: "Meeting"),
            modeEmoji: "🗓️",
            transcriptionStatus: .completed
        )
        modelContext.insert(transcription)
        try modelContext.save()
        NotificationCenter.default.post(name: .transcriptionCreated, object: transcription)

        // Only now that the transcript and notes are saved, apply the user's choice for the raw call tracks.
        let policy = MeetingAudioStorage.rawAudioPolicy
        if policy != .keep {
            onPhase(String(localized: "Tidying up meeting audio…"))
            await Task.detached(priority: .utility) {
                MeetingAudioStorage.applyRawAudioPolicy(policy, in: directory)
            }.value
        }
        return transcription
    }

    // MARK: - Transcription

    private func loadSamples(_ url: URL, with audioProcessor: AudioProcessor) async -> [Float] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try await audioProcessor.processAudioToSamples(url)
        } catch {
            // Keep going with the other track rather than losing the whole meeting.
            logger.error("Could not read \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            return []
        }
    }

    private func transcribeChunk(
        _ samples: [Float],
        range: Range<Int>,
        name: String,
        in directory: URL,
        registry: TranscriptionServiceRegistry,
        configuration: TranscriptionRuntimeConfiguration,
        audioProcessor: AudioProcessor
    ) async throws -> String? {
        let clamped = range.clamped(to: 0..<samples.count)
        guard clamped.count > Int(Self.sampleRate) else { return nil }

        let chunk = Array(samples[clamped])
        guard Self.rms(chunk) >= Self.silenceRMS else { return nil }

        let url = directory.appendingPathComponent("\(name).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        do {
            try audioProcessor.saveSamplesAsWav(samples: chunk, to: url)
            let raw = try await registry.transcribe(
                audioURL: url,
                model: configuration.model,
                context: configuration.requestContext
            )
            let text = TranscriptionOutputFilter.filter(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // One bad chunk shouldn't cost the whole meeting.
            logger.error("Could not transcribe \(name, privacy: .public): \(error, privacy: .public)")
            return nil
        }
    }

    private static func rms(_ samples: [Float]) -> Float {
        var value: Float = 0
        vDSP_rmsqv(samples, 1, &value, vDSP_Length(samples.count))
        return value
    }

    nonisolated private static func mix(_ first: [Float], _ second: [Float]) -> [Float] {
        let count = max(first.count, second.count)
        var mixed = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let a = index < first.count ? first[index] : 0
            let b = index < second.count ? second[index] : 0
            mixed[index] = max(-1, min(1, a + b))
        }
        return mixed
    }

    private static func isEcho(_ mine: String, of theirs: String) -> Bool {
        let myWords = words(in: mine)
        let theirWords = words(in: theirs)
        guard !myWords.isEmpty, !theirWords.isEmpty else { return false }
        let shared = myWords.intersection(theirWords).count
        return Double(shared) / Double(min(myWords.count, theirWords.count)) > 0.6
    }

    private static func words(in text: String) -> Set<String> {
        Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count > 2 }
        )
    }

    private static func timestamp(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    // MARK: - Notes

    /// The chat model that writes meeting notes: the selected AI provider, or the local Ollama model the
    /// installer set up when the selected provider can only clean up dictation (VoiceInk Refine) or isn't set up.
    static func notesModel(for aiService: AIService) -> (provider: AIProvider, model: String)? {
        if LocalOnlyPolicy.allows(aiService.selectedProvider), aiService.selectedProvider != .voiceInkRefine,
            aiService.isAPIKeyValid
        {
            return (aiService.selectedProvider, aiService.currentModel)
        }
        let defaults = UserDefaults.standard
        if let model = defaults.string(forKey: "OllamaSelectedModel") ?? defaults.string(forKey: "ollamaSelectedModel"),
            !model.isEmpty
        {
            return (.ollama, model)
        }
        return nil
    }

    private func summarize(
        _ transcript: String,
        appName: String?,
        aiService: AIService,
        provider: AIProvider,
        model: String
    ) async throws -> String {
        let vocabulary = CustomVocabularyService.shared.getCustomVocabulary(from: engine.modelContext)

        // Small local models have short context windows, so long meetings are condensed in parts first,
        // repeating until everything fits in one request.
        var source = transcript
        var round = 0
        while Self.wordCount(source) > Self.summaryChunkWords, round < Self.maximumCondenseRounds {
            let parts = Self.split(source, maxWords: Self.summaryChunkWords)
            var partNotes: [String] = []
            for (index, part) in parts.enumerated() {
                try Task.checkCancellation()
                let text = try await aiService.completeChat(
                    provider: provider,
                    modelName: model,
                    messages: [.user(part)],
                    systemPrompt: Self.partPrompt(part: index + 1, of: parts.count),
                    timeout: Self.summaryTimeout
                )
                partNotes.append(AIEnhancementOutputFilter.filter(text))
            }
            source = partNotes.joined(separator: "\n\n")
            round += 1
        }

        var systemPrompt = Self.notesPrompt
        if let appName {
            systemPrompt += "\n\nThe call took place in \(appName)."
        }
        if !vocabulary.isEmpty {
            systemPrompt += "\n\nSpell these names and terms exactly as written: \(vocabulary)"
        }

        var notes = try await aiService.completeChat(
            provider: provider,
            modelName: model,
            messages: [.user(source)],
            systemPrompt: systemPrompt,
            timeout: Self.summaryTimeout
        )

        // Never translate: if the notes came back in another language, ask once more, naming the language.
        if let language = CleanupLanguageGuard.dominantLanguage(of: transcript),
            CleanupLanguageGuard.switchedLanguage(from: transcript, to: notes)
        {
            let languageName =
                Locale(identifier: "en").localizedString(forLanguageCode: language.rawValue) ?? language.rawValue
            logger.notice("Meeting notes switched language; retrying in \(languageName, privacy: .public)")
            notes = try await aiService.completeChat(
                provider: provider,
                modelName: model,
                messages: [.user(source)],
                systemPrompt: systemPrompt
                    + "\n\nIMPORTANT: The meeting was in \(languageName). Write every word of the notes in \(languageName). Do not translate.",
                timeout: Self.summaryTimeout
            )
        }
        return AIEnhancementOutputFilter.filter(notes).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private static func split(_ transcript: String, maxWords: Int) -> [String] {
        var parts: [String] = []
        var current: [String] = []
        var wordCount = 0

        for line in transcript.components(separatedBy: "\n") {
            let lineWords = line.split(separator: " ").count
            if wordCount + lineWords > maxWords, !current.isEmpty {
                parts.append(current.joined(separator: "\n"))
                current = []
                wordCount = 0
            }
            current.append(line)
            wordCount += lineWords
        }
        if !current.isEmpty {
            parts.append(current.joined(separator: "\n"))
        }
        return parts
    }

    private static func partPrompt(part: Int, of total: Int) -> String {
        """
        You are condensing part \(part) of \(total) of a meeting transcript. Lines are labeled "Me" (the user) \
        and "Others" (everyone else on the call), with [mm:ss] timestamps.
        Write dense bullet notes of everything discussed in this part: facts, numbers, names, decisions, \
        commitments and who made them, open questions. Keep the timestamps of important moments.
        Write in the same language as the transcript. Output only the notes.
        """
    }

    private static let notesPrompt = """
        You write meeting notes from a call transcript (or from condensed notes of one). Lines are labeled "Me" \
        (the user) and "Others" (everyone else on the call). Transcription can contain errors; fix obvious ones \
        from context.

        Write in the same language as the transcript, in Markdown, with exactly these sections:
        ## Summary
        Two to four sentences on what the meeting was about and where it ended up.
        ## Topics
        Bullets grouped under short bold topic names, with the key points of each.
        ## Decisions
        Bullets of what was agreed. Write "None" if nothing was decided.
        ## Action items
        Checklist lines like "- [ ] Owner: task (deadline)". Use "Me" for the user's own tasks. Write "None" if there are none.
        ## Follow-up message
        A short, friendly message the user could send to the others recapping decisions and next steps.

        Only use information from the transcript. Do not invent names, numbers or deadlines.
        """
}
