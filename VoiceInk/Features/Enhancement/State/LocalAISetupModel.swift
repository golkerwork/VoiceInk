import AppKit
import Foundation
import os
import SwiftUI

/// First-run setup for local AI in downloaded copies of My Whisper.
///
/// Install.command sets up Ollama and a model for people who build from source, but someone who
/// downloads the app has neither. Without them every dictation would try Ollama, fail, and show a
/// warning. This checks that Ollama is running and that a cleanup model is downloaded, downloads the
/// model with progress (Ollama itself fetches it from its own library), and only then turns cleanup on.
@MainActor
final class LocalAISetupModel: ObservableObject {
    static let shared = LocalAISetupModel()

    enum Stage: Equatable {
        /// Not checked yet: show nothing.
        case unknown
        case ollamaMissing
        case ollamaNotRunning
        case modelMissing
        case downloading
        case ready
        case failed(String)
    }

    @Published private(set) var stage: Stage = .unknown
    @Published private(set) var isChecking = false
    @Published private(set) var downloadedBytes: Int64 = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var statusText = ""
    /// "Not Now" hides the card until the app is opened again.
    @Published var isDismissedForSession = false

    /// The same choice Install.command makes: the bigger model only on Macs with room for it.
    let recommendedModel: String
    let recommendedDownloadSize: String

    static let downloadPageURL = URL(string: "https://ollama.com/download/mac")!
    private static let selectedModelKey = "\(AIProvider.ollama.rawValue)SelectedModel"
    private static let ollamaBundleIdentifier = "com.electron.ollama"

    private let logger = Logger(subsystem: "com.prakashjoshipax.voiceink", category: "LocalAISetup")
    private var downloadTask: Task<Void, Never>?

    private init() {
        let memoryGB = ProcessInfo.processInfo.physicalMemory / 1_073_741_824
        if memoryGB >= 24 {
            recommendedModel = "gemma3:12b"
            recommendedDownloadSize = "8.1 GB"
        } else {
            recommendedModel = "gemma3:4b"
            recommendedDownloadSize = "3.3 GB"
        }
    }

    var shouldShowCard: Bool {
        if stage == .downloading { return true }
        guard !isDismissedForSession else { return false }
        switch stage {
        case .unknown, .ready:
            return false
        default:
            return true
        }
    }

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(downloadedBytes) / Double(totalBytes))
    }

    // MARK: - Checking

    func check(aiService: AIService, enhancementService: AIEnhancementService) async {
        guard !isChecking, stage != .downloading else { return }
        isChecking = true
        defer { isChecking = false }

        guard let installedModels = await fetchInstalledModels() else {
            stage = Self.ollamaAppURL != nil ? .ollamaNotRunning : .ollamaMissing
            return
        }

        if let model = preferredInstalledModel(from: installedModels) {
            finishSetup(with: model, aiService: aiService, enhancementService: enhancementService)
        } else {
            stage = .modelMissing
        }
    }

    // MARK: - Actions

    func openDownloadPage() {
        NSWorkspace.shared.open(Self.downloadPageURL)
    }

    /// Starts the installed Ollama app, then waits up to 30 seconds for its server to answer.
    func openOllama(aiService: AIService, enhancementService: AIEnhancementService) {
        guard let appURL = Self.ollamaAppURL else {
            openDownloadPage()
            return
        }

        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }

        Task {
            self.isChecking = true
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if await self.fetchInstalledModels() != nil { break }
            }
            self.isChecking = false
            await self.check(aiService: aiService, enhancementService: enhancementService)
        }
    }

    func downloadModel(aiService: AIService, enhancementService: AIEnhancementService) {
        guard stage != .downloading else { return }

        stage = .downloading
        downloadedBytes = 0
        totalBytes = 0
        statusText = String(localized: "Starting the download…")

        let model = recommendedModel
        downloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.pull(model)
                self.finishSetup(with: model, aiService: aiService, enhancementService: enhancementService)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    self.stage = .modelMissing
                } else {
                    self.logger.error("Model download failed: \(error.localizedDescription, privacy: .public)")
                    self.stage = .failed(error.localizedDescription)
                }
            }
            self.downloadTask = nil
        }
    }

    /// Stops the download. Ollama keeps what it already has, so the next try picks up where it left off.
    func cancelDownload() {
        downloadTask?.cancel()
    }

    // MARK: - Finishing

    private func finishSetup(with model: String, aiService: AIService, enhancementService: AIEnhancementService) {
        let wasReady = stage == .ready
        if UserDefaults.standard.string(forKey: Self.selectedModelKey) != model {
            aiService.selectModel(model, for: .ollama)
        }
        if !wasReady {
            // Let the rest of the app (model pickers, meeting notes) see the new model right away.
            aiService.refreshOllamaAvailabilityInBackground()
            logger.notice("Local AI ready with \(model, privacy: .public)")
        }
        // Cleanup and the Texting mode are only switched on once a model exists (see WisprStyleSetup).
        WisprStyleSetup.applyIfNeeded(enhancementService: enhancementService, aiService: aiService)
        stage = .ready
    }

    /// The model already chosen (by Install.command or an earlier setup) wins; otherwise the recommended one.
    private func preferredInstalledModel(from installed: [String]) -> String? {
        let selected = UserDefaults.standard.string(forKey: Self.selectedModelKey)
        for candidate in [selected, recommendedModel].compactMap({ $0 }) {
            if let match = installed.first(where: { Self.isSameModel($0, candidate) }) {
                return match
            }
        }
        return nil
    }

    private static func isSameModel(_ first: String, _ second: String) -> Bool {
        func normalized(_ name: String) -> String {
            name.contains(":") ? name : name + ":latest"
        }
        return normalized(first) == normalized(second)
    }

    // MARK: - Ollama API

    private var baseURL: URL {
        let saved = UserDefaults.standard.string(forKey: "ollamaBaseURL") ?? OllamaService.defaultBaseURL
        return URL(string: saved) ?? URL(string: OllamaService.defaultBaseURL)!
    }

    private static var ollamaAppURL: URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ollamaBundleIdentifier) {
            return url
        }
        let candidates = [
            URL(fileURLWithPath: "/Applications/Ollama.app"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Ollama.app"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Names of the downloaded models, or nil when Ollama isn't answering.
    private func fetchInstalledModels() async -> [String]? {
        let request = URLRequest(url: baseURL.appendingPathComponent("api/tags"), timeoutInterval: 3)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(TagsResponse.self, from: data).models.map(\.name)
        } catch {
            return nil
        }
    }

    private func pull(_ model: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/pull"), timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // "name" is the older spelling of "model"; sending both works with old and new Ollama versions.
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "name": model,
            "stream": true,
        ])

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SetupError(
                message: String(
                    localized: "Ollama couldn't start the download. Make sure Ollama is running, then try again."
                )
            )
        }

        // Each layer of the model reports its own size; the total is the sum of the layers seen so far.
        var layerTotals: [String: Int64] = [:]
        var layerCompleted: [String: Int64] = [:]
        let decoder = JSONDecoder()

        for try await line in bytes.lines {
            guard let data = line.data(using: .utf8),
                let event = try? decoder.decode(PullEvent.self, from: data)
            else { continue }

            if let error = event.error {
                throw SetupError(message: error)
            }

            if let digest = event.digest, let total = event.total, total > 0 {
                layerTotals[digest] = total
                layerCompleted[digest] = event.completed ?? layerCompleted[digest] ?? 0
                totalBytes = layerTotals.values.reduce(0, +)
                downloadedBytes = layerCompleted.values.reduce(0, +)
            }

            statusText = Self.describe(event.status)
            if event.status == "success" {
                return
            }
        }

        throw SetupError(
            message: String(localized: "The download stopped before it finished. Try again to continue it.")
        )
    }

    private static func describe(_ status: String?) -> String {
        guard let status else { return "" }
        if status.hasPrefix("pulling") {
            return String(localized: "Downloading…")
        }
        if status.hasPrefix("verifying") {
            return String(localized: "Checking the download…")
        }
        return String(localized: "Finishing up…")
    }

    private struct TagsResponse: Decodable {
        struct Model: Decodable {
            let name: String
        }

        let models: [Model]
    }

    private struct PullEvent: Decodable {
        let status: String?
        let digest: String?
        let total: Int64?
        let completed: Int64?
        let error: String?
    }

    private struct SetupError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}

extension View {
    /// Checks local AI when the app starts and whenever it comes back to the front (for example after
    /// installing Ollama), so the setup card on the Dashboard is always current. Local builds only.
    @ViewBuilder
    func checksLocalAISetup(aiService: AIService, enhancementService: AIEnhancementService) -> some View {
        #if LOCAL_BUILD
            self
                .task {
                    await LocalAISetupModel.shared.check(aiService: aiService, enhancementService: enhancementService)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task {
                        await LocalAISetupModel.shared.check(
                            aiService: aiService,
                            enhancementService: enhancementService
                        )
                    }
                }
        #else
            self
        #endif
    }
}
